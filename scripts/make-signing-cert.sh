#!/bin/bash
# Makes the long-lived certificate that Overgloss is signed with. Run it once, on your own Mac.
#
#   scripts/make-signing-cert.sh [name]        default name: Overgloss Signing
#
# macOS ties the Screen Recording permission to this certificate. Losing it, or letting it
# expire, means every user has to give the permission again. It is valid for 20 years.
# Keep the backup offline. Never put it in the repository, in CI or in a cloud folder.
set -euo pipefail

[ "$(uname)" = Darwin ] || { echo "This needs macOS." >&2; exit 1; }
name="${1:-Overgloss Signing}"
backup="$HOME/Desktop/overgloss-signing.p12"
keychain="$(security default-keychain -d user | tr -d ' "')"

if security find-identity -p codesigning | grep -qF "\"$name\""; then
  echo "A certificate called \"$name\" already exists. Nothing was changed." >&2
  exit 1
fi
[ ! -e "$backup" ] || { echo "$backup already exists. Move it away first." >&2; exit 1; }

umask 077
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cat > "$work/request.cnf" <<EOF
[req]
distinguished_name = subject
x509_extensions = usage
prompt = no
[subject]
CN = $name
[usage]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

# The system's own openssl writes a file that Keychain can open.
/usr/bin/openssl req -x509 -newkey rsa:3072 -sha256 -nodes -days 7300 \
  -config "$work/request.cnf" -keyout "$work/key.pem" -out "$work/certificate.pem" 2>/dev/null

echo "Choose a password for the backup file. You need it to restore the certificate on another Mac."
read -r -s -p "Password: " password; echo
read -r -s -p "Again: " again; echo
[ -n "$password" ] && [ "$password" = "$again" ] || { echo "The passwords are empty or differ." >&2; exit 1; }

printf '%s' "$password" > "$work/password"
/usr/bin/openssl pkcs12 -export -name "$name" -inkey "$work/key.pem" -in "$work/certificate.pem" \
  -out "$work/backup.p12" -passout "file:$work/password"
security import "$work/backup.p12" -k "$keychain" -P "$password" -T /usr/bin/codesign >/dev/null

# Lets codesign accept a certificate that no authority has signed. macOS asks for your password.
security add-trusted-cert -r trustRoot -p codeSign -k "$keychain" "$work/certificate.pem"

cp "$work/backup.p12" "$backup"
echo
echo "Done. \"$name\" is in your keychain and valid until:"
/usr/bin/openssl x509 -in "$work/certificate.pem" -noout -enddate | cut -d= -f2
echo
echo "1. Move $backup to an offline disk now, and note the date above."
echo "2. Build with: OVERGLOSS_IDENTITY=\"$name\" scripts/build-app.sh"
echo "3. codesign may ask for access to the key the first time. Choose Always Allow."
