#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>
##################################################################
# make video: a video of a new user installing from the live mirror,
# build/video.mp4. Stock Tiny Core 17.x boots in QEMU on a Pentium II,
# and the commands are typed at tc's prompt on the first screen, a key
# at a time, as a person would:
#
#   1. tce-load -wi openssl ca-certificates lynx, from the official
#      mirror (the front page's step 1, and lynx)
#   2. lynx on the GitLab Pages copy, then on the GitHub Pages copy
#   3. lynx -dump of each copy into a file, and cmp of the two
#   4. sed and grep pick the commands out of the page, into
#      install.sh: the "From GitLab" way for both clients, then the
#      tce-load and /opt/tcemirror lines of step 3
#   5. sh install.sh
#   6. tcz-pointer-fetch --mirrors, tce-load -wi gurk, gurk --version
#
# It is a test too: tests/video/guest.sh, the guest's side, checks
# what each step left (lynx loaded, the two pages the same, both
# clients loaded, gurk installed) and fails if something is missing.
# It needs the network: the official mirror, both Pages sites, and the
# releases on gitlab.com and github.com.
#
# How: with qemu-lab, which tests Tiny Core in QEMU. Its film/film.sh
# boots the machine with a folder of ours as a disk, starts the run.sh
# in it as tc, types the keys it asks for, takes a picture of the
# screen 8 times a second, and makes the MP4, with a chapter for each
# "== " line that run.sh prints. So this needs a clone of qemu-lab next
# to this one (LAB_DIR), and ffmpeg.
#
# The video ends where the chapter "the end" starts, so the power-off
# isn't in it. The guest plays nothing, so the video is silent.
#
# Settings, from the environment (make passes them):
#   LAB_DIR    a clone of qemu-lab (../qemu-lab)
#   VIDEO      the MP4 (build/video.mp4)
#   TIMEOUT    seconds before the machine is stopped (2700)
#   EXTRA_CA   one more CA the guest trusts, for a network that
#              looks into https (a proxy with its own CA). The guest
#              adds it after ca-certificates is loaded, from its test
#              script, and has lynx ask for HTTP/1.1, which such a
#              proxy can want ("426 Upgrade Required" to lynx's
#              HTTP/1.0). Nothing is typed for either, so the video
#              shows what a user types on a plain network.
##################################################################
set -eu

REPO=$(cd "$(dirname "$0")/../.." && pwd)
LAB_DIR=${LAB_DIR:-$REPO/../qemu-lab}
VIDEO=${VIDEO:-$REPO/build/video.mp4}
TIMEOUT=${TIMEOUT:-2700}
OUT=$REPO/build/video
# tests/qemu/run.sh's cache: vmlinuz and core.gz once for both.
CACHE=$REPO/tests/out/cache
TC_URL=http://repo.tinycorelinux.net/17.x/x86

die()
{
  echo "video: $*" >&2
  exit 1
}

need()
{
  command -v "$1" > /dev/null 2>&1 || die "$1 is missing (sudo apt-get install $2)."
}

# cached URL FILE: download URL to FILE once.
cached()
{
  [ -s "$2" ] && return 0
  mkdir -p "$(dirname "$2")"
  curl -fsS -o "$2.part" "$1"
  mv "$2.part" "$2"
}

for f in film/film.sh extensions/guest/tcz-keys.sh; do
  [ -f "$LAB_DIR/$f" ] || die "$LAB_DIR/$f is missing: clone qemu-lab there (git clone https://gitlab.com/linichotmailca/qemu-lab.git $LAB_DIR), or give its clone as LAB_DIR=."
done
need qemu-system-i386 qemu-system-x86
need ffmpeg ffmpeg
need curl curl

echo "== Tiny Core 17.x (cache: $CACHE)"
for file in vmlinuz core.gz; do
  cached "$TC_URL/release/distribution_files/$file" "$CACHE/$file"
  cached "$TC_URL/release/distribution_files/$file.md5.txt" "$CACHE/$file.md5.txt"
  (cd "$CACHE" && md5sum -c --status "$file.md5.txt") || die "$CACHE/$file: md5 mismatch"
done

# The folder that qemu-lab gives the guest as a disk: the guest's
# script as run.sh, which qemu-lab starts as tc, and qemu-lab's
# functions that ask for keys.
echo "== the guest's folder ($OUT/probe)"
rm -rf "${OUT:?}"
mkdir -p "$OUT/probe"
cp "$REPO/tests/video/guest.sh" "$OUT/probe/run.sh"
cp "$LAB_DIR/extensions/guest/tcz-keys.sh" "$OUT/probe/"
if [ -n "${EXTRA_CA:-}" ]; then
  [ -f "$EXTRA_CA" ] || die "EXTRA_CA $EXTRA_CA doesn't exist."
  # One certificate a file, as the guest's openssl hashes them.
  awk -v dir="$OUT/probe" '/BEGIN CERT/ { n++ } n { print > (dir "/extra-ca-" n ".pem") }' "$EXTRA_CA"
  echo "EXTRA_CA: $(grep -c 'BEGIN CERT' "$EXTRA_CA") certificate(s), trusted by the guest, not typed"
fi

# The machine is qemu-lab's for the official Tiny Core, with a Pentium
# II and 256 MB, room for every extension the page's commands bring.
# "user" is QEMU's own network, through this computer's.
#   TO    the film stops at this chapter
#   KEEP  where the pictures, the serial console (serial.log) and the
#         script's output (output.txt) stay
echo "== the machine, filmed"
mkdir -p "$(dirname "$VIDEO")"
# A failed run still gets its video: its end shows where it stopped
# (the whole recording is kept when "the end" isn't in it).
status=0
CPU=pentium2 RAM=256 TIMEOUT="$TIMEOUT" FPS=8 TO="the end" KEEP="$OUT/results" \
  "$LAB_DIR/film/film.sh" "$VIDEO" -m pentium3-128mb -n user \
  "$CACHE/vmlinuz" "$CACHE/core.gz" "$OUT/probe" || status=$?
[ ! -f "$VIDEO" ] || echo "video: $VIDEO"
[ "$status" -eq 0 ] || die "the guest's test failed (exit status $status): the video shows where."
