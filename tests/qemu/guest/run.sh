#!/bin/sh

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# The tests that run INSIDE official Tiny Core 17.x, as root, from
# the test disk (see bootlocal.sh). tests/qemu/run.sh prepared the
# fake hosts on the machine running QEMU, which the guest reaches at
# 10.0.2.2 (QEMU's user networking), and wrote expect.sh: ports,
# md5s of the files it published, and MODE:
#
#   fake   everything against the fake GitHub, GitLab, Pages and
#          official mirror (deterministic, no internet needed)
#   real   bootstrap from the real repo.tinycorelinux.net, pointers
#          to real files on github.com and gitlab.com
#
# Prints "ok", "FAIL" or "info" lines; the host counts them.
##################################################################

cd "$(dirname "$0")" || exit 1
# shellcheck disable=SC1091
. ./expect.sh

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
OPTIONAL=/tmp/tce/optional
PAGES=https://pages.test:$HTTPS_PORT
PASSED=0
FAILED=0

check()
{
  description=$1
  shift
  # set -e only works outside an "if" (see tests/lib.sh); set -x
  # shows which command failed.
  (set -ex; "$@") > /tmp/check.log 2>&1
  status=$?
  if [ "$status" -eq 0 ]; then
    PASSED=$((PASSED + 1))
    echo "ok    $description"
  else
    FAILED=$((FAILED + 1))
    echo "FAIL  $description"
    sed 's/^/      | /' /tmp/check.log | tail -n 60
  fi
}

info() { echo "info  $*"; }

# tce-load refuses to run as root: run things as user tc, the way
# you would at the Tiny Core prompt.
as_tc() { su tc -c "export PATH=$PATH; $*"; }

md5_of() { md5sum "$1" | cut -d ' ' -f 1; }

# trust FILE NAME: adds a CA to what openssl (so busybox wget) trusts.
# openssl looks certificates up by the hash of their subject.
trust()
{
  cp "$1" "/usr/local/etc/ssl/certs/$2.pem"
  ln -sf "$2.pem" "/usr/local/etc/ssl/certs/$(openssl x509 -hash -noout -in "$1").0"
}

############################################################ setup

waited=0
while ! route -n | grep -q '^0\.0\.0\.0' && [ "$waited" -lt 30 ]; do
  sleep 1
  waited=$((waited + 1))
done
# Every made-up host is the machine running QEMU.
echo "10.0.2.2 pages.test pages2.test github.test assets.test gitlab.test broken.test mirror.test other.test" >> /etc/hosts
info "Tiny Core $(sed -n "s/^VERSION_ID=//p" /etc/os-release), kernel $(uname -r), $(grep -m 1 'model name' /proc/cpuinfo | cut -d: -f2-)"

############################################################ bootstrap

bootstrap()
{
  echo "$OFFICIAL_MIRROR" > /opt/tcemirror
  as_tc tce-load -wi openssl ca-certificates
  [ -f /usr/local/tce.installed/openssl ]
  [ -f /usr/local/tce.installed/ca-certificates ]
  trust ca.pem tcz-pointer-mirror-test-ca
  for extra in extra-ca-*.pem; do
    [ -f "$extra" ] && trust "$extra" "${extra%.pem}"
  done
  true
}
check "stock tce-load: openssl and ca-certificates from $OFFICIAL_MIRROR (plain http)" bootstrap

https_control()
{
  busybox wget -q -O /tmp/hello.txt "$PAGES/hello.txt"
  grep -qx 'hello over https' /tmp/hello.txt
}
check "busybox wget fetches https (it runs openssl s_client)" https_control

# Does busybox wget check that the certificate is for the host it
# asked for? WRONG_PORT presents a valid certificate for other.test.
right_name()
{
  # The fake hosts pick a site by the first path part when they don't
  # know the host name.
  busybox wget -q -O /tmp/right "https://other.test:$WRONG_PORT/pages.test/hello.txt"
  grep -qx 'hello over https' /tmp/right
}
check "control: the other.test certificate works when other.test is asked for" right_name
wrong_name()
{
  if busybox wget -q -O /tmp/wrong "https://pages.test:$WRONG_PORT/hello.txt"; then return 1; fi
  [ ! -s /tmp/wrong ]
}
check "busybox wget refuses that valid certificate when pages.test is asked for (host name checked)" wrong_name

