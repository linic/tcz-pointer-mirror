#!/bin/sh

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# End-to-end tests in official Tiny Core 17.x (x86), in QEMU.
#
#   tests/qemu/run.sh        fake GitHub, GitLab, Pages and official
#                            mirror on this machine; no internet
#                            needed once the cache is filled
#   tests/qemu/run.sh real   the real repo.tinycorelinux.net,
#                            github.com and gitlab.com
#
# 1. Downloads Tiny Core's vmlinuz and core.gz, and the official
#    extensions the fake official mirror serves, into tests/out/cache
#    (md5-checked, once).
# 2. Makes a test CA and starts tests/fake-hosts.py (https on
#    HTTPS_PORT, http on HTTP_PORT, a wrong-name certificate on
#    WRONG_PORT). The guest reaches this machine as 10.0.2.2: QEMU's
#    user networking maps that address to 127.0.0.1 here, so no root
#    and no real network setup are needed.
# 3. Builds tcz-pointer-fetch.tcz from a clone of tcz-pointer-fetch-tcz
#    (CLIENT_DIR) and a test pointer-mirrors.tcz, the sample
#    extensions, their releases on the fake GitLab and GitHub (signed
#    with a throwaway GPG key, tags in local git repositories), the two
#    clients' own releases there too, scans the samples with
#    tools/scan.sh into the mirror's site (one tree per target, every
#    pointer signed), and writes the front page, whose commands get
#    the clients from their releases.
# 4. Boots Tiny Core with tests/qemu/guest/bootlocal.sh as
#    /opt/bootlocal.sh, which runs tests/qemu/guest/run.sh from a disk
#    image and powers off; then prints what it printed.
#
# EXTRA_CA=file.pem: one more CA the guest should trust, for networks
# that intercept https (the real test only). CPU=pentium2 by default,
# to show it all works without SSE.
#
# Needs: qemu-system-i386, python3, openssl, curl, git, gpg, mke2fs
# and debugfs (e2fsprogs), cpio, squashfs-tools.
##################################################################

set -eu
# On Debian, /usr/sbin isn't in a user's PATH, and mke2fs and debugfs
# are there (e2fsprogs).
PATH="$PATH:/usr/sbin:/sbin"
export PATH

REPO=$(cd "$(dirname "$0")/../.." && pwd)
MODE=${1:-fake}
OUT=$REPO/tests/out/qemu-$MODE
LOG_DIR=$OUT
CACHE=$REPO/tests/out/cache
# shellcheck source=tests/lib.sh
. "$REPO/tests/lib.sh"

TC_URL=http://repo.tinycorelinux.net/17.x/x86
SUB=17.x/x86/tcz
HTTP_PORT=${HTTP_PORT:-18080}
HTTPS_PORT=${HTTPS_PORT:-18443}
WRONG_PORT=${WRONG_PORT:-18444}
CPU=${CPU:-pentium2}
RAM=${RAM:-256}
TIMEOUT=${TIMEOUT:-1200}
OFFICIAL_EXTENSIONS="openssl gcc_libs ca-certificates libzstd"

case $MODE in
  fake|real) ;;
  *) echo "usage: tests/qemu/run.sh [real]" >&2; exit 1 ;;
esac

# cached URL FILE: download once, into the cache.
cached()
{
  [ -s "$2" ] && return 0
  mkdir -p "$(dirname "$2")"
  curl -fsS -o "$2.part" "$1"
  mv "$2.part" "$2"
}

fetch_tinycore()
{
  for file in vmlinuz core.gz; do
    cached "$TC_URL/release/distribution_files/$file" "$CACHE/$file"
    cached "$TC_URL/release/distribution_files/$file.md5.txt" "$CACHE/$file.md5.txt"
    (cd "$CACHE" && md5sum -c --status "$file.md5.txt") || { echo "$file: md5 mismatch" >&2; exit 1; }
  done
  for name in $OFFICIAL_EXTENSIONS; do
    for suffix in tcz tcz.md5.txt tcz.info; do
      cached "$TC_URL/tcz/$name.$suffix" "$CACHE/tcz/$name.$suffix"
    done
    curl -fsS -o "$CACHE/tcz/$name.tcz.dep" "$TC_URL/tcz/$name.tcz.dep" 2> /dev/null \
      || rm -f "$CACHE/tcz/$name.tcz.dep"
    (cd "$CACHE/tcz" && md5sum -c --status "$name.tcz.md5.txt") || { echo "$name.tcz: md5 mismatch" >&2; exit 1; }
  done
}

