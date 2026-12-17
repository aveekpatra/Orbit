#!/bin/zsh
# Creates (once) a self-signed "Orbit Local Signing" identity in its own
# keychain, outside the login keychain. Signing every build with it keeps the
# app's code identity stable, so keychain items it creates stay readable
# across updates, and macOS keeps its Accessibility permission between builds.
set -euo pipefail
DIR="$HOME/Library/Application Support/orbit-signing"
KC="$DIR/signing.keychain-db"
PW=orbit-local-signing
mkdir -p "$DIR"
if [[ ! -f "$KC" ]]; then
  cd "$DIR"
  cat > cert.cnf <<'CNF'
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=Orbit Local Signing
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CNF
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -keyout key.pem -out cert.pem -config cert.cnf 2>/dev/null
  openssl pkcs12 -export -legacy -inkey key.pem -in cert.pem -out id.p12 -passout pass:$PW 2>/dev/null
  security create-keychain -p $PW "$KC"
  security set-keychain-settings "$KC"
  security unlock-keychain -p $PW "$KC"
  security import id.p12 -k "$KC" -P $PW -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k $PW "$KC" >/dev/null 2>&1
  rm -f key.pem id.p12
fi
security unlock-keychain -p $PW "$KC"
security find-identity -p codesigning "$KC" | awk '/Orbit Local Signing/ {print $2; exit}'