# both_hosts_agree FILE: the front page's commands said, for each
# client, that the md5 is the same on both hosts.
both_hosts_agree()
{
  grep -qx 'tcz-pointer-fetch.tcz: the same on both hosts' "$1" \
    && grep -qx 'pointer-mirrors.tcz: the same on both hosts' "$1"
}

install_client()
{
  if [ "$MODE" = fake ]; then
    # As a new user does it: the front page's commands, copied from
    # the page, for both clients from GitLab; then from GitHub, as an
    # update does it (wget -O replaces the files); then its step 3's
    # tce-load.
    for steps in front-page-steps.sh front-page-steps2.sh; do
      as_tc sh "./$steps" > /tmp/steps.out 2> /tmp/steps.err || { cat /tmp/steps.out /tmp/steps.err; return 1; }
      cat /tmp/steps.out
      grep -qx 'tcz-pointer-fetch.tcz: OK' /tmp/steps.out
      grep -qx 'pointer-mirrors.tcz: OK' /tmp/steps.out
      both_hosts_agree /tmp/steps.out
    done
    as_tc tce-load -i tcz-pointer-fetch pointer-mirrors
    grep -q "^mirror $MIRROR_BASE mirror-" /usr/local/share/pointer-mirrors/list
  else
    # By hand, from the test disk.
    cp tcz-pointer-fetch.tcz tcz-pointer-fetch.tcz.md5.txt tcz-pointer-fetch.tcz.dep $OPTIONAL/
    as_tc tce-load -i tcz-pointer-fetch
  fi
  [ -f /usr/local/tce.installed/tcz-pointer-fetch ]
  [ "$(tcz-pointer-patch status | grep -c ': patched$')" -eq 5 ]
  grep -q '^fallback http://repo.tinycorelinux.net/' /opt/tcz-pointer-fetch.conf
  # The tests' official mirror instead of the real one.
  echo "fallback $OFFICIAL_MIRROR" > /opt/tcz-pointer-fetch.conf
  grep -c tcz-pointer-fetch /usr/bin/tce-load
}
if [ "$MODE" = fake ]; then
  evil_client()
  {
    # The page's commands from GitHub, where tcz-pointer-fetch.tcz was
    # changed with a matching .md5.txt: md5sum -c passes, and the
    # comparison with GitLab's md5 stops them.
    if as_tc sh ./front-page-steps-evil.sh > /tmp/evil.out 2> /tmp/evil.err; then return 1; fi
    cat /tmp/evil.out
    grep -qx 'tcz-pointer-fetch.tcz: OK' /tmp/evil.out
    if grep -q 'the same on both hosts' /tmp/evil.out; then return 1; fi
  }
  check "the front page's commands from a host whose client was changed: the other host's md5 stops them" evil_client
  how="tcz-pointer-fetch and pointer-mirrors as the site's front page says: from GitLab, then GitHub, each checked against the other"
else
  how="tcz-pointer-fetch by hand, from the test disk"
fi
check "stock tce-load installs $how; it patches tce-load, tce-update, tce-fetch.sh, provides.sh, depends-on.sh" install_client

############################################################ fake hosts

