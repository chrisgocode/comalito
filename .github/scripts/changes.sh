#!/bin/bash
# Prints which jobs of ci.yml a change needs, one `job=true` or `job=false` per line.
# Usage: changes.sh <base commit> <head commit>
set -euo pipefail

base=$1
head=$2
app=false
backend=false
automation=false

print() {
  echo "app=$app"
  echo "backend=$backend"
  echo "automation=$automation"
}

# A new or force-pushed branch has no earlier commit to compare with, so check everything.
if ! git cat-file -e "$base^{commit}" 2>/dev/null; then
  app=true backend=true automation=true
  print
  exit
fi

# --no-renames lists both ends of a move, so moving a file out of a folder counts as changing that folder.
# Through a file, so a failing diff stops the script before it prints anything.
paths=$(mktemp)
trap 'rm -f "$paths"' EXIT
git diff -z --name-only --no-renames "$base" "$head" >"$paths"

while IFS= read -r -d '' path; do
  case $path in
    Comalito/* | ComalitoKit/* | ComalitoShare/* | Comalito.xcodeproj/* | Config/* | .swift-format) app=true ;;
    backend/*) backend=true ;;
    ci_scripts/* | scripts/* | .githooks/* | .github/dependabot.yml) automation=true ;;
    docs/* | assets/* | README.md | AGENTS.md | CLAUDE.md) ;;
    # The workflow and its scripts, the Makefile, and any new file nobody has sorted yet.
    *) app=true backend=true automation=true ;;
  esac
done <"$paths"
print
