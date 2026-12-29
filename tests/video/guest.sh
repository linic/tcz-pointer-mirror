#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>
##################################################################
# Runs INSIDE Tiny Core, as tc, for make video (tests/video/run.sh):
# qemu-lab starts it, as the run.sh of the folder it's given (LAB is
# that folder, in the guest). It types each command at tc's prompt on
# the first screen (tty1), with qemu-lab's tcz-keys.sh, waits for the
# command to finish, and checks what it left. Each "== " line is a
# chapter of the video.
#
# The commands run on tty1, not under this script, so this script
# can't read their exit status: it waits until tty1's shell has no
# child process left (busy, below), then checks the files the
# command should have made.
##################################################################
set -u
# shellcheck source=/dev/null
. "$LAB/tcz-keys.sh"

GITLAB_PAGES=https://linichotmailca.gitlab.io/tcz-pointer-mirror/
GITHUB_PAGES=https://linic.github.io/tcz-pointer-mirror/

fail()
{
  echo "FAILED: $*"
  exit 1
}

# busy: tty1's shell (SHELL_PID) has a child process, a command it
# runs. /proc/PID/stat is "PID (NAME) STATE PPID ...": after the
# name's ")", the second field is the parent's PID. A builtin (cd, a
# comment) forks nothing, so it reads as done at once, which it is.
busy()
{
  cat /proc/[0-9]*/stat 2> /dev/null | awk -v shell="$SHELL_PID" '
    { sub(/.*\) /, ""); if ($2 == shell) found = 1 }
    END { exit !found }'
}

# run COMMAND [SECONDS]: type COMMAND and Return, then wait until it
# is done (600 s at most) and a second more, for the prompt.
run()
{
  tcz_type "$1" || fail "couldn't type: $1"
  tcz_keys ret > /dev/null || fail "couldn't press Return"
  sleep 2
  waited=0
  while busy; do
    [ "$waited" -lt "${2:-600}" ] || fail "still running after ${2:-600} s: $1"
    sleep 1
    waited=$((waited + 1))
  done
  sleep 1
}

# browse URL: lynx on URL, a few pages of it, then quit (q, then y to
# "Are you sure you want to quit?"). Lynx leaves its last screen on
# the console: clear, after it.
browse()
{
  tcz_type "lynx $1" || fail "couldn't type lynx $1"
  tcz_keys ret > /dev/null || fail "couldn't press Return"
  sleep 12
  # Space: the next page of it, three times.
  for _ in 1 2 3; do
    tcz_keys spc > /dev/null || fail "couldn't page down in lynx"
    sleep 4
  done
  tcz_keys q > /dev/null || fail "couldn't press q in lynx"
  sleep 1
  tcz_keys y > /dev/null || fail "couldn't press y in lynx"
  sleep 2
  waited=0
  while busy; do
    [ "$waited" -lt 30 ] || fail "lynx didn't quit"
    sleep 1
    waited=$((waited + 1))
  done
  sleep 1
  run clear
}

