#!/bin/sh

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Writes one or more extensions into a target's index directory: each
# NAME.tcz's pointer and small files. tools/scan.sh calls it for every
# extension it found in a trusted release, with the URLs it checked;
# "make client" calls it for tcz-pointer-fetch.tcz, kept in the index itself.
#
#   tools/add-extension.sh [--url URL]... [--dir DIR URL_PREFIX]
#                          [--inline] [--sign KEY] [--target NAME]
#                          [--source-url URL] [--no-dbs]
#                          SITE_TCZ_DIR SOURCE_DIR NAME.tcz...
#
# SOURCE_DIR holds NAME.tcz and, ideally, NAME.tcz.info, .list,
# .dep, .md5.txt: what a tcz-kit release holds. SITE_TCZ_DIR is the
# index directory tce-load reads, site/TARGET/17.x/x86/tcz.
#
#   --url URL    a URL that serves NAME.tcz, in the order tcz-pointer-fetch
#                tries them (one NAME.tcz per call when given)
#   --dir DIR URL_PREFIX   copy NAME.tcz into DIR, which a web server
#                serves at URL_PREFIX (any web server can be a host);
#                several --dir, in the order their URLs are listed
#   --inline     also keep NAME.tcz in the index, listed last (a
#                relative URL), for a mirror that serves files itself.
#   --sign KEY   sign the pointer with this Ed25519 key, the mirror's
#   --target NAME      the pointers' target (tinycore when not given)
#   --source-url URL   the release page, for the pointers' source line
#   --no-dbs     don't rebuild the index files (the caller will, once)
#
# For each NAME.tcz, in SITE_TCZ_DIR:
#   NAME.tcz.pointer  target, size, sha256, source, the URLs
#   NAME.tcz.md5.txt  for tce-load (it still checks it)
#   NAME.tcz.info, .list, .dep   copied (.list made if missing)
# then tools/update-dbs.sh rebuilds the index files.
#
# A copy made with --dir is named NAME-SHA256PREFIX.tcz: a new build
# gets a new name instead of replacing the old file, so the old
# pointer keeps working until the new one is published.
##################################################################

set -eu

TOOLS=$(cd "$(dirname "$0")" && pwd)

die()
{
  echo "add-extension.sh: $*" >&2
  exit 1
}

usage()
{
  die "usage: tools/add-extension.sh [--url URL]... [--dir DIR URL_PREFIX] [--inline]
       [--sign KEY] [--target NAME] [--source-url URL] [--no-dbs]
       SITE_TCZ_DIR SOURCE_DIR NAME.tcz..."
}

# The copy's name: letters, digits, . _ - only (what every host
# accepts), then 16 hex digits of the sha256.
asset_name()
{
  stem=$(printf '%s' "${1%.tcz}" | tr -c 'A-Za-z0-9._-' '_')
  echo "$stem-$(echo "$2" | cut -c 1-16).tcz"
}

add_one()
{
  name=$1
  src=$source/$name
  [ -f "$src" ] || die "$src doesn't exist."
  if [ -f "$src.md5.txt" ]; then
    (cd "$source" && md5sum -c --status "$name.md5.txt") \
      || die "$src doesn't match $src.md5.txt."
  fi
  sha256=$(sha256sum "$src" | cut -d ' ' -f 1)
  asset=$(asset_name "$name" "$sha256")

  urls=$given_urls
  # DIR URL_PREFIX pairs, without spaces.
  # shellcheck disable=SC2086
  set -- $dirs
  while [ $# -ge 2 ]; do
    urls="$urls
$("$TOOLS/upload-dir.sh" "$1" "$2" "$src" "$asset")"
    shift 2
  done
  if [ -n "$inline" ]; then
    cp "$src" "$site/$name"
    urls="$urls
$name"
  else
    rm -f "$site/$name"
  fi
  # shellcheck disable=SC2086
  set -- $urls
  [ $# -gt 0 ] || die "$name: no --url, --dir or --inline: the pointer would list no URL."

  # Written next to the old pointer, then renamed: if make-pointer.sh
  # fails (a bad key, say), the old pointer is still there, whole.
  "$TOOLS/make-pointer.sh" ${key:+--sign "$key"} --target "$target" \
    ${source_url:+--source-url "$source_url"} \
    "$src" "$name" "$@" > "$site/$name.pointer.new"
  mv -f "$site/$name.pointer.new" "$site/$name.pointer"
  # tce-load still runs md5sum -c on the downloaded file.
  echo "$(md5sum "$src" | cut -d ' ' -f 1)  $name" > "$site/$name.md5.txt"

  if [ -f "$src.info" ]; then
    cp "$src.info" "$site/$name.info"
  else
    echo "add-extension.sh: $name: no $name.info in $source (tce-ab will show nothing)" >&2
  fi
  if [ -f "$src.list" ]; then
    cp "$src.list" "$site/$name.list"
  else
    unsquashfs -lc "$src" | sed -n 's|^squashfs-root/|/|p' > "$site/$name.list"
  fi
  if [ -f "$src.dep" ]; then
    cp "$src.dep" "$site/$name.dep"
  else
    rm -f "$site/$name.dep"
  fi
  # A .zsync describes a .tcz at a URL next to it on the mirror, which
  # a pointer-backed extension doesn't have.
  rm -f "$site/$name.zsync"
  echo "add-extension.sh: $name -> $site/$name.pointer ($# URL(s))"
}

main()
{
  given_urls=
  dirs=
  inline=
  key=
  target=tinycore
  source_url=
  dbs=1
  while [ $# -gt 0 ]; do
    case $1 in
      --url) [ $# -ge 2 ] || usage; given_urls="$given_urls
$2"; shift 2 ;;
      --dir) [ $# -ge 3 ] || usage; dirs="$dirs $2 $3"; shift 3 ;;
      --inline) inline=1; shift ;;
      --sign) [ $# -ge 2 ] || usage; key=$2; shift 2 ;;
      --target) [ $# -ge 2 ] || usage; target=$2; shift 2 ;;
      --source-url) [ $# -ge 2 ] || usage; source_url=$2; shift 2 ;;
      --no-dbs) dbs=; shift ;;
      --*) usage ;;
      *) break ;;
    esac
  done
  [ $# -ge 3 ] || usage
  site=$1
  source=$2
  shift 2
  if [ -n "$given_urls" ] && [ $# -gt 1 ]; then
    die "--url names where one NAME.tcz is: give one NAME.tcz with it"
  fi
  mkdir -p "$site"
  for name in "$@"; do
    case $name in
      *.tcz) add_one "$name" ;;
      *) die "not a .tcz name: $name" ;;
    esac
  done
  [ -z "$dbs" ] || "$TOOLS/update-dbs.sh" "$site"
}

main "$@"
