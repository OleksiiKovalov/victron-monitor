#!/bin/sh
# Installs, rolls back or removes the Tuya bridge on the GX. deploy-tuya-bridge.ps1 runs it; by hand (as root):
#   sh /tmp/tuya-bridge/install.sh               install from the folder this script is in (an unpacked bundle)
#   sh /data/tuya-bridge/install.sh rollback     go back to the previous version (/data/tuya-bridge.prev)
#   sh /data/tuya-bridge/install.sh remove       stop the bridge, delete it and its line in /data/rc.local
#
# What it changes on the GX (and nothing else; no Victron settings, services or system files):
#   /data/tuya-bridge/        the bridge, its config (with the plug's local_key, chmod 600), TinyTuya
#   /data/tuya-bridge.prev/   the version before the last install
#   /data/rc.local            one line: /data/tuya-bridge/run.sh >/dev/null 2>&1 &
# The check before installing only reads the plugs' state: if it fails, nothing on the GX is changed.
# FORCE=1 installs even if a plug did not answer the check (e.g. it is unplugged right now).

DST=/data/tuya-bridge
PREV=/data/tuya-bridge.prev
RC=/data/rc.local
RUN="$DST/run.sh"
SRC=$(cd "$(dirname "$0")" && pwd)

fail() { echo "$*" >&2; exit 1; }

start_bridge() {
  if command -v setsid >/dev/null 2>&1; then setsid "$RUN" </dev/null >/dev/null 2>&1 &
  else nohup "$RUN" </dev/null >/dev/null 2>&1 &
  fi
}

stop_bridge() { [ -x "$RUN" ] && "$RUN" stop; }

port() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("port", 8765))' "$DST/config.json" 2>/dev/null || echo 8765; }

verify() {
  P=$(port); i=0
  while [ $i -lt 15 ]; do
    if wget -q -O /dev/null "http://127.0.0.1:$P/api/health" 2>/dev/null; then
      IP=$(ip -4 -o addr show 2>/dev/null | awk '$2!="lo"{sub(/\/.*/,"",$4); print $4; exit}')
      echo "Done: the bridge answers on http://${IP:-<GX IP>}:$P/api/status"
      return 0
    fi
    sleep 1; i=$((i + 1))
  done
  echo "The bridge does not answer on port $P. Its log: /var/log/tuya-bridge.log, start errors: /var/log/tuya-bridge.err" >&2
  return 1
}

rc_add() {
  grep -qs "$RUN" "$RC" && return 0
  if [ -f "$RC" ]; then
    [ -n "$(tail -c 1 "$RC")" ] && echo >> "$RC"     # no final newline: our line would be glued to the last one
  else
    echo '#!/bin/sh' > "$RC"
  fi
  echo "$RUN >/dev/null 2>&1 &" >> "$RC"
  chmod 755 "$RC"
  if grep -qsE '^[[:space:]]*exit([[:space:]]|$)' "$RC"; then
    echo "Warning: $RC contains an 'exit' line; if it comes before our line, the bridge will not start at boot." >&2
  fi
}

case "$1" in
  remove)
    stop_bridge
    [ -f "$RC" ] && sed -i '\#/data/tuya-bridge/run.sh#d' "$RC"
    rm -rf "$DST" "$PREV"
    rm -f /var/log/tuya-bridge.log /var/log/tuya-bridge.log.1 /var/log/tuya-bridge.err
    echo "Removed: the bridge is stopped, /data/tuya-bridge and its rc.local line are gone."
    exit 0 ;;
  rollback)
    [ -d "$PREV" ] || fail "No previous version ($PREV). Nothing changed."
    stop_bridge
    rm -rf "$DST.bad"; [ -d "$DST" ] && mv "$DST" "$DST.bad"
    mv "$PREV" "$DST" && rm -rf "$DST.bad"
    rc_add; start_bridge; verify
    exit $? ;;
  "") ;;
  *) fail "usage: $0 [rollback|remove]" ;;
esac

# ---- install from $SRC ----
[ "$SRC" = "$DST" ] && fail "Run the install from the unpacked bundle (/tmp/tuya-bridge), not from $DST."
# the bundle holds the plug's key: it does not stay in /tmp when the install stops
abort() { rm -rf "$SRC"; fail "$@"; }
[ -f "$SRC/tuya_bridge.py" ] && [ -f "$SRC/run.sh" ] && [ -d "$SRC/lib" ] || abort "Incomplete bundle in $SRC. Nothing changed."
command -v python3 >/dev/null 2>&1 || abort "No python3 on this GX. Nothing changed."
if [ ! -f "$SRC/config.json" ]; then
  [ -f "$DST/config.json" ] || abort "No config.json in the bundle and none installed yet. Nothing changed."
  cp -p "$DST/config.json" "$SRC/config.json"
  echo "Using the config already on the GX ($DST/config.json)."
fi
chmod 600 "$SRC/config.json"
chmod 755 "$SRC/run.sh" "$SRC/install.sh"

echo "Checking the plugs (read only)..."
sh "$SRC/run.sh" check
rc=$?
if [ $rc -eq 1 ] || { [ $rc -ne 0 ] && [ "$FORCE" != 1 ]; }; then
  abort "Check failed (code $rc). Nothing changed on the GX. FORCE=1 (-Force) installs anyway if a plug is just offline now."
fi

stop_bridge
rm -rf "$PREV"
[ -d "$DST" ] && mv "$DST" "$PREV"
mkdir -p "$DST" && cp -rp "$SRC/." "$DST/" || fail "Copy to $DST failed."
rm -rf "$SRC"
rc_add
start_bridge
verify
