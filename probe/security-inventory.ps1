param(
  [string]$AppRoot = 'X:\SmartCut HD',
  [string]$OutDir = "$env:RUNNER_TEMP\sec"
)
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force $OutDir | Out-Null

function Save-Background([string]$name) {
  $p = Join-Path $OutDir $name
  "== services (non-Microsoft looking, with paths)" | Out-File $p -Encoding utf8
  Get-CimInstance Win32_Service -ErrorAction SilentlyContinue |
    Select-Object Name, DisplayName, StartMode, State, PathName |
    ForEach-Object { "{0} | {1} | {2} | {3} | {4}" -f $_.Name, $_.DisplayName, $_.StartMode, $_.State, $_.PathName } |
    Out-File $p -Append -Encoding utf8
  "== drivers" | Out-File $p -Append -Encoding utf8
  Get-CimInstance Win32_SystemDriver -ErrorAction SilentlyContinue |
    ForEach-Object { "{0} | {1} | {2} | {3}" -f $_.Name, $_.State, $_.StartMode, $_.PathName } |
    Out-File $p -Append -Encoding utf8
  "== scheduled tasks" | Out-File $p -Append -Encoding utf8
  Get-ScheduledTask -ErrorAction SilentlyContinue |
    ForEach-Object { "{0}{1} | {2} | {3}" -f $_.TaskPath, $_.TaskName, $_.State, ($_.Actions | ForEach-Object { $_.Execute }) } |
    Out-File $p -Append -Encoding utf8
  "== run keys" | Out-File $p -Append -Encoding utf8
  foreach ($k in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run')) {
    if (Test-Path $k) {
      "  [$k]" | Out-File $p -Append -Encoding utf8
      (Get-ItemProperty $k).PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } |
        ForEach-Object { "    {0} = {1}" -f $_.Name, $_.Value } | Out-File $p -Append -Encoding utf8
    }
  }
  "== firewall rules mentioning smartcut / promocut / monarch" | Out-File $p -Append -Encoding utf8
  Get-NetFirewallRule -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -match 'SmartCut|PromoCut|Monarch' } |
    ForEach-Object { "{0} | {1} | {2} | {3}" -f $_.DisplayName, $_.Direction, $_.Action, $_.Enabled } |
    Out-File $p -Append -Encoding utf8
  "== listening ports" | Out-File $p -Append -Encoding utf8
  Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
    ForEach-Object { "{0} | {1} | {2}" -f $_.LocalAddress, $_.LocalPort, (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName } |
    Sort-Object | Out-File $p -Append -Encoding utf8
  "== autostart registry entries mentioning the app" | Out-File $p -Append -Encoding utf8
  foreach ($k in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run')) {
    if (Test-Path $k) {
      (Get-ItemProperty $k).PSObject.Properties | Where-Object { $_.Value -match 'SmartCut|PromoCut|Monarch' } |
        ForEach-Object { "    {0} = {1}" -f $_.Name, $_.Value } | Out-File $p -Append -Encoding utf8
    }
  }
  "snapshot written: $p"
}

Save-Background 'background-after-install.txt'

$root = $AppRoot
if (-not (Test-Path $root)) { $root = (@(Get-Item 'X:\SmartCut*','C:\Program Files\SmartCut*','C:\Program Files (x86)\SmartCut*' -ErrorAction SilentlyContinue | ForEach-Object FullName) | Select-Object -First 1) }
"app root: $root"
Get-ChildItem -Path $root -Recurse -File -ErrorAction SilentlyContinue |
  Where-Object { $_.Extension -match '^\.(exe|dll|sys|ocx|cpl|scr|bat|cmd|ps1|vbs)$' } |
  Select-Object FullName, Length, LastWriteTime |
  Sort-Object FullName |
  ForEach-Object { "{0}|{1}" -f $_.FullName, $_.Length } |
  Out-File (Join-Path $OutDir 'binary-list.txt') -Encoding utf8

# 1. Authenticode signature of every binary
$sig = New-Object System.Collections.ArrayList
Get-ChildItem -Path $root -Recurse -File -Include *.exe,*.dll,*.sys,*.ocx -ErrorAction SilentlyContinue | ForEach-Object {
  try {
    $s = Get-AuthenticodeSignature -FilePath $_.FullName -ErrorAction Stop
    $subj = if ($s.SignerCertificate) { $s.SignerCertificate.Subject } else { '' }
    [void]$sig.Add(("{0}|{1}|{2}" -f $_.FullName.Replace($root,''), $s.Status, $subj))
  } catch { [void]$sig.Add(("{0}|error|{1}" -f $_.FullName.Replace($root,''), $_.Exception.Message)) }
}
$sig | Out-File (Join-Path $OutDir 'signatures.txt') -Encoding utf8
"signature lines: $($sig.Count)"
$sig | ForEach-Object { ($_ -split '\|')[1] } | Group-Object | ForEach-Object { "  {0}: {1}" -f $_.Name, $_.Count }
$sig | Where-Object { $_ -match '\|Valid\|' } | ForEach-Object { ($_ -split '\|')[2] } | Group-Object | Sort-Object Count -Descending | Select-Object -First 12 | ForEach-Object { "  signer: {0} ({1})" -f $_.Name, $_.Count }

