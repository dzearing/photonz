#!/bin/zsh
# Stop the task runner the go loop is on, because a person asked, without the
# stop reading as a failure.
#
# On 2026-11-29 the intake window stopped two runners on the user's word (to
# put the music, then the reels, first). The loop read each SIGTERM (exit 143)
# as a runner failure, so the dashboard and the loop's window said "Go loop
# unhealthy, 2 runner failures in a row" while nothing was wrong.
#
#   queue/bin/stop-runner.sh "<why>"
#
# Kills the loop's `claude -p` child, waits for the loop to record the exit
# (it sets the runner's leftovers aside as a git stash, as for any stop), then
# clears the failure count. Put the task where it should go (seq, or status
# pending) BEFORE running this, or the loop claims it straight back.

set -u
WHY=${1:?usage: stop-runner.sh "<why>"}
cd "${0:A:h}/../.." || exit 1
# pgrep also matches the terminal shell that launched the loop
# (`zsh -lic queue/bin/go-loop.sh; exec zsh`), so look under every match.
LOOPS=$(pgrep -f "queue/bin/go-loop.sh" | tr '\n' ' ')
[[ -n "$LOOPS" ]] || { print "no go loop is running"; exit 1; }
RUNNER=$(ps -axo pid=,ppid=,command= | awk -v loops=" $LOOPS" 'index(loops, " " $2 " ") && /claude -p/ {print $1; exit}')
[[ -n "$RUNNER" ]] || { print "the loop has no runner right now"; exit 0; }

TASK=$(node -e 'try{const s=require("./queue/status.json");process.stdout.write((s.task&&s.task.id)||"")}catch{}')
MARK=$(( $(wc -l < queue/loop.log) + 0 ))
# Everything the runner started dies with it. A background command it left
# running (an export) is handed to launchd when the runner dies and runs on:
# on 2026-12-12 a stopped runner's 240p export kept the GPU busy for 36 minutes
# beside the next runner's, so the draft the user was waiting on took twice as
# long. Take the whole tree now, while it still hangs off the runner.
tree_of() { local p; for p in $(pgrep -P "$1"); do print "$p"; tree_of "$p"; done; }
KIN=$(tree_of "$RUNNER" | tr '\n' ' ')
kill "$RUNNER"
[[ -n "$KIN" ]] && kill ${=KIN} 2>/dev/null
for i in {1..60}; do
  tail -n +"$MARK" queue/loop.log | grep -aq "runner exited" && break
  sleep 1
done
node queue/bin/queue.mjs reset-health
[[ -n "$TASK" ]] && node queue/bin/queue.mjs log "$TASK" "Runner stopped by a person, not a failure: $WHY" >/dev/null
print "stopped runner $RUNNER${TASK:+ on $TASK}; loop health reset"
