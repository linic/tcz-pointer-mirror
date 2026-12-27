#!/bin/sh

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Makes a throwaway certificate authority for the fake hosts:
#
#   ca.pem             the CA; the QEMU guest trusts it
#   server.pem/.key    for pages.test pages2.test github.test assets.test
#                      gitlab.test broken.test mirror.test
#   wrong.pem/.key     signed by the same CA but only for other.test:
#                      a valid certificate, for the wrong name. The
#                      QEMU test uses it to see whether busybox wget
#                      (through openssl s_client) checks host names.
#
# Nothing here is secret or reused: the tests make a new one each run.
#
# usage: tests/make-test-ca.sh OUT_DIR
##################################################################

set -eu

[ $# -eq 1 ] || { echo "usage: tests/make-test-ca.sh OUT_DIR" >&2; exit 1; }
out=$1
mkdir -p "$out"
cd "$out"

openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/CN=tcz-pointer-mirror test CA" \
  -keyout ca.key -out ca.pem 2> /dev/null

# leaf NAME SUBJECT_ALT_NAMES
leaf()
{
  openssl req -newkey rsa:2048 -nodes -subj "/CN=$1" -keyout "$1.key" -out "$1.csr" 2> /dev/null
  printf 'subjectAltName=%s\nextendedKeyUsage=serverAuth\n' "$2" > "$1.ext"
  openssl x509 -req -in "$1.csr" -CA ca.pem -CAkey ca.key -CAcreateserial -days 30 \
    -extfile "$1.ext" -out "$1.pem" 2> /dev/null
  rm -f "$1.csr" "$1.ext"
}

leaf server "DNS:pages.test,DNS:pages2.test,DNS:github.test,DNS:assets.test,DNS:gitlab.test,DNS:broken.test,DNS:mirror.test"
leaf wrong "DNS:other.test"
echo "make-test-ca.sh: CA and certificates in $out"
