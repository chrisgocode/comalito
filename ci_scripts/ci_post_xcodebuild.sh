#!/bin/bash
# Xcode Cloud runs this after xcodebuild. It fails the build unless the archived app talks to the sandbox, so an app
# that uses another server never reaches TestFlight.
set -euo pipefail

# Written out here on purpose, not shared with ci_pre_xcodebuild.sh: a mistake there must not pass here.
expected=https://comalito-sandbox.chrisgo.dev

case ${CI_XCODEBUILD_ACTION:-} in
  build | analyze | build-for-testing | test-without-building) exit 0 ;;
esac

# This also runs when xcodebuild failed. That build is already marked as failed and may have no archive.
if [[ "${CI_XCODEBUILD_EXIT_CODE:-0}" != 0 ]]; then
  echo "xcodebuild failed, so there is no app to check."
  exit 0
fi

plist="${CI_ARCHIVE_PATH:?is not set, so the app can not be checked}/Products/Applications/Comalito.app/Info.plist"
if ! actual=$(plutil -extract ComalitoAPIURL raw -o - "$plist"); then
  echo "error: no ComalitoAPIURL in $plist" >&2
  exit 1
fi
if [[ "$actual" != "$expected" ]]; then
  echo "error: this app uses $actual. TestFlight builds must use $expected." >&2
  exit 1
fi
echo "The app uses $actual."
