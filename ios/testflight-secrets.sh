#!/usr/bin/env bash
# Stores what the TestFlight workflow needs in the environment "testflight" on
# GitHub. README.md says which files the directory needs.
set -euo pipefail

die() {
  echo "$1 Nothing was stored." >&2
  exit 1
}
[ $# = 1 ] || die "Usage: $0 DIRECTORY."
cd "$1"
for file in tincr.key distribution.cer app.mobileprovision tunnel.mobileprovision; do
  [ -f "$file" ] || die "$file is missing."
done
api_keys=(*Key_*.p8)
[ ${#api_keys[@]} = 1 ] && [ -f "${api_keys[0]}" ] || die "There must be one API key, like AuthKey_ABC1234567.p8."
key_id=${api_keys[0]##*Key_}
key_id=${key_id%.p8}
[[ $key_id =~ ^[A-Z0-9]+$ ]] || die "${api_keys[0]} has no key ID in its name."
openssl pkey -in "${api_keys[0]}" -noout 2>/dev/null || die "${api_keys[0]} is no private key."

subject=$(openssl x509 -in distribution.cer -noout -subject 2>/dev/null) || die "distribution.cer is no certificate."
[[ $subject == *"Apple Distribution"* ]] || die "distribution.cer is not of the type Apple Distribution."
[ "$(openssl x509 -in distribution.cer -noout -pubkey)" = "$(openssl pkey -in tincr.key -pubout)" ] ||
  die "distribution.cer was made for another key than tincr.key."

for profile in app.mobileprovision tunnel.mobileprovision; do
  grep -aq "packet-tunnel-provider" "$profile" || die "$profile has no Network Extensions."
done
is_tunnel() { grep -aq "\.tunnel</string>" "$1"; }
if is_tunnel app.mobileprovision || ! is_tunnel tunnel.mobileprovision; then
  die "app.mobileprovision and tunnel.mobileprovision are swapped."
fi

password=$(openssl rand -hex 16)
# macOS cannot import what OpenSSL 3 writes by default.
p12=$(openssl x509 -in distribution.cer |
  P12_PASSWORD=$password openssl pkcs12 -export -inkey tincr.key -passout env:P12_PASSWORD \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 | base64)

store() {
  gh secret set "$1" --env testflight --repo "${GH_REPO:-tincr/tincr}"
}
printf %s "$p12" | store P12
printf %s "$password" | store P12_PASSWORD
base64 <app.mobileprovision | store APP_PROFILE
base64 <tunnel.mobileprovision | store TUNNEL_PROFILE
printf %s "$key_id" | store API_KEY_ID
store API_KEY <"${api_keys[0]}"
