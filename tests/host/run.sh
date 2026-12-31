#!/bin/sh

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Fast tests, on this machine (a few seconds): the publisher tools,
# and tcz-pointer-fetch run by busybox sh against fake GitHub, GitLab, Pages
# and mirror servers (tests/fake-hosts.py), over plain http.
#
# What they can't show: https (the host's busybox wget is built
# differently from Tiny Core's), and tce-load itself. The QEMU tests
# (tests/qemu/run.sh) cover both, in real Tiny Core.
#
# Needs: busybox, python3, openssl, curl, squashfs-tools, git, gpg
# (Debian: apt install busybox-static python3 openssl curl
# squashfs-tools git gnupg).
#
# usage: tests/host/run.sh
##################################################################

set -eu

REPO=$(cd "$(dirname "$0")/../.." && pwd)
OUT=$REPO/tests/out/host
LOG_DIR=$OUT
# shellcheck source=tests/lib.sh
. "$REPO/tests/lib.sh"

PORT=${TEST_PORT:-18080}
SUB=17.x/x86/tcz
FAKE=$OUT/fake
WEB=http://127.0.0.1:$PORT
PAGES=$WEB/pages.test/$SUB
MIRROR=$WEB/mirror.test/$SUB
SITE=$FAKE/pages.test/$SUB
OFFICIAL=$FAKE/mirror.test/$SUB
TCZ_POINTER_FETCH=$CLIENT_DIR/root/usr/local/bin/tcz-pointer-fetch
HOOKS=$CLIENT_DIR/root/usr/local/etc/tcz-pointer-fetch/verify.d
REPO_NAME=linic/tcz-pointer-mirror

rm -rf "$OUT"
mkdir -p "$OUT/work" "$SITE" "$OFFICIAL"
trap stop_fake EXIT
start_fake "$FAKE" --http-port "$PORT"

# The mirror's key: every pointer the client tests read is signed
# with it, as a mirror's scan signs them.
KEY=$OUT/keys/key.pem
"$REPO/tools/keygen.sh" "$KEY" > /dev/null

# The index the client tests read is written by add-extension.sh with
# copies in the fake hosts' folders: GitHub's (a release asset, which
# the fake GitHub serves through a redirect to its CDN) first, then
# GitLab's (a generic package).
HOSTS="--sign $KEY --dir $FAKE/github-assets $WEB/github.test/$REPO_NAME/releases/download/tcz-17.x-x86
  --dir $FAKE/gitlab-packages/$REPO_NAME/tcz/17.x-x86 $WEB/gitlab.test/api/v4/projects/linic%2Ftcz-pointer-mirror/packages/generic/tcz/17.x-x86"

echo "building the sample extensions"
build_samples "$OUT/work"
SRC=$OUT/work/src-1

# tf ARGS...: tcz-pointer-fetch as tce-load would run it, in the
# current directory, with pages.test as the pointer mirror's tree,
# trusting the mirror's key, and mirror.test as the fallback.
CONF=$OUT/tcz-pointer-fetch.conf
echo "trusted-key $KEY.pub" > "$CONF"
tf()
{
  TCZ_POINTER_FETCH_MIRRORS="$PAGES $MIRROR" TCZ_POINTER_FETCH_TREES="$PAGES" TCZ_POINTER_FETCH_CONF="$CONF" \
    TCZ_POINTER_FETCH_HOOKS="$HOOKS" busybox sh "$TCZ_POINTER_FETCH" "$@"
}

# resign FILE: FILE signed again with the mirror's key, after a test
# changed it (any signature line it has is dropped first).
resign()
{
  grep -v '^signature ' "$1" > "$1.body" || true
  openssl pkeyutl -sign -inkey "$KEY" -rawin -in "$1.body" | openssl base64 -A > "$1.sig"
  { cat "$1.body"; echo "signature ed25519 $(cat "$1.sig")"; } > "$1"
  rm -f "$1.body" "$1.sig"
}

# in_dir NAME: a new empty directory to download into.
in_dir()
{
  rm -rf "$OUT/dl/$1"
  mkdir -p "$OUT/dl/$1"
  cd "$OUT/dl/$1"
}

requests_mark() { wc -l < "$FAKE/requests.log"; }
requests_since() { tail -n "+$(($1 + 1))" "$FAKE/requests.log"; }

sha() { sha256sum "$1" | cut -d ' ' -f 1; }
size() { wc -c < "$1" | tr -d ' '; }
# The uploaded name of NAME.tcz: the end of its pointer's first URL.
asset_of() { sed -n 's|^url .*/\([^/]*\)$|\1|p' "$SITE/$1.pointer" | head -n 1; }

###################################################### the publisher side

echo
echo "== the index"

publish()
{
  # shellcheck disable=SC2086
  "$REPO/tools/add-extension.sh" $HOSTS "$SITE" "$SRC" greet.tcz hello.tcz big.tcz
}
check "add-extension.sh copies to the hosts' folders and writes pointers" publish

pointer_shape()
{
  p=$SITE/hello.tcz.pointer
  sed -n 1p "$p" | grep -qx 'version tcz-pointer/1'
  grep -qx 'name hello.tcz' "$p"
  grep -qx "size $(size "$SRC/hello.tcz")" "$p"
  grep -qx "sha256 $(sha "$SRC/hello.tcz")" "$p"
  [ "$(grep -c '^url ' "$p")" -eq 2 ]
  sed -n 's/^url //p' "$p" | head -n 1 | grep -q "^$WEB/github.test/$REPO_NAME/releases/download/tcz-17.x-x86/hello-[0-9a-f]\{16\}\.tcz$"
  sed -n 's/^url //p' "$p" | sed -n 2p | grep -q "^$WEB/gitlab.test/api/v4/projects/linic%2Ftcz-pointer-mirror/packages/generic/tcz/17.x-x86/hello-"
  [ -f "$FAKE/github-assets/$(asset_of hello.tcz)" ]
  [ -f "$FAKE/gitlab-packages/$REPO_NAME/tcz/17.x-x86/$(asset_of hello.tcz)" ]
}
check "pointer: version, name, size, sha256, GitHub URL first, GitLab second" pointer_shape

companions()
{
  for f in hello.tcz.md5.txt hello.tcz.info hello.tcz.list hello.tcz.dep hello.tcz.tree \
      info.lst md5.db.gz sizelist.gz tags.db.gz dep.db.gz provides.db.gz; do
    [ -f "$SITE/$f" ] || { echo "missing $f"; return 1; }
  done
  [ ! -f "$SITE/hello.tcz" ]
  [ ! -f "$SITE/greet.tcz.dep" ]
  grep -qx 'hello.tcz' "$SITE/info.lst"
  zcat "$SITE/md5.db.gz" | grep -q '  hello.tcz$'
  zcat "$SITE/tags.db.gz" | grep -q "^hello.tcz	test sample$"
  printf 'hello.tcz\n   greet.tcz\n\n' | cmp - "$SITE/hello.tcz.tree"
}
check "index: .md5.txt .info .list .dep .tree and the db files; no .tcz in it" companions

republish_same_bytes()
{
  cp -R "$SITE" "$OUT/site-before"
  publish
  diff -r "$OUT/site-before" "$SITE"
}
check "writing the same extensions again changes no byte of the index" republish_same_bytes

# What the tests below change and put back: big.tcz's pointer.
BIG_ASSET=$(asset_of big.tcz)
cp "$SITE/big.tcz.pointer" "$OUT/big.pointer.saved"
restore_big() { cp "$OUT/big.pointer.saved" "$SITE/big.tcz.pointer"; }

check "verify-site.sh: every URL serves the right bytes" "$REPO/tools/verify-site.sh" "$SITE"
check "verify-site.sh --quick: every URL answers with the right size" "$REPO/tools/verify-site.sh" --quick "$SITE"

verify_catches_corruption()
{
  asset=$FAKE/github-assets/$(asset_of greet.tcz)
  cp "$asset" "$OUT/greet.good"
  printf 'X' | dd of="$asset" bs=1 seek=100 conv=notrunc 2> /dev/null
  status=0
  "$REPO/tools/verify-site.sh" "$SITE" > "$OUT/verify.out" || status=$?
  cp "$OUT/greet.good" "$asset"
  [ "$status" -eq 1 ] && grep -q "^FAIL greet.tcz .*github.test.*sha256 mismatch" "$OUT/verify.out"
}
check "verify-site.sh notices a host serving a changed file" verify_catches_corruption

# limit HOST LEFT SECONDS: after LEFT more requests, HOST answers 429
# with "Retry-After: SECONDS", until that time has passed.
limit() { echo "$2 $3" > "$FAKE/limit.$1"; }

verify_waits()
{
  limit gitlab.test 0 2
  "$REPO/tools/verify-site.sh" --quick "$SITE" > "$OUT/verify.wait" 2> "$OUT/verify.wait.err"
  grep -q '^verify-site.sh: 127.0.0.1:[0-9]* answers 429, .* waiting until ' "$OUT/verify.wait.err"
  if grep -q '^FAIL' "$OUT/verify.wait"; then return 1; fi
}
check "verify-site.sh: a host that answers 429 is waited for, not reported as broken" verify_waits

ask_not_early()
{
  # Refused for one second: the time ask gives must be a full second
  # after the refusal, to the nanosecond. A moment early, a host would
  # refuse again, for another hour.
  limit gitlab.test 0 1
  until=$(sh -c '. "$1/tools/ask.sh"; ASK_WAIT=no; ask /dev/null "$2" || echo "$ask_until"' sh "$REPO" "$WEB/gitlab.test/linic/x")
  now=$(date +%s%N)
  rm -f "$FAKE/limit.gitlab.test"
  [ "${until}000000000" -ge $((now + 1000000000)) ]
}
check "ask.sh: the time to ask a host again is never a moment early" ask_not_early