# 2. PE facts: machine, sections, per-section entropy, packer markers
function Get-Entropy([byte[]]$bytes) {
  if ($bytes.Length -eq 0) { return 0 }
  $counts = New-Object int[] 256
  foreach ($b in $bytes) { $counts[$b]++ }
  $e = 0.0
  foreach ($c in $counts) { if ($c -gt 0) { $pr = $c / $bytes.Length; $e -= $pr * [Math]::Log($pr, 2) } }
  return [Math]::Round($e, 2)
}
$pe = New-Object System.Collections.ArrayList
$markers = @('UPX0','UPX1','MPRESS','ConfusedBy','SmartAssembly','Babel','Eazfuscator','Themida','VMProtect','Obfuscar','Costura')
$markerHits = New-Object System.Collections.ArrayList
Get-ChildItem -Path $root -Recurse -File -Include *.exe,*.dll,*.sys -ErrorAction SilentlyContinue | ForEach-Object {
  $f = $_
  try {
    $fs = [System.IO.File]::OpenRead($f.FullName)
    $br = New-Object System.IO.BinaryReader $fs
    $fs.Position = 0x3C
    $lfanew = $br.ReadInt32()
    $fs.Position = $lfanew
    $sig4 = $br.ReadUInt32()
    if ($sig4 -ne 0x00004550) { $br.Close(); return }
    $machine = $br.ReadUInt16()
    $numSec = $br.ReadUInt16()
    $fs.Position = $lfanew + 24
    $optSize = $br.ReadUInt16()
    $fs.Position = $lfanew + 24 + $optSize
    $secs = @()
    for ($i = 0; $i -lt $numSec; $i++) {
      $nameBytes = $br.ReadBytes(8)
      $sname = ([System.Text.Encoding]::ASCII.GetString($nameBytes)).TrimEnd([char]0)
      $fs.Position += 8
      $rawSize = $br.ReadUInt32()
      $rawPtr = $br.ReadUInt32()
      $fs.Position += 12
      $ent = -1
      if ($rawSize -gt 0 -and $rawPtr -gt 0 -and $rawSize -lt 200MB) {
        $fs.Position = $rawPtr
        $buf = $br.ReadBytes([int]$rawSize)
        $ent = Get-Entropy $buf
      }
      $secs += ("{0}:{1}" -f $sname, $ent)
      $fs.Position = $lfanew + 24 + $optSize + (40 * ($i + 1))
    }
    $br.Close()
    [void]$pe.Add(("{0}|machine={1}|sections={2}|{3}" -f $f.FullName.Replace($root,''), $machine, $numSec, ($secs -join ' ')))
  } catch { try { $br.Close() } catch {} }
}
$pe | Out-File (Join-Path $OutDir 'pe-sections.txt') -Encoding utf8
"pe lines: $($pe.Count)"

# 3. strings: urls, hostnames, obfuscator markers, self-check hints
$urls = New-Object System.Collections.ArrayList
Get-ChildItem -Path $root -Recurse -File -Include *.exe,*.dll,*.sys,*.bat,*.cmd,*.ps1,*.xml,*.json,*.ini,*.cfg,*.txt -ErrorAction SilentlyContinue | Where-Object { $_.Length -lt 80MB } | ForEach-Object {
  $f = $_
  try {
    $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
    $text = [System.Text.Encoding]::Latin1.GetString($bytes)
    foreach ($m in [regex]::Matches($text, 'https?://[A-Za-z0-9\.\-_:/%\?=&~\+\#]{4,140}')) {
      [void]$urls.Add(("{0}|{1}" -f $f.FullName.Replace($root,''), $m.Value))
    }
    foreach ($mk in $markers) {
      if ($text.Contains($mk)) { [void]$markerHits.Add(("{0}|{1}" -f $f.FullName.Replace($root,''), $mk)) }
    }
  } catch {}
}
$urls | Sort-Object -Unique | Out-File (Join-Path $OutDir 'urls.txt') -Encoding utf8
"url lines: $($urls.Count)"
$markerHits | Sort-Object -Unique | Out-File (Join-Path $OutDir 'packer-markers.txt') -Encoding utf8
"marker lines: $($markerHits.Count)"

# host summary: unique hosts with the files that name them
$hosts = @{}
foreach ($u in $urls) {
  $parts = $u -split '\|', 2
  if ($parts.Count -lt 2) { continue }
  $file = $parts[0]; $url = $parts[1]
  if ($url -match '^https?://([^/:]+)') {
    $h = $matches[1].ToLower()
    if (-not $hosts.ContainsKey($h)) { $hosts[$h] = New-Object System.Collections.ArrayList }
    if (-not $hosts[$h].Contains($file)) { [void]$hosts[$h].Add($file) }
  }
}
$hostLines = New-Object System.Collections.ArrayList
foreach ($h in ($hosts.Keys | Sort-Object)) {
  [void]$hostLines.Add(("{0} <- {1}" -f $h, (($hosts[$h] | Select-Object -First 4) -join ', ')))
}
$hostLines | Out-File (Join-Path $OutDir 'hosts.txt') -Encoding utf8
"unique hosts: $($hosts.Count)"
$hostLines | Select-Object -First 40
"inventory done"
