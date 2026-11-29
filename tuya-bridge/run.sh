#!/bin/sh
# Keeps the Tuya bridge running on the GX. /data/rc.local starts it at boot:
#   /data/tuya-bridge/run.sh >/dev/null 2>&1 &
#
#   run.sh          run the bridge; if it exits, start it again (10 s later; 5 min after 3 quick crashes in a row)
#   run.sh stop     stop the bridge and this watchdog
#   run.sh status   running or not
#   run.sh check    query every plug once and print the result (the bridge itself is not touched)
#
# The bridge runs with a lower CPU priority (nice 10) and a memory cap, so a fault in it cannot starve the GX.
# Its log is /var/log/tuya-bridge.log (RAM, capped at 2 × 200 KB); a crash at start goes to /var/log/tuya-bridge.err.

DIR=$(cd "$(dirname "$0")" && pwd)
PIDF=/var/run/tuya-bridge.pid       # this watchdog
CPIDF=/var/run/tuya-bridge.child    # the python process
ERR=/var/log/tuya-bridge.err
MEM_KB=262144                       # address-space cap for python, 256 MB (it needs ~30 MB)

alive() { [ -f "$1" ] && kill -0 "$(cat "$1")" 2>/dev/null; }

case "$1" in
  stop)
    alive "$PIDF" && kill "$(cat "$PIDF")" 2>/dev/null
    alive "$CPIDF" && kill "$(cat "$CPIDF")" 2>/dev/null
    i=0; while { alive "$PIDF" || alive "$CPIDF"; } && [ $i -lt 10 ]; do sleep 1; i=$((i + 1)); done
    alive "$CPIDF" && kill -9 "$(cat "$CPIDF")" 2>/dev/null
    alive "$PIDF" && kill -9 "$(cat "$PIDF")" 2>/dev/null
    rm -f "$PIDF" "$CPIDF"
    exit 0 ;;
  status)
    if alive "$CPIDF"; then echo "running (pid $(cat "$CPIDF"))"; exit 0; fi
    if alive "$PIDF"; then echo "watchdog running, bridge restarting"; exit 0; fi
    echo "stopped"; exit 1 ;;
  check)
    ulimit -v $MEM_KB 2>/dev/null
    exec python3 "$DIR/tuya_bridge.py" --check ;;
  "") ;;
  *) echo "usage: $0 [stop|status|check]" >&2; exit 2 ;;
esac

if alive "$PIDF"; then echo "already running" >&2; exit 0; fi
echo $$ > "$PIDF"
CHILD= SLP=
# "sleep & wait" instead of a plain sleep: wait is interrupted by a signal at once, a foreground sleep is not
pause() { sleep "$1" & SLP=$!; wait $SLP; SLP=; }
quit() {
  [ -n "$CHILD" ] && kill $CHILD 2>/dev/null
  [ -n "$SLP" ] && kill $SLP 2>/dev/null
  [ "$(cat "$PIDF" 2>/dev/null)" = "$$" ] && rm -f "$PIDF" "$CPIDF"
  exit 0
}
trap quit TERM INT HUP

quick=0
while :; do
  t0=$(date +%s)
  ( ulimit -v $MEM_KB 2>/dev/null; exec nice -n 10 python3 "$DIR/tuya_bridge.py" ) </dev/null >/dev/null 2>"$ERR" &
  CHILD=$!
  echo $CHILD > "$CPIDF"
  wait $CHILD
  CHILD=
  if [ $(( $(date +%s) - t0 )) -lt 30 ]; then quick=$((quick + 1)); else quick=0; fi
  if [ $quick -ge 3 ]; then pause 300; quick=0; else pause 10; fi
done
