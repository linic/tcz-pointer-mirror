#!/bin/sh

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Shared by tests/host/run.sh and tests/qemu/run.sh (sourced, not
# run). Expects REPO to be the repository's top directory.
#
#   check DESCRIPTION COMMAND...   run COMMAND, count a pass or a fail
#   summary                        print the counts, exit 1 on a fail
#   start_fake ROOT ARGS...        start tests/fake-hosts.py
#   stop_fake
#   build_samples DIR              the sample extensions the tests publish
#   bare_repo URL TAG..., gitenv   tags git reads for URL.git (scan tests)
#   release DIR GITLAB GITHUB TAG KEY SRC NAME...
#                                  a release folder, as tcz-kit makes it
#   sign_release DIR KEY           its SHA256SUMS, signed again
##################################################################

PASSED=0
FAILED=0
FAKE_PID=

# The test runs in a subshell with set -e, outside any "if": inside an
# if (or after a !), sh ignores set -e, and a failed assertion in the
# middle of a test function would go unnoticed. For the same reason,
# tests write "if X; then return 1; fi", never "! X".
check()
{
  description=$1
  shift
  set +e
  (set -e; "$@") > "$LOG_DIR/last-check.log" 2>&1
  status=$?
  set -e
  if [ "$status" -eq 0 ]; then
    PASSED=$((PASSED + 1))
    echo "ok    $description"
  else
    FAILED=$((FAILED + 1))
    echo "FAIL  $description"
    sed 's/^/      | /' "$LOG_DIR/last-check.log" | tail -n 25
  fi
}

summary()
{
  echo
  echo "$PASSED passed, $FAILED failed"
  [ "$FAILED" -eq 0 ]
}

start_fake()
{
  fake_root=$1
  shift
  rm -f "$fake_root.ready"
  python3 "$REPO/tests/fake-hosts.py" --root "$fake_root" --ready-file "$fake_root.ready" "$@" \
    > "$LOG_DIR/fake-hosts.log" 2>&1 &
  FAKE_PID=$!
  waited=0
  while [ ! -f "$fake_root.ready" ]; do
    sleep 0.2
    waited=$((waited + 1))
    if [ "$waited" -gt 50 ] || ! kill -0 "$FAKE_PID" 2> /dev/null; then
      cat "$LOG_DIR/fake-hosts.log" >&2
      echo "fake-hosts.py didn't start." >&2
      exit 1
    fi
  done
}

stop_fake()
{
  if [ -n "$FAKE_PID" ]; then
    kill "$FAKE_PID" 2> /dev/null || true
    wait "$FAKE_PID" 2> /dev/null || true
    FAKE_PID=
  fi
}

# sample DIR NAME VERSION DEPS SCRIPT_BODY: an extension with one
# command, /usr/local/bin/NAME-NAME, printing SCRIPT_BODY's output.
sample()
{
  root=$1/root-$2
  rm -rf "$root"
  mkdir -p "$root/usr/local/bin"
  printf '#!/bin/sh\n%s\n' "$5" > "$root/usr/local/bin/$2"
  chmod 755 "$root/usr/local/bin/$2"
  echo "2026/12/01 Version $3" > "$1/changelog-$2"
  dep=
  if [ -n "$4" ]; then
    # shellcheck disable=SC2086
    printf '%s\n' $4 > "$1/$2.dep"
    dep=$1/$2.dep
  fi
  # shellcheck disable=SC2086
  "$REPO/tools/make-tcz.sh" "$root" "$1/src-$3" "$2.tcz" "$3" \
    "$REPO/tests/sample.tcz.info.in" "$1/changelog-$2" $dep > /dev/null
}

# build_samples DIR: in DIR/src-1 (and DIR/src-2 for the update test):
#   greet.tcz    a library-like extension, no dependencies
#   hello.tcz    depends on greet.tcz
#   big.tcz      1.5 MB that doesn't compress, for the resume tests
#   notsquash    a .tcz that is not a squashfs image (hook test)
build_samples()
{
  mkdir -p "$1"
  sample "$1" greet 1 "" 'echo "greetings from greet.tcz"'
  sample "$1" hello 1 "greet.tcz" 'echo "hello 1"'
  sample "$1" hello 2 "greet.tcz" 'echo "hello 2"'
  root=$1/root-big
  rm -rf "$root"
  mkdir -p "$root/usr/local/share/big"
  # Deterministic noise: AES-CTR of zeros, with a fixed key.
  openssl enc -aes-128-ctr -nosalt -K 00112233445566778899aabbccddeeff \
    -iv 00000000000000000000000000000000 < /dev/zero 2> /dev/null \
    | head -c 1500000 > "$root/usr/local/share/big/noise.bin"
  echo "2026/12/01 Version 1" > "$1/changelog-big"
  "$REPO/tools/make-tcz.sh" "$root" "$1/src-1" big.tcz 1 \
    "$REPO/tests/sample.tcz.info.in" "$1/changelog-big" > /dev/null
  printf 'not a squashfs image\n' > "$1/src-1/notsquash.tcz"
  (cd "$1/src-1" && md5sum notsquash.tcz > notsquash.tcz.md5.txt)
}

###################################################### releases, for the scan

# Fixtures for tools/scan.sh: tags in local bare repositories, and
# release folders the fake hosts serve. Expect GIT_FIXTURES (a
# directory) and GNUPGHOME (a throwaway keyring) to be set.
git_count=0
git_config=
# bare_repo URL TAG...: a repository git reads for URL.git, with TAGs.
bare_repo()
{
  b_url=$1
  shift
  git_count=$((git_count + 1))
  b_bare=$GIT_FIXTURES/$git_count.git
  b_work=$GIT_FIXTURES/$git_count
  # git without this machine's settings (a global push.negotiate, say).
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git init -q --bare "$b_bare"
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git init -q "$b_work"
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$b_work" -c user.name=t -c user.email=t@example.invalid \
    commit -q --allow-empty -m one
  for b_tag in "$@"; do GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$b_work" tag "$b_tag"; done
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$b_work" push -q "$b_bare" HEAD:refs/heads/main --tags
  git_config="$git_config url.$b_bare.insteadOf=$b_url.git"
}

# tag_in URL TAG: TAG on a new commit of URL.git, moved if it was there.
# untag_in URL TAG: deletes it.
tag_in()
{
  t_bare=$(bare_of "$1")
  t_commit=$(git -C "$t_bare" -c user.name=t -c user.email=t@example.invalid \
    commit-tree -m "for $2, $(date +%N)" "$(git -C "$t_bare" rev-parse 'refs/heads/main^{tree}')")
  git -C "$t_bare" tag -f "$2" "$t_commit" > /dev/null
}
untag_in() { git -C "$(bare_of "$1")" tag -d "$2" > /dev/null; }
bare_of() { for pair in $git_config; do [ "${pair#*=}" != "$1.git" ] || { pair=${pair%%=*}; pair=${pair#url.}; echo "${pair%.insteadOf}"; }; done; }

# gitenv: makes every git command after it read the bare repositories.
gitenv()
{
  n=0
  for pair in $git_config; do
    export "GIT_CONFIG_KEY_$n=${pair%%=*}" "GIT_CONFIG_VALUE_$n=${pair#*=}"
    n=$((n + 1))
  done
  export GIT_CONFIG_COUNT=$n
}

# sign_release DIR KEY: DIR's SHA256SUMS, written again and signed by
# the GPG key KEY, as tcz-kit's make release does.
sign_release()
{
  (cd "$1" && rm -f SHA256SUMS SHA256SUMS.sig && sha256sum ./* | sed 's| \./| |' > SHA256SUMS)
  gpg --batch --yes --local-user "$2" --detach-sign --output "$1/SHA256SUMS.sig" "$1/SHA256SUMS"
}

# release DIR GITLAB GITHUB TAG KEY SRC NAME...: a release folder
# (its variables start with r_, so a caller's own stay as they are):
# each NAME from SRC with its companions, a publisher pointer listing
# GITLAB's then GITHUB's release link when either is given, and
# SHA256SUMS signed by KEY. The pointer's source is GITLAB's release
# page, or an example one when GITLAB isn't https.
release()
{
  r_dir=$1 r_gl=$2 r_gh=$3 r_tag=$4 r_key=$5 r_src=$6
  shift 6
  mkdir -p "$r_dir"
  case $r_gl in
    https://*) r_source=$r_gl/-/releases/$r_tag ;;
    *) r_source=https://gitlab.example.invalid/linic/hello-tcz/-/releases/$r_tag ;;
  esac
  for r_name in "$@"; do
    cp "$r_src/$r_name" "$r_src/$r_name.md5.txt" "$r_src/$r_name.info" "$r_src/$r_name.list" "$r_dir/"
    [ ! -f "$r_src/$r_name.dep" ] || cp "$r_src/$r_name.dep" "$r_dir/"
    if [ -n "$r_gl$r_gh" ]; then
      set --
      [ -z "$r_gl" ] || set -- "$@" "$r_gl/-/releases/$r_tag/downloads/$r_name"
      [ -z "$r_gh" ] || set -- "$@" "$r_gh/releases/download/$r_tag/$r_name"
      "$REPO/tools/make-pointer.sh" --source-url "$r_source" "$r_src/$r_name" "$r_name" "$@" > "$r_dir/$r_name.pointer"
    fi
  done
  sign_release "$r_dir" "$r_key"
}

###################################################### the two clients

# The client comes from a clone of its own repository,
# tcz-pointer-fetch-tcz, next to this one (CLIENT_DIR, ../ by default;
# make passes it). The tests pack it with tools/make-tcz.sh, with the
# same files and .info template the kit uses there.
CLIENT_DIR=${CLIENT_DIR:-../tcz-pointer-fetch-tcz}
case $CLIENT_DIR in /*) ;; *) CLIENT_DIR=$REPO/$CLIENT_DIR ;; esac

# client_tcz OUT_DIR: tcz-pointer-fetch.tcz and its companions.
client_tcz()
{
  [ -f "$CLIENT_DIR/root/usr/local/bin/tcz-pointer-fetch" ] \
    || { echo "no client in $CLIENT_DIR: clone tcz-pointer-fetch-tcz there, or set CLIENT_DIR" >&2; return 1; }
  c_version=$(sed -n '$s/.* //p' "$CLIENT_DIR/info/changelog.txt")
  "$REPO/tools/make-tcz.sh" "$CLIENT_DIR/root" "$1" tcz-pointer-fetch.tcz "$c_version" \
    "$CLIENT_DIR/info/tcz-pointer-fetch.tcz.info.in" "$CLIENT_DIR/info/changelog.txt" \
    "$CLIENT_DIR/info/tcz-pointer-fetch.tcz.dep" > /dev/null
}

# pointer_mirrors_tcz OUT_DIR VERSION PUBLIC_KEY BASE...: a test
# pointer-mirrors.tcz listing each BASE with PUBLIC_KEY. The files are
# the ones tcz-pointer-fetch reads, as pointer-mirrors-tcz makes them:
# usr/local/share/pointer-mirrors/list, one "mirror BASE KEY_FILE"
# line a base, and the key, named after the first 16 hex digits of
# the sha256 of its DER form.
pointer_mirrors_tcz()
{
  p_out=$1 p_version=$2 p_key=$3
  shift 3
  p_root=$(mktemp -d)
  p_share=$p_root/usr/local/share/pointer-mirrors
  mkdir -p "$p_share"
  p_name=mirror-$(openssl pkey -pubin -in "$p_key" -outform DER | sha256sum | cut -c 1-16).pem
  openssl pkey -pubin -in "$p_key" -out "$p_share/$p_name"
  for p_base in "$@"; do echo "mirror $p_base $p_name"; done > "$p_share/list"
  echo "2026/12/01 Version $p_version" > "$p_root.changelog"
  "$REPO/tools/make-tcz.sh" "$p_root" "$p_out" pointer-mirrors.tcz "$p_version" \
    "$REPO/tests/sample.tcz.info.in" "$p_root.changelog" > /dev/null
  rm -rf "$p_root" "$p_root.changelog"
}
