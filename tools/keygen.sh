#!/bin/sh

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Makes the mirror's Ed25519 key pair, which signs every pointer:
#
#   KEY        the private key, for make scan (MIRROR_KEY). Keep it
#              out of every repository and back it up: anyone who has
#              it can sign pointers that every machine trusts.
#   KEY.pub    the public key: pointer-mirrors-tcz's mirror.pub.pem,
#              which pointer-mirrors.tcz brings to each Tiny Core
#              machine.
#
# Ed25519 because a signature is 64 bytes, a public key fits on two
# lines, and the openssl.tcz that tcz-pointer-fetch already needs verifies it.
#
# usage: tools/keygen.sh KEY
##################################################################

set -eu

[ $# -eq 1 ] || { echo "usage: tools/keygen.sh KEY" >&2; exit 1; }
[ ! -e "$1" ] || { echo "keygen.sh: $1 already exists." >&2; exit 1; }
mkdir -p "$(dirname "$1")"
(umask 077 && openssl genpkey -algorithm ed25519 -out "$1")
openssl pkey -in "$1" -pubout -out "$1.pub"
echo "private key: $1 (keep it secret)"
echo "public key:  $1.pub"
cat "$1.pub"
