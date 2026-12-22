#!/bin/bash
# make-identity.sh NAME KEYCHAIN: creates a throwaway self-signed code-signing
# identity, valid for 10 years, in its own keychain. For spikes and CI only.
# The real release certificate is made by hand and never touches CI.
set -euo pipefail
name=$1; keychain=$2; password=throwaway
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/c.cnf" <<C
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $name
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
C
# Apple's own openssl: files from newer versions may not import into a keychain.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3652 -config "$W/c.cnf" -keyout "$W/k.pem" -out "$W/c.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$W/k.pem" -in "$W/c.pem" -name "$name" -passout pass:$password -out "$W/i.p12"
[ -f "$keychain" ] || { security create-keychain -p $password "$keychain"; security set-keychain-settings "$keychain"; }
security unlock-keychain -p $password "$keychain"
security import "$W/i.p12" -k "$keychain" -P $password -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k $password "$keychain" >/dev/null 2>&1
# codesign only looks in keychains on the search list.
security list-keychains -d user | tr -d '" ' | grep -qxF "$keychain" ||
  security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
/usr/bin/openssl x509 -in "$W/c.pem" -noout -subject -enddate -fingerprint -sha1
