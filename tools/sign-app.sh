#!/bin/bash
# Adapted from MiniSkydive app/scripts/bundle.sh (Apache-2.0).
# Sign local development builds with the same leaf across rebuilds, without
# adding a trust anchor or a private key to the user's login keychain.
set -euo pipefail
umask 077
app=${1:?missing app}
identifier=io.github.xxwtiancai.DeepDive
identity=${DEEPDIVE_SIGN_ID:-}
if [[ -n "$identity" ]]; then
  /usr/bin/codesign --force --sign "$identity" --identifier "$identifier" "$app"
else
  dir="$HOME/Library/Developer/DeepDive/Signing"
  mkdir -p "$dir"
  if [[ -L "$dir" || ! -O "$dir" ]]; then
    echo 'Local signing directory must be owned by the current user.' >&2
    exit 1
  fi
  chmod 700 "$dir"
  temp=$(mktemp -d "$dir/build.XXXXXXXX")
  keychain="$temp/build.keychain-db"
  cleanup() {
    if [[ -f "$keychain" ]]; then
      /usr/bin/security delete-keychain "$keychain"
    fi
    rm -rf "$temp"
  }
  trap cleanup EXIT
  pem="$dir/development.pem"
  if [[ ! -e "$pem" ]]; then
    # Install the pair atomically. Concurrent first builds must not rotate it.
    /usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -days 3650 -sha256 \
      -subj '/CN=DeepDive Local Development' -addext 'basicConstraints=critical,CA:FALSE' \
      -addext 'keyUsage=critical,digitalSignature' -addext 'extendedKeyUsage=critical,codeSigning' \
      -keyout "$temp/key" -out "$temp/cert"
    cat "$temp/cert" "$temp/key" > "$temp/new.pem"
    ln "$temp/new.pem" "$pem" || test -f "$pem"
  fi
  if [[ -L "$pem" || ! -O "$pem" || ! -f "$pem" ]]; then
    echo 'Invalid local signing identity.' >&2
    exit 1
  fi
  chmod 600 "$pem"
  /usr/bin/openssl x509 -in "$pem" -noout -checkend 0 >/dev/null
  # Use a private, short-lived keychain solely for codesign. Never change
  # certificate trust or the user's default keychain.
  password=$(/usr/bin/openssl rand -hex 32)
  /usr/bin/openssl pkcs12 -export -in "$pem" -inkey "$pem" -out "$temp/identity.p12" \
    -passout fd:3 3<<<"$password"
  /usr/bin/security create-keychain -p "$password" "$keychain"
  /usr/bin/security import "$temp/identity.p12" -k "$keychain" -P "$password" -T /usr/bin/codesign >/dev/null
  /usr/bin/security set-key-partition-list -S apple-tool: -s -k "$password" "$keychain" >/dev/null
  unset password
  /usr/bin/codesign --force --timestamp=none --keychain "$keychain" --identifier "$identifier" \
    --sign 'DeepDive Local Development' "$app"
  requirement=$(/usr/bin/codesign -d -r- "$app" 2>&1)
  if [[ "$requirement" != *"identifier \"$identifier\" and certificate leaf ="* ]]; then
    echo 'Unexpected local signing requirement. Refusing to replace the app.' >&2
    exit 1
  fi
fi
/usr/bin/codesign --verify --strict "$app"
