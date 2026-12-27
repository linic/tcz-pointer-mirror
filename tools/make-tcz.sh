#!/bin/sh

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Packs a directory into a Tiny Core extension, with the files that
# travel with it:
#
#   OUT_DIR/NAME.tcz          squashfs image of ROOT_DIR
#   OUT_DIR/NAME.tcz.info     from INFO_TEMPLATE and CHANGELOG
#   OUT_DIR/NAME.tcz.list     every file it installs
#   OUT_DIR/NAME.tcz.md5.txt  what tce-load checks
#   OUT_DIR/NAME.tcz.dep      a copy of DEP_FILE, if given
#
# ROOT_DIR holds the files where they go under /, for example
# ROOT_DIR/usr/local/bin/tcz-pointer-fetch. This repository uses it for
# tcz-pointer-fetch.tcz (make client) and the tests use it for their sample
# extensions. The rules are Tiny Core's, as in linic/tcl-core-protoc:
#
#   - gzip, 4 KiB blocks, no xattrs: what submitqc expects;
#   - everything owned by root, directories and executables 755,
#     other files 644; usr/local/tce.installed is root:staff 775, like
#     in the official extensions;
#   - every timestamp is the date of the newest CHANGELOG line, so
#     building twice gives the same file and the same md5 (tce-update
#     compares md5s: a rebuild must not look like an update).
#
# INFO_TEMPLATE may use @TITLE@ @VERSION@ @SIZE@, and a line that is
# exactly @CHANGELOG@, which becomes the Change-log and Current fields.
# CHANGELOG has one line per release, newest last, each starting with
# a YYYY/MM/DD date and ending with the version.
#
# Runs on the publisher's machine (Debian: squashfs-tools).
#
# usage: tools/make-tcz.sh ROOT_DIR OUT_DIR NAME.tcz VERSION INFO_TEMPLATE CHANGELOG [DEP_FILE]
##################################################################

set -eu

die()
{
  echo "make-tcz.sh: $*" >&2
  exit 1
}

render_info()
{
  awk -v title="$1" -v version="$2" -v size="$3" -v changelog="$changelog" '
    $0 == "@CHANGELOG@" {
      label = "Change-log:     "
      while ((getline line < changelog) > 0) {
        if (line == "") continue
        print label line
        label = "                "
        newest = line
      }
      close(changelog)
      print "Current:        " newest
      next
    }
    {
      gsub(/@TITLE@/, title)
      gsub(/@VERSION@/, version)
      gsub(/@SIZE@/, size)
      print
    }
  ' "$template"
}

main()
{
  [ $# -eq 6 ] || [ $# -eq 7 ] \
    || die "usage: tools/make-tcz.sh ROOT_DIR OUT_DIR NAME.tcz VERSION INFO_TEMPLATE CHANGELOG [DEP_FILE]"
  root=$1
  out_dir=$2
  name=$3
  version=$4
  template=$5
  changelog=$6
  dep=${7:-}
  case $name in
    *.tcz) ;;
    *) die "NAME must end with .tcz: $name" ;;
  esac
  [ -d "$root" ] || die "$root is not a directory."

  newest=$(grep -v '^$' "$changelog" | tail -n 1)
  [ "${newest##* }" = "$version" ] || die "the last line of $changelog
is about '${newest##* }', not $version. Add a line for $version."
  day=$(echo "$newest" | cut -d ' ' -f 1 | tr / -)
  epoch=$(date -u -d "$day 00:00:00" +%s)

  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  cp -R "$root/." "$work/root"
  # Permissions from scratch: 755 for directories and for files that
  # are executable in the source tree, 644 for everything else.
  find "$work/root" -type d -exec chmod 755 {} +
  find "$work/root" -type f -perm -u+x -exec chmod 755 {} +
  find "$work/root" -type f ! -perm -u+x -exec chmod 644 {} +

  # Ownership is decided here, not on disk: -all-root makes every
  # entry root:root without sudo; the pseudo definitions (-p) then
  # override that for usr/local/tce.installed (-pseudo-override).
  set -- -comp gzip -b 4096 -noappend -no-xattrs -all-root \
    -mkfs-time "$epoch" -all-time "$epoch" -no-progress -quiet
  if [ -d "$work/root/usr/local/tce.installed" ]; then
    set -- "$@" -pseudo-override -p "usr/local/tce.installed m 775 0 50"
    for script in "$work/root/usr/local/tce.installed"/*; do
      [ -f "$script" ] || continue
      set -- "$@" -p "usr/local/tce.installed/${script##*/} m 755 0 50"
    done
  fi
  mkdir -p "$out_dir"
  mksquashfs "$work/root" "$out_dir/$name" "$@"
  touch -d "@$epoch" "$out_dir/$name"

  # The same "du -h" figure submitqc compares the Size field with.
  size=$(du -h "$out_dir/$name" | cut -f 1)
  render_info "$name" "$version" "$size" > "$out_dir/$name.info"
  # unsquashfs prints squashfs-root/usr/...; Tiny Core lists /usr/...
  unsquashfs -lc "$out_dir/$name" | sed -n 's|^squashfs-root/|/|p' > "$out_dir/$name.list"
  # "md5sum NAME", not a path: tce-load runs md5sum -c in the download
  # directory.
  (cd "$out_dir" && md5sum "$name" > "$name.md5.txt")
  if [ -n "$dep" ]; then
    cp "$dep" "$out_dir/$name.dep"
  else
    rm -f "$out_dir/$name.dep"
  fi
  echo "make-tcz.sh: $out_dir/$name ($(wc -c < "$out_dir/$name") bytes)"
}

main "$@"
