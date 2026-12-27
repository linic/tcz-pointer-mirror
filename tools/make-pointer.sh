#!/bin/sh

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Prints the pointer file for FILE, published as NAME, downloadable
# from each URL (tried in this order by tcz-pointer-fetch):
#
#   version tcz-pointer/1
#   name protoc.tcz
#   target tinycore
#   size 9150464
#   sha256 ...
#   source https://gitlab.com/.../-/releases/1.0.0
#   url https://gitlab.com/...
#   url https://github.com/...
#
# --target NAME: what the file needs to run, the libraries and the
# lowest CPU (docs/POINTER-FORMAT.md, "Targets"). tinycore when not
# given: official Tiny Core's libraries and CPU level.
# --source-url URL: the release page the file was published in, so a
# reader can find its sources and build method. Left out when not
# given.
#
# One hash, sha256: it's what tcz-pointer-fetch needs (one strong hash), and
# each extra hash would be one more pass over the file on every
# machine that installs it. tce-load's own md5 check uses
# NAME.md5.txt, not the pointer.
#
# A URL without "scheme://" is relative to the pointer's directory on
# the mirror (for a .tcz kept in the index itself).
#
# With --sign KEY (an Ed25519 private key in PEM, see tools/keygen.sh),
# a last line "signature ed25519 BASE64" signs every byte above it.
#
# The format is described in docs/POINTER-FORMAT.md. This script is
# the reference writer; tcz-pointer-fetch is the reference reader.
#
# usage: tools/make-pointer.sh [--sign KEY] [--target NAME] [--source-url URL]
#          FILE NAME URL...
##################################################################

set -eu

die()
{
  echo "make-pointer.sh: $*" >&2
  exit 1
}

hash_of()
{
  "$1" "$2" | cut -d ' ' -f 1
}

main()
{
  key=
  target=tinycore
  source=
  while [ $# -gt 0 ]; do
    case $1 in
      --sign|--target|--source-url)
        [ $# -ge 2 ] || die "$1 needs a value."
        case $1 in
          --sign) key=$2 ;;
          --target) target=$2 ;;
          --source-url) source=$2 ;;
        esac
        shift 2
        ;;
      *) break ;;
    esac
  done
  [ $# -ge 3 ] || die "usage: tools/make-pointer.sh [--sign KEY] [--target NAME] [--source-url URL] FILE NAME URL..."
  file=$1
  name=$2
  shift 2
  [ -f "$file" ] || die "$file doesn't exist."
  case $name in
    */*|'') die "NAME is a file name, not a path: $name" ;;
  esac
  # Letters, digits, . _ - only, starting with a letter or a digit:
  # a target becomes a directory name on the mirror.
  case $target in
    ''|[!a-z0-9]*|*[!a-z0-9._-]*) die "a target is lowercase letters, digits, '.', '_' and '-': '$target'" ;;
  esac
  case $source in
    ''|https://*) ;;
    *) die "--source-url is an https URL: '$source'" ;;
  esac
  case $source in
    *' '*) die "a source URL can't contain spaces: '$source'" ;;
  esac

  body=$(mktemp)
  trap 'rm -f "$body" "$body.sig"' EXIT
  {
    echo "version tcz-pointer/1"
    echo "name $name"
    echo "target $target"
    echo "size $(wc -c < "$file" | tr -d ' ')"
    echo "sha256 $(hash_of sha256sum "$file")"
    [ -z "$source" ] || echo "source $source"
    for url in "$@"; do
      case $url in
        *' '*|'') die "a URL can't be empty or contain spaces: '$url'" ;;
      esac
      echo "url $url"
    done
  } > "$body"

  cat "$body"
  if [ -n "$key" ]; then
    # Ed25519 signs the message itself (-rawin), not a digest of it.
    openssl pkeyutl -sign -inkey "$key" -rawin -in "$body" -out "$body.sig"
    echo "signature ed25519 $(openssl base64 -A -in "$body.sig")"
  fi
}

main "$@"