verify_reports_the_status()
{
  cp "$SITE/greet.tcz.pointer" "$OUT/greet.pointer.v"
  sed "s|^url .*gitlab.test.*|url $WEB/broken.test/status/503/x|" "$OUT/greet.pointer.v" > "$SITE/greet.tcz.pointer"
  status=0
  ASK_PAUSE=1 "$REPO/tools/verify-site.sh" --quick "$SITE" > "$OUT/verify.503" 2> "$OUT/verify.503.err" || status=$?
  cp "$OUT/greet.pointer.v" "$SITE/greet.tcz.pointer"
  [ "$status" -eq 1 ]
  [ "$(grep -c 'the server answered 503: trying again in 1 s' "$OUT/verify.503.err")" -eq 2 ]
  grep -q '^FAIL greet.tcz .* (the server answered 503)$' "$OUT/verify.503"
}
check "verify-site.sh: a host that answers 503 is asked three times, saying so, then reported" verify_reports_the_status

verify_checks_target_and_md5()
{
  cp "$SITE/greet.tcz.pointer" "$OUT/greet.pointer.v"
  cp "$SITE/greet.tcz.md5.txt" "$OUT/greet.md5.v"
  # A pointer without a target.
  grep -v '^target ' "$OUT/greet.pointer.v" > "$SITE/greet.tcz.pointer"
  status=0
  "$REPO/tools/verify-site.sh" "$SITE" > "$OUT/verify.target" || status=$?
  cp "$OUT/greet.pointer.v" "$SITE/greet.tcz.pointer"
  [ "$status" -eq 1 ] && grep -q '^FAIL greet.tcz: malformed pointer' "$OUT/verify.target" || return 1
  # A .md5.txt that doesn't match the file the hosts serve.
  echo "0123456789abcdef0123456789abcdef  greet.tcz" > "$SITE/greet.tcz.md5.txt"
  status=0
  "$REPO/tools/verify-site.sh" "$SITE" > "$OUT/verify.md5" || status=$?
  cp "$OUT/greet.md5.v" "$SITE/greet.tcz.md5.txt"
  [ "$status" -eq 1 ] && grep -q "^FAIL greet.tcz .*doesn't match the .md5.txt" "$OUT/verify.md5"
}
check "verify-site.sh: a pointer needs a target, and each file must match its .md5.txt" verify_checks_target_and_md5

dbs_are_reproducible()
{
  for f in info.lst md5.db.gz sizelist.gz tags.db.gz dep.db.gz provides.db.gz; do
    cp "$SITE/$f" "$OUT/$f.first"
  done
  sleep 1
  "$REPO/tools/update-dbs.sh" "$SITE" > /dev/null
  for f in info.lst md5.db.gz sizelist.gz tags.db.gz dep.db.gz provides.db.gz; do
    cmp "$OUT/$f.first" "$SITE/$f"
  done
}
check "update-dbs.sh is reproducible (sorted, gzip -n)" dbs_are_reproducible

signed_pointer_verifies()
{
  "$REPO/tools/make-pointer.sh" --sign "$OUT/keys/key.pem" "$SRC/greet.tcz" greet.tcz http://x/greet.tcz > "$OUT/signed.pointer"
  sed '$d' "$OUT/signed.pointer" > "$OUT/signed.body"
  sed -n '$s/^signature ed25519 //p' "$OUT/signed.pointer" | openssl base64 -d -A > "$OUT/signed.sig"
  openssl pkeyutl -verify -pubin -inkey "$OUT/keys/key.pem.pub" -rawin -in "$OUT/signed.body" -sigfile "$OUT/signed.sig"
}
check "make-pointer.sh --sign: openssl verifies the signature" signed_pointer_verifies

pointer_lines()
{
  mp=$REPO/tools/make-pointer.sh
  # The default: target tinycore, one hash, no source line.
  "$mp" "$SRC/greet.tcz" greet.tcz http://x/a > "$OUT/plain.pointer"
  cut -d ' ' -f 1 "$OUT/plain.pointer" | tr '\n' ' ' > "$OUT/plain.keys"
  [ "$(cat "$OUT/plain.keys")" = "version name target size sha256 url " ]
  grep -qx 'target tinycore' "$OUT/plain.pointer"
  grep -qx "sha256 $(sha256sum "$SRC/greet.tcz" | cut -d ' ' -f 1)" "$OUT/plain.pointer"
  # A target and a source.
  "$mp" --target tinycore-pentium2 --source-url https://gitlab.test/g/r/-/releases/1.0 \
    "$SRC/greet.tcz" greet.tcz http://x/a http://y/b > "$OUT/full.pointer"
  cut -d ' ' -f 1 "$OUT/full.pointer" | tr '\n' ' ' > "$OUT/full.keys"
  [ "$(cat "$OUT/full.keys")" = "version name target size sha256 source url url " ]
  grep -qx 'target tinycore-pentium2' "$OUT/full.pointer"
  grep -qx 'source https://gitlab.test/g/r/-/releases/1.0' "$OUT/full.pointer"
  # Refused: a target that can't be a directory name, a source over http.
  if "$mp" --target Tiny/Core "$SRC/greet.tcz" greet.tcz http://x/a > /dev/null 2>&1; then return 1; fi
  if "$mp" --source-url http://x/r "$SRC/greet.tcz" greet.tcz http://x/a > /dev/null 2>&1; then return 1; fi
}
check "make-pointer.sh: target (tinycore by default), sha256 only, source when given; bad ones refused" pointer_lines

index_page()
{
  "$REPO/tools/make-index-html.sh" "$FAKE/pages.test" "$SUB" "$WEB/pages.test/"
  grep -q 'href="../">the site.s front page</a>' "$FAKE/pages.test/index.html"
  if grep -q 'tce-load -wi tcz-pointer-fetch' "$FAKE/pages.test/index.html"; then return 1; fi
}
check "make-index-html.sh writes a tree's index.html, which sends to the front page for the clients" index_page

###################################################### tcz-pointer-fetch: pointers

echo
echo "== tcz-pointer-fetch: pointers"

pointer_download()
{
  in_dir pointer
  mark=$(requests_mark)
  tf -c "$PAGES/hello.tcz"
  cmp hello.tcz "$SRC/hello.tcz"
  [ ! -e hello.tcz.part ]
  # The pointer, then GitHub's redirect to its CDN, then the CDN.
  requests_since "$mark" | grep -q "^pages.test GET /$SUB/hello.tcz.pointer - 200"
  requests_since "$mark" | grep -q '^github.test GET .* 302$'
  requests_since "$mark" | grep -q '^assets.test GET .* 200$'
}
check "NAME.tcz through its pointer: GitHub (302 to the CDN) on the first try" pointer_download

# pointer_with NAME URL...: replaces NAME's pointer in the index.
pointer_with()
{
  name=$1
  shift
  "$REPO/tools/make-pointer.sh" --sign "$KEY" "$SRC/$name" "$name" "$@" > "$SITE/$name.pointer"
}

good_gitlab() { sed -n 's/^url \(.*gitlab.test.*\)/\1/p' "$SITE/$1.pointer"; }

failover()
{
  asset=$BIG_ASSET
  gitlab=$(good_gitlab big.tcz)
  pointer_with big.tcz "$WEB/broken.test/status/404/x" "$WEB/broken.test/status/500/x" \
    "$WEB/broken.test/html/x" "$WEB/broken.test/corrupt/$asset" "$gitlab"
  in_dir failover
  mark=$(requests_mark)
  tf -c "$PAGES/big.tcz"
  cmp big.tcz "$SRC/big.tcz"
  requests_since "$mark" | awk '{print $1, $3, $5}' | grep -v '^pages.test' > "$OUT/order"
  printf '%s\n' "broken.test /status/404/x 404" "broken.test /status/500/x 500" \
    "broken.test /html/x 200" "broken.test /corrupt/$asset 200" \
    "gitlab.test /api/v4/projects/linic%2Ftcz-pointer-mirror/packages/generic/tcz/17.x-x86/$asset 200" \
    | diff - "$OUT/order"
  restore_big
}
check "404, 500, a web page, a corrupted copy: each rejected, then GitLab, in pointer order" failover

all_bad()
{
  pointer_with big.tcz "$WEB/broken.test/corrupt/$BIG_ASSET" "$WEB/broken.test/html/y"
  in_dir allbad
  status=0
  tf -c "$PAGES/big.tcz" || status=$?
  restore_big
  [ "$status" -eq 1 ] && [ ! -e big.tcz ] && [ ! -e big.tcz.part ]
}
check "every URL wrong: exit 1, and no big.tcz or .part left behind" all_bad

resume_short()
{
  pointer_with big.tcz "$WEB/broken.test/short/$BIG_ASSET" \
    "$WEB/github.test/$REPO_NAME/releases/download/tcz-17.x-x86/$BIG_ASSET"
  in_dir resume
  mark=$(requests_mark)
  tf -c "$PAGES/big.tcz"
  restore_big
  cmp big.tcz "$SRC/big.tcz"
  # The cut download left half a .part; the next URL continued it.
  requests_since "$mark" | grep -q "^assets.test GET .* bytes=[1-9][0-9]*- 206$"
}
check "a cut connection leaves a .part that the next URL resumes (Range, 206)" resume_short

resume_bad_part()
{
  in_dir badpart
  head -c 700000 /dev/zero > big.tcz.part
  mark=$(requests_mark)
  tf -c "$PAGES/big.tcz"
  cmp big.tcz "$SRC/big.tcz"
  # Resumed, failed the hash, downloaded again from the start.
  requests_since "$mark" | grep -q "^assets.test GET .* bytes=700000- 206$"
  requests_since "$mark" | grep -q "^assets.test GET .* - 200$"
}
check "a .part with wrong bytes: resume, hash mismatch, start over" resume_bad_part

stdout_tcz()
{
  in_dir stdout
  tf -q -O - "$PAGES/greet.tcz" > out.tcz
  cmp out.tcz "$SRC/greet.tcz"
  [ "$(ls)" = out.tcz ]
}
check "-O - (stdout) works for a pointer-backed .tcz" stdout_tcz

