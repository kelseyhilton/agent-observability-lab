#!/bin/sh
set -eu
umask 077
out="${CERT_DIR:-/certs}"
mkdir -p "$out"

# For a normal Compose run, Alpine obtains OpenSSL. A local test can use
# the already installed openssl binary by overriding CERT_DIR.
if ! command -v openssl >/dev/null 2>&1; then
  apk add --no-cache openssl
fi

verify_existing() {
  openssl verify -CAfile "$out/root.crt" -purpose sslserver -verify_ip 127.0.0.1 "$out/server.crt"
  openssl x509 -in "$out/server.crt" -checkend 86400 -noout
  openssl x509 -in "$out/root.crt" -checkend 86400 -noout
  certpub=$(openssl x509 -in "$out/server.crt" -pubkey -noout)
  keypub=$(openssl pkey -in "$out/server.key" -pubout)
  [ "$certpub" = "$keypub" ]
}

if [ -f "$out/root.crt" ] && [ -f "$out/server.crt" ] && [ -f "$out/server.key" ]; then
  if verify_existing; then
    echo "Existing valid lab certificates retained."
    exit 0
  fi
  echo "Existing certificates failed verification or are expiring. Stop the lab and move the three certificate files aside before regenerating." >&2
  exit 1
fi

for f in root.crt server.crt server.key; do
  if [ -e "$out/$f" ]; then
    echo "Incomplete certificate set. Stop the lab and move existing certificate files aside before regenerating." >&2
    exit 1
  fi
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM

# The private CA key lives only in the helper's temporary storage.
openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 14 \
  -keyout "$work/ca.key" -out "$work/root.crt" \
  -subj "/CN=Adjust Accordingly local OTLP CA" \
  -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
  -addext "keyUsage=critical,keyCertSign,cRLSign"

openssl req -newkey rsa:2048 -nodes -sha256 \
  -keyout "$work/server.key" -out "$work/server.csr" \
  -subj "/CN=localhost"

cat > "$work/server.ext" <<'EXT'
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=DNS:localhost,IP:127.0.0.1
EXT
openssl x509 -req -in "$work/server.csr" -CA "$work/root.crt" \
  -CAkey "$work/ca.key" -CAcreateserial -out "$work/server.crt" \
  -days 14 -sha256 -extfile "$work/server.ext"

openssl verify -CAfile "$work/root.crt" -purpose sslserver -verify_ip 127.0.0.1 "$work/server.crt"
cp "$work/root.crt" "$work/server.crt" "$work/server.key" "$out/"
chmod 644 "$out/root.crt" "$out/server.crt"
chmod 600 "$out/server.key"
echo "Created fourteen-day development certificates. Trust certs/root.crt only in Copilot's OTLP exporter."
