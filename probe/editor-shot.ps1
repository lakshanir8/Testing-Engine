param(
  [string]$AppRoot = 'X:\SmartCut HD\SmartCut HD',
  [string]$OutDir = "$env:RUNNER_TEMP\gui",
  [string]$AtSeconds = '8,16,30,50'
)
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force $OutDir | Out-Null
try { Set-DisplayResolution -Width 1920 -Height 1080 -ErrorAction Stop | Out-Null; "resolution: 1920x1080" } catch { "resolution: default ($($_.Exception.Message))" }
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$src = @'
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public class W {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, EnumProc cb, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  public static List<IntPtr> Tops() {
    var list = new List<IntPtr>();
    EnumWindows((h, l) => { if (IsWindowVisible(h)) list.Add(h); return true; }, IntPtr.Zero);
    return list;
  }
  public static List<IntPtr> Kids(IntPtr h) {
    var list = new List<IntPtr>();
    EnumChildWindows(h, (c, l) => { list.Add(c); return true; }, IntPtr.Zero);
    return list;
  }
  public static string Text(IntPtr h) { var sb = new StringBuilder(512); GetWindowText(h, sb, 512); return sb.ToString(); }
  public static string Cls(IntPtr h) { var sb = new StringBuilder(256); GetClassName(h, sb, 256); return sb.ToString(); }
}
'@
Add-Type -TypeDefinition $src -ReferencedAssemblies System.Drawing

function Save-Shot([string]$name) {
  try {
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size)
    $path = Join-Path $OutDir "$name.png"
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    "shot: $name.png ($($b.Width)x$($b.Height))"
  } catch { "shot failed for $name : $($_.Exception.Message)" }
}

function Dump-Windows([string]$name) {
  $lines = New-Object System.Collections.ArrayList
  foreach ($h in [W]::Tops()) {
    $t = [W]::Text($h); $c = [W]::Cls($h)
    if ($t -eq '' -and $c -notmatch '#32770|TApplication') { continue }
    [void]$lines.Add("WINDOW class='$c' title='$t'")
    $i = 0
    foreach ($k in [W]::Kids($h)) {
      $kt = [W]::Text($k); $kc = [W]::Cls($k)
      if ($kt -eq '') { continue }
      [void]$lines.Add("   ctl class='$kc' text='$kt'")
      $i++; if ($i -ge 60) { break }
    }
  }
  $lines | Out-File (Join-Path $OutDir $name) -Encoding utf8
  "window dump: $name ($($lines.Count) lines)"
}

$exe = Join-Path $AppRoot 'SmartCutHDPro.exe'
if (-not (Test-Path $exe)) {
  $exe = (Get-ChildItem 'X:\' -Recurse -Filter 'SmartCutHDPro.exe' -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
}
"editor exe: $exe"
Save-Shot 'before-launch'
Dump-Windows 'windows-before-launch.txt'

if (-not $exe) { "no editor executable found - nothing to launch"; exit 3 }
$p = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -PassThru
"launched pid $($p.Id)"
$last = 0
foreach ($t in ($AtSeconds -split ',')) {
  $n = [int]$t
  $wait = $n - $last
  if ($wait -gt 0) { Start-Sleep -Seconds $wait }
  $last = $n
  foreach ($h in [W]::Tops()) {
    $tt = [W]::Text($h); $cc = [W]::Cls($h)
    if ($tt -match 'SmartCut|PromoCut|Montage' -and $cc -notmatch '#32770') {
      [void][W]::ShowWindow($h, 3)
      [void][W]::SetForegroundWindow($h)
    }
  }
  Start-Sleep -Seconds 1
  "== at ${n}s, editor exited: $($p.HasExited)"
  Save-Shot "t$n"
  Dump-Windows "windows-t$n.txt"
}
if (-not $p.HasExited) { "editor still running after the last capture - closing it"; try { $p.Kill() } catch { "kill failed: $($_.Exception.Message)" } }
"done"
