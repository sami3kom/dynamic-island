#!/bin/zsh
# One-time: creates a local code-signing identity so macOS keeps Accessibility
# (and Automation) approval across rebuilds. Ad-hoc signatures change every
# build, which makes macOS forget the approval each time.
#
# Everything lives in its OWN keychain file (your login keychain is untouched):
#   ~/Library/Keychains/dynamicisland-signing.keychain-db
#   ~/Library/Application Support/DynamicIslandSigning/pass   (its password)
# Remove both to undo. build-app.sh picks the identity up automatically.
set -euo pipefail
NAME="Dynamic Island Local Signing"
DIR="$HOME/Library/Application Support/DynamicIslandSigning"
KC="$HOME/Library/Keychains/dynamicisland-signing.keychain-db"
mkdir -p "$DIR"
if [[ -f "$KC" ]]; then echo "Already set up: $KC"; exit 0; fi

[[ -f "$DIR/pass" ]] || { openssl rand -hex 16 > "$DIR/pass"; chmod 600 "$DIR/pass"; }
PW=$(cat "$DIR/pass")
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

openssl req -x509 -newkey rsa:2048 -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -days 3650 -nodes \
    -subj "/CN=$NAME" -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" -addext "basicConstraints=critical,CA:false" 2>/dev/null
openssl pkcs12 -export -legacy -out "$TMP/id.p12" -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -passout "pass:$PW" 2>/dev/null \
  || openssl pkcs12 -export -out "$TMP/id.p12" -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -passout "pass:$PW"

security create-keychain -p "$PW" "$KC"
security set-keychain-settings "$KC"                     # no auto-lock
security unlock-keychain -p "$PW" "$KC"
security import "$TMP/id.p12" -k "$KC" -P "$PW" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PW" "$KC" >/dev/null
echo "✓ Created \"$NAME\" in $KC"
echo "  Now run scripts/build-app.sh --install, then grant Accessibility one last time."
