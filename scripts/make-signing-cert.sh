#!/bin/sh
# Creates "MyNotch Local Signing", a self-signed code-signing certificate in your login keychain.
# Builds signed with it keep the same identity, so macOS remembers Accessibility, Desktop,
# Calendar… permissions across rebuilds (ad-hoc builds look like a new app every time).
# Remove it any time: Keychain Access → login → My Certificates → "MyNotch Local Signing".
set -eu
NAME="MyNotch Local Signing"
if security find-identity -p codesigning | grep -q "$NAME"; then
    echo "\"$NAME\" already exists."
    exit 0
fi
DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT
cat > "$DIR/cert.cnf" <<CNF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout "$DIR/key.pem" -out "$DIR/cert.pem" -days 3650 -config "$DIR/cert.cnf"
/usr/bin/openssl pkcs12 -export -inkey "$DIR/key.pem" -in "$DIR/cert.pem" -out "$DIR/id.p12" -passout pass:mynotch -name "$NAME"
# -T: codesign may use the key without asking on every build.
security import "$DIR/id.p12" -k ~/Library/Keychains/login.keychain-db -P mynotch -T /usr/bin/codesign
echo "Created \"$NAME\". Next: make run, then turn MyNotch off and on again in System Settings → Privacy & Security → Accessibility."