pointer_rules()
{
  in_dir rules
  cp "$SITE/greet.tcz.pointer" "$OUT/greet.pointer.saved"
  url=$(good_gitlab greet.tcz)
  # A pointer for another file name.
  "$REPO/tools/make-pointer.sh" --sign "$KEY" "$SRC/greet.tcz" hello.tcz "$url" > "$SITE/greet.tcz.pointer"
  if tf -c "$PAGES/greet.tcz" 2> err; then return 1; fi
  grep -q "the pointer is for 'hello.tcz'" err
  # Only weak hashes.
  sed "s/^sha256 .*/md5 $(cut -d ' ' -f 1 "$SRC/greet.tcz.md5.txt")/" "$OUT/greet.pointer.saved" > "$SITE/greet.tcz.pointer"
  if tf -c "$PAGES/greet.tcz" 2> err; then return 1; fi
  grep -q 'no strong hash' err
  # Two target lines, a target that isn't a valid name, an http source.
  sed 's/^target .*/&\ntarget tinycore-pentium2/' "$OUT/greet.pointer.saved" > "$SITE/greet.tcz.pointer"
  if tf -c "$PAGES/greet.tcz" 2> err; then return 1; fi
  grep -q 'two target lines' err
  sed 's|^target .*|target ../x|' "$OUT/greet.pointer.saved" > "$SITE/greet.tcz.pointer"
  if tf -c "$PAGES/greet.tcz" 2> err; then return 1; fi
  grep -q 'not a valid name' err
  sed 's|^sha256 .*|&\nsource http://gitlab.test/r|' "$OUT/greet.pointer.saved" > "$SITE/greet.tcz.pointer"
  if tf -c "$PAGES/greet.tcz" 2> err; then return 1; fi
  grep -q 'source is not an https URL' err
  # A pointer from before targets: no target line, md5 and sha512
  # lines. Still read (as target tinycore), and every hash checked.
  { grep -v '^target ' "$OUT/greet.pointer.saved" | sed '/^url /,$d'
    echo "md5 $(md5sum "$SRC/greet.tcz" | cut -d ' ' -f 1)"
    echo "sha512 $(sha512sum "$SRC/greet.tcz" | cut -d ' ' -f 1)"
    sed -n '/^url /p' "$OUT/greet.pointer.saved"; } > "$SITE/greet.tcz.pointer"
  resign "$SITE/greet.tcz.pointer"
  rm -f greet.tcz
  tf -c "$PAGES/greet.tcz" 2> err
  cmp greet.tcz "$SRC/greet.tcz"
  grep -q 'target tinycore' err
  grep -q 'verified size sha256 md5 sha512\|verified size md5 sha256 sha512' err
  rm -f greet.tcz
  # A version this client doesn't know.
  sed 's|tcz-pointer/1|tcz-pointer/2|' "$OUT/greet.pointer.saved" > "$SITE/greet.tcz.pointer"
  if tf -c "$PAGES/greet.tcz" 2> err; then return 1; fi
  grep -q 'unsupported pointer version' err
  # Unknown keys are fine (forward compatibility), and so is CRLF.
  { echo "version tcz-pointer/1"; echo "colour blue"; sed -e 1d -e '/^signature /d' "$OUT/greet.pointer.saved"; } \
    | sed 's/$/\r/' > "$SITE/greet.tcz.pointer"
  resign "$SITE/greet.tcz.pointer"
  tf -c "$PAGES/greet.tcz"
  cmp greet.tcz "$SRC/greet.tcz"
  cp "$OUT/greet.pointer.saved" "$SITE/greet.tcz.pointer"
}
check "pointer rules: right name, a strong hash, known version, one valid target, an https source; unknown keys, CRLF and older pointers accepted" pointer_rules

hook_rejects()
{
  in_dir hook
  "$REPO/tools/make-pointer.sh" --sign "$KEY" "$SRC/notsquash.tcz" notsquash.tcz "$WEB/pages.test/$SUB/notsquash.data" > "$SITE/notsquash.tcz.pointer"
  cp "$SRC/notsquash.tcz" "$SITE/notsquash.data"
  cp "$SRC/notsquash.tcz.md5.txt" "$SITE/"
  if tf -c "$PAGES/notsquash.tcz" 2> err; then return 1; fi
  grep -q 'notsquash.tcz is not a squashfs image' err
  [ ! -e notsquash.tcz ] && [ ! -e notsquash.tcz.part ]
  rm -f "$SITE/notsquash."*
}
check "verify.d hook: right hashes but not a squashfs image -> refused" hook_rejects

###################################################### tcz-pointer-fetch: mirrors

echo
echo "== tcz-pointer-fetch: fallback mirror"

# The fake official mirror: one extension of its own, and files with
# the names of ours that must never be used.
cp "$SRC/greet.tcz" "$OFFICIAL/official.tcz"
(cd "$OFFICIAL" && md5sum official.tcz > official.tcz.md5.txt)
echo "greet.tcz" > "$OFFICIAL/official.tcz.dep"
echo "bogus.tcz" > "$OFFICIAL/greet.tcz.dep"
echo "official info" > "$OFFICIAL/greet.tcz.info"
printf '%s\n' "00000000000000000000000000000000  greet.tcz" \
  "11111111111111111111111111111111  official.tcz" | gzip -n > "$OFFICIAL/md5.db.gz"
printf '%s\n' greet.tcz /usr/local/bin/bogus '' official.tcz /usr/local/bin/official \
  | gzip -n > "$OFFICIAL/provides.db.gz"

fallback_extension()
{
  in_dir fallback
  mkdir deps
  tf -cq "$PAGES/official.tcz.md5.txt"
  tf -c -P deps "$PAGES/official.tcz.dep"
  tf -c "$PAGES/official.tcz"
  md5sum -c official.tcz.md5.txt
  grep -qx greet.tcz deps/official.tcz.dep
}
check "an extension only on the fallback mirror: .md5.txt, .dep and .tcz come from there" fallback_extension

protected_names()
{
  in_dir protected
  # A pointer mirror offering the client itself: never taken from
  # there, only from the fallback (the official) mirror.
  cp "$SRC/greet.tcz" "$OFFICIAL/tcz-pointer-fetch.tcz"
  (cd "$OFFICIAL" && md5sum tcz-pointer-fetch.tcz > tcz-pointer-fetch.tcz.md5.txt)
  "$REPO/tools/make-pointer.sh" --sign "$KEY" "$SRC/hello.tcz" tcz-pointer-fetch.tcz "$(good_gitlab hello.tcz)" \
    > "$SITE/tcz-pointer-fetch.tcz.pointer"
  cp "$SRC/hello.tcz.md5.txt" "$SITE/tcz-pointer-fetch.tcz.md5.txt"
  mark=$(requests_mark)
  tf -c "$PAGES/tcz-pointer-fetch.tcz"
  tf -cq "$PAGES/tcz-pointer-fetch.tcz.md5.txt"
  rm -f "$SITE/tcz-pointer-fetch.tcz."* "$OFFICIAL/tcz-pointer-fetch.tcz"*
  cmp tcz-pointer-fetch.tcz "$SRC/greet.tcz"
  if requests_since "$mark" | grep -q '^pages.test .*tcz-pointer-fetch'; then return 1; fi
}
check "tcz-pointer-fetch.tcz: only from the fallback mirror, never from a pointer mirror, even one that offers it" protected_names

owned_by_primary()
{
  in_dir owned
  # greet.tcz has no .dep on pages.test; mirror.test's would be wrong.
  if tf -c -P . "$PAGES/greet.tcz.dep"; then return 1; fi
  [ ! -e greet.tcz.dep ]
  tf -cq "$PAGES/greet.tcz.info"
  grep -q 'A sample extension' greet.tcz.info
}
check "pages.test has greet.tcz: its missing .dep is not taken from the fallback" owned_by_primary

no_fallback_on_errors()
{
  in_dir errors
  # The primary answers 500 for everything: an outage, not an absence.
  if TCZ_POINTER_FETCH_MIRRORS="$WEB/broken.test/status/500 $MIRROR" TCZ_POINTER_FETCH_TREES="$WEB/broken.test/status/500" \
      TCZ_POINTER_FETCH_CONF="$CONF" \
      busybox sh "$TCZ_POINTER_FETCH" -c "$WEB/broken.test/status/500/official.tcz"; then
    return 1
  fi
  [ ! -e official.tcz ]
}
check "an error that isn't 404 on the primary mirror stops there (no fallback)" no_fallback_on_errors

no_fallback_on_md5_error()
{
  in_dir md5-errors
  if TCZ_POINTER_FETCH_MIRRORS="$WEB/broken.test/md5-500 $MIRROR" TCZ_POINTER_FETCH_CONF="$CONF" \
      busybox sh "$TCZ_POINTER_FETCH" -c "$WEB/broken.test/md5-500/official.tcz"; then
    return 1
  fi
  [ ! -e official.tcz ]
  # The same from a pointer mirror's tree.
  if TCZ_POINTER_FETCH_MIRRORS="$WEB/broken.test/md5-500 $MIRROR" TCZ_POINTER_FETCH_TREES="$WEB/broken.test/md5-500" \
      TCZ_POINTER_FETCH_CONF="$CONF" busybox sh "$TCZ_POINTER_FETCH" -c "$WEB/broken.test/md5-500/official.tcz"; then
    return 1
  fi
  [ ! -e official.tcz ]
}
check "no pointer, no .tcz (404), then a 500 on the .md5.txt: stops, no fallback (plain mirror and pointer tree)" no_fallback_on_md5_error

plain_tcz_on_primary()
{
  in_dir plain
  cp "$SRC/greet.tcz" "$SITE/plain.tcz"
  (cd "$SITE" && md5sum plain.tcz > plain.tcz.md5.txt)
  # pages.test as a plain mirror (the official one, say), not a tree.
  TCZ_POINTER_FETCH_MIRRORS="$PAGES $MIRROR" TCZ_POINTER_FETCH_CONF="$CONF" busybox sh "$TCZ_POINTER_FETCH" -c "$PAGES/plain.tcz"
  cmp plain.tcz "$SRC/greet.tcz"
  rm -f plain.tcz
  # The same file in a pointer mirror's tree, without a pointer: refused.
  status=0
  tf -c "$PAGES/plain.tcz" 2> err || status=$?
  rm -f "$SITE/plain.tcz" "$SITE/plain.tcz.md5.txt"
  [ "$status" -ne 0 ] && grep -q 'refusing a plain download from a pointer mirror' err && [ ! -e plain.tcz ]
}
check "a plain mirror: plain download, like wget; a pointer mirror's tree: no .tcz without its pointer" plain_tcz_on_primary