if [ "$MODE" = fake ]; then

  # The mirror's tinycore tree, as a user writes it.
  echo "${MIRROR_BASE}tinycore/" > /opt/tcemirror

  mirror_list()
  {
    tcz-pointer-fetch --mirrors > /tmp/mirrors
    cat /tmp/mirrors
    sed -n 1p /tmp/mirrors | grep -qx 'targets: tinycore'
    sed -n 2p /tmp/mirrors | grep -qx "pointers: ${MIRROR_BASE}tinycore/$SUB"
    sed -n 3p /tmp/mirrors | grep -qx "pointers: ${MIRROR_BASE2}tinycore/$SUB"
    sed -n 4p /tmp/mirrors | grep -qx "plain:    $OFFICIAL_MIRROR$SUB"
  }
  check "tcz-pointer-fetch --mirrors: the tinycore tree of each copy of the mirror (no TCZ_TARGETS in stock Tiny Core), then the official mirror" mirror_list

  pointer_install()
  {
    as_tc tce-load -wi hello
    [ "$(as_tc hello)" = "hello 1" ]
    [ "$(as_tc greet)" = "greetings from greet.tcz" ]
    [ "$(md5_of $OPTIONAL/hello.tcz)" = "$HELLO1_MD5" ]
    [ ! -e $OPTIONAL/hello.tcz.part ]
    grep -qx hello.tcz /tmp/tce/onboot.lst
  }
  check "tce-load -wi hello: hello.tcz and its dependency greet.tcz, through the mirror's signed pointers (GitLab's release link, 302)" pointer_install

  official_dependency()
  {
    as_tc tce-load -wi app
    [ "$(as_tc app)" = "app uses libzstd" ]
    [ -f /usr/local/tce.installed/libzstd ]
    [ "$(md5_of $OPTIONAL/libzstd.tcz)" = "$LIBZSTD_MD5" ]
  }
  check "tce-load -wi app: app.tcz from the index, its official dependency libzstd.tcz from the fallback mirror" official_dependency

  failover()
  {
    as_tc tce-load -wi flaky 2>&1 | tee /tmp/flaky.log
    # Kept on the disk: tcz-pointer-fetch-tcz's docs/CLIENT.md shows it as tcz-pointer-fetch's messages.
    cp /tmp/flaky.log flaky.log
    [ "$(as_tc flaky)" = "flaky works" ]
    grep -q 'broken.test:[0-9]*/status/500/x failed' /tmp/flaky.log
    grep -q 'broken.test:[0-9]*/corrupt/.* sent the wrong file' /tmp/flaky.log
    grep -q 'verified size sha256$' /tmp/flaky.log
  }
  check "tce-load -wi flaky: URL 1 answers 500, URL 2 sends a corrupted copy, URL 3 (GitLab) is installed" failover

  all_bad()
  {
    if as_tc tce-load -wi bad; then return 1; fi
    [ ! -e $OPTIONAL/bad.tcz ]
    [ ! -e $OPTIONAL/bad.tcz.part ]
    [ ! -e /usr/local/tce.installed/bad ]
  }
  check "tce-load -wi bad: every URL sends a wrong file; tce-load fails and nothing is installed" all_bad

  copy_down()
  {
    # The GitLab Pages copy out of reach, as if its host were down.
    cp /etc/hosts /tmp/hosts.saved
    echo "127.0.0.1 pages.test" > /tmp/hosts.new
    grep -v '^10\.0\.2\.2 ' /tmp/hosts.saved >> /tmp/hosts.new
    echo "10.0.2.2 pages2.test github.test assets.test gitlab.test broken.test mirror.test other.test" >> /tmp/hosts.new
    cp /tmp/hosts.new /etc/hosts
    as_tc tce-load -wi spare 2>&1 | tee /tmp/copy.log
    cp /tmp/hosts.saved /etc/hosts
    [ "$(as_tc spare)" = "spare works" ]
    grep -q "pages.test:$HTTPS_PORT/m can't be reached; the same mirror's copy at https://pages2.test:$HTTPS_PORT/m is tried instead" /tmp/copy.log
  }
  check "the GitLab Pages copy out of reach: spare.tcz from the GitHub Pages copy (same key), not from the official mirror" copy_down

  update()
  {
    # The site after release 2, as a second base URL of the mirror.
    cp /opt/tcz-pointer-fetch.conf /tmp/conf.saved
    echo "mirror-base $PAGES/m2/" >> /opt/tcz-pointer-fetch.conf
    echo "$PAGES/m2/tinycore/" > /opt/tcemirror
    as_tc tce-update query $OPTIONAL > /tmp/query.log 2>&1
    grep -q hello.tcz /tmp/query.log
    if grep -q 'greet.tcz\|libzstd.tcz\|openssl.tcz' /tmp/query.log; then return 1; fi
    as_tc tce-update update $OPTIONAL/hello.tcz
    [ "$(md5_of $OPTIONAL/upgrade/hello.tcz)" = "$HELLO2_MD5" ]
    echo "${MIRROR_BASE}tinycore/" > /opt/tcemirror
    cp /tmp/conf.saved /opt/tcz-pointer-fetch.conf
  }
  check "tce-update: only hello.tcz is out of date (md5.db merged with the official one); hello 2 comes through its pointer" update

  signed()
  {
    rm -rf /tmp/sig
    mkdir /tmp/sig
    cd /tmp/sig
    tcz-pointer-fetch -c "$PAGES/signed/$SUB/greet.tcz" 2> err
    [ "$(md5_of greet.tcz)" = "$GREET_MD5" ]
    grep -q 'pointer signed by /usr/local/share/pointer-mirrors/mirror-' err
    rm greet.tcz
    if tcz-pointer-fetch -c "$PAGES/tampered/$SUB/greet.tcz"; then return 1; fi
    [ ! -e greet.tcz ]
  }
  check "Tiny Core's openssl checks the mirror's Ed25519 signatures (key from pointer-mirrors.tcz): signed pointer accepted, modified one refused" signed

  revert()
  {
    tcz-pointer-patch revert
    [ "$(tcz-pointer-patch status | grep -c ': unpatched$')" -eq 5 ]
    if grep -q tcz-pointer-fetch /usr/bin/tce-load; then return 1; fi
    # Stock tce-load can't install a pointer-only extension.
    if as_tc tce-load -w big; then return 1; fi
    tcz-pointer-patch apply
  }
  check "tcz-pointer-patch revert: tce-load is stock again, and then can't download a pointer-only extension" revert

  targets()
  {
    # big.tcz is only in the tinycore-pentium2 tree.
    if as_tc tce-load -wi big; then return 1; fi
    [ ! -e $OPTIONAL/big.tcz ]
    # A product that runs tinycore-pentium2 says so in /etc/os-release.
    echo 'TCZ_TARGETS="tinycore-pentium2 tinycore"' >> /etc/os-release
    tcz-pointer-fetch --mirrors > /tmp/mirrors
    cat /tmp/mirrors
    sed -n 2p /tmp/mirrors | grep -qx "pointers: ${MIRROR_BASE}tinycore-pentium2/$SUB"
    sed -n 3p /tmp/mirrors | grep -qx "pointers: ${MIRROR_BASE}tinycore/$SUB"
    as_tc tce-load -wi big
    [ "$(md5_of $OPTIONAL/big.tcz)" = "$BIG_MD5" ]
  }
  check "TCZ_TARGETS in /etc/os-release: big.tcz, only in the tinycore-pentium2 tree, is refused, then installed once the machine says it runs that target" targets
