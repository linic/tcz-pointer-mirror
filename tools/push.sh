#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Puts this repository's branch on GitLab and GitHub, and checks that
# both have it: "make push", and the last step of "make publish-site",
# with config.mk's MIRROR_GITLAB and MIRROR_GITHUB. Each host's Pages
# job then publishes site/.
#
# A copy of tcz-kit's bin/tcz-push, which packages use: keep the two
# the same, but for their names, the lines on submodules (this
# repository has none) and what the note on a private project says.
#
#   tools/push.sh [--create] GITLAB_URL GITHUB_URL
#
# GITLAB_URL is the GitLab project (https://gitlab.com/GROUP/NAME),
# GITHUB_URL the GitHub repository (https://github.com/OWNER/NAME);
# '' for one leaves that host out. Run it from the repository's top
# folder, on the branch to push. It works on any repository, not only
# the mirror's.
#
# What it does, in order:
#
#   1. Is each project there? A public one answers an anonymous git
#      ls-remote, so once both are public, glab and gh aren't needed.
#      Otherwise glab or gh, signed in, says whether it's private or
#      not there. One that isn't there stops everything, with nothing
#      changed on this machine or on the hosts: a typo in config.mk
#      would otherwise make a new public repository. --create ("make
#      push CREATE=yes") makes it instead, public and empty. Pages
#      still has to be turned on for each, once (docs/HOSTING.md).
#   2. origin, git's name for where a repository is pushed. A remote
#      fetches from one address but may push to several
#      (remote.origin.pushurl): origin gets both projects as push
#      addresses, so a plain "git push" reaches both too. What's
#      there already stays: an origin cloned from either project
#      still fetches from it. An origin that's a git bundle, in a
#      clone made from one, is renamed "bundle", so a newer bundle can
#      still be pulled from it.
#   3. git push. Git pushes to one address after the other, and goes
#      on to the next when one refuses.
#   4. Each host is asked which commit its branch is at. git status
#      can't say: git keeps one origin/main for both addresses, and
#      moves it when either one takes the push.
#
# It ends with a line per host, and with status 1 if one of them
# doesn't have HEAD: fix what git said, then run it again. Nothing is
# ever forced, and tags aren't pushed.
#
# New addresses are SSH or HTTPS as glab and gh are set up to use
# (their git_protocol setting), HTTPS without them. git needs its own
# way in: an SSH key on both accounts, or, over HTTPS, a credential
# helper ("gh auth setup-git"; "glab auth login" offers one).
#
# Runs on the machine that runs the scan. Needs git, and glab and gh
# as above.
##################################################################

set -eu

die() { echo "push.sh: $*" >&2; exit 1; }
say() { echo "push.sh: $*"; }
# need COMMAND DEBIAN_PACKAGE: stop if COMMAND isn't installed.
need()
{
  command -v "$1" > /dev/null 2>&1 \
    || die "'$1' is missing. On Debian or Ubuntu: sudo apt-get install $2"
}

usage="usage: tools/push.sh [--create] GITLAB_URL GITHUB_URL"
create=no
if [ "${1:-}" = --create ]; then create=yes; shift; fi
[ $# -eq 2 ] || die "$usage"
gitlab_url=${1%/}
github_url=${2%/}
[ -n "$gitlab_url$github_url" ] || die "no URL: give GitLab's, GitHub's or both"
need git git

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# check_url URL: https://HOST/OWNER/NAME, plain characters only (it
# becomes an argument of git, glab and gh).
check_url()
{
  case $1 in
    *[!A-Za-z0-9._/:-]*|*//*//*|*.git) die "'$1' isn't a project's address: https://HOST/OWNER/NAME, without .git" ;;
    https://*/*/*) ;;
    *) die "'$1' isn't a project's address: https://HOST/OWNER/NAME" ;;
  esac
}
[ -z "$gitlab_url" ] || check_url "$gitlab_url"
[ -z "$github_url" ] || check_url "$github_url"

# host_of URL, path_of URL: https://HOST/PATH's two parts.
host_of() { printf '%s\n' "$1" | sed 's|^https://\([^/]*\)/.*|\1|'; }
path_of() { printf '%s\n' "$1" | sed 's|^https://[^/]*/||'; }