merged_db()
{
  in_dir db
  tf -cq "$PAGES/md5.db.gz"
  zcat md5.db.gz > md5.db
  # Ours first; official.tcz from the fallback; the fallback's line for
  # greet.tcz is dropped, because pages.test has greet.tcz.
  grep -q "^$(md5sum "$SRC/greet.tcz" | cut -d ' ' -f 1)  greet.tcz$" md5.db
  grep -q '^11111111111111111111111111111111  official.tcz$' md5.db
  if grep -q '^00000000000000000000000000000000' md5.db; then return 1; fi
}
check "md5.db.gz is merged: our extensions win, the official ones are added" merged_db

merged_provides()
{
  in_dir provides
  # provides.sh's own line: -O to a path, no -c.
  tf -O provides.db.gz "$PAGES/provides.db.gz"
  zcat provides.db.gz > provides.db
  # Searched the way provides.sh does: records separated by a blank line.
  awk 'BEGIN {FS="\n";RS=""} /bin\/official/{print $1}' provides.db | grep -qx official.tcz
  awk 'BEGIN {FS="\n";RS=""} /\/greet/{print $1}' provides.db | grep -qx greet.tcz
  # The fallback's record for greet.tcz is dropped: ours wins.
  if grep -q bogus provides.db; then return 1; fi
  [ "$(awk 'BEGIN {RS=""} $1 == "greet.tcz" { n++ } END { print n }' provides.db)" -eq 1 ]
}
check "provides.db.gz is merged by record: ours win, the official ones are added" merged_provides

passthrough()
{
  in_dir passthrough
  # --spider is not an option tce-load uses: busybox wget gets the call.
  tf -q --spider "$PAGES/info.lst"
  [ ! -e info.lst ]
}
check "options tcz-pointer-fetch doesn't handle go to busybox wget unchanged" passthrough

###################################################### tcz-pointer-fetch: trust and targets

echo
echo "== tcz-pointer-fetch: trust and targets"

signed_ok()
{
  in_dir signed
  tf -c "$PAGES/greet.tcz" 2> err
  cmp greet.tcz "$SRC/greet.tcz"
  grep -q 'pointer signed by' err
}
check "a pointer signed by a trusted key is accepted" signed_ok

signed_tampered()
{
  in_dir tampered
  cp "$SITE/greet.tcz.pointer" "$OUT/greet.signed"
  # Swap the URLs' order: harmless, but no longer what was signed.
  { grep -v '^url \|^signature' "$OUT/greet.signed"; grep '^url ' "$OUT/greet.signed" | tac
    grep '^signature' "$OUT/greet.signed"; } > "$SITE/greet.tcz.pointer"
  status=0
  tf -c "$PAGES/greet.tcz" 2> err || status=$?
  cp "$OUT/greet.signed" "$SITE/greet.tcz.pointer"
  [ "$status" -ne 0 ] && grep -q "doesn't match any trusted key" err && [ ! -e greet.tcz ]
}
check "a modified signed pointer is refused" signed_tampered

signed_required()
{
  in_dir unsigned
  cp "$SITE/greet.tcz.pointer" "$OUT/greet.signed"
  "$REPO/tools/make-pointer.sh" "$SRC/greet.tcz" greet.tcz "$(good_gitlab greet.tcz)" > "$SITE/greet.tcz.pointer"
  status=0
  tf -c "$PAGES/greet.tcz" 2> err || status=$?
  cp "$OUT/greet.signed" "$SITE/greet.tcz.pointer"
  [ "$status" -ne 0 ] && grep -q 'not signed' err && [ ! -e greet.tcz ] || return 1
  # No trusted key at all: every pointer is refused, and the message
  # says what to install.
  : > "$OUT/nokey.conf"
  status=0
  TCZ_POINTER_FETCH_MIRRORS="$PAGES $MIRROR" TCZ_POINTER_FETCH_TREES="$PAGES" TCZ_POINTER_FETCH_CONF="$OUT/nokey.conf" \
    TCZ_POINTER_FETCH_LIST=/nonexistent busybox sh "$TCZ_POINTER_FETCH" -c "$PAGES/greet.tcz" 2> err || status=$?
  [ "$status" -ne 0 ] && grep -q 'no trusted key.*pointer-mirrors.tcz' err && [ ! -e greet.tcz ] || return 1
  # The fallback (official) mirror works as before.
  tf -c "$PAGES/official.tcz"
  cmp official.tcz "$OFFICIAL/official.tcz"
}
check "an unsigned pointer is refused; with no trusted key, every pointer is; the fallback still works" signed_required

target_refused()
{
  in_dir target
  cp "$SITE/greet.tcz.pointer" "$OUT/greet.signed"
  "$REPO/tools/make-pointer.sh" --sign "$KEY" --target tinycore-pentium2 "$SRC/greet.tcz" greet.tcz \
    "$(good_gitlab greet.tcz)" > "$SITE/greet.tcz.pointer"
  status=0
  tf -c "$PAGES/greet.tcz" 2> err || status=$?
  [ "$status" -ne 0 ] && grep -q "target tinycore-pentium2, which this machine doesn't run (tinycore)" err || return 1
  # The same pointer, on a machine that runs that target.
  printf 'TCZ_TARGETS="tinycore-pentium2 tinycore"\n' > "$OUT/os-release"
  TCZ_POINTER_FETCH_OS_RELEASE="$OUT/os-release" tf -c "$PAGES/greet.tcz"
  cp "$OUT/greet.signed" "$SITE/greet.tcz.pointer"
  cmp greet.tcz "$SRC/greet.tcz"
}
check "a pointer for a target this machine doesn't run is refused, even from the tree it was asked from" target_refused

# mirrors ARGS: tcz-pointer-fetch --mirrors, the way it runs on Tiny
# Core: /opt/tcemirror, pointer-mirrors.tcz's list, /etc/os-release
# and the conf, all files of this test.
mirrors()
{
  TCZ_POINTER_FETCH_TCZ_DIR=$SUB TCZ_POINTER_FETCH_TCEMIRROR="$OUT/ml/tcemirror" \
    TCZ_POINTER_FETCH_LIST="$OUT/ml/list" TCZ_POINTER_FETCH_OS_RELEASE="$OUT/ml/os-release" \
    TCZ_POINTER_FETCH_CONF="$OUT/ml/conf" busybox sh "$TCZ_POINTER_FETCH" --mirrors
}

mirror_list()
{
  mkdir -p "$OUT/ml"
  printf '%s\n' "mirror https://gl.test/m/ m.pem" "mirror https://gh.test/m/ m.pem" > "$OUT/ml/list"
  echo "fallback http://repo.test/" > "$OUT/ml/conf"
  : > "$OUT/ml/os-release"
  # Stock Tiny Core, /opt/tcemirror the GitLab copy's tinycore tree.
  echo https://gl.test/m/tinycore/ > "$OUT/ml/tcemirror"
  mirrors > "$OUT/ml/stock"
  printf '%s\n' "targets: tinycore" "pointers: https://gl.test/m/tinycore/$SUB" \
    "pointers: https://gh.test/m/tinycore/$SUB" "plain:    http://repo.test/$SUB" "key:      $OUT/ml/m.pem" \
    | diff - "$OUT/ml/stock" || return 1
  # A product that runs tinycore-pentium2 first, with the GitHub copy
  # in /opt/tcemirror: its trees first.
  echo 'TCZ_TARGETS="tinycore-pentium2 tinycore"' > "$OUT/ml/os-release"
  echo https://gh.test/m/ > "$OUT/ml/tcemirror"
  mirrors > "$OUT/ml/product"
  printf '%s\n' "targets: tinycore-pentium2 tinycore" \
    "pointers: https://gh.test/m/tinycore-pentium2/$SUB" "pointers: https://gh.test/m/tinycore/$SUB" \
    "pointers: https://gl.test/m/tinycore-pentium2/$SUB" "pointers: https://gl.test/m/tinycore/$SUB" \
    "plain:    http://repo.test/$SUB" "key:      $OUT/ml/m.pem" | diff - "$OUT/ml/product" || return 1
  # The conf's targets line wins over os-release; /opt/tcemirror the
  # official mirror, which stays first, as a plain mirror; a mirror of
  # one's own with mirror-base and its key.
  printf '%s\n' "fallback http://repo.test/" "targets tinycore" "mirror-base https://own.test/" \
    "trusted-key /opt/own.pem" > "$OUT/ml/conf"
  echo http://repo.test/ > "$OUT/ml/tcemirror"
  mirrors > "$OUT/ml/conf.out"
  printf '%s\n' "targets: tinycore" "plain:    http://repo.test/$SUB" \
    "pointers: https://gl.test/m/tinycore/$SUB" "pointers: https://gh.test/m/tinycore/$SUB" \
    "pointers: https://own.test/tinycore/$SUB" "key:      $OUT/ml/m.pem" "key:      /opt/own.pem" \
    | diff - "$OUT/ml/conf.out"
}
check "the mirror list: each pointer mirror's trees for the targets this machine runs, best first, then the fallback" mirror_list

###################################################### tcz-pointer-patch

echo
echo "== tcz-pointer-patch"

