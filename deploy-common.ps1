# Shared by the deploy scripts: reads the local config file config.local.json (next to the scripts).
# That file holds everything specific to your installation: the GX address and SSH login, the plugs and their keys.
# It is in .gitignore and is never committed; the scripts themselves contain no addresses, logins, tokens or keys.
# Start from config.local.example.json: copy it to config.local.json and fill it in.

$LocalConfigPath = Join-Path $PSScriptRoot 'config.local.json'

function Read-LocalConfig {
  if (-not (Test-Path $LocalConfigPath)) {
    throw "No config.local.json next to the script. Copy config.local.example.json to config.local.json and fill it in."
  }
  try { return Get-Content $LocalConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json }
  catch { throw "config.local.json is not valid JSON: $($_.Exception.Message)" }
}

# The GX SSH target from the "gx" section: host, user (default root), optional ssh_key (private key file).
# -Gx on the command line overrides gx.host (e.g. for a second GX), nothing else.
function Get-GxTarget($Config, [string]$HostOverride) {
  $g = $Config.gx
  $h = if ($HostOverride) { $HostOverride } elseif ($g) { "$($g.host)".Trim() } else { '' }
  if (-not $h) { throw 'config.local.json: "gx.host" (the GX IP address) is empty.' }
  $u = if ($g -and "$($g.user)".Trim()) { "$($g.user)".Trim() } else { 'root' }
  $opts = @('-o', 'StrictHostKeyChecking=accept-new')
  if ($g -and "$($g.ssh_key)".Trim()) {
    $k = [Environment]::ExpandEnvironmentVariables("$($g.ssh_key)".Trim()) -replace '^~', $HOME
    if (-not [IO.Path]::IsPathRooted($k)) { $k = Join-Path $PSScriptRoot $k }
    if (-not (Test-Path $k)) { throw "config.local.json: gx.ssh_key file not found: $k" }
    $opts += @('-i', $k)
  }
  [pscustomobject]@{ Host = $h; User = $u; Dest = "$u@$h"; Ssh = $opts }
}
