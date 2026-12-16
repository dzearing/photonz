#!/bin/bash
# The loop's walk check: the lean set of end-to-end walks named in
# Scripts/walk-check.json, run between tasks after a task lands code.
#
# It replaced, on 2026-12-16, everything the loop used to do with walks: a
# whole set of 1,337 walks that took about 7.5 hours, run every three days in
# 90 minute sittings with a resume machine behind it, and a rotating ten minute
# check that took eleven days to get round the set. Over the 30 days before
# that the loop spent about 92 hours of wall clock running walks. The user,
# that day: "this is the absolute largest waste of time and tokens. 7 1/2 hour
# test run is not acceptable". So the set is now at most 60 walks, one or a few
# per surface, and the whole of it runs in minutes; everything else a walk used
# to check belongs in a unit or render test in Scripts/test.sh. The full story,
# with the numbers behind it, is in the task
# walk-testing-takes-minutes-not-hours-a-lean-set and its audit.
#
#   queue/bin/walk-check.sh due      exit 0 when code landed since the last check
#   queue/bin/walk-check.sh run      run the set, record it, put failures on tasks
#   queue/bin/walk-check.sh summary  one JSON line for the loop's history
#   queue/bin/walk-check.sh status   one line for a person
#   queue/bin/walk-check.sh list     the walks, one name per line
#
# A run skips window captures (PHOTONZ_PLAYTEST_CAPTURES=off): nobody looks at
# a check's pictures unless a walk fails, and they were a fifth of a quick
# walk's time. A walk that needs the Mac to itself does not wait for the person
# at it (PHOTONZ_WALK_IDLE_WAIT=0): it is skipped, said so, and tried again at
# the next check.
set -uo pipefail
cd "$(dirname "$0")/../.."
REPO="$PWD"
DIR="${PHOTONZ_QUEUE_DIR:-$REPO/queue}/walk-check"
SET="${PHOTONZ_WALK_CHECK_SET:-$REPO/Scripts/walk-check.json}"
LAST="$DIR/last.json"
mkdir -p "$DIR"
# What counts as code: the same paths that used to start a rotating check. A
# commit of only the queue's own files, docs or unit tests starts nothing.
CODE_PATHS=(Sources Scripts Resources Vendor Package.swift Package.resolved)

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
list() {
  node -e 'for (const w of JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).walks) console.log(w.walk)' "$SET"
}
last_field() {
  node -e 'try { const v = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))[process.argv[2]]; console.log(v === undefined ? "" : v) } catch { console.log("") }' "$LAST" "$1"
}

case "${1:-}" in
list)
  list
  ;;

due)
  # Due when code landed since the commit the last check ran on. No last
  # check at all, or a last commit git no longer knows, is due.
  head=$(git rev-parse HEAD 2>/dev/null) || exit 1
  last=$(last_field head)
  [[ -z "$last" ]] && exit 0
  [[ "$last" == "$head" ]] && exit 1
  git cat-file -e "$last^{commit}" 2>/dev/null || exit 0
  [[ -n "$(git diff --name-only "$last" "$head" -- "${CODE_PATHS[@]}" 2>/dev/null | head -1)" ]] && exit 0
  exit 1
  ;;