# Copies of Tiny Core 17.x's scripts, from core.gz, if the QEMU tests
# downloaded it (tests/qemu/run.sh); skipped otherwise.
CORE=$REPO/tests/out/cache/core.gz
if [ -f "$CORE" ]; then
  patch_cycle()
  {
    root=$OUT/patchroot
    rm -rf "$root"
    mkdir -p "$root"
    (cd "$root" && zcat "$CORE" | cpio -id --quiet usr/bin/tce-load usr/bin/tce-update usr/bin/tce-fetch.sh \
      usr/bin/provides.sh usr/bin/depends-on.sh 2> /dev/null)
    cp -R "$root" "$OUT/patchroot.orig"
    export TCZ_POINTER_PATCH_ROOT="$root"
    p=$CLIENT_DIR/root/usr/local/bin/tcz-pointer-patch
    busybox sh "$p" status | grep -c ': unpatched$' | grep -qx 5
    busybox sh "$p" apply
    busybox sh "$p" apply | grep -c ': patched$' | grep -qx 5
    [ "$(grep -c tcz-pointer-fetch "$root/usr/bin/tce-load")" -eq 3 ]
    [ "$(grep -c tcz-pointer-fetch "$root/usr/bin/tce-update")" -eq 2 ]
    [ "$(grep -c tcz-pointer-fetch "$root/usr/bin/tce-fetch.sh")" -eq 2 ]
    [ "$(grep -c tcz-pointer-fetch "$root/usr/bin/provides.sh")" -eq 1 ]
    [ "$(grep -c tcz-pointer-fetch "$root/usr/bin/depends-on.sh")" -eq 1 ]
    busybox sh "$p" revert
    diff -r "$OUT/patchroot.orig" "$root"
    # shellcheck disable=SC2016
    sed -i 's/wget -c "\$MIRROR"/wget -c -q "$MIRROR"/' "$root/usr/bin/tce-load"
    if busybox sh "$p" apply > "$OUT/patch.out"; then return 1; fi
    grep -q 'tce-load: unknown' "$OUT/patch.out"
    if grep -q tcz-pointer-fetch "$root/usr/bin/tce-load"; then return 1; fi
    unset TCZ_POINTER_PATCH_ROOT
  }
  check "tcz-pointer-patch: apply, idempotent, revert to the same bytes, refuses unknown scripts" patch_cycle
else
  echo "skip  tcz-pointer-patch (run make test-qemu once to download core.gz)"
fi

###################################################### the scan

echo
echo "== scan.sh: trusted releases to signed trees"

# Releases on the fake GitLab and GitHub, as tcz-kit publishes them:
# the files, a publisher pointer per .tcz (unsigned, in SHA256SUMS),
# SHA256SUMS signed with a throwaway GPG key. git reads the projects'
# tags from local bare repositories (insteadOf), as it would read
# GitLab's and GitHub's.
export GNUPGHOME="$OUT/gnupg"
GIT_FIXTURES=$OUT/scan/git
mkdir -p "$GNUPGHOME" "$OUT/scan/publishers" "$GIT_FIXTURES"
chmod 700 "$GNUPGHOME"
gpg --batch --quiet --passphrase '' --quick-gen-key 'publisher <publisher@example.invalid>' ed25519 sign never 2> /dev/null
gpg --batch --quiet --passphrase '' --quick-gen-key 'stranger <stranger@example.invalid>' ed25519 sign never 2> /dev/null
gpg --armor --export publisher@example.invalid > "$OUT/scan/publishers/publisher.asc"
"$REPO/tools/keygen.sh" "$OUT/scan/mirror.pem" > /dev/null
GL=$WEB/gitlab.test/linic/hello-tcz
GH=$WEB/github.test/linic/hello-tcz
OLD=$WEB/gitlab.test/linic/old-tcz
STRANGE=$WEB/gitlab.test/someone/strange-tcz
bare_repo "$GL" 1 2 not-a-release
bare_repo "$GH" 1 2
bare_repo "$OLD" 0.9
bare_repo "$STRANGE" 1
gitenv

GLR=$FAKE/gitlab-releases/linic/hello-tcz
GHR=$FAKE/github-releases/linic/hello-tcz
# Release 1 also holds big.tcz, which REPOS doesn't let this project
# publish, and tcz-pointer-fetch.tcz, which no pointer mirror serves.
client_tcz "$SRC"
release "$GLR/1" "$GL" "$GH" 1 publisher@example.invalid "$SRC" big.tcz greet.tcz hello.tcz tcz-pointer-fetch.tcz
release "$GLR/2" "$GL" "$GH" 2 publisher@example.invalid "$OUT/work/src-2" hello.tcz
cp -R "$GLR/1" "$GLR/2" "$OUT/scan/" && mkdir -p "$GHR" && cp -R "$GLR/1" "$GLR/2" "$GHR/"
# A release made before pointers: its target comes from REPOS.
release "$FAKE/gitlab-releases/linic/old-tcz/0.9" "" "" 0.9 publisher@example.invalid "$SRC" big.tcz
# A release signed by a key the mirror doesn't trust for that project.
release "$FAKE/gitlab-releases/someone/strange-tcz/1" "" "" 1 stranger@example.invalid "$SRC" greet.tcz
cat > "$OUT/scan/repos" << EOF
# host url key names target
gitlab $GL publisher.asc hello.tcz,greet.tcz,tcz-pointer-fetch.tcz tinycore
github $GH publisher.asc hello.tcz,greet.tcz,tcz-pointer-fetch.tcz tinycore
gitlab $OLD publisher.asc * tinycore-pentium2
gitlab $STRANGE publisher.asc * tinycore
EOF
SCAN_SITE=$FAKE/pages.test/scan
# The scan runs in a directory with a file in it, which a * in REPOS
# must not be taken for.
mkdir -p "$OUT/scan/cwd"
: > "$OUT/scan/cwd/unrelated"
# scan [LEVEL]: at level 1, as make scan does, unless it's given.
scan()
{
  cd "$OUT/scan/cwd"
  "$REPO/tools/scan.sh" --level "${1:-1}" --cache "$OUT/scan/cache" \
    "$OUT/scan/repos" "$OUT/scan/publishers" "$OUT/scan/mirror.pem" "$SCAN_SITE" "$SUB" > "$OUT/scan.log" 2>&1
}
T1=$SCAN_SITE/tinycore/$SUB
T2=$SCAN_SITE/tinycore-pentium2/$SUB
# signed_by_mirror POINTER: its signature checks against the mirror's key.
signed_by_mirror()
{
  sed '$d' "$1" > "$OUT/scan/body"
  sed -n '$s/^signature ed25519 //p' "$1" | openssl base64 -d -A > "$OUT/scan/sig"
  openssl pkeyutl -verify -pubin -inkey "$OUT/scan/mirror.pem.pub" -rawin -in "$OUT/scan/body" \
    -sigfile "$OUT/scan/sig" -out /dev/null
}

check "scan.sh: reads the four projects and writes the trees" scan

