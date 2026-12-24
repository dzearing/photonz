#!/bin/bash
# Measures what each test suite costs on its own and writes the table
# Scripts/test.sh deals its runs and slices by (Scripts/test-weights.tsv), so
# the slices CI runs side by side finish together instead of one waiting on
# the heavy render suites another happened to draw (2026-10-26: dealt by name
# alone, three slices were 366, 560 and 821 CPU seconds).
#
#   Scripts/test-weights.sh                         # every test target
#   Scripts/test-weights.sh PhotonzCoreTests        # or the targets named
#   Scripts/test-weights.sh --check                 # only the suites with no
#                                                   # weight; exits 1 and names
#                                                   # any that takes over 10 s
#
# A run of the whole suite cannot say what a suite costs: every test in it
# waits its turn, and a tiny one reads minutes. So the suites are shared
# between a few processes that each run ONE test at a time, and a suite weighs
# the seconds its tests took between them (swift-testing's event stream). Core
# suites are shared by four processes; the render and media ones by two,
# because they wait on the one graphics chip and video encoder. Suites under
# half a second are left out: Scripts/test.sh gives a suite it has no weight
# for a small default. About six and a half minutes for everything (2026-12-24). Run it
# after adding or reshaping a heavy suite.
set -euo pipefail
cd "$(dirname "$0")/.."

table=Scripts/test-weights.tsv
heavy=10
check=0
targets=()
for arg in "$@"; do
  if [[ "$arg" == "--check" ]]; then check=1; else targets+=("$arg"); fi
done
(( ${#targets[@]} )) || targets=(PhotonzCoreTests PhotonzRenderTests PhotonzMediaTests)
pattern="^($(IFS='|'; echo "${targets[*]}"))\\."

swift build --build-tests ${PHOTONZ_BUILD_FLAGS:-} >/dev/null
work="$(mktemp -d -t photonz-test-weights-XXXXXX)"
trap 'rm -rf "$work"' EXIT

swift test list --skip-build ${PHOTONZ_BUILD_FLAGS:-} 2>/dev/null | grep -E "$pattern" | sed -E 's#/.*##' \
  | LC_ALL=C sort -u > "$work/units"
if (( check )); then
  # The suites the table does not list.
  awk -F'\t' 'FNR == NR { if ($0 !~ /^#/) listed[$1] = 1; next } !($1 in listed)' \
    "$table" "$work/units" > "$work/unlisted"
  mv "$work/unlisted" "$work/units"
fi
echo "==> Measuring $(wc -l < "$work/units" | tr -d ' ') suites."

# One process: the suites in file $1, one test at a time, events to $1.jsonl.
measure() {
  local filters=() unit
  while IFS= read -r unit; do
    filters+=(--filter "^$(printf '%s' "$unit" | sed 's/[][\.()*+?^$|{}]/\\&/g')(/|\$)")
  done < "$1"
  (( ${#filters[@]} )) || return 0
  SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=1 swift test --skip-build --ignore-lock \
    ${PHOTONZ_BUILD_FLAGS:-} --event-stream-version 0 --event-stream-output-path "$1.jsonl" \
    "${filters[@]}" > "$1.log" 2>&1 || echo "    (a test failed or the helper died in $(basename "$1"): $(grep -m1 -aoE 'signal code [0-9]+|✘ Test .*' "$1.log" | head -1))"
}

# Deals the units matching $1 between $2 processes and waits for them.
share() {
  grep -E "$1" "$work/units" > "$work/some" || return 0
  awk -v n="$2" -v out="$work/$3" '{ print > (out "-" (NR % n)) }' "$work/some"
  local part pids=()
  for part in "$work/$3"-[0-9]; do measure "$part" & pids+=($!); done
  wait "${pids[@]}"
}
share '^PhotonzCoreTests\.' 4 core
share '^Photonz(Render|Media)Tests\.' 2 drawn

node - "$work" > "$work/rows" <<'JS'
const fs = require('fs'), dir = process.argv[2], cost = new Map();
for (const file of fs.readdirSync(dir).filter((f) => f.endsWith('.jsonl'))) {
  const began = new Map();
  for (const line of fs.readFileSync(`${dir}/${file}`, 'utf8').split('\n')) {
    let entry; try { entry = JSON.parse(line); } catch { continue; }
    const { kind, testID, instant } = entry.payload || {};
    // A test, not a suite: its id goes on past the suite's own name.
    if (entry.kind !== 'event' || !testID || !testID.includes('/')) continue;
    if (kind === 'testStarted') began.set(testID, instant.since1970);
    if (kind === 'testEnded' && began.has(testID)) {
      const suite = testID.split('/')[0];
      cost.set(suite, (cost.get(suite) || 0) + instant.since1970 - began.get(testID));
    }
  }
}
for (const [suite, s] of [...cost].sort((a, b) => b[1] - a[1])) console.log(`${suite}\t${s.toFixed(1)}`);
JS
[[ -s "$work/rows" ]] || { echo "==> Measured nothing: no test ran."; exit 1; }

if (( check )); then
  if awk -F'\t' -v h="$heavy" '$2 + 0 > h { print "    " $1 "  " $2 " s"; found = 1 } END { exit !found }' "$work/rows" > "$work/found"; then
    echo "==> These suites take over ${heavy} s on their own and have no weight in $table:"
    cat "$work/found"
    echo "    Share their setup or shrink their inputs (CLAUDE.md), then run Scripts/test-weights.sh."
    exit 1
  fi
  echo "==> Every suite over ${heavy} s has a weight. The heaviest without one: $(head -1 "$work/rows" | tr '\t' ' ') s."
  exit 0
fi

{
  echo "# Suite<TAB>weight in seconds, from Scripts/test-weights.sh on $(date +%Y-%m-%d)."
  echo "# Read by Scripts/test.sh; suites not listed weigh a small default."
  {
    awk -F'\t' '$2 >= 0.5' "$work/rows"
    # Keep the rows for targets this run did not measure.
    grep -vE '^#' "$table" 2>/dev/null | grep -vE "$pattern" || true
  } | sort -t$'\t' -k2,2 -rn
} > "$work/table"
cp "$work/table" "$table"
echo "==> Wrote $table: $(grep -vcE '^#' "$table") suites weigh half a second or more."
