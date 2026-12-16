#!/bin/bash
# There is no whole walk set to sweep any more.
#
# Until 2026-12-16 this script ran 1,337 walks in about 7.5 hours, in 90 minute
# sittings every three days, with a rotating ten minute check in between, and
# took requests from runners for the next run. The user that day: "this is the
# absolute largest waste of time and tokens". The go loop now runs the walk
# check, a lean set of at most 60 end-to-end walks, between tasks after any task
# that lands code (queue/bin/walk-check.sh), and everything else is a unit or
# render test in Scripts/test.sh.
#
# Kept as a pointer so an old habit lands somewhere useful:
#   queue/bin/sweep.sh status    what the last walk check found
#   anything else                says where things went, and exits 0
set -uo pipefail
cd "$(dirname "$0")/../.."
case "${1:-}" in
  status) exec queue/bin/walk-check.sh status ;;
  *)
    cat <<'EOM'
==> There is no whole walk set any more, so there is nothing to ask for.
    The go loop runs the walk check (the lean set in Scripts/walk-check.json,
    minutes long) between tasks after any task that lands code: committing your
    change is the request.

      queue/bin/walk-check.sh status        what the last check found
      Scripts/playtest-all.sh --no-build    the walk check, right now (minutes)
      Scripts/playtest.sh Scripts/playtest/<name>.json --no-build   one walk

    Anything that is not a journey through the app belongs in a unit or render
    test in Scripts/test.sh, not in a walk.
EOM
    ;;
esac
exit 0
