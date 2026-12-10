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
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
  public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lp);
}
'@
try { Add-Type -TypeDefinition $sig -ErrorAction Stop } catch {
  "FATAL: could not compile the Win32 helper: " + $_.Exception.Message
  if ($ResultFile -ne '') { "install_ok=false`nscript_error=true" | Out-File $ResultFile -Encoding utf8 }
  exit 2
}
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
function Get-ChildCtlFull($hwnd) {
  $list = New-Object System.Collections.ArrayList
  $cb = [WinEnum+EnumWindowsProc]{ param($h, $lp)
    $sb = New-Object System.Text.StringBuilder 512; [void][WinEnum]::GetWindowText($h, $sb, 512)
    $cb2 = New-Object System.Text.StringBuilder 256; [void][WinEnum]::GetClassName($h, $cb2, 256)
    [void]$list.Add([pscustomobject]@{ Handle = $h; Class = $cb2.ToString(); Text = $sb.ToString() })
    return $true }
  [void][WinEnum]::EnumChildWindows($hwnd, $cb, [IntPtr]::Zero)
  $list
}
# Post BM_CLICK (non-blocking) to a child button matched by its visible text.
# PostMessage is used instead of SendMessage: SendMessage blocks when the target window is busy.
function Click-ChildButton($hwnd, [string[]]$names) {
  $kids = Get-ChildCtlFull $hwnd
  foreach ($n in $names) {
    foreach ($k in $kids) {
      if ($k.Class -ne 'Button') { continue }
      $t = ($k.Text -replace '&','').Trim()
      $t = $t.TrimEnd('>').TrimEnd('.').Trim()
      if ($t -ieq $n) {
        [void][WinEnum]::PostMessage($k.Handle, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
        return $t
      }
    }
  }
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
if ($AllowQuickTimeEula) { "QuickTime EULA answering ENABLED (user-approved)" }
# The installer must not inherit the watcher's stdout/stderr. If it does and it outlives the watcher,
# the step's redirection never sees EOF and the step hangs forever (runs 18, 20, 22, 23, 25, 27, 28).
$instOut = Join-Path $env:TEMP ("inst-" + $Phase + ".out.txt")
$instErr = Join-Path $env:TEMP ("inst-" + $Phase + ".err.txt")
$proc = Start-Process -FilePath $Installer -ArgumentList $argLine -PassThru -RedirectStandardOutput $instOut -RedirectStandardError $instErr
$seen = @{}
$attempts = @{}
$elapsed = 0
$script:licencePromptSeen = $false
$script:quickTimeEulaYes = $false
$script:qtPromoSeen = $false
$script:qtPromoDismissed = $false
$script:qtPromoSince = 0
$hardDeadline = (Get-Date).AddSeconds($CapSeconds + 90)
:watchloop while (-not $proc.HasExited -and $elapsed -lt $CapSeconds) {
  if ((Get-Date) -gt $hardDeadline) { "hard deadline reached - leaving the loop"; break watchloop }
  Start-Sleep -Seconds 8; $elapsed += 8
  $tops = Get-TopWindows
  foreach ($w in $tops) {
    if ($w.Title -eq '' -or $w.Title -eq 'Program Manager') { continue }
    $key = $w.Handle.ToInt64()
    $isNew = -not $seen.ContainsKey($key)
    if (-not $attempts.ContainsKey($key)) { $attempts[$key] = 0 }
    $ctls = $null
    if ($isNew) {
      $seen[$key] = $true
      $script:shotN++
      "== NEW WINDOW: title='$($w.Title)' class='$($w.Class)'"
      $ctls = Get-ChildCtl $w.Handle
      foreach ($c in $ctls) { "   ctl: $c" }
      if ($w.Class -match '#32770|MsiDialog' -or $w.Title -match 'Setup|Install|Error|SmartCut|QuickTime') { Take-Shot $w.Title }
    }
    if ($attempts[$key] -ge 4) { continue }
    if ($null -eq $ctls) { $ctls = Get-ChildCtl $w.Handle }
    $hasBtn = $false
    foreach ($c in $ctls) { if ($c -match '^Button') { $hasBtn = $true } }
    if (-not $hasBtn) { continue }
    $allText = ($ctls -join ' ')
    $isDongleDrv = ($w.Title -match 'Monarch USB Dongle Driver')
    if ($isDongleDrv) { if ($isNew) { "   (Monarch USB Dongle Driver installer window - not a licence prompt)" }; continue }
    # HARD STOP: key entry, sign-in or payment is never ours to answer.
    if ($allText -match 'serial|dongle|product key|licen[cs]e key|activation key|sign[ -]?in|log[ -]?in|password|credit card|card number|cvv|payment|purchase|buy now|subscription') {
      "   -> KEY / SIGN-IN / PAYMENT PROMPT - NOT answering; screenshot taken, stopping the install"
      Take-Shot ($w.Title + '_KEYORPAYPROMPT')
      $script:licencePromptSeen = $true
      break watchloop
    }
    $isProgress = ($allText -match 'Please wait while|Installing QuickTime|Uninstalling QuickTime|Writing system registry values|Preparing to install')
    if ($isProgress) { if ($isNew) { "   (progress page - no buttons clicked)" }; continue }
    if ($AllowQuickTimeEula -and $w.Title -match 'QuickTime' -and $allText -match 'License Agreement' -and $allText -match 'Do you accept all the terms') {
      if ($isNew) { Take-Shot ($w.Title + '_EULA-ANSWERED-YES') }
      $r = Click-ChildButton $w.Handle @('Yes')
      if ($r) { "   -> QuickTime EULA: posted click on '$r'"; $script:quickTimeEulaYes = $true }
      else { try { [void][WinEnum]::SetForegroundWindow($w.Handle); [System.Windows.Forms.SendKeys]::SendWait('%y'); "   -> QuickTime EULA: sent Alt+y" } catch { "   sendkeys failed: " + $_.Exception.Message } }
      $attempts[$key]++
      continue
    }
    if ($allText -match 'licen[cs]e|register|agreement') {
      $r = Click-ChildButton $w.Handle @('Skip','Next','Yes','I Agree','Accept','Continue','OK')
      if ($r) { "   -> licence/registration page: posted click on '$r'"; $script:licencePageClicked = $true }
      else { "   -> licence page with no Skip/Next/Yes button; sending ENTER"; try { [void][WinEnum]::SetForegroundWindow($w.Handle); [System.Windows.Forms.SendKeys]::SendWait('{ENTER}') } catch {} }
      $attempts[$key]++
      continue
    }
    if ($allText -match 'Are you sure you want to cancel') {
      $r = Click-ChildButton $w.Handle @('No')
      "   -> cancel-confirmation: posted click on '$r' (keep installing)"
      $attempts[$key]++
      continue
    }
    if ($AllowQuickTimeEula -and $w.Title -match 'QuickTime') {
      if ($allText -match 'Go Pro|Learn More') {
        if (-not $script:qtPromoSeen) { $script:qtPromoSeen = $true; $script:qtPromoSince = $elapsed }
        $r = Click-ChildButton $w.Handle @('No Thanks')
        if ($r) { "   -> QuickTime upsell: posted click on 'No Thanks'"; $script:qtPromoDismissed = $true }
        else { "   -> QuickTime upsell: no No Thanks button found" }
        $attempts[$key]++
        continue
      }
      $r = Click-ChildButton $w.Handle @('Finish','Install','Next','Continue','OK','Yes')
      if ($r) { "   -> QuickTime page: posted click on '$r'" }
      else { "   -> QuickTime page: no allowed button; sending ENTER"; try { [void][WinEnum]::SetForegroundWindow($w.Handle); [System.Windows.Forms.SendKeys]::SendWait('{ENTER}') } catch {} }
      $attempts[$key]++
      continue
    }
    # The SmartCut setup asks to add a firewall exception at the end (Yes/No). That is an ordinary
    # installer question, so it is answered Yes. Without this the setup waits forever (run 18, 904s).
    if ($allText -match 'firewall') {
      $r = Click-ChildButton $w.Handle @('Yes','Allow access','Unblock','Continue','OK')
      if ($r) { "   -> firewall exception prompt: posted click on '$r'" }
      else { "   -> firewall prompt: no matching button this pass (no key injection, it can block)" }
      $attempts[$key]++
      continue
    }
    # Only single-button message boxes are answered generically. Multi-page sub-installers
    # (the VC++ redistributable wizard, for one) must run unattended: driving them rolled the
    # whole setup back with exit code 5 in run 17.
    $btnCount = @($ctls | Where-Object { $_ -match '^Button' }).Count
    if ($btnCount -eq 1) {
      $r = Click-ChildButton $w.Handle @('OK','Yes','Continue','Close')
      if ($r) { "   -> message box: posted click on '$r'" }
      else { "   -> message box: sending ENTER"; try { [void][WinEnum]::SetForegroundWindow($w.Handle); [System.Windows.Forms.SendKeys]::SendWait('{ENTER}') } catch {} }
      $attempts[$key]++
      continue
    }
    if ($isNew -and $btnCount -gt 1) { "   -> multi-button window left alone ($btnCount buttons)" }
  }
  # Force-exit only QuickTimeInstaller if its upsell pane stays up, so the Inno [Run] entry returns.
  if ($script:qtPromoSeen -and (-not $script:qtPromoDismissed) -and (($elapsed - $script:qtPromoSince) -ge 180)) {
    "== QuickTime upsell still up $($elapsed - $script:qtPromoSince)s - force-exiting QuickTimeInstaller only"
    Get-Process -Name QuickTimeInstaller -ErrorAction SilentlyContinue | ForEach-Object { "   stopping pid $($_.Id)"; Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    $script:qtPromoDismissed = $true
    Start-Sleep -Seconds 5
  }
  if (($elapsed % 60) -eq 0) {
    $script:shotN++
    Take-Shot 'heartbeat-desktop'
    "-- heartbeat ${elapsed}s; visible top windows:"
    foreach ($w in $tops) { if ($w.Title -ne '' -and $w.Title -ne 'Program Manager') { "   win: [$($w.Class)] $($w.Title)" } }
    Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'setup|install|inno|unins|SmartCut|QuickTime|msiexec|tmp' } | ForEach-Object { "   proc: $($_.Name) id=$($_.Id) cpu=$([math]::Round($_.CPU,1))s" }
  }
}
if ($script:licencePromptSeen) { "RESULT: stopped at key/sign-in/payment prompt" }
if ($proc.HasExited) { "installer exited after ~$elapsed s, exit code: " + $proc.ExitCode }
else { "installer still running at $elapsed s cap" }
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
# The result file is on disk. Kill everything the setup started: a surviving setup process keeps the
# runner's step open forever (run 18 ended only once the installer was stopped; runs 28 and the two
# capture runs hung with it left alive). Get-Process by name is a fast API call, not a WMI query.
try {
  foreach ($n in @('QuickTimeInstaller','SmartCutHDPro','SmartCutHDProLauncher','PromoCutPro','FirewallExp','unins000','setup-93','setup-95','setup-93.tmp','setup-95.tmp')) {
    Get-Process -Name $n -ErrorAction SilentlyContinue | ForEach-Object {
      "cleanup: stopping $($_.Name) pid $($_.Id)"
      try { $_.Kill() } catch { "  kill failed: " + $_.Exception.Message }
    }
  }
  if (-not $procExited) { "cleanup: stopping the installer process"; try { $proc.Kill() } catch { "  kill failed: " + $_.Exception.Message } }
} catch { "cleanup error: " + $_.Exception.Message }
Start-Sleep -Seconds 3
"watcher done"
[System.Environment]::Exit(0)

# Trigger note (2026-12-10): start run 31 on the detached-watcher design.