# tty1_shell: the PID of tc's shell on tty1, the one the keys reach:
# a shell whose standard input is tty1, as tcz_console_ready finds it.
tty1_shell()
{
  for fd in /proc/[0-9]*/fd/0; do
    [ "$(readlink "$fd" 2> /dev/null)" = /dev/tty1 ] || continue
    pid=${fd#/proc/}
    pid=${pid%%/*}
    case $(cat "/proc/$pid/comm" 2> /dev/null) in
      sh | ash | bash) echo "$pid"; return 0 ;;
    esac
  done
  return 1
}

echo "== tc's prompt"
tcz_console_ready 60 || fail "no shell on tty1"
# Found once, now: a command it runs can be a shell on tty1 too.
SHELL_PID=$(tty1_shell) || fail "no shell on tty1"
echo "tty1's shell: $SHELL_PID"
run clear

echo "== https and lynx, from the official mirror"
run "tce-load -wi openssl ca-certificates lynx"
[ -e /usr/local/tce.installed/lynx ] || fail "lynx isn't loaded"
[ -e /usr/local/tce.installed/ca-certificates ] || fail "ca-certificates isn't loaded"
# EXTRA_CA (tests/video/run.sh): a network's own CA, for the https
# lynx and wget see there. Not typed: on a plain network there's none.
extra_ca=""
for ca in "$LAB"/extra-ca-*.pem; do
  [ -f "$ca" ] || continue
  name=$(basename "$ca" .pem)
  sudo cp "$ca" "/usr/local/etc/ssl/certs/$name.pem"
  sudo ln -sf "$name.pem" "/usr/local/etc/ssl/certs/$(openssl x509 -hash -noout -in "$ca").0"
  extra_ca=yes
done
# Such a network's proxy can also refuse HTTP/1.0, which lynx asks
# for by default, with "426 Upgrade Required": there, lynx asks for
# HTTP/1.1 (lynx.cfg's HTTP_PROTOCOL). lynx.cfg is a link into the
# extension's read-only squashfs, so a copy takes its place.
if [ -n "$extra_ca" ]; then
  echo "trusted EXTRA_CA's certificates"
  cfg=/usr/local/etc/lynx.cfg
  original=$(readlink -f "$cfg")
  sudo rm -f "$cfg"
  { cat "$original"; echo "HTTP_PROTOCOL:1.1"; } | sudo tee "$cfg" > /dev/null
  echo "lynx asks for HTTP/1.1 (EXTRA_CA's network)"
fi

echo "== lynx on the GitLab Pages copy"
browse "$GITLAB_PAGES"

echo "== lynx on the GitHub Pages copy"
browse "$GITHUB_PAGES"

echo "== the page as text, from each copy"
run "lynx -dump -nolist -width=1000 $GITLAB_PAGES > gitlab.txt"
run "lynx -dump -nolist -width=1000 $GITHUB_PAGES > github.txt"
run "cmp gitlab.txt github.txt && echo the same page on both copies"
grep -q 'tce-load -i tcz-pointer-fetch pointer-mirrors' "$HOME/gitlab.txt" || fail "gitlab.txt doesn't have the page's step 3"
cmp -s "$HOME/gitlab.txt" "$HOME/github.txt" || fail "the two copies' pages differ"

# The lines of the "From GitLab" way, for each client: sed keeps
# each part from "From GitLab" to "Or from GitHub", grep its
# commands. Then step 3's lines, without filetool.sh -b: this boot
# saves nothing (norestore), so it has nowhere to write.
echo "== the commands, picked out of the page"
run "sed -n '/From GitLab/,/Or from GitHub/p' gitlab.txt | grep -E '^(cd|wget|md5sum|cmp) ' > install.sh"
run "grep -E '^(tce-load -i|echo https)' gitlab.txt >> install.sh"
run "cat install.sh"
[ "$(grep -c '^md5sum -c' "$HOME/install.sh")" -eq 2 ] || fail "install.sh doesn't check both clients' md5"

echo "== the commands, run"
run clear
run "sh install.sh"
[ -e /usr/local/tce.installed/tcz-pointer-fetch ] || fail "tcz-pointer-fetch isn't loaded"
[ -e /usr/local/tce.installed/pointer-mirrors ] || fail "pointer-mirrors isn't loaded"
[ "$(cat /opt/tcemirror)" = "${GITLAB_PAGES}tinycore/" ] || fail "/opt/tcemirror is $(cat /opt/tcemirror)"
run "# no filetool.sh -b: this boot saves nothing"

echo "== an extension through a pointer"
run clear
run "tcz-pointer-fetch --mirrors"
run "tce-load -wi gurk" 1200
[ -e /usr/local/tce.installed/gurk ] || fail "gurk isn't installed"
run "gurk --version"
sleep 4

echo "== the end"
echo "video.sh: done"