# project_of ADDRESS: HOST/PATH, whichever way git writes the address:
#   https://gitlab.com/GROUP/NAME.git    git@gitlab.com:GROUP/NAME.git
#   ssh://git@gitlab.com:22/GROUP/NAME   (user, port and .git dropped)
project_of()
{
  printf '%s\n' "$1" | sed -e 's|^[a-z+]*://||' -e 's|^[^@/]*@||' \
    -e 's|^\([^/:]*\):[0-9][0-9]*/|\1/|' -e 's|^\([^/:]*\):|\1/|' -e 's|/*$||' -e 's|\.git$||'
}

# origin_push_address URL: origin's push address for URL's project, or
# nothing. Read from git config: "git remote -v" shows an address
# after url.*.insteadOf has rewritten it.
origin_push_address()
{
  git config --get-all remote.origin.pushurl | while read -r a; do
    if [ "$(project_of "$a")" = "$(project_of "$1")" ]; then echo "$a"; break; fi
  done
}

# ---------------------------------------------------------------
# This repository: a branch with a commit, and an origin that can take
# the two addresses. Checked first: nothing is changed or created for
# a repository that can't be pushed.

top=$(git rev-parse --show-toplevel) || die "not a git repository"
# In a folder of a larger repository, it's the larger one that would
# be pushed.
[ "$top" = "$(pwd -P)" ] || die "this folder is part of the repository $top: run it from there, if that's the one to push"
branch=$(git symbolic-ref --quiet --short HEAD) \
  || die "HEAD isn't on a branch (git switch main): nothing to push"
head=$(git rev-parse --verify --quiet HEAD) || die "no commit yet on $branch: nothing to push"

fetch=$(git config --get remote.origin.url || true)
from_bundle=no
case $fetch in
  '') ;;
  *.bundle) from_bundle=yes ;;
  *)
    case $(project_of "$fetch") in
      "$(project_of "${gitlab_url:-none}")"|"$(project_of "${github_url:-none}")") ;;
      *) die "origin is $fetch, which is neither project: git remote rename origin OTHER_NAME, then run this again" ;;
    esac ;;
esac
if [ "$from_bundle" = yes ] && git config --get remote.bundle.url > /dev/null; then
  die "origin is a git bundle, and there's a remote named bundle already: git remote remove one of them, then run this again"
fi

# ---------------------------------------------------------------
# 1. Is each project there?

# asked TOOL STATUS: what TOOL's (glab's, gh's) answer, in
# $tmp/answer, says of the project: "private" (it answered, and it
# isn't public) or "missing" (404: both hosts say that too of a
# private project the account can't see, and creating it then fails).
# Anything else (gh not signed in, no network) stops.
asked()
{
  if [ "$2" -eq 0 ]; then
    echo private
  elif grep -q 'HTTP 404' "$tmp/answer"; then
    echo missing
  else
    cat "$tmp/answer" >&2
    die "$1 can't say whether the project is there (see above): is it signed in ($1 auth status)?"
  fi
}

# state_of TOOL URL: public, private or missing. The empty
# credential.helper takes git's helpers out, or git would sign in by
# itself and a private project would look public.
state_of()
{
  if GIT_TERMINAL_PROMPT=0 git -c credential.helper= ls-remote "$2.git" > /dev/null 2>&1; then
    echo public
    return 0
  fi
  command -v "$1" > /dev/null 2>&1 \
    || die "$2 doesn't answer an anonymous read, and $1, which could say why, isn't installed"
  answer=0
  case $1 in
    # GitLab's API takes a project's path as one URL segment.
    glab) glab api --hostname "$(host_of "$2")" "projects/$(path_of "$2" | sed 's|/|%2F|g')" \
            > "$tmp/answer" 2>&1 < /dev/null || answer=$? ;;
    gh) gh api --hostname "$(host_of "$2")" "repos/$(path_of "$2")" \
            > "$tmp/answer" 2>&1 < /dev/null || answer=$? ;;
  esac
  asked "$1" "$answer"
}

gitlab_state=
github_state=
[ -z "$gitlab_url" ] || gitlab_state=$(state_of glab "$gitlab_url")
[ -z "$github_url" ] || github_state=$(state_of gh "$github_url")

