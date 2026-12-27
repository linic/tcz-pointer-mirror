#!/bin/sh

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Rebuilds the index files Tiny Core's tools download from a mirror,
# from the extensions in SITE_TCZ_DIR (each NAME.tcz.md5.txt is one
# extension, whether its .tcz is a pointer or a real file):
#
#   info.lst         every extension, one per line (Apps browser)
#   md5.db.gz        every NAME.tcz.md5.txt (tce-update)
#   sizelist.gz      "NAME.tcz SIZE" (tce-size)
#   tags.db.gz       "NAME.tcz<TAB>tags" from each .info (search.sh)
#   dep.db.gz        each .dep, as "NAME.tcz", its deps, a blank line
#   provides.db.gz   each .list, the same way (provides.sh)
#   NAME.tcz.tree    the dependency tree (tce-ab, tce-size)
#
# The formats are those of repo.tinycorelinux.net. With tcz-pointer-fetch
# and the official mirror as fallback, tce-update, search.sh,
# tce-size, provides.sh and depends-on.sh merge md5.db.gz, tags.db.gz,
# sizelist.gz, provides.db.gz and dep.db.gz with the official ones,
# so these only need your extensions.
#
# Everything is sorted (LC_ALL=C) and gzip -n stores no time stamp:
# the same extensions always give the same bytes, so git only shows
# a change when something really changed.
#
# usage: tools/update-dbs.sh SITE_TCZ_DIR
##################################################################

set -eu
export LC_ALL=C

die()
{
  echo "update-dbs.sh: $*" >&2
  exit 1
}

# The extensions, sorted, one per line.
extensions()
{
  for md5 in *.tcz.md5.txt; do
    [ -f "$md5" ] && echo "${md5%.md5.txt}"
  done | sort
}

size_of()
{
  if [ -f "$1.pointer" ]; then
    sed -n 's/^size //p' "$1.pointer"
  elif [ -f "$1" ]; then
    wc -c < "$1" | tr -d ' '
  else
    echo 0
  fi
}

# tree NAME INDENT SEEN: prints NAME, then its dependencies indented
# by three more spaces, like the official .tree files. Dependencies
# that aren't in this index (official extensions, found through the
# fallback mirror) are printed without their own dependencies.
tree()
{
  printf '%s%s\n' "$2" "$1"
  [ -f "$1.dep" ] || return 0
  case " $3 " in
    *" $1 "*) return 0 ;;   # a dependency loop: stop
  esac
  sed 's/[[:space:]]//g; /^$/d' "$1.dep" | while read -r dep; do
    case $dep in
      *.tcz) ;;
      *) dep=$dep.tcz ;;
    esac
    tree "$dep" "$2   " "$3 $1"
  done
}

main()
{
  [ $# -eq 1 ] || die "usage: tools/update-dbs.sh SITE_TCZ_DIR"
  cd "$1"
  list=$(extensions)

  echo "$list" | sed '/^$/d' > info.lst

  for name in $list; do cat "$name.md5.txt"; done | gzip -n > md5.db.gz

  for name in $list; do echo "$name $(size_of "$name")"; done | gzip -n > sizelist.gz

  for name in $list; do
    tags=$(sed -n 's/^Tags:[[:space:]]*//p' "$name.info" 2> /dev/null | head -n 1)
    printf '%s\t%s\n' "$name" "$tags"
  done | gzip -n > tags.db.gz

  for name in $list; do
    echo "$name"
    [ -f "$name.dep" ] && sed '/^[[:space:]]*$/d' "$name.dep"
    echo
  done | gzip -n > dep.db.gz

  for name in $list; do
    echo "$name"
    [ -f "$name.list" ] && cat "$name.list"
    echo
  done | gzip -n > provides.db.gz

  for name in $list; do
    tree "$name" "" "" > "$name.tree"
    echo >> "$name.tree"
  done

  echo "update-dbs.sh: $(echo "$list" | grep -c .) extension(s) in $1"
}

main "$@"
