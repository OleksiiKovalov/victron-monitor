# Puts the Tuya smart-plug bridge on the GX (tuya-bridge/, see tuya-bridge/tuya_bridge.py). After that the monitor page
# (http://<GX IP>/monitor/) shows the plugs and can switch them. The bridge is a separate process: it does not touch
# D-Bus, MQTT, nginx or any Victron setting; it only listens on its own port (8765) and talks to the plugs.
#
# Everything specific to your installation comes from the local config file config.local.json (in .gitignore, stays on
# this PC): "gx" — the GX address and SSH login, "tuya" — the bridge settings and the plugs (IP, device id, local_key,
# protocol version from "python -m tinytuya wizard"). Start from config.local.example.json.
# Only the "tuya" section is copied to the GX (/data/tuya-bridge/config.json, readable by root only).
#
# Also needed: Python with pip on this PC (it downloads TinyTuya for the GX: the GX has Python but no pip),
# and SSH on the GX, as for deploy-to-gx.ps1 (README.md, "Enable SSH on the GX").
#
# Run (from the script's folder):
#   powershell -ExecutionPolicy Bypass -File .\deploy-tuya-bridge.ps1              install / update
#   powershell -ExecutionPolicy Bypass -File .\deploy-tuya-bridge.ps1 -Force       even if a plug is offline right now
#   powershell -ExecutionPolicy Bypass -File .\deploy-tuya-bridge.ps1 -Rollback    back to the previous version
#   powershell -ExecutionPolicy Bypass -File .\deploy-tuya-bridge.ps1 -Remove      stop and delete the bridge
#   -Gx <IP> overrides gx.host. The GX password is asked three times when installing (version check, copy, install),
#   once otherwise, unless gx.ssh_key is set.

param([string]$Gx, [switch]$Force, [switch]$Rollback, [switch]$Remove)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'deploy-common.ps1')
$cfg = Read-LocalConfig
$T = Get-GxTarget $cfg $Gx

if ($Remove -or $Rollback) {
  $what = if ($Remove) { 'remove' } else { 'rollback' }
  if ($Remove) {
    $a = Read-Host "Stop the bridge and delete /data/tuya-bridge (with its config) on $($T.Host)? [y/N]"
    if ($a -notmatch '^(y|yes)$') { Write-Host 'Nothing changed.'; exit 0 }
  }
  # no double quotes inside remote commands: Windows PowerShell 5.1 passes them to ssh.exe broken
  ssh @($T.Ssh) $T.Dest "if [ -f /data/tuya-bridge/install.sh ]; then sh /data/tuya-bridge/install.sh $what; else echo 'The bridge is not installed. Nothing changed.' >&2; exit 1; fi"
  if ($LASTEXITCODE) { throw "$what failed (exit code $LASTEXITCODE)." }
  exit 0
}

$srcDir = Join-Path $PSScriptRoot 'tuya-bridge'
foreach ($f in 'tuya_bridge.py', 'run.sh', 'install.sh') {
  if (-not (Test-Path (Join-Path $srcDir $f))) { throw "File not found: tuya-bridge\$f" }
}

