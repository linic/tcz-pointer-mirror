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
# How: tcz-kit's own tools, which tcz-kit's "make qemu-video" uses.
# tcz-kit's bin/tcz-qemu boots the machine, types the keys the guest
# asks for (guest/tcz-keys.sh) and takes a picture of the screen
# 8 times a second; bin/tcz-video makes the MP4, with a chapter for
# each "== " line the guest prints. So this needs a clone of tcz-kit
# next to this one (KIT_DIR), and ffmpeg.
#
# The sections are the guest's chapters; the video ends where "the
# end" starts, so the power-off isn't in it.
#
# Settings, from the environment (make passes them):
#   KIT_DIR    a clone of tcz-kit (../tcz-kit)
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
KIT_DIR=${KIT_DIR:-$REPO/../tcz-kit}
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

for f in bin/tcz-qemu bin/tcz-video guest/run.sh guest/tcz-keys.sh; do
  [ -f "$KIT_DIR/$f" ] || die "$KIT_DIR/$f is missing: clone tcz-kit there (git clone https://gitlab.com/linichotmailca/tcz-kit.git $KIT_DIR), or give its clone as KIT_DIR=."
done
need ffmpeg ffmpeg
need curl curl

echo "== Tiny Core 17.x (cache: $CACHE)"
for file in vmlinuz core.gz; do
  cached "$TC_URL/release/distribution_files/$file" "$CACHE/$file"
  cached "$TC_URL/release/distribution_files/$file.md5.txt" "$CACHE/$file.md5.txt"
  (cd "$CACHE" && md5sum -c --status "$file.md5.txt") || die "$CACHE/$file: md5 mismatch"
done

# The disk tcz-qemu makes /dev/sda, laid out as tcz-kit's qemu-disk
# lays it out: the kit's run.sh starts test/video.sh as tc, and loads
# nothing first (TCZ_LOAD=no): the commands typed do.
echo "== the disk ($OUT/disk)"
rm -rf "$OUT"
mkdir -p "$OUT/disk/test" "$OUT/disk/extensions"
cp "$KIT_DIR/guest/run.sh" "$OUT/disk/run.sh"
cp "$KIT_DIR/guest/tcz-keys.sh" "$OUT/disk/tcz-keys.sh"
cp "$REPO/tests/video/guest.sh" "$OUT/disk/test/video.sh"
chmod +x "$OUT/disk/run.sh" "$OUT/disk/test/video.sh"
printf 'TCZ_NAME="%s"\nTCZ_VERSION="%s"\nTCZ_EXTENSIONS=""\nTCZ_TEST_DEPS=""\nTCZ_ALONE=""\nTCZ_TEST_SCRIPT="video.sh"\nTCZ_LOAD="no"\n' \
  tcz-pointer-mirror video > "$OUT/disk/tcz-test.env"
if [ -n "${EXTRA_CA:-}" ]; then
  [ -f "$EXTRA_CA" ] || die "EXTRA_CA $EXTRA_CA doesn't exist."
  # One certificate a file, as the guest's openssl hashes them.
  awk -v dir="$OUT/disk/test" '/BEGIN CERT/ { n++ } n { print > (dir "/extra-ca-" n ".pem") }' "$EXTRA_CA"
  echo "EXTRA_CA: $(grep -c 'BEGIN CERT' "$EXTRA_CA") certificate(s), trusted by the guest, not typed"
fi

echo "== the machine, recorded"
# A failed run still gets its video: its end shows where it stopped
# (tcz-video keeps the whole recording when "the end" isn't in it).
status=0
TCZ_QEMU_RECORD=$OUT/frames TCZ_QEMU_RECORD_FPS=8 \
  "$KIT_DIR/bin/tcz-qemu" test "$CACHE/vmlinuz" "$CACHE/core.gz" pentium2 256 \
  "$OUT/disk" user "$TIMEOUT" "$OUT/serial.log" "$OUT/artifacts" || status=$?

echo "== the video"
mkdir -p "$(dirname "$VIDEO")"
"$KIT_DIR/bin/tcz-video" --end "the end" "$OUT/frames" "$VIDEO"
echo "video: $VIDEO"
[ "$status" -eq 0 ] || die "the guest's test failed (exit status $status): the video shows where."
