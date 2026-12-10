param(
  [string]$OutDir = "$env:RUNNER_TEMP\app",
  [string]$AppRoot = 'X:\SmartCut HD'
)
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force $OutDir | Out-Null
try { Set-DisplayResolution -Width 1920 -Height 1080 -ErrorAction Stop | Out-Null; "resolution set to 1920x1080" } catch { "resolution not changed: " + $_.Exception.Message }
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$src = @'
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public class W2 {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, EnumProc cb, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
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
  public static string Text(IntPtr h) { var sb = new StringBuilder(1024); GetWindowText(h, sb, 1024); return sb.ToString(); }
  public static string Cls(IntPtr h) { var sb = new StringBuilder(256); GetClassName(h, sb, 256); return sb.ToString(); }
  public static void Click(IntPtr h) { SendMessage(h, 0x00F5, IntPtr.Zero, IntPtr.Zero); }
}
'@
Add-Type -TypeDefinition $src -ErrorAction SilentlyContinue

function Shot($name) {
  try {
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
    $bmp.Save((Join-Path $OutDir $name), [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose()
    $bmp.Dispose()
    "shot $name"
  } catch {
    "shot $name failed: " + $_.Exception.Message
  }
}

function Dump($label) {
  $lines = New-Object System.Collections.ArrayList
  [void]$lines.Add("== $label")
  foreach ($h in [W2]::Tops()) {
    $t = [W2]::Text($h)
    $c = [W2]::Cls($h)
    [void]$lines.Add("win [$c] '$t'")
    foreach ($k in [W2]::Kids($h)) {
      $kt = [W2]::Text($k)
      $kc = [W2]::Cls($k)
      if ($kt -ne '') { [void]$lines.Add("   [$kc] $kt") }
    }
  }
  $lines | Out-File (Join-Path $OutDir ("windows-$label.txt")) -Encoding utf8
  $lines | Select-Object -First 30
}

$exe = Join-Path $AppRoot 'SmartCutHDProLauncher.exe'
if (-not (Test-Path $exe)) {
  $found = Get-ChildItem $AppRoot -Recurse -Filter 'SmartCutHDProLauncher.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($found) { $exe = $found.FullName }
}
if (-not (Test-Path $exe)) {
  $found = Get-ChildItem 'X:\' -Recurse -Filter 'SmartCutHDProLauncher.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($found) { $exe = $found.FullName }
}
"launcher: $exe"
Dump 'before'
Shot 'before.png'
if (-not (Test-Path $exe)) { "no launcher found on X:"; exit 0 }
$p = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -PassThru
"started launcher pid $($p.Id)"
foreach ($t in @(5, 10, 15, 20, 30, 40, 55, 70)) {
  Start-Sleep -Seconds 5
  Shot ("t{0:D2}.png" -f $t)
  Dump ("t{0:D2}" -f $t)
  foreach ($h in [W2]::Tops()) {
    foreach ($k in [W2]::Kids($h)) {
      $kt = [W2]::Text($k)
      $kc = [W2]::Cls($k)
      if ($kc -match 'Button' -and $kt -match '^(New|New Project|Create|Create New|Start|OK|Next|Continue|Composition|New Composition|Blank|Yes)$') {
        [W2]::Click($k)
        "clicked '$kt'"
      }
    }
  }
}
$alive = -not $p.HasExited
"launcher still running: $alive"
Shot 'final.png'
Dump 'final'
"capture done"