# --- the "tuya" section: checked here so that a typo is caught before anything is copied ---
$tuya = $cfg.tuya
if (-not $tuya) { throw 'config.local.json has no "tuya" section (see config.local.example.json).' }
if (-not $tuya.devices -or @($tuya.devices).Count -eq 0) { throw 'config.local.json: "tuya.devices" is empty.' }
foreach ($d in @($tuya.devices)) {
  foreach ($k in 'ip', 'dev_id', 'local_key') {
    if (-not "$($d.$k)".Trim()) { throw "config.local.json: a device in tuya.devices has no `"$k`"." }
  }
  if ("$($d.local_key)" -eq '0123456789abcdef') { throw 'config.local.json still has the example local_key: put in your own.' }
}
Write-Host "Plugs: $((@($tuya.devices) | ForEach-Object { "$($_.name) ($($_.ip), v$(if ($_.version) { $_.version } else { 3.3 }))" }) -join ', ')"

# --- Python on this PC (only to download TinyTuya) ---
$py = $null
foreach ($c in @(@('python'), @('py', '-3'))) {
  try { & $c[0] @($c | Select-Object -Skip 1) -c 'import pip' 2>$null; if ($LASTEXITCODE -eq 0) { $py = $c; break } } catch {}
}
if (-not $py) { throw 'Python with pip was not found on this PC (python / py -3). It is needed to download TinyTuya.' }
function Py { & $py[0] @($py | Select-Object -Skip 1) @args }
# Windows' own bsdtar (reads .whl/zip too); a GNU tar from Git or MSYS earlier in PATH takes "C:\..." for a remote host
$tarExe = Join-Path $env:SystemRoot 'System32\tar.exe'
if (-not (Test-Path $tarExe)) { $tarExe = 'tar' }
function Tar { & $tarExe @args }

Write-Host "1/3 Python version on the GX (GX password)..."
$pyv = ssh @($T.Ssh) $T.Dest "python3 -c 'import sys; print(sys.version_info[0], sys.version_info[1], sep=chr(46))'"
if ($LASTEXITCODE -or -not ("$pyv" -match '^\s*(\d+\.\d+)\s*$')) { throw "Could not read the Python version on the GX (got: $pyv). Is SSH enabled? (README.md, 'Enable SSH on the GX')" }
$pyv = $Matches[1]
Write-Host "   GX Python $pyv"

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('tuya-bridge-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
try {
  $dl = Join-Path $tmp 'dl'; $x = Join-Path $tmp 'x'; $b = Join-Path $tmp 'tuya-bridge'
  New-Item -ItemType Directory -Force $dl, $x, (Join-Path $b 'lib') | Out-Null

  Write-Host "   Downloading TinyTuya for Python $pyv and pyaes (pure-Python AES)..."
  # pip picks the newest TinyTuya that supports the GX's Python (1.21 needs 3.10+, 1.20 still runs on 3.8)
  Py -m pip download 'tinytuya>=1.13,<2' --no-deps --only-binary=:all: --python-version $pyv -d $dl -q --disable-pip-version-check
  if ($LASTEXITCODE) { throw 'pip could not download TinyTuya (internet on this PC?).' }
  Py -m pip download 'pyaes==1.6.1' --no-deps --no-binary=:all: -d $dl -q --disable-pip-version-check
  if ($LASTEXITCODE) { throw 'pip could not download pyaes.' }

  $whl = Get-ChildItem $dl -Filter 'tinytuya-*.whl' | Select-Object -First 1
  $aes = Get-ChildItem $dl -Filter 'pyaes-*.tar.gz' | Select-Object -First 1
  Tar -xf $whl.FullName -C $x; if ($LASTEXITCODE) { throw 'Could not unpack the TinyTuya wheel.' }
  Tar -xzf $aes.FullName -C $x; if ($LASTEXITCODE) { throw 'Could not unpack pyaes.' }
  Copy-Item (Join-Path $x 'tinytuya') (Join-Path $b 'lib') -Recurse
  Copy-Item (Join-Path $x "$($aes.Name -replace '\.tar\.gz$')\pyaes") (Join-Path $b 'lib') -Recurse
  # licences of the bundled libraries (both MIT)
  foreach ($l in @(@('tinytuya', 'tinytuya-*.dist-info'), @('pyaes', 'pyaes-*'))) {
    $lf = Get-ChildItem $x -Directory -Filter $l[1] | Get-ChildItem -Recurse -File -Filter 'LICENSE*' | Select-Object -First 1
    if ($lf) { Copy-Item $lf.FullName (Join-Path $b "lib\$($l[0])-LICENSE.txt") }
  }
  Get-ChildItem $b -Recurse -Directory -Filter '__pycache__' | Remove-Item -Recurse -Force
  Write-Host "   $($whl.Name -replace '-py3.*$'), $($aes.Name -replace '\.tar\.gz$')"

  foreach ($f in 'tuya_bridge.py', 'run.sh', 'install.sh') { Copy-Item (Join-Path $srcDir $f) $b }
  # the bridge config on the GX = the "tuya" section of config.local.json (UTF-8 without BOM, LF)
  $json = ($tuya | ConvertTo-Json -Depth 10) -replace "`r`n", "`n"
  [IO.File]::WriteAllText((Join-Path $b 'config.json'), $json + "`n", (New-Object Text.UTF8Encoding $false))
  $tgz = Join-Path $tmp 'tuya-bridge.tgz'
  Tar -czf $tgz -C $tmp 'tuya-bridge'; if ($LASTEXITCODE) { throw 'Could not pack the bundle.' }

  Write-Host "2/3 Copying the bridge to $($T.Host) (GX password)..."
  scp @($T.Ssh) $tgz "$($T.Dest):/tmp/tuya-bridge.tgz"
  if ($LASTEXITCODE) { throw "Copy failed (exit code $LASTEXITCODE)." }

  Write-Host "3/3 Checking the plugs and installing (GX password again)..."
  $f = if ($Force) { 1 } else { 0 }
  $cmd = 'cd /tmp && rm -rf /tmp/tuya-bridge && tar -xzf tuya-bridge.tgz && rm -f tuya-bridge.tgz' +
         ' && for s in tuya-bridge/*.sh tuya-bridge/*.py; do tr -d ''\r'' < $s > $s.lf && mv $s.lf $s; done' +
         " && FORCE=$f sh /tmp/tuya-bridge/install.sh"
  ssh @($T.Ssh) $T.Dest $cmd
  if ($LASTEXITCODE) { throw "Install failed (exit code $LASTEXITCODE). See the messages above." }
} finally {
  # the bundle holds the plug keys: it does not stay in the temp folder
  Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "The page shows the plugs by itself: http://$($T.Host)/monitor/  (refresh it)"
