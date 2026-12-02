#!/bin/bash
# Proves a probe rebuild never puts a Screen Recording dialog in front of the
# person: runs walks back to back (one probe launch each) while the probe
# bundle is rebuilt UNDER them every few seconds, with
# queue/bin/permission-dialog-watch.sh watching the screen and TCC's log.
#
#   queue/bin/permission-dialog-drill.sh [--every SECONDS] <walk-name> [<walk-name> ...]
#
# Prints the walks' results, how many rebuilds landed under them, how many
# privacy dialogs came up and how many Screen Recording checks macOS denied the
# probe. Exits 0 only when there were no dialogs and no denials. Bounded: ten
# minutes at most, and it stops rebuilding the moment the walks finish.
#
# Why: until 2026-12-01 Scripts/build-app.sh rebuilt the bundle in place, and
# for the seconds between copying the new binary and signing it macOS judged a
# probe already running from that path against the unsigned file: denied, and
# "Photonz Probe would like to record this computer's screen and audio" came up
# while the Privacy pane showed the probe allowed. Measured that evening: the
# old script, 10 rebuilds under 6 walks, 1 dialog, 3 denials, 2 walks failed;
# the swap, 19 rebuilds under 32 walks, no dialog, no denial. Task
# the-probe-never-puts-a-screen-recording-dialog-i.
#
# It needs the person away (a dialog it provokes, if the fix ever regresses,
# would land in front of them): it refuses while somebody is at the Mac.
set -uo pipefail
cd "$(dirname "$0")/../.."

EVERY=30
WALKS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --every) EVERY="$2"; shift 2 ;;
    *) WALKS+=("$1"); shift ;;
  esac
done
[[ ${#WALKS[@]} -gt 0 ]] || { echo "usage: $0 [--every SECONDS] <walk-name> ..." >&2; exit 2; }

if ! queue/bin/person-at-mac.sh away 60; then
  echo "==> Verdict: DEFERRED  somebody is using the Mac" >&2; exit 6
fi

OUT="$(mktemp -d /tmp/permission-dialog-drill.XXXXXX)"
printf '%s\n' "${WALKS[@]}" > "$OUT/walks.txt"
queue/bin/permission-dialog-watch.sh --seconds 600 --out "$OUT/watch" > "$OUT/watch.out" 2>&1 &
WATCH=$!
(
  sleep 10
  for _ in $(seq 1 30); do
    [[ -f "$OUT/stop" ]] && break
    date +%T >> "$OUT/rebuilds"
    Scripts/build-app.sh --probe > "$OUT/build.log" 2>&1
    sleep "$EVERY"
  done
) &
REBUILDER=$!
Scripts/playtest-all.sh --no-build --only "$OUT/walks.txt" > "$OUT/walks.out" 2>&1
touch "$OUT/stop"
wait "$REBUILDER"
sleep 3
kill "$WATCH" 2>/dev/null
pkill -f "permission-dialog-watch --seconds 600" 2>/dev/null
wait "$WATCH" 2>/dev/null

grep -E -- '-walk +[0-9]+s|passed' "$OUT/walks.out"
REBUILDS=$(grep -c . "$OUT/rebuilds" 2>/dev/null); REBUILDS=${REBUILDS:-0}
DIALOGS=$(grep -c '"event":"dialog"' "$OUT/watch/windows.jsonl" 2>/dev/null); DIALOGS=${DIALOGS:-0}
DENIALS=$(python3 - "$OUT/watch/tcc.log" <<'PY'
import re, sys
ctx, res = {}, {}
for line in open(sys.argv[1], errors="replace"):
    m = re.search(r"msgID=([0-9.]+)", line)
    if not m:
        continue
    k = m.group(1)
    if "AUTHREQ_CTX" in line and "kTCCServiceScreenCapture" in line:
        ctx[k] = True
    if "AUTHREQ_RESULT" in line:
        v = re.search(r"authValue=(\d+)", line)
        res[k] = v.group(1) if v else "?"
# Only checks made on the probe's behalf count; the subject is on another line.
probe = set()
for line in open(sys.argv[1], errors="replace"):
    m = re.search(r"msgID=([0-9.]+)", line)
    if m and "AUTHREQ_SUBJECT" in line and "photonz.probe" in line:
        probe.add(m.group(1))
print(sum(1 for k in ctx if k in probe and res.get(k) not in ("2", None)))
PY
)
echo "==> ${#WALKS[@]} walks, $REBUILDS rebuilds under them, $DIALOGS privacy dialog(s), $DENIALS denied Screen Recording check(s). Logs: $OUT"
if [[ "$DIALOGS" == 0 && "$DENIALS" == 0 ]]; then
  echo "==> Verdict: ok  rebuilding the probe never asked for Screen Recording"
  exit 0
fi
echo "==> Verdict: FAILED  a rebuild put a privacy dialog up or got the probe denied (see $OUT/watch)"
exit 1