fi

############################################################ real hosts

if [ "$MODE" = real ]; then

  printf '%s\n' "fallback $OFFICIAL_MIRROR" "trusted-key /mnt/sda/mirror.pem.pub" > /opt/tcz-pointer-fetch.conf

  real_github()
  {
    rm -rf /tmp/real
    mkdir /tmp/real
    cd /tmp/real
    # These test files aren't squashfs images: no verify.d hooks.
    TCZ_POINTER_FETCH_HOOKS=/nonexistent tcz-pointer-fetch -c "$PAGES/real/$SUB/real-github.tcz"
    [ "$(md5_of real-github.tcz)" = "$REAL_GITHUB_MD5" ]
  }
  check "a pointer to a real GitHub release asset (github.com, 302 to its CDN)" real_github

  real_gitlab()
  {
    cd /tmp/real
    TCZ_POINTER_FETCH_HOOKS=/nonexistent tcz-pointer-fetch -c "$PAGES/real/$SUB/real-gitlab.tcz" 2>&1 | tee /tmp/real-gitlab.log
    [ "$(md5_of real-gitlab.tcz)" = "$REAL_GITLAB_MD5" ]
    grep -q 'github.com.*failed' /tmp/real-gitlab.log
  }
  check "a pointer whose GitHub URL is missing (404) and whose GitLab URL (release link, 302 to the package) works" real_gitlab

  real_official()
  {
    as_tc tce-load -wi libzstd
    [ -f /usr/local/tce.installed/libzstd ]
  }
  check "tce-load -wi libzstd: not on the index, so from the real official mirror (fallback)" real_official
fi

echo
echo "guest: $PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