scan_highest_merged()
{
  p=$T1/hello.tcz.pointer
  grep -qx "sha256 $(sha "$OUT/work/src-2/hello.tcz")" "$p"
  [ "$(sed -n 's/^url //p' "$p")" = "$GL/-/releases/2/downloads/hello.tcz
$GH/releases/download/2/hello.tcz" ]
  grep -qx 'target tinycore' "$p"
  grep -qx 'source https://gitlab.example.invalid/linic/hello-tcz/-/releases/2' "$p"
  signed_by_mirror "$p"
}
check "hello.tcz: release 2, the higher version; GitLab's and GitHub's copies in one pointer, signed by the mirror" scan_highest_merged

scan_per_extension()
{
  grep -qx "sha256 $(sha "$SRC/greet.tcz")" "$T1/greet.tcz.pointer"
  signed_by_mirror "$T1/greet.tcz.pointer"
  for f in greet.tcz.md5.txt greet.tcz.info greet.tcz.list hello.tcz.dep md5.db.gz info.lst; do
    [ -f "$T1/$f" ] || { echo "missing $f"; return 1; }
  done
}
check "greet.tcz: still from release 1, which release 2 doesn't offer; its companions and the db files" scan_per_extension

scan_old_release()
{
  p=$T2/big.tcz.pointer
  grep -qx 'target tinycore-pentium2' "$p"
  [ "$(sed -n 's/^url //p' "$p")" = "$OLD/-/releases/0.9/downloads/big.tcz" ]
  [ ! -e "$T1/big.tcz.pointer" ]
  signed_by_mirror "$p"
}
check "a release without pointers, allowed every name (*): its own link, REPOS' target, its own tree" scan_old_release

scan_skips()
{
  grep -q "strange-tcz 1: SHA256SUMS isn't signed by publisher.asc: skipped" "$OUT/scan.log"
  grep -q "hello-tcz 1: big.tcz isn't one of its allowed names" "$OUT/scan.log"
  [ "$(grep -c . "$T1/info.lst")" -eq 2 ]
  # A tag without SHA256SUMS isn't a release: nothing said, nothing taken.
  if grep -q 'not-a-release' "$OUT/scan.log"; then return 1; fi
}
check "a release signed by another key is skipped, a name the project may not publish is left out, a tag without a release is ignored" scan_skips

scan_client()
{
  grep -q "hello-tcz 1: tcz-pointer-fetch.tcz is a client, installed by hand from its own releases, never through a pointer: left out" "$OUT/scan.log"
  [ ! -e "$T1/tcz-pointer-fetch.tcz.pointer" ] && [ ! -e "$T1/tcz-pointer-fetch.tcz" ]
}
check "tcz-pointer-fetch.tcz in a release: left out, since no pointer mirror serves it" scan_client

# tfs ARGS...: tcz-pointer-fetch as it runs on Tiny Core, with the
# scanned site as the one pointer mirror (pointer-mirrors.tcz's list:
# its base URL and its key), /opt/tcemirror its tinycore tree, and
# mirror.test as the fallback.
printf 'mirror %s mirror.pem.pub\n' "$WEB/pages.test/scan/" > "$OUT/scan/list"
echo "fallback $WEB/mirror.test/" > "$OUT/scan/client.conf"
echo "$WEB/pages.test/scan/tinycore/" > "$OUT/scan/tcemirror"
: > "$OUT/scan/os-release"
tfs()
{
  TCZ_POINTER_FETCH_TCZ_DIR=$SUB TCZ_POINTER_FETCH_TCEMIRROR="$OUT/scan/tcemirror" TCZ_POINTER_FETCH_LIST="$OUT/scan/list" \
    TCZ_POINTER_FETCH_OS_RELEASE="$OUT/scan/os-release" TCZ_POINTER_FETCH_CONF="$OUT/scan/client.conf" \
    TCZ_POINTER_FETCH_HOOKS="$HOOKS" busybox sh "$TCZ_POINTER_FETCH" "$@"
}

scan_client_reads_it()
{
  in_dir scanned
  tfs -c "$WEB/pages.test/scan/tinycore/$SUB/hello.tcz" 2> err
  cmp hello.tcz "$OUT/work/src-2/hello.tcz"
  grep -q "pointer signed by $OUT/scan/mirror.pem.pub" err
  # big.tcz is only in the tinycore-pentium2 tree: not for this machine.
  if tfs -c "$WEB/pages.test/scan/tinycore/$SUB/big.tcz" 2> err; then return 1; fi
  [ ! -e big.tcz ]
  # A machine whose os-release says it runs tinycore-pentium2 too.
  echo 'TCZ_TARGETS="tinycore-pentium2 tinycore"' > "$OUT/scan/os-release"
  tfs -c "$WEB/pages.test/scan/tinycore/$SUB/big.tcz"
  : > "$OUT/scan/os-release"
  cmp big.tcz "$SRC/big.tcz"
}
check "tcz-pointer-fetch, trusting the mirror's list: hello 2 through the merged pointer; big.tcz only for a tinycore-pentium2 machine" scan_client_reads_it

# tfc LIST ARGS...: like tfs, with LIST as pointer-mirrors.tcz's list.
tfc()
{
  list=$1
  shift
  TCZ_POINTER_FETCH_TCZ_DIR=$SUB TCZ_POINTER_FETCH_TCEMIRROR="$OUT/scan/tcemirror2" TCZ_POINTER_FETCH_LIST="$list" \
    TCZ_POINTER_FETCH_OS_RELEASE="$OUT/scan/os-release" TCZ_POINTER_FETCH_CONF="$OUT/scan/client2.conf" \
    TCZ_POINTER_FETCH_HOOKS="$HOOKS" busybox sh "$TCZ_POINTER_FETCH" "$@"
}

copy_down()
{
  in_dir copydown
  # Two copies of the mirror, one key: the first one answers 500 to
  # everything (its Pages host down), the second is the scanned site.
  down=$WEB/broken.test/status/500
  printf 'mirror %s/ mirror.pem.pub\n' "$down" "$WEB/pages.test/scan" > "$OUT/scan/list2"
  echo "fallback $WEB/mirror.test/" > "$OUT/scan/client2.conf"
  echo "$down/tinycore/" > "$OUT/scan/tcemirror2"
  # tce-load's order: the .md5.txt, then the .tcz, then the .dep.
  tfc "$OUT/scan/list2" -cq "$down/tinycore/$SUB/hello.tcz.md5.txt" 2> err
  grep -q "$down can't be reached; the same mirror's copy at $WEB/pages.test/scan is tried instead" err
  tfc "$OUT/scan/list2" -c "$down/tinycore/$SUB/hello.tcz" 2> err
  cmp hello.tcz "$OUT/work/src-2/hello.tcz"
  tfc "$OUT/scan/list2" -cq "$down/tinycore/$SUB/md5.db.gz"
  zcat md5.db.gz | grep -q '  hello.tcz$'
  # The official extension isn't taken from the fallback because of
  # the outage: the up copy answers 404 for it, and only then the
  # fallback is asked.
  tfc "$OUT/scan/list2" -c "$down/tinycore/$SUB/official.tcz"
  cmp official.tcz "$OFFICIAL/official.tcz"
}
check "one copy of the mirror can't be reached: the same files from its other copy (same key)" copy_down

all_copies_down()
{
  in_dir alldown
  printf 'mirror %s/ mirror.pem.pub\n' "$WEB/broken.test/status/500" "$WEB/broken.test/status/503" > "$OUT/scan/list3"
  echo "$WEB/broken.test/status/500/tinycore/" > "$OUT/scan/tcemirror2"
  status=0
  tfc "$OUT/scan/list3" -c "$WEB/broken.test/status/500/tinycore/$SUB/official.tcz" 2> err || status=$?
  [ "$status" -ne 0 ] && [ ! -e official.tcz ] || return 1
  # Another mirror (another key, or a mirror-base line) isn't a copy:
  # no failover to it either.
  printf 'mirror %s/ mirror.pem.pub\n' "$WEB/broken.test/status/500" > "$OUT/scan/list4"
  printf '%s\n' "fallback $WEB/mirror.test/" "mirror-base $WEB/pages.test/scan/" > "$OUT/scan/client2.conf"
  status=0
  tfc "$OUT/scan/list4" -c "$WEB/broken.test/status/500/tinycore/$SUB/hello.tcz" 2> err || status=$?
  [ "$status" -ne 0 ] && [ ! -e hello.tcz ]
  if grep -q 'is tried instead' err; then return 1; fi
}
check "every copy down, or another mirror up: stops, nothing from the fallback" all_copies_down

# asked HOST MARK: what HOST answered since MARK, "status path" a line.
asked() { requests_since "$2" | awk -v h="$1" '$1 == h { print $5, $3 }'; }

scan_asks_little()
{
  rm -rf "$OUT/scan/cache"
  mark=$(requests_mark)
  scan
  # hello-tcz is on both hosts: its files come from GitHub, and GitLab
  # is only asked for each tag's SHA256SUMS (a redirect, then the file).
  asked gitlab.test "$mark" | grep '/linic/hello-tcz/' | sort > "$OUT/scan/asked"
  diff - "$OUT/scan/asked" << EOF
302 /linic/hello-tcz/-/releases/1/downloads/SHA256SUMS
302 /linic/hello-tcz/-/releases/2/downloads/SHA256SUMS
404 /linic/hello-tcz/-/releases/not-a-release/downloads/SHA256SUMS
EOF
}
check "a release on both hosts: its files come from GitHub, GitLab is only asked for SHA256SUMS" scan_asks_little

# no_change LEVEL: a scan at LEVEL leaves the same bytes. What the hosts
# were asked is in $OUT/scan/asked.gitlab and asked.github, without the
# release signed by another key, which every scan reads again.
no_change()
{
  mark=$(requests_mark)
  scan "$1"
  asked gitlab.test "$mark" | grep -v '/someone/\|/uploads/' | sort > "$OUT/scan/asked.gitlab"
  asked github.test "$mark" | sort > "$OUT/scan/asked.github"
  diff -r "$OUT/scan/site-before" "$SCAN_SITE"
}

scan_level_1()
{
  cp -R "$SCAN_SITE" "$OUT/scan/site-before"
  no_change 1
  # Nothing about the releases it has read: only whether the tag without
  # a release has one now.
  echo "404 /linic/hello-tcz/-/releases/not-a-release/downloads/SHA256SUMS" | diff - "$OUT/scan/asked.gitlab"
  [ ! -s "$OUT/scan/asked.github" ]
  grep -q '5 release(s) read before, not asked about again' "$OUT/scan.log"
}
check "level 1 again: nothing is asked about the releases already read, and the trees are the same bytes" scan_level_1

scan_level_2()
{
  no_change 2
  # Each SHA256SUMS, and on GitLab that is one request a tag: the
  # redirect says it's the file the cache has.
  diff - "$OUT/scan/asked.gitlab" << EOF
302 /linic/hello-tcz/-/releases/1/downloads/SHA256SUMS
302 /linic/hello-tcz/-/releases/2/downloads/SHA256SUMS
302 /linic/old-tcz/-/releases/0.9/downloads/SHA256SUMS
404 /linic/hello-tcz/-/releases/not-a-release/downloads/SHA256SUMS
EOF
  diff - "$OUT/scan/asked.github" << EOF
302 /linic/hello-tcz/releases/download/1/SHA256SUMS
302 /linic/hello-tcz/releases/download/2/SHA256SUMS
EOF
}
check "level 2: each SHA256SUMS is asked for, nothing else, and the trees are the same bytes" scan_level_2

# every_file DIR PREFIX TAG...: the files the scan takes from releases
# in DIR (big.tcz and the client aren't hello-tcz's to publish).
every_file()
{
  e_dir=$1 e_prefix=$2
  shift 2
  for e_tag in "$@"; do
    for e_f in "$e_dir/$e_tag"/*; do
      case ${e_f##*/} in big.tcz*|tcz-pointer-fetch.tcz*) continue ;; esac
      echo "302 $e_prefix/$e_tag/${e_f##*/}"
    done
  done
}

scan_level_3()
{
  no_change 3
  every_file "$GHR" /linic/hello-tcz/releases/download 1 2 | sort | diff - "$OUT/scan/asked.github"
  grep '/hello-tcz/' "$OUT/scan/asked.gitlab" | grep -v not-a-release > "$OUT/scan/asked"
  every_file "$GLR" /linic/hello-tcz/-/releases 1 2 | sed 's|\(/[12]\)/|\1/downloads/|' | sort | diff - "$OUT/scan/asked"
}
check "level 3: every file is asked of both hosts again, once each, and the trees are the same bytes" scan_level_3

scan_level_3_checks()
{
  # GitLab's copy of a file changes, SHA256SUMS doesn't.
  cp "$GLR/1/greet.tcz.info" "$OUT/scan/info.saved"
  echo changed >> "$GLR/1/greet.tcz.info"
  two=0 three=0
  scan 2 || two=$?
  scan 3 || three=$?
  cp "$OUT/scan/info.saved" "$GLR/1/greet.tcz.info"
  [ "$two" -eq 0 ] && [ "$three" -ne 0 ]
  grep -q 'gitlab.test/.*/releases/1/downloads/greet.tcz.info has sha256' "$OUT/scan.log"
  diff -r "$OUT/scan/site-before" "$SCAN_SITE"
}
check "level 3: a file GitLab changed stops the scan, though GitHub's copy is right" scan_level_3_checks