run)
  PICK="$DIR/.walks.txt"
  list > "$PICK" || { echo "!! Could not read the walk check's set from $SET"; exit 1; }
  N=$(wc -l < "$PICK" | tr -d ' ')
  stamp="$(date +%Y-%m-%d-%H%M%S)"
  RUNLOG="$DIR/check-$stamp.log"
  head=$(git rev-parse HEAD 2>/dev/null || echo unknown)
  began=$(now)
  began_s=$SECONDS
  echo "==> Walk check: $N walks, the lean set in Scripts/walk-check.json, on $(git rev-parse --short HEAD 2>/dev/null)."
  AWAKE_PIDFILE="$DIR/.awake.pid"
  rm -f "$AWAKE_PIDFILE"
  export PHOTONZ_WALK_AWAKE_PIDFILE="$AWAKE_PIDFILE"
  # A wall-clock cap, so a probe that launches but never drives cannot hold the
  # loop for N walks times their 180s timeouts. Twice the 15 minute budget,
  # plus the probe build that comes first.
  CAP=${PHOTONZ_WALK_CHECK_MAX_SECONDS:-2400}
  PHOTONZ_PLAYTEST_CAPTURES=off PHOTONZ_WALK_IDLE_WAIT="${PHOTONZ_WALK_IDLE_WAIT:-0}" \
    Scripts/playtest-all.sh --only "$PICK" ${PHOTONZ_WALK_CHECK_NO_BUILD:+--no-build} > "$RUNLOG" 2>&1 &
  RUN_PID=$!
  TIMED_OUT=0
  while kill -0 "$RUN_PID" 2>/dev/null; do
    sleep 3
    if (( SECONDS - began_s > CAP )); then
      TIMED_OUT=1
      echo "!! The walk check passed its ${CAP}s cap; stopping it."
      kill -TERM "$RUN_PID" 2>/dev/null; sleep 2; kill -KILL "$RUN_PID" 2>/dev/null
      # A SIGKILL leaves playtest-all.sh's EXIT trap unrun, so put down by pid
      # any hold it took on the Mac, and never with pkill.
      if [[ -s "$AWAKE_PIDFILE" ]]; then
        kill "$(cat "$AWAKE_PIDFILE")" 2>/dev/null; rm -f "$AWAKE_PIDFILE"
      fi
      Scripts/probe-app.sh --quit >/dev/null 2>&1
      break
    fi
  done
  wait "$RUN_PID" 2>/dev/null
  cat "$RUNLOG"
  took=$(( SECONDS - began_s ))
  node queue/bin/walk-check-record.mjs "$RUNLOG" "$LAST" "$began" "$(now)" "$took" "$N" "$head" "$TIMED_OUT"
  # Keep the last ten check logs.
  ls -t "$DIR"/check-*.log 2>/dev/null | tail -n +11 | while IFS= read -r old; do rm -f "$old"; done
  exit 0
  ;;

summary)
  if [[ -s "$LAST" ]]; then
    node -e '
      const r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
      console.log(JSON.stringify({ walks: r.walks, of: r.of, passed: r.passed, failed: r.failed.length,
        crashed: r.crashed.length, deferred: r.deferred.length, couldNotRun: r.couldNotRun || 0,
        seconds: r.seconds, walkSeconds: r.walkSeconds, timedOut: !!r.timedOut, head: r.head }));
    ' "$LAST"
  else
    echo '{}'
  fi
  ;;

status)
  if [[ ! -s "$LAST" ]]; then
    echo "No walk check has run yet. The loop runs one between tasks after a task lands code."
    exit 0
  fi
  node -e '
    const r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
    const m = (s) => `${Math.floor(s / 60)}m ${String(s % 60).padStart(2, "0")}s`;
    let line = `Last walk check ${r.ended} on ${String(r.head || "").slice(0, 9)}: ${r.passed} of ${r.of} passed in ${m(r.seconds)}`;
    if (r.walkSeconds) line += ` (${m(r.walkSeconds)} of walking)`;
    if (r.failed.length) line += `; failing: ${r.failed.join(", ")}`;
    if (r.deferred.length) line += `; waited for the person and did not run: ${r.deferred.join(", ")}`;
    if (r.couldNotRun) line += `; ${r.couldNotRun} could not run on a locked screen`;
    if (r.timedOut) line += "; STOPPED on its time cap";
    console.log(line + ".");
  ' "$LAST"
  if bash "$0" due; then echo "Code has landed since; the next check runs between tasks."; fi
  ;;

*)
  sed -n '2,/^set -uo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
  exit 2
  ;;
esac
