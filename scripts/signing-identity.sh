# Sourced by install-local.sh. Sets SIGNING_HASH and SIGNING_KEYCHAIN.
# Creates, once, a self-signed code signing certificate in its own keychain. The certificate isn't trusted for
# anything and never leaves this Mac; it only gives Agenda an identity that stays the same between builds.
SIGNING_DIR="$HOME/.config/agenda-signing"
SIGNING_KEYCHAIN="$SIGNING_DIR/agenda.keychain-db"
SIGNING_NAME="Agenda Local Signing"

if [[ ! -f "$SIGNING_KEYCHAIN" ]]; then
  (
    umask 077
    mkdir -p "$SIGNING_DIR"
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    /usr/bin/openssl rand -hex 24 > "$SIGNING_DIR/password"
    password=$(<"$SIGNING_DIR/password")
    cat > "$work/cert.conf" <<CONF
[req]
distinguished_name = name
x509_extensions = ext
prompt = no
[name]
CN = $SIGNING_NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONF
    # The system openssl writes the older .p12 format that `security` can read.
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$work/cert.conf" \
      -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
    /usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -out "$work/id.p12" -passout "pass:$password"
    security create-keychain -p "$password" "$work/new.keychain-db"
    security import "$work/id.p12" -k "$work/new.keychain-db" -P "$password" -T /usr/bin/codesign >/dev/null
    security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$work/new.keychain-db" >/dev/null
    security lock-keychain "$work/new.keychain-db"
    mv "$work/new.keychain-db" "$SIGNING_KEYCHAIN"
  )
fi

security unlock-keychain -p "$(<"$SIGNING_DIR/password")" "$SIGNING_KEYCHAIN"
SIGNING_HASH=$(security find-certificate -c "$SIGNING_NAME" -Z "$SIGNING_KEYCHAIN" | awk '/SHA-1/ {print $NF}')
[[ -n "$SIGNING_HASH" ]] || { echo "No signing certificate in $SIGNING_KEYCHAIN"; exit 1; }
