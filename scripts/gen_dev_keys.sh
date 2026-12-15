#!/bin/bash
# SPDX-License-Identifier: MIT
# Generate the local development keys (gitignored, never committed).
# Existing private keys are reused; certificates are reissued.
set -e
K=$(cd "$(dirname "$0")/../keys/dev" && pwd)
cd $K
[ -f elp-dev.key ] || openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out elp-dev.key 2>/dev/null
openssl req -batch -new -x509 -days 3650 -key elp-dev.key -out elp-dev.crt -subj "/CN=elp FIT dev key (NOT SECRET)" 
mkdir -p ota
cd ota
[ -f ca.key.pem ] || openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out ca.key.pem 2>/dev/null
openssl req -batch -new -x509 -days 3650 -key ca.key.pem -out ca.cert.pem -subj "/CN=elp OTA dev CA (NOT SECRET)" -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign"
[ -f dev.key.pem ] || openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out dev.key.pem 2>/dev/null
openssl req -batch -new -key dev.key.pem -out dev.csr.pem -subj "/CN=elp OTA dev signer (NOT SECRET)"
printf "basicConstraints=CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=codeSigning\n" > ext.cnf
openssl x509 -req -in dev.csr.pem -CA ca.cert.pem -CAkey ca.key.pem -CAcreateserial -days 3650 -out dev.cert.pem -extfile ext.cnf 2>/dev/null
rm -f dev.csr.pem ext.cnf ca.cert.srl
openssl verify -CAfile ca.cert.pem dev.cert.pem