scan_bad_level()
{
  if scan 4; then return 1; fi
  grep -q 'usage: ' "$OUT/scan.log"
  diff -r "$OUT/scan/site-before" "$SCAN_SITE"
}
check "a level that doesn't exist: refused" scan_bad_level

scan_new_line()
{
  # REPOS without old-tcz, read into a new cache; then its line is added.
  cp "$OUT/scan/repos" "$OUT/scan/repos.all"
  rm -rf "$OUT/scan/cache"
  grep -v old-tcz "$OUT/scan/repos.all" > "$OUT/scan/repos"
  scan
  [ ! -e "$T2" ]
  cp "$OUT/scan/repos.all" "$OUT/scan/repos"
  no_change 1
  grep -v not-a-release "$OUT/scan/asked.gitlab" | grep -q '^302 /linic/old-tcz/-/releases/0.9/downloads/big.tcz$'
  if grep 'hello-tcz' "$OUT/scan/asked.gitlab" | grep -v not-a-release; then return 1; fi
  [ ! -s "$OUT/scan/asked.github" ]
}
check "level 1, a line added to repos: only its releases are read" scan_new_line

scan_new_tag()
{
  # hello 3 on both hosts, on the lines that were there; then its tags
  # are deleted.
  release "$GLR/3" "$GL" "$GH" 3 publisher@example.invalid "$SRC" hello.tcz
  cp -R "$GLR/3" "$GHR/3"
  for url in "$GL" "$GH"; do tag_in "$url" 3; done
  mark=$(requests_mark)
  scan
  asked gitlab.test "$mark" | grep hello-tcz | grep -v 'not-a-release\|/uploads/' > "$OUT/scan/asked"
  asked github.test "$mark" >> "$OUT/scan/asked"
  cp "$T1/hello.tcz.pointer" "$OUT/scan/hello3.pointer"
  for url in "$GL" "$GH"; do untag_in "$url" 3; done
  rm -rf "$GLR/3" "$GHR/3"
  no_change 1
  # Read from GitHub (its hello.tcz is release 1's, already in the
  # cache), and only its SHA256SUMS from GitLab.
  grep -qx 'source .*/releases/3' "$OUT/scan/hello3.pointer"
  grep -qx '302 /linic/hello-tcz/-/releases/3/downloads/SHA256SUMS' "$OUT/scan/asked"
  grep -qx '302 /linic/hello-tcz/releases/download/3/hello.tcz.pointer' "$OUT/scan/asked"
  if grep -v '/3/' "$OUT/scan/asked"; then return 1; fi
  [ ! -s "$OUT/scan/asked.github" ]
}
check "level 1, a new release on an old line: only that release is read; its tag deleted, the one before is back" scan_new_tag

scan_changes_host()
{
  # GitHub takes the requests for both SHA256SUMS and their signatures,
  # then refuses for ten minutes: the files come from GitLab, and
  # nothing is left to ask GitHub for, so the scan doesn't wait.
  rm -rf "$OUT/scan/cache"
  scan
  # Only what GitHub is asked first is kept: SHA256SUMS and signatures.
  for f in "$OUT"/scan/cache/*; do
    case ${f##*/} in
      release-*|*.sig) ;;
      *) grep -q '  \(\./\)*hello.tcz$' "$f" 2> /dev/null || rm -f "$f" ;;
    esac
  done
  limit github.test 0 600
  mark=$(requests_mark)
  timeout 60 "$REPO/tools/scan.sh" --cache "$OUT/scan/cache" "$OUT/scan/repos" "$OUT/scan/publishers" \
    "$OUT/scan/mirror.pem" "$SCAN_SITE" "$SUB" > "$OUT/scan.log" 2>&1
  rm -f "$FAKE/limit.github.test"
  asked gitlab.test "$mark" | grep -qx '302 /linic/hello-tcz/-/releases/2/downloads/hello.tcz'
  [ "$(asked github.test "$mark" | wc -l)" -eq 1 ]
  grep -q 'answers 429, too many requests from this address, until .*(10 min): going on with the rest' "$OUT/scan.log"
  if grep -q 'waiting for' "$OUT/scan.log"; then return 1; fi
  diff -r "$OUT/scan/site-before" "$SCAN_SITE"
}
check "GitHub answers 429: the files come from GitLab instead, without waiting" scan_changes_host

scan_waits()
{
  # GitLab takes two requests, then refuses for eight seconds: longer
  # than the other projects take, on a busy machine too.
  limit gitlab.test 2 8
  mark=$(requests_mark)
  ASK_REMIND=1 scan 2
  [ "$(grep -c 'answers 429, too many requests from this address, until .* (1 min): going on' "$OUT/scan.log")" -eq 1 ]
  grep -q 'waiting for 127.0.0.1:[0-9]* until .* (1 min), as it asks: 3 project(s) left' "$OUT/scan.log"
  grep -q 'still waiting for 127.0.0.1' "$OUT/scan.log"
  grep -q 'asking 127.0.0.1:[0-9]* again' "$OUT/scan.log"
  [ ! -e "$FAKE/limit.gitlab.test" ]
  # What it had asked for before isn't asked for again.
  [ -z "$(asked gitlab.test "$mark" | grep -v '^429' | sort | uniq -d)" ]
  [ -z "$(sort "$OUT/scan.log" | grep -v ' waiting for ' | uniq -d)" ]
  diff -r "$OUT/scan/site-before" "$SCAN_SITE"
}
check "a host that answers 429: the scan reads the others, says until when it waits, and finishes with the same bytes" scan_waits

scan_waits_level_3()
{
  limit gitlab.test 9 8
  mark=$(requests_mark)
  scan 3
  grep -q '^scan.sh: waiting for' "$OUT/scan.log"
  # 200: a file that came. (GitLab refused one after its redirect.)
  asked gitlab.test "$mark" | grep '^200' | sort > "$OUT/scan/asked"
  [ "$(wc -l < "$OUT/scan/asked")" -gt 20 ]
  [ -z "$(uniq -d "$OUT/scan/asked")" ]
  diff -r "$OUT/scan/site-before" "$SCAN_SITE"
}
check "level 3 and a 429: what was downloaded before the wait isn't downloaded again" scan_waits_level_3

scan_git_refused()
{
  # A project whose tags git asks the fake GitHub itself for.
  echo "github $WEB/github.test/linic/none-tcz publisher.asc * tinycore" | cat - "$OUT/scan/repos.all" > "$OUT/scan/repos"
  limit github.test 0 8
  status=0
  ASK_UNSAID=8 scan || status=$?
  cp "$OUT/scan/repos.all" "$OUT/scan/repos"
  # Put off, with hello-tcz, whose tags are on that host too; then asked
  # again: that project doesn't exist.
  [ "$status" -ne 0 ]
  grep -q 'answers 429, .*: going on with the rest' "$OUT/scan.log"
  grep -q 'waiting for 127.0.0.1:[0-9]* until .*: 2 project(s) left' "$OUT/scan.log"
  grep -q "can't list .*/none-tcz.git's tags" "$OUT/scan.log"
  diff -r "$OUT/scan/site-before" "$SCAN_SITE"
}
check "git answered 429 for a project's tags: that project is put off too" scan_git_refused

scan_interrupted()
{
  # Stopped while it waits: no work folder left, the site as it was.
  limit gitlab.test 0 60
  mkdir -p "$OUT/scan/tmp"
  cd "$OUT/scan/cwd"
  TMPDIR=$OUT/scan/tmp "$REPO/tools/scan.sh" --level 2 --cache "$OUT/scan/cache" "$OUT/scan/repos" "$OUT/scan/publishers" \
    "$OUT/scan/mirror.pem" "$SCAN_SITE" "$SUB" > "$OUT/scan.log" 2>&1 &
  pid=$!
  tries=0
  until grep -q 'waiting for' "$OUT/scan.log"; do
    tries=$((tries + 1))
    [ "$tries" -lt 100 ] || return 1
    sleep 0.1
  done
  [ -n "$(ls "$OUT/scan/tmp")" ]
  # The scan's own sleep first: sh runs its trap once that ends.
  kill -TERM "$pid"
  pkill -P "$pid" sleep
  status=0
  wait "$pid" || status=$?
  rm -f "$FAKE/limit.gitlab.test"
  [ "$status" -eq 130 ]
  [ -z "$(ls "$OUT/scan/tmp")" ]
  diff -r "$OUT/scan/site-before" "$SCAN_SITE"
}
check "a scan stopped while it waits: its work folder is removed, the site stays as it was" scan_interrupted

scan_cache_damaged()
{
  f=$OUT/scan/cache/$(sha "$OUT/work/src-2/hello.tcz")
  printf 'X' | dd of="$f" bs=1 seek=100 conv=notrunc 2> /dev/null
  scan
  cmp "$f" "$OUT/work/src-2/hello.tcz"
  diff -r "$OUT/scan/site-before" "$SCAN_SITE"
}
check "a damaged file in the cache is downloaded again" scan_cache_damaged

scan_republished()
{
  # Release 2 published again under the same tag, with another
  # hello.tcz: level 1 can't know, level 2 must.
  mv "$GLR/2" "$OUT/scan/gl2" && mv "$GHR/2" "$OUT/scan/gh2"
  release "$GLR/2" "$GL" "$GH" 2 publisher@example.invalid "$SRC" hello.tcz
  # On GitLab only: two files with one version.
  cp -R "$OUT/scan/gh2" "$GHR/2"
  no_change 1
  one=0
  scan 2 || one=$?
  cp "$OUT/scan.log" "$OUT/scan/one.log"
  # On both hosts: the new file.
  rm -rf "$GHR/2" && cp -R "$GLR/2" "$GHR/2"
  both=0
  scan 2 || both=$?
  cp "$T1/hello.tcz.pointer" "$OUT/scan/republished.pointer"
  rm -rf "$GLR/2" "$GHR/2" && mv "$OUT/scan/gl2" "$GLR/2" && mv "$OUT/scan/gh2" "$GHR/2"
  scan 2
  [ "$one" -ne 0 ] && grep -q 'hello.tcz 2 for tinycore: two different files with one version' "$OUT/scan/one.log"
  [ "$both" -eq 0 ] && grep -qx "sha256 $(sha "$SRC/hello.tcz")" "$OUT/scan/republished.pointer"
  diff -r "$OUT/scan/site-before" "$SCAN_SITE"
}
check "level 2: a release published again under the same tag is noticed, on one host (the scan stops) or on both (the new file)" scan_republished

