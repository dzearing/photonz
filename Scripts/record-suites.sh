#!/bin/bash
# The test suites that read the queue's records or the docs, one name a line:
# every suite in a test file whose code (not its comments) names a path under
# queue/ or docs/. A push that changes only those folders cannot break any
# other test, so .github/workflows/records.yml runs these and leaves the full
# checks on the last code change alone. A new suite that reads them is listed
# by itself.
set -euo pipefail
cd "$(dirname "$0")/.."
grep -rlE '"(\.\./)*(queue|docs)(/|")' Tests --include='*.swift' | LC_ALL=C sort | while IFS= read -r file; do
  grep -vE '^[[:space:]]*//' "$file" | grep -qE '"(\.\./)*(queue|docs)(/|")' || continue
  target="${file#Tests/}"; target="${target%%/*}"
  grep -oE '^(@[^ ]+ +)*(final +)?(struct|class|enum|actor) +[A-Za-z0-9_]+Tests\b' "$file" \
    | awk -v target="$target" '{ print target "." $NF }'
done
