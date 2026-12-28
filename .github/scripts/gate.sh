#!/bin/bash
# Fails unless every job in NEEDS passed, or was skipped because `changes` said its files did not change.
# NEEDS is GitHub's `needs` context as JSON.
set -euo pipefail

# -n with input: without it jq accepts empty input and reports no problems.
problems=$(jq -nr '
  input
  | .changes.outputs as $changed
  | (if .changes.result != "success" then "changes: \(.changes.result)" else empty end),
    (del(.changes) | to_entries[]
      | select(.value.result != "success")
      | select((.value.result == "skipped" and $changed[.key] == "false") | not)
      | "\(.key): \(.value.result)"),
    ((($changed // {}) | keys) - keys | .[] | "\(.): missing from the needs of gate")
' <<<"$NEEDS")

if [[ -n "$problems" ]]; then
  echo "$problems"
  exit 1
fi
echo "Every check this change needs has passed."
