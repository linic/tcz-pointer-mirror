#!/bin/sh

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Checks every pointer in SITE_TCZ_DIR against what the hosts really
# serve: downloads each URL and compares the size, the sha256 and the
# md5 in NAME.tcz.md5.txt (what tce-load checks after the download). A
# pointer lists several hosts so that one can fail without users
# noticing; this is how you notice. The GitHub and GitLab CI files
# run it every day.
#
# Also checks that each pointer is well formed, names a target, is
# named after its file, and agrees with NAME.tcz.md5.txt when it
# carries an md5 line itself.
#
#   --quick   don't download: only check that each URL answers, with
#             the right Content-Length after redirects
#
# Relative URLs (a .tcz kept in the index) are checked as files in
# SITE_TCZ_DIR.
#
# Prints one line per URL, and exits with 1 if anything is wrong. A host
# that refuses because it was asked too much isn't wrong: it says so and
# waits (tools/ask.sh).
#
# usage: tools/verify-site.sh [--quick] SITE_TCZ_DIR
##################################################################

set -eu

# Three tries for each URL: a report shouldn't take long on a host
# that is down.
ASK_TRIES=${ASK_TRIES:-3}
# shellcheck source=tools/ask.sh
. "$(dirname "$0")/ask.sh"

quick=
if [ "${1:-}" = --quick ]; then
  quick=1
  shift
fi
[ $# -eq 1 ] || { echo "usage: tools/verify-site.sh [--quick] SITE_TCZ_DIR" >&2; exit 1; }
site=$1

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# sh doesn't run the EXIT trap when Ctrl-C ends it: exit does.
trap 'exit 130' INT TERM
bad=0
checked=0

fail()
{
  echo "FAIL $*"
  bad=$((bad + 1))
}

# check_file FILE SIZE SHA256 LABEL MD5 (MD5 empty: not checked)
check_file()
{
  size=$(wc -c < "$1" | tr -d ' ')
  if [ "$size" != "$2" ]; then
    fail "$4 (size $size, expected $2)"
  elif [ "$(sha256sum "$1" | cut -d ' ' -f 1)" != "$3" ]; then
    fail "$4 (sha256 mismatch)"
  elif [ -n "$5" ] && [ "$(md5sum "$1" | cut -d ' ' -f 1)" != "$5" ]; then
    fail "$4 (doesn't match the .md5.txt, tce-load would refuse it)"
  else
    echo "ok   $4"
  fi
}

for pointer in "$site"/*.tcz.pointer; do
  [ -f "$pointer" ] || continue
  checked=$((checked + 1))
  file=${pointer##*/}
  name=${file%.pointer}
  first=$(sed -n '1p' "$pointer")
  p_name=$(sed -n 's/^name //p' "$pointer")
  p_size=$(sed -n 's/^size //p' "$pointer")
  p_sha256=$(sed -n 's/^sha256 //p' "$pointer")
  p_target=$(sed -n 's/^target //p' "$pointer")
  p_md5=$(sed -n 's/^md5 //p' "$pointer")
  if [ "$first" != "version tcz-pointer/1" ] || [ "$p_name" != "$name" ] \
      || [ -z "$p_size" ] || [ -z "$p_sha256" ] || [ -z "$p_target" ]; then
    fail "$name: malformed pointer (version, name, target, size and sha256 are required)"
    continue
  fi
  want_md5=
  if [ ! -f "$site/$name.md5.txt" ]; then
    fail "$name: no $name.md5.txt, tce-load can't check the download"
  else
    want_md5=$(cut -d ' ' -f 1 "$site/$name.md5.txt")
    if [ -n "$p_md5" ] && [ "$want_md5" != "$p_md5" ]; then
      fail "$name: $name.md5.txt disagrees with the pointer"
    fi
  fi

  sed -n 's/^url //p' "$pointer" > "$tmp/urls"
  while read -r url; do
    case $url in
      *://*) ;;
      *)
        if [ -f "$site/$url" ]; then
          check_file "$site/$url" "$p_size" "$p_sha256" "$name $url (in the index)" "$want_md5"
        else
          fail "$name $url (in the index): missing"
        fi
        continue
        ;;
    esac
    # --location: after redirects, the last answer is the file's.
    # --head: its headers only.
    if ! ask "$tmp/blob" "$url" --location ${quick:+--head}; then
      fail "$name $url ($ask_error)"
    elif [ "$ask_code" != 200 ]; then
      fail "$name $url (the server answered $ask_code)"
    elif [ -z "$quick" ]; then
      check_file "$tmp/blob" "$p_size" "$p_sha256" "$name $url" "$want_md5"
    elif [ "$ask_length" != "$p_size" ]; then
      fail "$name $url (Content-Length ${ask_length:-missing}, expected $p_size)"
    else
      echo "ok   $name $url (Content-Length)"
    fi
  done < "$tmp/urls"
done

echo "verify-site.sh: $checked pointer(s), $bad problem(s)"
# No pointer at all is a wrong path or an empty index, not a pass.
[ "$checked" -gt 0 ] || { echo "verify-site.sh: no pointer in $site"; exit 1; }
[ "$bad" -eq 0 ]
