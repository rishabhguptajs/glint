#!/bin/zsh
# Creates a self-signed code-signing identity, "Glint Local Signing", in your login keychain.
# build.sh signs with it when present, so macOS privacy permissions survive rebuilds.
set -euo pipefail

NAME="Glint Local Signing"
if security find-identity -p codesigning | grep -q "$NAME"; then
  echo "\"$NAME\" already exists. Nothing to do."
  exit 0
fi

D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT

cat > "$D/cfg.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -nodes -keyout "$D/key.pem" -out "$D/cert.pem" -days 3650 -config "$D/cfg.cnf" 2>/dev/null
P=$(openssl rand -hex 12)
openssl pkcs12 -export -legacy -inkey "$D/key.pem" -in "$D/cert.pem" -name "$NAME" -out "$D/id.p12" -passout "pass:$P" 2>/dev/null \
  || openssl pkcs12 -export -inkey "$D/key.pem" -in "$D/cert.pem" -name "$NAME" -out "$D/id.p12" -passout "pass:$P"
security import "$D/id.p12" -k ~/Library/Keychains/login.keychain-db -P "$P" -T /usr/bin/codesign >/dev/null

echo "Created \"$NAME\". It shows as \"not trusted\" (it's self-signed); that's fine for signing your own build."
