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
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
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
# Click a button by its visible text using BM_CLICK on the child control handle (works on MSI dialogs).
function Click-ChildButton($hwnd, [string[]]$names) {
  $kids = Get-ChildCtlFull $hwnd
  foreach ($n in $names) {
    foreach ($k in $kids) {
      if ($k.Class -ne 'Button') { continue }
      $t = ($k.Text -replace '&','').Trim()
      $t = $t.TrimEnd('>').TrimEnd('.').Trim()
      if ($t -ieq $n) {
        [void][WinEnum]::SendMessage($k.Handle, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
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
if ($AllowQuickTimeEula) { "QuickTime EULA answering ENABLED (user-approved for the Apple QuickTime 7 License Agreement dialog only)" }
$proc = Start-Process -FilePath $Installer -ArgumentList $argLine -PassThru
$seen = @{}
$elapsed = 0
$script:licencePromptSeen = $false
$script:quickTimeEulaYes = $false
$script:qtPromoSeen = $false
$script:qtPromoDismissed = $false
$script:qtPromoSince = 0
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
      if ((-not $isDongleDrv) -and ($allText -match 'licen[cs]e|register|activat|serial|dongle|product key')) {
        # HARD STOP: entering a key or paying is not ours to answer. Everything else is clickable.
        $isKeyOrPay = ($allText -match 'serial|dongle|product key|licen[cs]e key|activation key|activat|sign[ -]?in|log[ -]?in|password|credit card|card number|cvv|payment|purchase|buy now|subscription')
        $isQtEula = ($AllowQuickTimeEula -and $w.Title -match 'QuickTime' -and $allText -match 'License Agreement' -and $allText -match 'Do you accept all the terms')
        if ($isKeyOrPay) {
          "   -> KEY / SIGN-IN / PAYMENT PROMPT - NOT answering; screenshot taken, stopping the install"
          Take-Shot ($w.Title + '_KEYORPAYPROMPT')
          $script:licencePromptSeen = $true
          break watchloop
        }
        if ($isQtEula) {
          "   -> Apple QuickTime 7 License Agreement - answering YES (explicitly allowed by user)"
          Take-Shot ($w.Title + '_EULA-ANSWERED-YES')
          $r = Click-ChildButton $w.Handle @('Yes')
          if ($r) { "   -> clicked '$r' on the QuickTime EULA" }
          else { try { [void][WinEnum]::SetForegroundWindow($w.Handle); Start-Sleep -Milliseconds 700; [System.Windows.Forms.SendKeys]::SendWait('%y') } catch { "   sendkeys failed: " + $_.Exception.Message } }
          $script:quickTimeEulaYes = $true
          $answered = $true
        } else {
          # Text licence / registration page: Skip first, then Next, then Yes (user's stated order).
          "   -> licence/registration page (no key entry) - clicking Skip, then Next, then Yes"
          Take-Shot ($w.Title + '_LICENCEPAGE')
          $r = Click-ChildButton $w.Handle @('Skip','Next','Yes','I Agree','Accept','Continue','OK')
          if ($r) { "   -> clicked '$r'" }
          else {
            "   -> no Skip/Next/Yes button; sending ENTER"
            try { [void][WinEnum]::SetForegroundWindow($w.Handle); Start-Sleep -Milliseconds 600; [System.Windows.Forms.SendKeys]::SendWait('{ENTER}') } catch { "   sendkeys failed: " + $_.Exception.Message }
          }
          $script:licencePageClicked = $true
          $answered = $true
        }
      }
      # A cancel-confirmation means a stray key hit Cancel; keep installing.
      if ((-not $answered) -and $allText -match 'Are you sure you want to cancel') {
        $r = Click-ChildButton $w.Handle @('No')
        "   -> cancel-confirmation dialog; clicked '$r' to keep installing"
        $answered = $true
      }
      # Progress pages have Next/Cancel buttons too: never click those, or the install cancels itself.
      $isProgress = ($allText -match 'Please wait while|Installing QuickTime|Uninstalling QuickTime|Writing system registry values|Preparing to install')
      if ($isProgress -and (-not $answered)) { "   (progress page - no buttons clicked)" }
      if ((-not $answered) -and (-not $isProgress) -and $AllowQuickTimeEula -and $w.Title -match 'QuickTime' -and $hasBtn) {
        if ($allText -match 'Go Pro|Learn More') {
          $script:qtPromoSeen = $true; $script:qtPromoSince = $elapsed
          $r = Click-ChildButton $w.Handle @('No Thanks')
          if ($r) { "   -> QuickTime upsell pane: clicked '$r'"; $script:qtPromoDismissed = $true }
          else { "   -> QuickTime upsell pane: 'No Thanks' click did not land; will force-exit QuickTimeInstaller if it stays >180s" }
          $answered = $true
        } else {
          $r = Click-ChildButton $w.Handle @('Finish','Install','Next','Continue','OK')
          if ($r) { "   -> QuickTime installer page advanced by clicking '$r'" }
          else {
            "   -> QuickTime page: no allowed button; sending ENTER (non-progress page)"
            try { [void][WinEnum]::SetForegroundWindow($w.Handle); Start-Sleep -Milliseconds 600; [System.Windows.Forms.SendKeys]::SendWait('{ENTER}') } catch { "   sendkeys failed: " + $_.Exception.Message }
          }
          $answered = $true
        }
      }
      if ((-not $answered) -and (-not $isProgress) -and $hasBtn -and $w.Class -match '#32770') {
        # Generic installer dialog (not a licence/activation prompt - those stopped the run above).
        $r = Click-ChildButton $w.Handle @('OK','Yes','Continue','Next','Finish','Install')
        if ($r) { "   -> dialog with buttons; clicked '$r'" }
        else {
          "   -> dialog with buttons; sending ENTER (default)"
          try { [void][WinEnum]::SetForegroundWindow($w.Handle); Start-Sleep -Milliseconds 600; [System.Windows.Forms.SendKeys]::SendWait('{ENTER}') } catch { "   sendkeys failed: " + $_.Exception.Message }
        }
        $answered = $true
      }
    }
  }
  # If QuickTime's upsell pane is still up 180s after we first saw it, force-exit just that installer so
  # the Inno [Run] entry returns and the setup can finish. Tree kill is not used: only QuickTimeInstaller.exe.
  if ($script:qtPromoSeen -and (-not $script:qtPromoDismissed) -and $script:qtPromoSince -gt 0 -and (($elapsed - $script:qtPromoSince) -ge 180)) {
    "== QuickTime upsell pane still up $($elapsed - $script:qtPromoSince)s after first sighting - force-exiting QuickTimeInstaller only"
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
if ($script:licencePromptSeen) { "RESULT: stopped at licence/activation prompt" }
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
# Bounded cleanup. Result file is already written, so the step can finish even if a process resists.
# Stop-Process is used instead of taskkill: taskkill /T walks the tree and can block on a wedged child.
try {
  $names = @('QuickTimeInstaller','SmartCutHDPro','SmartCutHDProLauncher','PromoCutPro','unins000','setup-93','setup-95','setup-93.tmp','setup-95.tmp')
  foreach ($n in $names) {
    $ps = Get-Process -Name $n -ErrorAction SilentlyContinue
    foreach ($pp in $ps) { "cleanup: stopping $($pp.Name) pid $($pp.Id)"; Stop-Process -Id $pp.Id -Force -ErrorAction SilentlyContinue }
  }
  if (-not $procExited) { "cleanup: stopping installer pid $($proc.Id)"; Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
} catch { "cleanup error: " + $_.Exception.Message }
Start-Sleep -Seconds 2
try { if (Test-Path $LogPath) { "== install.log tail:"; Get-Content $LogPath -Tail 15 } } catch { "log tail unreadable" }
"watcher done"
exit 0