# client_version NAME: the version of each client's release, its tag.
client_version()
{
  case $1 in
    tcz-pointer-fetch) sed -n '$s/.* //p' "$CLIENT_DIR/info/changelog.txt" ;;
    pointer-mirrors) echo 1.0.0 ;;
  esac
}

publish_fake()
{
  # The fake official mirror, plain http like the real one, with the
  # official extensions the tests need. The two clients aren't on it:
  # a new user gets them from their releases, as the site's front page
  # says (below).
  official=$FAKE/mirror.test/$SUB
  mkdir -p "$official"
  cp "$CACHE/tcz/"* "$official/"
  "$REPO/tools/keygen.sh" "$OUT/mirror.pem" > /dev/null
  pointer_mirrors_tcz "$WORK/client" 1.0.0 "$OUT/mirror.pem.pub" "$MIRROR_BASE" "$MIRROR_BASE2"
  cat "$official"/*.md5.txt | gzip -n > "$official/md5.db.gz"

  build_samples "$WORK"
  sample "$WORK" app 1 "libzstd.tcz" 'echo "app uses libzstd"'
  sample "$WORK" flaky 1 "" 'echo "flaky works"'
  sample "$WORK" bad 1 "" 'echo "bad must never run"'
  sample "$WORK" spare 1 "" 'echo "spare works"'
  src=$WORK/src-1

  # The publisher's releases, as tcz-kit makes them: samples-tcz
  # (release 1, then 2 with hello 2) on GitLab and GitHub, and
  # old-tcz, a release made before pointers, for tinycore-pentium2.
  export GNUPGHOME="$OUT/gnupg"
  GIT_FIXTURES=$OUT/git
  mkdir -p "$GNUPGHOME" "$GIT_FIXTURES" "$OUT/publishers"
  chmod 700 "$GNUPGHOME"
  gpg --batch --quiet --passphrase '' --quick-gen-key 'publisher <publisher@example.invalid>' ed25519 sign never 2> /dev/null
  gpg --armor --export publisher@example.invalid > "$OUT/publishers/publisher.asc"
  gl=https://gitlab.test:$HTTPS_PORT/linic/samples-tcz
  gh=https://github.test:$HTTPS_PORT/linic/samples-tcz
  old=https://gitlab.test:$HTTPS_PORT/linic/old-tcz
  glr=$FAKE/gitlab-releases/linic/samples-tcz
  ghr=$FAKE/github-releases/linic/samples-tcz
  bare_repo "$gl" 1 2
  bare_repo "$gh" 1 2
  bare_repo "$old" 0.9
  # The two clients' own repositories, each with its release VERSION.
  for p in tcz-pointer-fetch pointer-mirrors; do
    bare_repo "https://gitlab.test:$HTTPS_PORT/linic/$p-tcz" "$(client_version "$p")"
    bare_repo "https://github.test:$HTTPS_PORT/linic/$p-tcz" "$(client_version "$p")"
  done
  gitenv
  release "$glr/1" "$gl" "$gh" 1 publisher@example.invalid "$src" greet.tcz hello.tcz app.tcz flaky.tcz spare.tcz
  # flaky.tcz's publisher lists a 500 and a corrupted copy first.
  cp "$src/flaky.tcz" "$FAKE/github-assets/flaky.tcz"
  "$REPO/tools/make-pointer.sh" --source-url "$gl/-/releases/1" "$src/flaky.tcz" flaky.tcz \
    "https://broken.test:$HTTPS_PORT/status/500/x" "https://broken.test:$HTTPS_PORT/corrupt/flaky.tcz" \
    "$gl/-/releases/1/downloads/flaky.tcz" > "$glr/1/flaky.tcz.pointer"
  sign_release "$glr/1" publisher@example.invalid
  mkdir -p "$ghr"
  cp -R "$glr/1" "$ghr/1"
  release "$FAKE/gitlab-releases/linic/old-tcz/0.9" "" "" 0.9 publisher@example.invalid "$src" big.tcz
  # The clients' releases, as tcz-kit makes them for any package.
  for p in tcz-pointer-fetch pointer-mirrors; do
    v=$(client_version "$p")
    release "$FAKE/gitlab-releases/linic/$p-tcz/$v" "https://gitlab.test:$HTTPS_PORT/linic/$p-tcz" \
      "https://github.test:$HTTPS_PORT/linic/$p-tcz" "$v" publisher@example.invalid "$WORK/client" "$p.tcz"
    mkdir -p "$FAKE/github-releases/linic/$p-tcz"
    cp -R "$FAKE/gitlab-releases/linic/$p-tcz/$v" "$FAKE/github-releases/linic/$p-tcz/"
  done
  {
    echo "gitlab $gl publisher.asc * tinycore"
    echo "github $gh publisher.asc * tinycore"
    echo "gitlab $old publisher.asc big.tcz tinycore-pentium2"
  } > "$OUT/repos"

  # m/: the mirror's site after release 1.
  "$REPO/tools/scan.sh" --cache "$OUT/cache" "$OUT/repos" "$OUT/publishers" "$OUT/mirror.pem" \
    "$FAKE/pages.test/m" "$SUB" > "$OUT/scan-m.log" 2>&1 || { cat "$OUT/scan-m.log"; exit 1; }
  # bad.tcz: a pointer the mirror signed, whose every URL serves a
  # wrong file (every host broken, or attacked).
  cp "$src/bad.tcz" "$FAKE/github-assets/bad.tcz"
  "$REPO/tools/add-extension.sh" --sign "$OUT/mirror.pem" \
    --url "https://broken.test:$HTTPS_PORT/corrupt/bad.tcz" --url "https://broken.test:$HTTPS_PORT/html/x" \
    "$FAKE/pages.test/m/tinycore/$SUB" "$src" bad.tcz > /dev/null

  # The front page, as make dbs writes it, naming the fake hosts.
  "$REPO/tools/make-front-page.sh" "$FAKE/pages.test/m" "$SUB" \
    "https://gitlab.test:$HTTPS_PORT/linic" "https://github.test:$HTTPS_PORT/linic" \
    "$MIRROR_BASE" "$MIRROR_BASE2" > /dev/null
  # Its commands for the two clients, as a user copies them, for the
  # guest to run: from GitLab (its 2nd and 4th <pre>), and from GitHub
  # (3rd and 5th). And GitHub's way once more, with GitHub's
  # tcz-pointer-fetch.tcz changed, md5 and all (evil-tcz-pointer-fetch-tcz).
  page_steps()
  {
    awk -v want=" $* " '/<pre>/ { n++; on = (index(want, " " n " ") > 0) } on { print } /<\/pre>/ { on = 0 }' \
      "$FAKE/pages.test/m/index.html" | sed -e 's|</*pre>||g' -e 's|&gt;|>|g' -e 's|&lt;|<|g' -e 's|&amp;|\&|g'
  }
  page_steps 2 4 > "$DISK/front-page-steps.sh"
  page_steps 3 5 > "$DISK/front-page-steps2.sh"
  grep -q 'md5sum -c' "$DISK/front-page-steps.sh" || { echo "front page: no steps found" >&2; exit 1; }
  v=$(client_version tcz-pointer-fetch)
  evil=$FAKE/github-releases/linic/evil-tcz-pointer-fetch-tcz/$v
  mkdir -p "$evil"
  cp "$FAKE/github-releases/linic/tcz-pointer-fetch-tcz/$v/"tcz-pointer-fetch.tcz* "$evil/"
  printf 'changed' >> "$evil/tcz-pointer-fetch.tcz"
  (cd "$evil" && md5sum tcz-pointer-fetch.tcz > tcz-pointer-fetch.tcz.md5.txt)
  page_steps 3 | sed -e "s|github.test:$HTTPS_PORT/linic/tcz-pointer-fetch-tcz|github.test:$HTTPS_PORT/linic/evil-tcz-pointer-fetch-tcz|" \
    -e 's|^cd .*|mkdir -p /tmp/evil \&\& cd /tmp/evil|' > "$DISK/front-page-steps-evil.sh"

  # The GitHub Pages copy: the same files.
  mkdir -p "$FAKE/pages2.test"
  cp -R "$FAKE/pages.test/m" "$FAKE/pages2.test/m"

  # m2/: the same mirror's site once release 2 (hello 2) is out, for
  # the tce-update test.
  release "$glr/2" "$gl" "$gh" 2 publisher@example.invalid "$WORK/src-2" hello.tcz
  cp -R "$glr/2" "$ghr/2"
  "$REPO/tools/scan.sh" --cache "$OUT/cache" "$OUT/repos" "$OUT/publishers" "$OUT/mirror.pem" \
    "$FAKE/pages.test/m2" "$SUB" > "$OUT/scan-m2.log" 2>&1 || { cat "$OUT/scan-m2.log"; exit 1; }

  # signed/ and tampered/: greet.tcz's pointer from the site, and the
  # same pointer with its URLs swapped.
  mkdir -p "$FAKE/pages.test/signed/$SUB" "$FAKE/pages.test/tampered/$SUB"
  p=$FAKE/pages.test/m/tinycore/$SUB/greet.tcz.pointer
  cp "$p" "$FAKE/pages.test/signed/$SUB/"
  { grep -v '^url \|^signature' "$p"; grep '^url ' "$p" | tac; grep '^signature' "$p"; } \
    > "$FAKE/pages.test/tampered/$SUB/greet.tcz.pointer"
  ! cmp -s "$p" "$FAKE/pages.test/tampered/$SUB/greet.tcz.pointer" || { echo "tampered/: the swap changed nothing" >&2; exit 1; }

  for tree in "$FAKE"/pages.test/m/*/"$SUB" "$FAKE"/pages.test/m2/*/"$SUB"; do
    "$REPO/tools/verify-site.sh" "$tree" >> "$OUT/verify.log" 2>&1 || true
  done

  {
    echo "HELLO1_MD5=$(md5sum < "$src/hello.tcz" | cut -d ' ' -f 1)"
    echo "HELLO2_MD5=$(md5sum < "$WORK/src-2/hello.tcz" | cut -d ' ' -f 1)"
    echo "GREET_MD5=$(md5sum < "$src/greet.tcz" | cut -d ' ' -f 1)"
    echo "BIG_MD5=$(md5sum < "$src/big.tcz" | cut -d ' ' -f 1)"
    echo "LIBZSTD_MD5=$(cut -d ' ' -f 1 "$CACHE/tcz/libzstd.tcz.md5.txt")"
    echo "OFFICIAL_MIRROR=http://mirror.test:$HTTP_PORT/"
    echo "MIRROR_BASE=$MIRROR_BASE"
    echo "MIRROR_BASE2=$MIRROR_BASE2"
  } >> "$DISK/expect.sh"
}

# real_pointer NAME FILE_URL URL...: downloads FILE_URL here to hash
# it, and writes a pointer listing URL..., signed with a test key the
# guest trusts, into pages.test/real.
real_pointer()
{
  name=$1
  file_url=$2
  shift 2
  dir=$FAKE/pages.test/real/$SUB
  mkdir -p "$dir"
  # Don't let ~/.curlrc (the fake hosts' setup) apply here.
  env -u CURL_HOME curl -fsSL -o "$WORK/$name" "$file_url"
  "$REPO/tools/make-pointer.sh" --sign "$OUT/mirror.pem" "$WORK/$name" "$name" "$@" > "$dir/$name.pointer"
  (cd "$WORK" && md5sum "$name") > "$dir/$name.md5.txt"
  echo "$(echo "$name" | tr 'a-z.-' 'A-Z__' | sed 's/_TCZ$//')_MD5=$(md5sum < "$WORK/$name" | cut -d ' ' -f 1)" >> "$DISK/expect.sh"
}

publish_real()
{
  "$REPO/tools/keygen.sh" "$OUT/mirror.pem" > /dev/null
  # Installed by hand, from the test disk: the real test is about
  # real hosts serving pointers' files.
  cp "$WORK/client/"tcz-pointer-fetch.tcz* "$DISK/"
  cp "$OUT/mirror.pem.pub" "$DISK/mirror.pem.pub"
  # A real asset of a real release: linic/tcl-core-560z's core.gz.
  gh_url=https://github.com/linic/tcl-core-560z/releases/download/6.18.24.17.1/core-6.18.24.17.1.gz.md5.txt
  real_pointer real-github.tcz "$gh_url" "$gh_url"
  # glab's checksums: a GitLab release link, which redirects to a
  # generic package. Listed after a GitHub URL that doesn't exist.
  gl_url=https://gitlab.com/gitlab-org/cli/-/releases/v1.134.0/downloads/checksums.txt
  real_pointer real-gitlab.tcz "$gl_url" \
    "https://github.com/linic/tcz-pointer-mirror-test-missing/releases/download/none/checksums.txt" "$gl_url"
  echo "OFFICIAL_MIRROR=http://repo.tinycorelinux.net/" >> "$DISK/expect.sh"
  if [ -n "${EXTRA_CA:-}" ]; then
    # A bundle may hold several certificates: one file each.
    awk -v dir="$DISK" '/BEGIN CERT/ { n++ } n { print > (dir "/extra-ca-" n ".pem") }' "$EXTRA_CA"
  fi
}

main()
{
  rm -rf "$OUT"
  mkdir -p "$OUT"
  FAKE=$OUT/fake
  WORK=$OUT/work
  DISK=$OUT/disk
  mkdir -p "$WORK" "$DISK"

  echo "== preparing (cache: $CACHE)"
  fetch_tinycore
  "$REPO/tests/make-test-ca.sh" "$OUT/ca" > /dev/null
  trap stop_fake EXIT
  start_fake "$FAKE" --address 127.0.0.1 --http-port "$HTTP_PORT" --https-port "$HTTPS_PORT" \
    --cert "$OUT/ca/server.pem" --key "$OUT/ca/server.key" \
    --wrong-name-port "$WRONG_PORT" --wrong-cert "$OUT/ca/wrong.pem" --wrong-key "$OUT/ca/wrong.key"

  # This side reaches the fake hosts as the guest will: curl through
  # ~/.curlrc (names, CA).
  export CURL_HOME="$OUT/curl"
  mkdir -p "$CURL_HOME"
  {
    echo "cacert = \"$OUT/ca/ca.pem\""
    echo "noproxy = \"*\""
    for host in gitlab.test github.test assets.test pages.test pages2.test; do
      echo "resolve = \"$host:$HTTPS_PORT:127.0.0.1\""
    done
  } > "$CURL_HOME/.curlrc"
  # The mirror's two copies, as pointer-mirrors.tcz lists them:
  # pages.test as GitLab Pages, pages2.test as GitHub Pages.
  MIRROR_BASE=https://pages.test:$HTTPS_PORT/m/
  MIRROR_BASE2=https://pages2.test:$HTTPS_PORT/m/
  # A small file for the https checks.
  mkdir -p "$FAKE/pages.test" "$FAKE/github-assets"
  echo "hello over https" > "$FAKE/pages.test/hello.txt"
  {
    echo "MODE=$MODE"
    echo "SUB=$SUB"
    echo "HTTP_PORT=$HTTP_PORT"
    echo "HTTPS_PORT=$HTTPS_PORT"
    echo "WRONG_PORT=$WRONG_PORT"
  } > "$DISK/expect.sh"

  echo "== building tcz-pointer-fetch.tcz, the samples, their releases, and scanning them"
  client_tcz "$WORK/client"
  if [ "$MODE" = fake ]; then
    publish_fake
  else
    publish_real
  fi

  cp "$REPO/tests/qemu/guest/run.sh" "$DISK/run.sh"
  cp "$OUT/ca/ca.pem" "$DISK/ca.pem"
  chmod 755 "$DISK/run.sh"
  mke2fs -q -t ext2 -L tests -d "$DISK" "$OUT/disk.img" 64M

  # The overlay: our /opt/bootlocal.sh on top of core.gz.
  mkdir -p "$OUT/overlay/opt"
  cp "$REPO/tests/qemu/guest/bootlocal.sh" "$OUT/overlay/opt/bootlocal.sh"
  chmod 755 "$OUT/overlay/opt/bootlocal.sh"
  (cd "$OUT/overlay" && find opt | cpio -o -H newc -R 0:0 --quiet | gzip -9) > "$OUT/overlay.gz"
  cat "$CACHE/core.gz" "$OUT/overlay.gz" > "$OUT/initrd.gz"

  echo "== booting Tiny Core 17.x on '$CPU' with $RAM MB (timeout ${TIMEOUT}s)"
  # -accel tcg: emulate the CPU (pentium2: no SSE).
  # -nic user,model=e1000: QEMU's built-in NAT; official Tiny Core has
  #   the e1000 driver. The guest reaches this machine as 10.0.2.2.
  # norestore noswap: don't look for saved settings or swap on our disk.
  # -no-reboot: a kernel panic stops QEMU instead of looping.
  status=0
  timeout "$TIMEOUT" qemu-system-i386 -accel tcg -cpu "$CPU" -m "$RAM" \
    -kernel "$CACHE/vmlinuz" -initrd "$OUT/initrd.gz" \
    -append "quiet console=ttyS0 norestore noswap" \
    -drive "file=$OUT/disk.img,format=raw,if=ide,index=0,media=disk" \
    -nic user,model=e1000 -display none -serial "file:$OUT/serial.log" \
    -monitor none -no-reboot || status=$?
  if [ "$status" -ne 0 ]; then
    echo "QEMU exited with $status (124: timeout). Last serial lines:"
    tail -n 30 "$OUT/serial.log"
    exit 1
  fi
  debugfs -R "cat /output.txt" "$OUT/disk.img" > "$OUT/output.txt" 2> /dev/null
  debugfs -R "cat /flaky.log" "$OUT/disk.img" > "$OUT/flaky.log" 2> /dev/null || true
  cat "$OUT/output.txt"
  echo
  echo "(full output: $OUT/output.txt, requests: $FAKE/requests.log)"
  grep -q '^guest: [0-9]* passed, 0 failed$' "$OUT/output.txt"
}

main "$@"
