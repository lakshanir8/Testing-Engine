param(
  [string]$Installer,
  [string]$LogPath,
  [string]$ShotsDir,
  [string]$Phase = 'p1',
  [int]$CapSeconds = 720,
  [string]$ResultFile = '',
  [switch]$AllowQuickTimeEula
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
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
function Invoke-UiButton($hwnd, [string[]]$names) {
  try {
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
    if (-not $root) { return '' }
    $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
    $btns = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond)
    foreach ($n in $names) {
      foreach ($b in $btns) {
        $bn = ($b.Current.Name -replace '&','').Trim()
        if ($bn -eq $n -or $bn -eq "$n >" -or $bn -eq "$n...") {
          $ip = $null
          if ($b.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$ip)) { $ip.Invoke(); return $bn }
        }
      }
    }
  } catch { return ('uia-error: ' + $_.Exception.Message) }
  return ''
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
if ($AllowQuickTimeEula) { "QuickTime EULA answering ENABLED (user-approved for the Apple QuickTime 7 License Agreement dialog only)" }
$proc = Start-Process -FilePath $Installer -ArgumentList $argLine -PassThru
$seen = @{}
$elapsed = 0
$script:licencePromptSeen = $false
$script:quickTimeEulaYes = $false
:watchloop while (-not $proc.HasExited -and $elapsed -lt $CapSeconds) {
  Start-Sleep -Seconds 12; $elapsed += 12
  $tops = Get-TopWindows
  foreach ($w in $tops) {
    if ($w.Title -eq '' -or $w.Title -eq 'Program Manager') { continue }
    $key = $w.Handle.ToInt64()
    if (-not $seen.ContainsKey($key)) {
      $seen[$key] = $true
      $script:shotN++
      "== NEW WINDOW: title='$($w.Title)' class='$($w.Class)'"
      $ctls = Get-ChildCtl $w.Handle
      $hasBtn = $false
      foreach ($c in $ctls) { "   ctl: $c"; if ($c -match '^Button') { $hasBtn = $true } }
      if ($w.Class -match '#32770|MsiDialog' -or $w.Title -match 'Setup|Install|Error|SmartCut|QuickTime') { Take-Shot $w.Title }
      $allText = ($ctls -join ' ')
      $answered = $false
      $isDongleDrv = ($w.Title -match 'Monarch USB Dongle Driver')
      if ($isDongleDrv) { "   (Monarch USB Dongle Driver installer window - its own name contains 'dongle'; not a licence prompt, ignoring keyword match)" }
      if ((-not $isDongleDrv) -and ($allText -match 'licen[cs]e|activat|serial|dongle|product key|register')) {
        $isQtEula = ($AllowQuickTimeEula -and $w.Title -match 'QuickTime' -and $allText -match 'License Agreement' -and $allText -match 'Do you accept all the terms')
        if ($isQtEula) {
          "   -> Apple QuickTime 7 License Agreement - answering YES (explicitly allowed by user; Monarch prompts still stop the run)"
          Take-Shot ($w.Title + '_EULA-ANSWERED-YES')
          try { [void][WinEnum]::SetForegroundWindow($w.Handle); Start-Sleep -Milliseconds 700; [System.Windows.Forms.SendKeys]::SendWait('%y') } catch { "   sendkeys failed: " + $_.Exception.Message }
          $script:quickTimeEulaYes = $true
          $answered = $true
        } else {
          "   -> LICENCE/ACTIVATION-LOOKING PROMPT - NOT answering; screenshot taken, stopping the install"
          Take-Shot ($w.Title + '_LICENCEPROMPT')
          $script:licencePromptSeen = $true
          break watchloop
        }
      }
      # A cancel-confirmation means a stray key hit Cancel; keep installing.
      if ((-not $answered) -and $allText -match 'Are you sure you want to cancel') {
        $r = Invoke-UiButton $w.Handle @('No')
        "   -> cancel-confirmation dialog; clicked '$r' to keep installing"
        $answered = $true
      }
      # Progress pages have Next/Cancel buttons too: never click those, or the install cancels itself.
      $isProgress = ($allText -match 'Please wait while|Installing QuickTime|Uninstalling QuickTime|Writing system registry values|Preparing to install')
      if ($isProgress -and (-not $answered)) { "   (progress page - no buttons clicked)" }
      if ((-not $answered) -and (-not $isProgress) -and $AllowQuickTimeEula -and $w.Title -match 'QuickTime' -and $hasBtn) {
        $r = Invoke-UiButton $w.Handle @('No Thanks','Finish','Install','Next','Continue','OK')
        if ($r) { "   -> QuickTime installer dialog advanced by clicking '$r'"; $answered = $true }
        else { "   -> QuickTime dialog: no allowed button found; leaving it alone" }
      }
      if ((-not $answered) -and (-not $isProgress) -and $hasBtn -and $w.Class -match '#32770') {
        "   -> dialog with buttons; answering with default (ENTER)"
        try { [void][WinEnum]::SetForegroundWindow($w.Handle); Start-Sleep -Milliseconds 600; [System.Windows.Forms.SendKeys]::SendWait('{ENTER}') } catch { "   sendkeys failed: " + $_.Exception.Message }
        $answered = $true
      }
    }
  }
  if (($elapsed % 60) -eq 0) {
    $script:shotN++
    Take-Shot 'heartbeat-desktop'
    "-- heartbeat ${elapsed}s; visible top windows:"
    foreach ($w in $tops) { if ($w.Title -ne '' -and $w.Title -ne 'Program Manager') { "   win: [$($w.Class)] $($w.Title)" } }
    Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'setup|install|inno|unins|SmartCut|QuickTime|msiexec|tmp' } | ForEach-Object { "   proc: $($_.Name) id=$($_.Id) cpu=$([math]::Round($_.CPU,1))s" }
  }
}
if ($script:licencePromptSeen) { "RESULT: stopped at licence/activation prompt" }
if ($proc.HasExited) { "installer exited after ~$elapsed s, exit code: " + $proc.ExitCode }
else { "installer still running at $elapsed s cap - killing process tree"; & taskkill /PID $proc.Id /T /F 2>&1 | ForEach-Object { "   taskkill: $_" } }
# tree kill on every exit path so no child holds this step's stdout open
if (-not $proc.HasExited) { try { & taskkill /PID $proc.Id /T /F 2>&1 | Out-Null } catch {} }
Start-Sleep -Seconds 2
if (Test-Path $LogPath) { "== install.log tail:"; Get-Content $LogPath -Tail 20 }

$procExited = $false; $exitCode = ''
try { $procExited = [bool]$proc.HasExited; if ($procExited) { $exitCode = [string]$proc.ExitCode } } catch {}
$installOk = ($procExited -and ($exitCode -eq '0') -and (-not $script:licencePromptSeen))
"RESULT install_ok=$installOk licence_stop=$($script:licencePromptSeen) qt_eula_yes=$($script:quickTimeEulaYes) proc_exited=$procExited exit_code=$exitCode elapsed=$elapsed"
if ($ResultFile -ne '') {
  $lines = @(
    "install_ok=$($installOk.ToString().ToLower())",
    "licence_stop=$($script:licencePromptSeen.ToString().ToLower())",
    "qt_eula_yes=$($script:quickTimeEulaYes.ToString().ToLower())",
    "proc_exited=$($procExited.ToString().ToLower())",
    "exit_code=$exitCode",
    "elapsed=$elapsed"
  )
  $lines | Out-File $ResultFile -Encoding utf8
}
