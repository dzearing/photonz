#!/bin/bash
# Quits a probe that holds the front the moment somebody uses this Mac again.
#
#   queue/bin/quit-when-back.sh PID MARKER
#
# startTheApp (second-look.mjs) starts one beside every probe it launches with
# `front: true`, so whoever drives that probe cannot forget to. Until 2026-12-27
# only Scripts/sculpt-by-hand/run.mjs watched for the person: a runner's own
# replay script did not, and the probe took the front back from the terminal the
# user was typing in, many times a minute.
#
# MARKER is written before the probe is quit, so its driver can tell "somebody
# came back" from a crash. Ends by itself when the probe does.
PID="$1"; MARKER="$2"
PERSON="${PHOTONZ_PERSON_AT_MAC:-$(cd "$(dirname "$0")" && pwd)/person-at-mac.sh}"
while kill -0 "$PID" 2>/dev/null; do
  if "$PERSON" here 3; then
    date > "$MARKER"
    kill "$PID" 2>/dev/null
    for _ in 1 2 3 4 5 6; do kill -0 "$PID" 2>/dev/null || exit 0; sleep 0.5; done
    kill -9 "$PID" 2>/dev/null
    exit 0
  fi
  sleep 0.5
done
