param(
  [string]$Installer,
  [string]$LogPath,
  [string]$ShotsDir,
  [string]$Phase = 'p1',
  [int]$CapSeconds = 720
)
$sig = @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public class WinEnum {
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lp);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr hWnd, EnumWindowsProc cb, IntPtr lp);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder sb, int max);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, StringBuilder sb, int max);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lp);
}
'@
Add-Type -TypeDefinition $sig
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
New-Item -ItemType Directory -Force $ShotsDir | Out-Null

function Get-TopWindows {
  $list = New-Object System.Collections.ArrayList
  $cb = [WinEnum+EnumWindowsProc]{ param($h, $lp)
    if ([WinEnum]::IsWindowVisible($h)) {
      $sb = New-Object System.Text.StringBuilder 512; [void][WinEnum]::GetWindowText($h, $sb, 512)
      $cb2 = New-Object System.Text.StringBuilder 256; [void][WinEnum]::GetClassName($h, $cb2, 256)
      [void]$list.Add([pscustomobject]@{ Handle = $h; Title = $sb.ToString(); Class = $cb2.ToString() })
    }
    return $true }
  [void][WinEnum]::EnumWindows($cb, [IntPtr]::Zero)
  $list
}
function Get-ChildCtl($hwnd) {
  $list = New-Object System.Collections.ArrayList
  $cb = [WinEnum+EnumWindowsProc]{ param($h, $lp)
    $sb = New-Object System.Text.StringBuilder 512; [void][WinEnum]::GetWindowText($h, $sb, 512)
    $cb2 = New-Object System.Text.StringBuilder 256; [void][WinEnum]::GetClassName($h, $cb2, 256)
    [void]$list.Add($cb2.ToString() + " :: " + $sb.ToString())
    return $true }
  [void][WinEnum]::EnumChildWindows($hwnd, $cb, [IntPtr]::Zero)
  $list
}
$script:shotN = 0
function Take-Shot($name) {
  try {
    $bnd = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap $bnd.Width, $bnd.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($bnd.Location, [System.Drawing.Point]::Empty, $bnd.Size)
    $safe = ($name -replace '[^\w\-]', '_'); if ($safe.Length -gt 60) { $safe = $safe.Substring(0,60) }
    $path = Join-Path $ShotsDir ("shot_{0}_{1}_{2}.png" -f $Phase, $script:shotN, $safe)
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    "screenshot saved: $path"
  } catch { "screenshot failed: " + $_.Exception.Message }
}

$argLine = '/VERYSILENT /SUPPRESSMSGBOXES /NOCANCEL /NORESTART /SP- /LOG="' + $LogPath + '"'
"launching: $Installer"
$proc = Start-Process -FilePath $Installer -ArgumentList $argLine -PassThru
$seen = @{}
$elapsed = 0
while (-not $proc.HasExited -and $elapsed -lt $CapSeconds) {
  Start-Sleep -Seconds 12; $elapsed += 12
  foreach ($w in (Get-TopWindows)) {
    if ($w.Title -eq '' -or $w.Title -eq 'Program Manager') { continue }
    $key = $w.Handle.ToInt64()
    if (-not $seen.ContainsKey($key)) {
      $seen[$key] = $true
      $script:shotN++
      "== NEW WINDOW: title='$($w.Title)' class='$($w.Class)'"
      $ctls = Get-ChildCtl $w.Handle
      $hasBtn = $false
      foreach ($c in $ctls) { "   ctl: $c"; if ($c -match '^Button') { $hasBtn = $true } }
      if ($w.Class -match '#32770' -or $w.Title -match 'Setup|Install|Error|SmartCut') { Take-Shot $w.Title }
      $allText = ($ctls -join ' ')
      if ($allText -match 'licen[cs]e|activat|serial|dongle|product key|register') {
        "   -> LICENCE/ACTIVATION-LOOKING PROMPT - NOT answering; leaving it open and stopping the install"
        Take-Shot ($w.Title + '_LICENCEPROMPT')
        $script:licencePromptSeen = $true
        break
      }
      if ($hasBtn -and $w.Class -match '#32770') {
        "   -> dialog with buttons; answering with default (ENTER)"
        try { [void][WinEnum]::SetForegroundWindow($w.Handle); Start-Sleep -Milliseconds 600; [System.Windows.Forms.SendKeys]::SendWait('{ENTER}') } catch { "   sendkeys failed: " + $_.Exception.Message }
      }
    }
  }
}
if ($script:licencePromptSeen) { "stopped at licence/activation prompt; killing installer"; if (-not $proc.HasExited) { $proc.Kill() } }
if ($proc.HasExited) { "installer exited after ~$elapsed s, exit code: " + $proc.ExitCode }
else { "installer still running at $elapsed s cap - killing"; $proc.Kill() }
if (Test-Path $LogPath) { "== install.log tail:"; Get-Content $LogPath -Tail 20 }
