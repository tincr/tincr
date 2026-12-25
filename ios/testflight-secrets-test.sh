#!/usr/bin/env bash
# Runs testflight-secrets.sh with made-up values and a gh that only writes down
# what it gets.
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/testflight-secrets.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

mkdir bin stored
cat >bin/gh <<EOF
#!$BASH
echo "\$*" >>"$work/args"
cat >"$work/stored/\$3"
EOF
chmod +x bin/gh
export PATH=$work/bin:$PATH
[ "$(command -v gh)" = "$work/bin/gh" ]

certificate() { # NAME
  openssl req -x509 -key files/tincr.key -subj "/CN=$1: Test (ABCDE12345)" -outform DER -out files/distribution.cer
}
profile() { echo "0<string>ABCDE12345.org.example.$1</string><string>packet-tunnel-provider</string>"; }
mkdir files
openssl genrsa -out files/tincr.key 2048 2>/dev/null
certificate "Apple Distribution"
profile tincr >files/app.mobileprovision
profile tincr.tunnel >files/tunnel.mobileprovision
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out files/AuthKey_ABC1234567.p8 2>/dev/null
cp -r files good

"$script" files >output 2>&1
[ "$(cd stored && echo *)" = "API_KEY API_KEY_ID APP_PROFILE P12 P12_PASSWORD TUNNEL_PROFILE" ]
base64 -d stored/P12 | openssl pkcs12 -nodes -passin file:stored/P12_PASSWORD -out opened.pem
openssl pkey -in opened.pem | cmp - files/tincr.key
openssl x509 -in opened.pem -outform DER | cmp - files/distribution.cer
cmp stored/API_KEY files/AuthKey_ABC1234567.p8
[ "$(<stored/API_KEY_ID)" = ABC1234567 ]
base64 -d stored/APP_PROFILE | cmp - files/app.mobileprovision
base64 -d stored/TUNNEL_PROFILE | cmp - files/tunnel.mobileprovision
sort -u args | grep -vxE 'secret set [A-Z0-9_]+ --env testflight --repo tincr/tincr' && exit 1
[ ! -s output ]

rm args
refuses() { # MESSAGE
  if "$script" files >output 2>&1; then exit 1; fi
  grep -qF "$1" output
  [ ! -e args ]
  rm -r files
  cp -r good files
}
rm files/app.mobileprovision
refuses "app.mobileprovision is missing"
certificate "Apple Development"
refuses "not of the type Apple Distribution"
openssl genrsa -out files/tincr.key 2048 2>/dev/null
refuses "made for another key"
cp good/app.mobileprovision files/tunnel.mobileprovision
refuses "are swapped"
rm files/*.p8
refuses "must be one API key"
echo passed