scan_tag_moved()
{
  # Published again on both hosts, and the tags moved to a new commit.
  mv "$GLR/2" "$OUT/scan/gl2" && mv "$GHR/2" "$OUT/scan/gh2"
  release "$GLR/2" "$GL" "$GH" 2 publisher@example.invalid "$SRC" hello.tcz
  cp -R "$GLR/2" "$GHR/2"
  for url in "$GL" "$GH"; do tag_in "$url" 2; done
  scan
  cp "$T1/hello.tcz.pointer" "$OUT/scan/moved.pointer"
  rm -rf "$GLR/2" "$GHR/2" && mv "$OUT/scan/gl2" "$GLR/2" && mv "$OUT/scan/gh2" "$GHR/2"
  scan 2
  grep -qx "sha256 $(sha "$SRC/hello.tcz")" "$OUT/scan/moved.pointer"
  diff -r "$OUT/scan/site-before" "$SCAN_SITE"
}
check "level 1: a release published again is noticed if its tag moved to another commit" scan_tag_moved

scan_conflict()
{
  # GitHub's release 2 holds another hello.tcz than GitLab's.
  cp "$GHR/2/hello.tcz" "$OUT/scan/hello2.saved"
  cp "$GHR/2/SHA256SUMS" "$GHR/2/SHA256SUMS.sig" "$OUT/scan/"
  rm -rf "$GHR/2" && release "$GHR/2" "" "$GH" 2 publisher@example.invalid "$SRC" hello.tcz
  status=0
  scan 2 || status=$?
  rm -rf "$GHR/2" && cp -R "$OUT/scan/2" "$GHR/2"
  [ "$status" -ne 0 ] && grep -q 'hello.tcz 2 for tinycore: two different files with one version' "$OUT/scan.log" \
    && diff -r "$OUT/scan/site-before" "$SCAN_SITE"
}
check "two copies of one version with two sha256: the scan stops, naming them, and the site stays as it was" scan_conflict

scan_corrupt()
{
  # A host serves a file that isn't the one SHA256SUMS lists: GitHub's
  # release 1 greet.tcz, before it's in the cache.
  rm -rf "$OUT/scan/cache"
  cp "$GHR/1/greet.tcz" "$OUT/scan/greet.saved"
  printf 'X' | dd of="$GHR/1/greet.tcz" bs=1 seek=100 conv=notrunc 2> /dev/null
  rm -rf "$GLR/1.hidden" && mv "$GLR/1" "$GLR/1.hidden"
  status=0
  scan || status=$?
  mv "$GLR/1.hidden" "$GLR/1"
  cp "$OUT/scan/greet.saved" "$GHR/1/greet.tcz"
  [ "$status" -ne 0 ] && grep -q "releases/download/1/greet.tcz has sha256" "$OUT/scan.log" \
    && diff -r "$OUT/scan/site-before" "$SCAN_SITE"
}
check "a host serving a changed .tcz: the scan stops, and the site stays as it was" scan_corrupt

scan_rollback()
{
  # Release 2 deleted on both hosts (its tag stays): hello 1 again, and
  # level 1 doesn't bring hello 2 back from the cache.
  scan 2
  mv "$GLR/2" "$OUT/scan/gl2" && mv "$GHR/2" "$OUT/scan/gh2"
  status=0
  scan 2 || status=$?
  cp "$T1/hello.tcz.pointer" "$OUT/scan/rolled.pointer"
  scan || status=$?
  cmp "$OUT/scan/rolled.pointer" "$T1/hello.tcz.pointer" || status=1
  mv "$OUT/scan/gl2" "$GLR/2" && mv "$OUT/scan/gh2" "$GHR/2"
  [ "$status" -eq 0 ] && grep -qx "sha256 $(sha "$SRC/hello.tcz")" "$T1/hello.tcz.pointer"
}
check "level 2: a release deleted, its extensions roll back to the next release's, and stay there at level 1" scan_rollback

scan_tree_removed()
{
  grep -v old-tcz "$OUT/scan/repos" > "$OUT/scan/repos.new" && mv "$OUT/scan/repos.new" "$OUT/scan/repos"
  scan
  [ ! -e "$SCAN_SITE/tinycore-pentium2" ] && [ -f "$T1/hello.tcz.pointer" ]
}
check "level 1, a line removed from repos: its target, which no release offers any more, goes" scan_tree_removed

echo "== the front page: the clients from their own releases"

# The two clients' releases, 1.0.0 on the fake GitLab and GitHub. The
# front page names no version: each host's link to its newest release.
CS=$OUT/clients
mkdir -p "$CS/src"
client_tcz "$CS/src"
pointer_mirrors_tcz "$CS/src" 1.0.0 "$OUT/scan/mirror.pem.pub" https://pages.test/m/ https://pages2.test/m/
for p in tcz-pointer-fetch pointer-mirrors; do
  for h in gitlab-releases github-releases; do
    mkdir -p "$FAKE/$h/linic/$p-tcz/0.9" "$FAKE/$h/linic/$p-tcz/1.0.0"
    cp "$CS/src/$p.tcz"* "$FAKE/$h/linic/$p-tcz/1.0.0/"
  done
done
"$REPO/tools/make-front-page.sh" "$SCAN_SITE" "$SUB" "$WEB/gitlab.test/linic/" "$WEB/github.test/linic" \
  https://pages.test/m/ https://pages2.test/m/ > /dev/null
FP=$SCAN_SITE/index.html

# steps N...: the page's Nth <pre> blocks, as a user copies them, run
# with busybox in a new directory in place of the extensions folder.
steps()
{
  rm -rf "$CS/run" && mkdir -p "$CS/run"
  awk -v want=" $* " '/<pre>/ { n++; on = (index(want, " " n " ") > 0) } on { print } /<\/pre>/ { on = 0 }' "$FP" \
    | sed -e 's|</*pre>||g' -e 's|&gt;|>|g' -e 's|&lt;|<|g' -e 's|&amp;|\&|g' \
      -e "s|^cd /etc/sysconfig/tcedir/optional|cd $CS/run|" -e "s|/tmp/|$CS/run/other-|g" > "$CS/steps.sh"
  (cd "$CS/run" && busybox sh -e "$CS/steps.sh")
}

front_page()
{
  # Each client, both ways: from one host, its md5 from the other.
  for c in tcz-pointer-fetch pointer-mirrors; do
    gl=$WEB/gitlab.test/linic/$c-tcz/-/releases/permalink/latest/downloads
    gh=$WEB/github.test/linic/$c-tcz/releases/latest/download
    grep -qxF "wget -O $c.tcz $gl/$c.tcz" "$FP"
    grep -qxF "wget -O $c.tcz $gh/$c.tcz" "$FP"
    grep -qxF "wget -q -O /tmp/$c.tcz.md5.txt $gh/$c.tcz.md5.txt" "$FP"
    grep -qxF "wget -q -O /tmp/$c.tcz.md5.txt $gl/$c.tcz.md5.txt" "$FP"
  done
  if grep -q 'pointer-mirrors.tcz.dep' "$FP"; then return 1; fi
  grep -qF '<a href="tinycore/">tinycore</a>' "$FP"
  grep -qF "echo https://pages.test/m/tinycore/ &gt; /opt/tcemirror" "$FP"
  grep -qF "https://pages2.test/m/" "$FP"
}
check "make-front-page.sh: each client from GitLab or GitHub, checked against the other; the trees" front_page

front_page_runs()
{
  # From GitLab (blocks 2 and 4), then from GitHub (3 and 5): the
  # newest release's files, and the same md5 on both hosts.
  for way in "2 4" "3 5"; do
    # shellcheck disable=SC2086
    steps $way > "$CS/out" 2>&1 || { cat "$CS/out"; return 1; }
    for f in tcz-pointer-fetch.tcz tcz-pointer-fetch.tcz.dep pointer-mirrors.tcz; do
      cmp "$CS/run/$f" "$CS/src/$f"
    done
    [ "$(grep -c 'the same on both hosts' "$CS/out")" -eq 2 ]
  done
}
check "the front page's commands, run with busybox: both clients from either host, newest release, the same on both" front_page_runs

front_page_one_host_changed()
{
  # GitHub's tcz-pointer-fetch.tcz was changed, md5 and all: from
  # GitHub, md5sum -c passes and the comparison with GitLab stops it;
  # from GitLab, the comparison with GitHub stops it.
  d=$FAKE/github-releases/linic/tcz-pointer-fetch-tcz/1.0.0
  cp "$d/tcz-pointer-fetch.tcz" "$CS/saved.tcz"
  printf 'x' >> "$d/tcz-pointer-fetch.tcz"
  (cd "$d" && md5sum tcz-pointer-fetch.tcz > tcz-pointer-fetch.tcz.md5.txt)
  r=0
  for way in 2 3; do
    if steps "$way" > "$CS/out-$way" 2>&1; then r=1; fi
    grep -q 'tcz-pointer-fetch.tcz: OK' "$CS/out-$way" || r=1
    if grep -q 'the same on both hosts' "$CS/out-$way"; then r=1; fi
  done
  cp "$CS/saved.tcz" "$d/tcz-pointer-fetch.tcz"
  (cd "$d" && md5sum tcz-pointer-fetch.tcz > tcz-pointer-fetch.tcz.md5.txt)
  return "$r"
}
check "one host's client changed, md5 and all: md5sum -c passes, the other host's md5 stops it, either way" front_page_one_host_changed

cd "$REPO"
summary