if [ "$create" = no ]; then
  missing=
  [ "$gitlab_state" != missing ] || missing=$gitlab_url
  [ "$github_state" != missing ] || missing="$missing${missing:+ and }$github_url"
  [ -z "$missing" ] || die "not there, or hidden from the account glab or gh is signed in with: $missing. Nothing was changed.
If the address and the account are right, make push CREATE=yes (tools/push.sh --create) creates it, public, then pushes."
fi

# glab and gh ask questions on a terminal: with no input, they don't.
if [ "$gitlab_state" = missing ]; then
  say "creating $gitlab_url, public"
  glab repo create "$gitlab_url" --public --defaultBranch "$branch" < /dev/null \
    || die "glab couldn't create $gitlab_url (see above). Run this again once that's fixed."
fi
if [ "$github_state" = missing ]; then
  say "creating $github_url, public"
  gh repo create "${github_url#https://}" --public < /dev/null \
    || die "gh couldn't create $github_url (see above). Run this again once that's fixed."
fi

# ---------------------------------------------------------------
# 2. origin, with a push address for each project.

# address_of TOOL URL: the address git will use for URL's project:
# origin's own if it's there, else SSH or HTTPS as TOOL is set up.
address_of()
{
  if [ -n "$fetch" ] && [ "$(project_of "$fetch")" = "$(project_of "$2")" ]; then
    echo "$fetch"
    return 0
  fi
  protocol=
  if command -v "$1" > /dev/null 2>&1; then
    protocol=$("$1" config get git_protocol --host "$(host_of "$2")" 2> /dev/null < /dev/null || true)
  fi
  if [ "$protocol" = ssh ]; then
    echo "git@$(host_of "$2"):$(path_of "$2").git"
  else
    echo "$2.git"
  fi
}

# add_push_address TOOL URL: unless origin has one for this project.
add_push_address()
{
  [ -z "$(origin_push_address "$2")" ] || return 0
  a=$(address_of "$1" "$2")
  git config --add remote.origin.pushurl "$a"
  say "origin now pushes to $a"
}

if [ "$from_bundle" = yes ]; then
  git remote rename origin bundle
  say "the remote origin, $fetch, is now named bundle"
  fetch=
fi
# A new origin fetches from GitLab, or from GitHub when it's alone.
if [ -z "$fetch" ]; then
  if [ -n "$gitlab_url" ]; then fetch=$(address_of glab "$gitlab_url"); else fetch=$(address_of gh "$github_url"); fi
  git remote add origin "$fetch"
  say "origin now fetches from $fetch"
fi
# The first push address replaces the fetch address for pushing, so
# each project needs its own, the one origin fetches from included.
[ -z "$gitlab_url" ] || add_push_address glab "$gitlab_url"
[ -z "$github_url" ] || add_push_address gh "$github_url"

# ---------------------------------------------------------------
# 3. The push. Its status alone doesn't say which host refused.

pushed=yes
git push --set-upstream origin "$branch" || pushed=no

# ---------------------------------------------------------------
# 4. What each host has, read the way git pushes there, so that a
# private project answers too.

status=0
# report URL STATE
report()
{
  if ! line=$(git ls-remote "$(origin_push_address "$1")" "refs/heads/$branch"); then
    say "FAILED: can't read $1"
    status=1
    return 0
  fi
  there=${line%%[!0-9a-f]*}
  if [ "$there" = "$head" ]; then
    say "ok: $1 has $branch at $head"
  else
    say "FAILED: $1 has $branch at ${there:-no commit}, not at $head"
    status=1
  fi
  if [ "$2" = private ]; then
    say "note: $1 is private: anyone checking the mirror's sources reads it anonymously, and GitHub Pages on a free account needs it public"
  fi
}
[ -z "$gitlab_url" ] || report "$gitlab_url" "$gitlab_state"
[ -z "$github_url" ] || report "$github_url" "$github_state"

[ "$status" -eq 0 ] || die "not every host has HEAD: fix what git says above, then run this again"
[ "$pushed" = yes ] || die "git push failed (see above), though each host above has HEAD: another push address of origin's? (git remote -v)"
