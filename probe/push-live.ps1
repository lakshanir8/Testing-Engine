param([string]$Dir, [string]$Prefix = 'live')
$ErrorActionPreference = 'Continue'
$repo = $env:GITHUB_REPOSITORY
$branch = $env:GITHUB_REF_NAME
$token = $env:GH_TOKEN
if (-not $token) { $token = $env:GITHUB_TOKEN }
$headers = @{ Authorization = "token $token"; 'User-Agent' = 'instinct-probe' }
"pushing from $Dir to $repo on branch $branch"
if (-not (Test-Path $Dir)) { "nothing at $Dir"; exit 0 }
$base = (Resolve-Path $Dir).Path
Get-ChildItem $Dir -File -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
  $rel = $_.FullName.Substring($base.Length).TrimStart('\', '/').Replace('\', '/')
  $path = "$Prefix/$rel"
  try {
    $b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($_.FullName))
    $body = @{ message = "live: $rel"; content = $b64; branch = $branch } | ConvertTo-Json -Compress
    Invoke-RestMethod -Method Put -Uri "https://api.github.com/repos/$repo/contents/$path" -Headers $headers -Body $body -ContentType 'application/json' -ErrorAction Stop | Out-Null
    "pushed $path"
  } catch {
    "push failed for $path : $($_.Exception.Message)"
  }
}
