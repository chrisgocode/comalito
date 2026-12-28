#!/bin/bash
# Archives a release build that uses the sandbox and uploads it to TestFlight.
#
# Signs in with the App Store Connect API key in ~/.appstoreconnect/comal-upload.env (or ASC_ENV_FILE), which
# holds APPLE_KEY_ID, APPLE_ISSUER_ID and APPLE_PRIVATE_KEY (the .p8 text, plain or base64).
# Without that file it uses Xcode's account.
# Pass --upload-only to send the last archive again.
set -euo pipefail
cd "$(dirname "$0")/.."

archive=build/TestFlight/Comalito.xcarchive
auth=()
key_file=${ASC_ENV_FILE:-$HOME/.appstoreconnect/comal-upload.env}

if [[ -f "$key_file" ]]; then
  secrets=$(mktemp -d)
  trap 'rm -rf "$secrets"' EXIT
  # Writes the key and its IDs where only this user can read them.
  python3 - "$key_file" "$secrets" <<'PY'
import base64, os, re, sys

text = open(sys.argv[1]).read()
values = {}
for match in re.finditer(r'^(\w+)=("[^"]*"|\'[^\']*\'|[^\n]*)', text, re.M):
    values[match[1]] = match[2].strip().strip("\"'")
key = values["APPLE_PRIVATE_KEY"].replace("\\n", "\n")
if "BEGIN PRIVATE KEY" not in key:
    key = base64.b64decode(key).decode()
os.umask(0o077)
with open(sys.argv[2] + "/key.p8", "w") as file:
    file.write(key.strip() + "\n")
with open(sys.argv[2] + "/ids", "w") as file:
    file.write(values["APPLE_KEY_ID"] + " " + values["APPLE_ISSUER_ID"] + "\n")
PY
  read -r key_id issuer_id <"$secrets/ids"
  auth=(-authenticationKeyPath "$secrets/key.p8" -authenticationKeyID "$key_id" -authenticationKeyIssuerID "$issuer_id")
fi

if [[ "${1:-}" != --upload-only ]]; then
  rm -rf build/TestFlight
  xcodebuild archive -project Comalito.xcodeproj -scheme Comalito -destination 'generic/platform=iOS' \
    -archivePath "$archive" -derivedDataPath build -allowProvisioningUpdates ${auth[@]+"${auth[@]}"} -quiet \
    COMALITO_API_URL=https://comalito-sandbox.chrisgo.dev
fi

xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist Config/TestFlight.plist \
  -exportPath build/TestFlight -allowProvisioningUpdates ${auth[@]+"${auth[@]}"}
