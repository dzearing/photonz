#!/bin/zsh
# Stop a process the loop started before it takes the Mac's memory.
#
# On 2026-11-29 at about 07:33 the user got macOS's "Your system has run out of
# application memory" dialog. A runner measuring the music master had handed it
# audio the wrong way round (samples as channels), and its throwaway python grew
# until the Mac ran out of memory. It noticed and fixed the snippet itself, but
# by then the person at the Mac had been interrupted, and a slower runner would
# have taken their apps down with it. reap-runaways.sh only looks for CPU, only
# between tasks, and only at orphans, so nothing was watching.
#
# This watches every process under the loop (the root pid, normally go-loop.sh,
# and all of its descendants: the runner, its Bash calls, their python, swift and
# node) every few seconds while the root lives. One that is over the ceiling is
# killed, and a line saying what, how big and when goes to stdout and to
# queue/memory-guard.log (gitignored). The runner sees its command die with
# signal 9.
#
# Anything launched through `open` or LaunchServices (the probe app, its Ask and
# music servers) is not a descendant, so it is not judged here: the app keeps its
# own memory budget.
#
#   memory-guard.sh <root-pid>        watch until <root-pid> exits
#   MEMORY_GUARD_GB    per-process ceiling in GB (default 24; the largest
#                      legitimate tool so far, ACE-Step with torch and MLX both
#                      loaded, was about 20)
#   MEMORY_GUARD_COMPILER_GB  the ceiling for the Swift compiler (default 40):
#                      the probe's release build compiles the whole app module
#                      in one swift-frontend, and that peaks at 25 to 27 GB
#                      (measured 2026-11-29 with /usr/bin/time -l: 26.5 GB when
#                      it was killed). Under the general 24 GB ceiling every
#                      probe build died with signal 9 (four kills from 09:43 to
#                      10:00 that day), so no runner could launch the probe. A
#                      compile is bounded by the source, not a runaway.
#   MEMORY_GUARD_EVERY seconds between looks (default 3)
#   MEMORY_GUARD_DRY=1 report, never kill

set -u
ROOT=${1:?usage: memory-guard.sh <root-pid>}
LIMIT_KB=$(( ${MEMORY_GUARD_GB:-24} * 1024 * 1024 ))
COMPILER_KB=$(( ${MEMORY_GUARD_COMPILER_GB:-40} * 1024 * 1024 ))
EVERY=${MEMORY_GUARD_EVERY:-3}
DRY=${MEMORY_GUARD_DRY:-0}
HERE=${0:A:h}
DIAG="$HERE/../memory-guard.log"

while kill -0 "$ROOT" 2>/dev/null; do
  # pid ppid rss(KB) command, then the descendants of ROOT over the limit.
  ps -axo pid=,ppid=,rss=,command= | awk -v root="$ROOT" -v limit="$LIMIT_KB" -v compiler="$COMPILER_KB" -v self="$$" '
    { pid=$1; ppid[pid]=$2; rss[pid]=$3; $1=$2=$3=""; cmd[pid]=substr($0,4); pids[n++]=pid }
    END {
      for (i=0;i<n;i++) {
        p=pids[i]; if (p==root || p==self || rss[p] < limit) continue
        if (cmd[p] ~ /swift-frontend/ && rss[p] < compiler) continue
        q=ppid[p]; hops=0
        while (q>1 && q!=root && hops<64) { q=ppid[q]; hops++ }
        if (q==root) print p, rss[p], substr(cmd[p],1,160)
      }
    }' | while read -r pid rss cmd; do
    gb=$(( rss / 1048576 ))
    ceiling=${MEMORY_GUARD_GB:-24}; [[ $cmd == *swift-frontend* ]] && ceiling=${MEMORY_GUARD_COMPILER_GB:-40}
    line="$(date '+%F %T') memory-guard: $([[ $DRY == 1 ]] && print would kill || print killed) pid $pid at ${gb} GB (ceiling ${ceiling} GB): $cmd"
    [[ $DRY == 1 ]] || kill -9 "$pid" 2>/dev/null
    print -r -- "$line"
    print -r -- "$line" >> "$DIAG" 2>/dev/null
  done
  sleep "$EVERY"
done
