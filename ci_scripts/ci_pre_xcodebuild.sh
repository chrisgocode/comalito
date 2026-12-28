#!/bin/bash
# Xcode Cloud runs this before xcodebuild. A Release build uses the production server, and TestFlight builds use the
# sandbox, so this writes the override. ci_post_xcodebuild.sh checks that it worked.
set -euo pipefail

# Only Xcode Cloud sets this path, so the script can't replace your own Local.xcconfig by accident.
cd "${CI_PRIMARY_REPOSITORY_PATH:?is set by Xcode Cloud. Use make testflight on a Mac}"

# In an xcconfig file // starts a comment. The empty $() keeps the two slashes apart.
cat >Config/Local.xcconfig <<'XCCONFIG'
COMALITO_API_URL[config=Release] = https:/$()/comalito-sandbox.chrisgo.dev
XCCONFIG
echo "This build will use the sandbox."
