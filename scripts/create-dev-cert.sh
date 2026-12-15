#!/usr/bin/env bash
# Optional, run once. Creates a self-signed code signing identity "LightBox Dev" in your login keychain.
#
# Why: macOS ties Accessibility / Screen Recording permission to the app's signature. An ad-hoc signature
# changes on every build, so the permissions would be asked again after each rebuild. A stable local
# identity keeps them. The certificate is only trusted for signing on this Mac; nothing is uploaded.
#
# Remove later with: security delete-identity -c "LightBox Dev" ~/Library/Keychains/login.keychain-db
set -euo pipefail

NAME="LightBox Dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning 2>/dev/null | grep -q "\"$NAME\""; then
    echo "Identity \"$NAME\" already exists."
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" 2>/dev/null

PASS="lightbox"
# -legacy is needed by OpenSSL 3 so `security import` can read the file; LibreSSL has no such flag.
if openssl pkcs12 -help 2>&1 | grep -q -- '-legacy'; then LEGACY=(-legacy); else LEGACY=(); fi
openssl pkcs12 -export "${LEGACY[@]}" -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -name "$NAME" -out "$TMP/identity.p12" -passout "pass:$PASS"

security import "$TMP/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
echo "Created \"$NAME\". Rebuild with scripts/build-app.sh; macOS will ask for permissions one last time."
