#!/bin/sh

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# "Uploads" FILE as ASSET by copying it into DIR, and prints
# URL_PREFIX/ASSET. For any static web server whose files you manage
# yourself (rsync DIR to it afterwards), and for the tests, whose
# fake GitHub serves a directory.
#
# usage: tools/upload-dir.sh DIR URL_PREFIX FILE ASSET
##################################################################

set -eu

[ $# -eq 4 ] || { echo "usage: tools/upload-dir.sh DIR URL_PREFIX FILE ASSET" >&2; exit 1; }
mkdir -p "$1"
cp "$3" "$1/$4"
echo "${2%/}/$4"
