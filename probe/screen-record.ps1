param(
  [string]$OutDir,
  [string]$StopFile = '',
  [int]$IntervalMs = 1000,
  [int]$MaxSeconds = 5400
)
# 1 fps desktop frame capture; frames assembled into mp4 by the workflow.
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
New-Item -ItemType Directory -Force $OutDir | Out-Null
$n = 0; $t = 0
while ($t -lt $MaxSeconds) {
  if ($StopFile -ne '' -and (Test-Path $StopFile)) { "stop file seen at frame $n"; break }
  try {
    $bnd = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap $bnd.Width, $bnd.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($bnd.Location, [System.Drawing.Point]::Empty, $bnd.Size)
    $n++
    $bmp.Save((Join-Path $OutDir ("f{0:D5}.png" -f $n)), [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
  } catch { "frame $n failed: " + $_.Exception.Message }
  Start-Sleep -Milliseconds $IntervalMs
  $t += [int]($IntervalMs / 1000)
}
"recorder done, frames: $n"
