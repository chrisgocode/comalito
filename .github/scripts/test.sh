#!/bin/bash
# Tests changes.sh and gate.sh. Needs git and jq.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
failures=0

expect() { # name, expected, actual
  if [[ "$2" == "$3" ]]; then
    echo "ok    $1"
  else
    echo "FAIL  $1: expected '$2', got '$3'"
    failures=$((failures + 1))
  fi
}

# Change detection, against real commits in a throwaway repository.
repo=$(mktemp -d)
trap 'rm -rf "$repo"' EXIT
cd "$repo"
git init -q
git config user.name test
git config user.email test@example.com
git config commit.gpgsign false
git config core.hooksPath /dev/null

commit() { # paths to write
  for path in "$@"; do
    mkdir -p "$(dirname "$path")"
    echo "$RANDOM$RANDOM" >>"$path"
  done
  git add -A
  git commit -qm change
}

detect() { # the jobs that would run between two commits
  "$here/changes.sh" "$1" "$2" | sed -n 's/=true$//p' | xargs
}

commit Comalito/Old.swift README.md

while IFS='|' read -r name paths expected; do
  read -ra files <<<"$paths"
  commit "${files[@]}"
  expect "changes: $name" "$expected" "$(detect HEAD^1 HEAD)"
done <<'CASES'
docs only|docs/runbook.md README.md AGENTS.md assets/icon.svg|
app only|Comalito/App.swift|app
package only|ComalitoKit/Sources/Store.swift|app
share extension only|ComalitoShare/Share.swift|app
project settings only|Config/Project.xcconfig Comalito.xcodeproj/project.pbxproj|app
backend only|backend/src/index.ts|backend
docs inside backend|backend/README.md|backend
app and backend|Comalito/App.swift backend/src/index.ts|app backend
app and docs|docs/design.md Comalito/App.swift|app
Xcode Cloud scripts only|ci_scripts/ci_pre_xcodebuild.sh|automation
the workflow|.github/workflows/ci.yml|app backend automation
its scripts|.github/scripts/gate.sh|app backend automation
an unknown folder|Watch/App.swift|app backend automation
a name git would quote|Comalito/Jalapeño.swift|app
CASES

git mv Comalito/Old.swift docs/Old.swift
git commit -qm move
expect "changes: a file moved out of the app" "app" "$(detect HEAD^1 HEAD)"
git commit -q --allow-empty -m empty
expect "changes: nothing" "" "$(detect HEAD^1 HEAD)"
expect "changes: no earlier commit" "app backend automation" "$(detect 0000000000000000000000000000000000000000 HEAD)"
expect "changes: a failing diff prints nothing" "failed" "$("$here/changes.sh" HEAD nonsense 2>/dev/null || echo failed)"

# The gate, against the JSON GitHub gives it.
needs() { # changes result, then "<detected> <result>" for app, backend and automation
  jq -n --arg changes "$1" --arg app "$2" --arg backend "$3" --arg automation "$4" '
    {app: $app, backend: $backend, automation: $automation} | map_values(split(" ")) as $jobs
    | {changes: {result: $changes, outputs: ($jobs | map_values(.[0]) | map_values(select(. != "none")))}}
      + ($jobs | map_values({result: .[1], outputs: {}}))'
}

gate() {
  if NEEDS=$1 "$here/gate.sh" >/dev/null 2>&1; then echo pass; else echo fail; fi
}

while IFS='|' read -r name changes app backend automation expected; do
  expect "gate: $name" "$expected" "$(gate "$(needs "$changes" "$app" "$backend" "$automation")")"
done <<'CASES'
everything passed|success|true success|true success|true success|pass
only the app changed and passed|success|true success|false skipped|false skipped|pass
docs only, all skipped|success|false skipped|false skipped|false skipped|pass
a job failed|success|true failure|false skipped|false skipped|fail
a job was cancelled|success|true cancelled|false skipped|false skipped|fail
one passed and one failed|success|true success|true failure|false skipped|fail
a needed job was skipped|success|true skipped|false skipped|false skipped|fail
detection failed|failure|none skipped|none skipped|none skipped|fail
detection was cancelled|cancelled|none skipped|none skipped|none skipped|fail
detection failed after printing|failure|false skipped|false skipped|false skipped|fail
detection printed nothing|success|none skipped|none skipped|none skipped|fail
CASES

expect "gate: a job missing from needs" "fail" \
  "$(gate "$(needs success 'true success' 'true success' 'true success' | jq 'del(.backend)')")"
expect "gate: no input" "fail" "$(gate '')"

if ((failures > 0)); then
  echo "$failures failed"
  exit 1
fi
