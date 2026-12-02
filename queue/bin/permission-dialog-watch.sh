#!/bin/bash
# Catches a macOS privacy dialog (Screen Recording, Accessibility, ...) in the
# act while walks run, and writes down what was running when it came up.
#
#   queue/bin/permission-dialog-watch.sh [--seconds N] [--out DIR]
#
# Two things run side by side for N seconds (default 600, never unbounded):
#   - a window watcher (permission-dialog-watch.swift) that reads the window
#     list every 50 ms and prints one JSON line per new dialog window owned by
#     a system dialog presenter (universalAccessAuthWarn is the one that shows
#     "Photonz Probe would like to record this computer's screen and audio"),
#     with the probe pids, the probe bundle's signature at that instant, and
#     the walk and build running;
#   - `log stream` on tccd, replayd and universalAccessAuthWarn, keeping the
#     lines about the probe or Screen Recording.
# Both land in DIR (default /tmp/permission-dialog-watch-<time>): windows.jsonl
# and tcc.log. The last line of windows.jsonl counts the dialogs it saw.
#
# Why: on 2026-11-29 the person kept seeing that dialog for the probe while the
# Privacy pane showed it allowed. See the task
# the-probe-never-puts-a-screen-recording-dialog-i and its audit.
set -euo pipefail
cd "$(dirname "$0")/../.."

SECONDS_TO_RUN=600
OUT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --seconds) SECONDS_TO_RUN="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
OUT="${OUT:-/tmp/permission-dialog-watch-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$OUT"

BIN=.build/permission-dialog-watch
SRC=queue/bin/permission-dialog-watch.swift
if [[ ! -x "$BIN" || "$SRC" -nt "$BIN" ]]; then
  mkdir -p .build
  swiftc -O -o "$BIN" "$SRC" >/dev/null
fi

/usr/bin/log stream --style compact --predicate \
  '(process == "tccd" OR process == "replayd" OR process == "universalAccessAuthWarn") AND (eventMessage CONTAINS[c] "photonz" OR eventMessage CONTAINS "ScreenCapture" OR eventMessage CONTAINS "AUTHREQ_RESULT" OR eventMessage CONTAINS[c] "alert" OR eventMessage CONTAINS[c] "prompt" OR eventMessage CONTAINS "peer[")' \
  > "$OUT/tcc.log" 2>&1 &
LOG_PID=$!
trap 'kill $LOG_PID 2>/dev/null || true' EXIT

echo "==> Watching for privacy dialogs for ${SECONDS_TO_RUN}s; writing $OUT" >&2
"$BIN" --seconds "$SECONDS_TO_RUN" --bundle "dist/Photonz Probe.app" | tee "$OUT/windows.jsonl"
