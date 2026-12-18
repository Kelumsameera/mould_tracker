#!/usr/bin/env bash
# Creates the LAN HTTPS certificates on the server (run as root).
#   make-lan-certs.sh <hostname> <lan-ip>
# - CA (10 years): created once in $CA_DIR and reused. Its private key never leaves
#   the server; renewing the server certificate with the same CA keeps device trust.
# - Server certificate (825 days, Apple's limit for private CAs) in $TLS_DIR.
# - Public files for devices (crt, cer, iOS profile) in $LAN_PUBLIC_DIR.
# Re-run before the server certificate expires, then: docker compose restart proxy
set -Eeuo pipefail
HOST="${1:?usage: make-lan-certs.sh <hostname> <lan-ip>}"
IP="${2:?usage: make-lan-certs.sh <hostname> <lan-ip>}"
CA_DIR="${CA_DIR:-/opt/tool-tracker/ca}"
TLS_DIR="${TLS_DIR:-/opt/tool-tracker/tls}"
PUB="${LAN_PUBLIC_DIR:-/opt/tool-tracker/lan-certificates}"
CA_NAME="${CA_NAME:-Tool Tracker LAN Root CA 2026}"

umask 077
mkdir -p "$CA_DIR" "$TLS_DIR"
if [ ! -s "$CA_DIR/ca.key" ]; then
  openssl req -x509 -newkey rsa:3072 -sha256 -days 3650 -nodes \
    -keyout "$CA_DIR/ca.key" -out "$CA_DIR/ca.crt" \
    -subj "/CN=$CA_NAME/O=Tool Tracker LAN" \
    -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
    -addext "keyUsage=critical,keyCertSign,cRLSign" \
    -addext "subjectKeyIdentifier=hash"
  echo "created CA $CA_DIR/ca.crt"
fi

cat > "$TLS_DIR/server.ext" <<EOF
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=DNS:$HOST,IP:$IP
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid
EOF
openssl req -newkey rsa:2048 -nodes -keyout "$TLS_DIR/server.key.new" -out "$TLS_DIR/server.csr" -subj "/CN=$HOST"
openssl x509 -req -in "$TLS_DIR/server.csr" -CA "$CA_DIR/ca.crt" -CAkey "$CA_DIR/ca.key" -CAcreateserial \
  -days 825 -sha256 -extfile "$TLS_DIR/server.ext" -out "$TLS_DIR/server.crt.new"
cat "$TLS_DIR/server.crt.new" "$CA_DIR/ca.crt" > "$TLS_DIR/server.crt"   # full chain
mv "$TLS_DIR/server.key.new" "$TLS_DIR/server.key"
rm -f "$TLS_DIR/server.crt.new" "$TLS_DIR/server.csr" "$TLS_DIR/server.ext"
openssl verify -CAfile "$CA_DIR/ca.crt" "$TLS_DIR/server.crt"

umask 022
mkdir -p "$PUB/downloads"
install -m 644 "$CA_DIR/ca.crt" "$PUB/tool-tracker-root-ca.crt"
openssl x509 -in "$CA_DIR/ca.crt" -outform der -out "$PUB/tool-tracker-root-ca.cer"
b64="$(openssl x509 -in "$CA_DIR/ca.crt" -outform der | base64 -w 52 | sed 's/^/\t\t\t/')"
cat > "$PUB/tool-tracker-lan.mobileconfig" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>PayloadContent</key>
	<array>
		<dict>
			<key>PayloadContent</key>
			<data>
$b64
			</data>
			<key>PayloadDisplayName</key>
			<string>$CA_NAME</string>
			<key>PayloadIdentifier</key>
			<string>local.tooltracker.lan.root</string>
			<key>PayloadType</key>
			<string>com.apple.security.root</string>
			<key>PayloadUUID</key>
			<string>$(cat /proc/sys/kernel/random/uuid | tr a-z A-Z)</string>
			<key>PayloadVersion</key>
			<integer>1</integer>
		</dict>
	</array>
	<key>PayloadDescription</key>
	<string>Trust the Tool Tracker local server certificate. Enable full trust in Certificate Trust Settings after installation.</string>
	<key>PayloadDisplayName</key>
	<string>Tool Tracker LAN HTTPS</string>
	<key>PayloadIdentifier</key>
	<string>local.tooltracker.lan</string>
	<key>PayloadType</key>
	<string>Configuration</string>
	<key>PayloadUUID</key>
	<string>$(cat /proc/sys/kernel/random/uuid | tr a-z A-Z)</string>
	<key>PayloadVersion</key>
	<integer>1</integer>
</dict>
</plist>
EOF
echo "CA SHA-256: $(openssl x509 -in "$CA_DIR/ca.crt" -noout -fingerprint -sha256 | cut -d= -f2)"
echo "server certificate valid until: $(openssl x509 -in "$TLS_DIR/server.crt" -noout -enddate | cut -d= -f2)"
