#!/bin/sh
# Create a persistent local self-signed code-signing certificate named
# "OpenSkydive Dev" in the user's Login Keychain so macOS preserves
# Accessibility, Screen Recording, and Microphone TCC grants across rebuilds.
set -eu

CERT_NAME="${OPENSKYDIVE_CERT_NAME:-OpenSkydive Dev}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null | grep -Fq "\"$CERT_NAME\""; then
  echo "==> Code-signing certificate \"$CERT_NAME\" already exists in Login Keychain."
  security find-identity -v -p codesigning "$KEYCHAIN" | grep -F "\"$CERT_NAME\""
  exit 0
fi

command -v openssl >/dev/null 2>&1 || {
  echo "error: openssl is required to generate \"$CERT_NAME\"." >&2
  exit 1
}

TMPDIR_CERT="$(mktemp -d "${TMPDIR:-/tmp}/openskydive-cert.XXXXXX")"
trap 'rm -rf "$TMPDIR_CERT"' EXIT INT TERM

CFG="$TMPDIR_CERT/cert.cnf"
KEY="$TMPDIR_CERT/dev.key"
CRT="$TMPDIR_CERT/dev.crt"
P12="$TMPDIR_CERT/dev.p12"
PASS="$(openssl rand -hex 16)"

cat > "$CFG" <<EOF
[req]
distinguished_name = dn
prompt = no
x509_extensions = codesign_ext

[dn]
CN = $CERT_NAME

[codesign_ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

echo "==> Generating self-signed code-signing certificate \"$CERT_NAME\" (valid 10 years)"
openssl req -x509 -newkey rsa:2048 -nodes \
  -keyout "$KEY" -out "$CRT" \
  -days 3650 -config "$CFG" 2>/dev/null

# OpenSSL 3+/4+ uses modern PKCS#12 ciphers that macOS security(1) may reject
# without -legacy; try -legacy first and fall back to default.
if ! openssl pkcs12 -export -legacy -out "$P12" -inkey "$KEY" -in "$CRT" -passout "pass:$PASS" 2>/dev/null; then
  openssl pkcs12 -export -out "$P12" -inkey "$KEY" -in "$CRT" -passout "pass:$PASS" 2>/dev/null
fi

echo "==> Importing \"$CERT_NAME\" into $KEYCHAIN"
if ! security import "$P12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign -T /usr/bin/security >/dev/null 2>&1; then
  echo "warning: could not import certificate into Login Keychain (keychain may be locked or non-interactive)." >&2
  echo "Run in an interactive Terminal:" >&2
  echo "  security unlock-keychain \"$KEYCHAIN\" && make sign-cert" >&2
  exit 1
fi

echo "==> Marking \"$CERT_NAME\" trusted for Code Signing (macOS may prompt for your login password)"
if ! security add-trusted-cert -p codeSign -k "$KEYCHAIN" "$CRT" >/dev/null 2>&1; then
  echo "warning: certificate was imported into Login Keychain, but non-interactive trust setup was blocked." >&2
  echo "Finish trusting it once via Keychain Access:" >&2
  echo "  1. Open Keychain Access -> login -> Certificates -> \"$CERT_NAME\"" >&2
  echo "  2. Double-click -> Trust -> Code Signing -> Always Trust" >&2
  echo "  Or run in an interactive Terminal:" >&2
  echo "  security find-certificate -c \"$CERT_NAME\" -p \"$KEYCHAIN\" > /tmp/openskydive-dev.pem && security add-trusted-cert -p codeSign -k \"$KEYCHAIN\" /tmp/openskydive-dev.pem && rm -f /tmp/openskydive-dev.pem" >&2
  exit 0
fi

if security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null | grep -Fq "\"$CERT_NAME\""; then
  echo "==> Ready: \"$CERT_NAME\" is installed and trusted for code signing."
  security find-identity -v -p codesigning "$KEYCHAIN" | grep -F "\"$CERT_NAME\""
else
  echo "warning: \"$CERT_NAME\" imported, but not yet listed as a valid codesigning identity." >&2
  echo "Check Keychain Access -> login -> Certificates -> \"$CERT_NAME\" -> Trust -> Code Signing -> Always Trust." >&2
fi
