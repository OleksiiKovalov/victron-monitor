# Puts victron-monitor.html on the GX; after that the page opens from any device on the network:
#   http://<GX IP>/monitor/
#
# Once, on the GX (Remote Console):
#   1. Settings -> General -> Access level -> Superuser. Superuser cannot be reached from "User", only from
#      "User & Installer": first set Access level to "User & Installer" (password ZZZ), then select "Access level"
#      and hold the "right" button for ~5 s until Superuser appears in the list.
#   2. On the same page: Set root password, then turn on "SSH on LAN".
#   Details and troubleshooting: README.md, "Enable SSH on the GX".
# Once, here: copy config.local.example.json to config.local.json and put the GX address into "gx.host"
# (config.local.json stays on this PC: it is in .gitignore).
#
# Run (from the script's folder):
#   powershell -ExecutionPolicy Bypass -File .\deploy-to-gx.ps1
#   powershell -ExecutionPolicy Bypass -File .\deploy-to-gx.ps1 -Gx <another GX IP>   (overrides gx.host)
# The GX password is asked twice (copy and install), unless gx.ssh_key is set. Running it again updates the page.

param([string]$Gx)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'deploy-common.ps1')
$T = Get-GxTarget (Read-LocalConfig) $Gx

$page = Join-Path $PSScriptRoot 'victron-monitor.html'
$inst = Join-Path $PSScriptRoot 'install-monitor.sh'
foreach ($f in $page, $inst) { if (-not (Test-Path $f)) { throw "File not found: $f" } }

Write-Host "1/2 Copying files to $($T.Host) (GX password)..."
scp @($T.Ssh) $page $inst "$($T.Dest):/tmp/"
if ($LASTEXITCODE) { throw "Copy failed (exit code $LASTEXITCODE). Is SSH enabled on the GX? To see why: ssh $($T.Dest)  (README.md, 'Enable SSH on the GX')" }

Write-Host "2/2 Installing (GX password again)..."
# the page being replaced is kept as index.prev.html (rollback: copy it back over index.html)
$cmd = 'mkdir -p /data/www/monitor' +
       ' && { [ ! -f /data/www/monitor/index.html ] || cp -p /data/www/monitor/index.html /data/www/monitor/index.prev.html; }' +
       ' && mv /tmp/victron-monitor.html /data/www/monitor/index.html' +
       ' && mv /tmp/install-monitor.sh /data/www/install-monitor.sh && tr -d ''\r'' </data/www/install-monitor.sh > /tmp/im.sh' +
       ' && mv /tmp/im.sh /data/www/install-monitor.sh && chmod 755 /data/www/install-monitor.sh && /data/www/install-monitor.sh'
ssh @($T.Ssh) $T.Dest $cmd
if ($LASTEXITCODE) { throw "Install failed (exit code $LASTEXITCODE)." }

Write-Host "Open on your phone: http://$($T.Host)/monitor/   (wall mode: http://$($T.Host)/monitor/?wall=1)"
