#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Tests tools/push.sh and make push without GitLab or GitHub: two local
# bare repositories as the hosts, which git reaches at https and ssh
# addresses (url.*.insteadOf), and stand-ins for glab and gh that
# answer whether a project is there, make its bare repository when
# asked to create it, and record their arguments.
#
#   - What it refuses, with nothing changed: no URL, an odd one, a
#     detached HEAD, a folder of a larger repository, an origin that's
#     neither project, projects that aren't there (no --create), glab
#     not signed in.
#   - --create in a clone of a git bundle: both projects made, the
#     bundle's remote kept as "bundle", origin set, both hosts at HEAD.
#     Then again: nothing to create, glab and gh not called.
#   - A plain git push reaches both hosts.
#   - A host that refuses, first or second: the other one has HEAD,
#     the line and the status say which hasn't, and the next run
#     finishes.
#   - An origin cloned from one of the two; SSH addresses; a private
#     project; one host only.
#   - make push in a copy of this repository, with and without
#     CREATE=yes.
#
# The same checks as tcz-kit's tests/push/run.sh, for its tcz-push,
# but for the kit/ submodule's and the package's. Needs git. "make
# test" runs it.
#
# usage: tests/push/run.sh
##################################################################

set -eu
here=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$here/../.." && pwd)
die() { echo "push test: $*" >&2; exit 1; }
say() { echo "push test: $*"; }
command -v git > /dev/null 2>&1 || die "git is missing"

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
status=0

result()
{
  if [ "$2" -eq 0 ]; then
    echo "ok: $1"
  else
    echo "FAILED: $1"
    status=1
  fi
}

# expect DESCRIPTION COMMAND...: the command succeeds.
expect()
{
  description=$1
  shift
  if "$@" > /dev/null 2>&1; then result "$description" 0; else result "$description" 1; fi
}

gl=https://gitlab.example.invalid/test/foo-tcz
gh=https://github.example.invalid/test/foo-tcz
gl_ssh=git@gitlab.example.invalid:test/foo-tcz.git
gh_ssh=git@github.example.invalid:test/foo-tcz.git
mkdir -p "$work/bin"

# git with settings of its own, not this machine's: who commits, and
# where the hosts' addresses lead: $hosts/gitlab.git and
# $hosts/github.git. The https address of the project named PRIVATE
# (gitlab, github or none) leads nowhere, as an anonymous read of it
# would.
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$work/gitconfig"
settings()
{
  : > "$GIT_CONFIG_GLOBAL"
  git config --global user.name test
  git config --global user.email test@example.invalid
  git config --global init.defaultBranch main
  git config --global advice.detachedHead false
  git config --global protocol.file.allow always
  [ "$1" = gitlab ] || git config --global --add "url.$hosts/gitlab.git.insteadOf" "$gl.git"
  [ "$1" = github ] || git config --global --add "url.$hosts/github.git.insteadOf" "$gh.git"
  git config --global --add "url.$hosts/gitlab.git.insteadOf" "$gl_ssh"
  git config --global --add "url.$hosts/github.git.insteadOf" "$gh_ssh"
}

# The stand-ins, one script under two names: push.sh calls glab and
# gh with the same first words. $SIGNED_IN=no: "api" answers as gh
# does when nobody is signed in.
cat > "$work/bin/glab" << 'X'
#!/bin/sh
tool=${0##*/}
echo "$tool $*" >> "$CALLS"
case $tool in glab) repository=$HOSTS/gitlab.git ;; gh) repository=$HOSTS/github.git ;; esac
case "$1 $2" in
  "api --hostname")
    [ "$SIGNED_IN" = yes ] || { echo "To get started with GitHub CLI, please run:  gh auth login" >&2; exit 4; }
    [ -d "$repository" ] || { echo "$tool: Not Found (HTTP 404)" >&2; exit 1; }
    echo '{"visibility":"private"}' ;;
  "repo create") git init -q --bare "$repository" ;;
  "config get") echo "$PROTOCOL" ;;
esac
X
chmod +x "$work/bin/glab"
ln -s glab "$work/bin/gh"
export CALLS="$work/calls" SIGNED_IN=yes PROTOCOL=https

# new_hosts [NAME...]: two hosts with no project, but NAME's (gitlab,
# github), which hold the package's first commit. Each call has a
# folder of its own.
host_count=0
new_hosts()
{
  host_count=$((host_count + 1))
  hosts=$work/hosts-$host_count
  export HOSTS="$hosts"
  mkdir -p "$hosts"
  settings none
  for h in "$@"; do git clone -q --bare "$work/source" "$hosts/$h.git"; done
  : > "$CALLS"
}
# push FOLDER ARGS...: push.sh there, its output in push.log.
push()
{
  folder=$1
  shift
  (cd "$folder" && PATH="$work/bin:$PATH" "$REPO/tools/push.sh" "$@") > "$work/push.log" 2>&1
}
# pushed WHAT FOLDER ARGS...: push.sh succeeds.
pushed()
{
  what=$1
  shift
  if push "$@"; then result "$what" 0; else result "$what" 1; cat "$work/push.log"; fi
}
# refused WHY TEXT FOLDER ARGS...: push.sh stops, says TEXT, and
# leaves the clone's settings as they were and nothing created.
refused()
{
  why=$1
  text=$2
  shift 2
  before=$(git -C "$1" config --local --list)
  if push "$@"; then
    result "refused: $why" 1
  elif ! grep -qF -- "$text" "$work/push.log"; then
    result "refused: $why (but it didn't say '$text')" 1
    cat "$work/push.log"
  elif [ "$before" != "$(git -C "$1" config --local --list)" ] || grep -q 'repo create' "$CALLS"; then
    result "refused: $why (but something was changed)" 1
  else
    result "refused: $why" 0
  fi
}
# at HOST: the commit main is at there.
at() { git -C "$hosts/$1.git" rev-parse --verify --quiet refs/heads/main 2> /dev/null || echo none; }
# both_at FOLDER: both hosts have FOLDER's HEAD.
both_at() { [ "$(at gitlab) $(at github)" = "$(git -C "$1" rev-parse HEAD) $(git -C "$1" rev-parse HEAD)" ]; }
# origin_is FOLDER FETCH PUSH...: origin's addresses, as written in the
# clone's settings.
origin_is()
{
  folder=$1
  fetch=$2
  shift 2
  [ "$(git -C "$folder" config --get-all remote.origin.url)" = "$fetch" ] \
    && [ "$(git -C "$folder" config --get-all remote.origin.pushurl)" = "$(printf '%s\n' "$@")" ]
}
commit() { git -C "$1" commit -q --allow-empty -m "$2"; }
# clone NAME: the repository, cloned from its bundle.
clone() { git clone -q "$work/foo-tcz.bundle" "$work/$1"; }

# A repository: one commit, in a git bundle.
hosts=$work/hosts-0
settings none
git init -q "$work/source"
echo foo > "$work/source/file"
git -C "$work/source" add file
git -C "$work/source" commit -q -m first
git -C "$work/source" bundle create -q "$work/foo-tcz.bundle" HEAD main

# --- Refusals
new_hosts
clone r
refused "no URL at all" "no URL" "$work/r" '' ''
refused "an http URL" "isn't a project's address" "$work/r" http://gitlab.example.invalid/test/foo-tcz "$gh"
refused "a URL ending in .git" "without .git" "$work/r" "$gl.git" "$gh"
refused "a URL with no project" "isn't a project's address" "$work/r" https://gitlab.example.invalid/test "$gh"
refused "projects that aren't there" "$gl and $gh" "$work/r" "$gl" "$gh"
expect "saying what creates them" grep -q 'make push CREATE=yes' "$work/push.log"
SIGNED_IN=no
refused "glab not signed in" "glab auth status" "$work/r" "$gl" "$gh"
SIGNED_IN=yes
mkdir "$work/r/folder"
refused "a folder of a larger repository" "is part of the repository" "$work/r/folder" --create "$gl" "$gh"
git -C "$work/r" checkout -q --detach
refused "a detached HEAD" "isn't on a branch" "$work/r" --create "$gl" "$gh"
git -C "$work/r" checkout -q main
git -C "$work/r" remote set-url origin https://gitlab.example.invalid/test/another-tcz.git
refused "an origin that's another project" "neither project" "$work/r" --create "$gl" "$gh"

# --- Both created, from a clone of a bundle
new_hosts
clone b
pushed "--create, from a bundle: pushed" "$work/b" --create "$gl" "$gh"
expect "glab: the project's whole address, public, the branch as its default" \
  grep -qx "glab repo create $gl --public --defaultBranch main" "$CALLS"
expect "gh: HOST/OWNER/NAME, public" grep -qx "gh repo create github.example.invalid/test/foo-tcz --public" "$CALLS"
expect "both hosts have HEAD" both_at "$work/b"
expect "and it says so, host by host" \
  [ "$(grep -c "^push.sh: ok: https://.* has main at $(git -C "$work/b" rev-parse HEAD)\$" "$work/push.log")" -eq 2 ]
expect "origin fetches from GitLab and pushes to both" origin_is "$work/b" "$gl.git" "$gl.git" "$gh.git"
expect "main follows origin/main" [ "$(git -C "$work/b" rev-parse --abbrev-ref '@{upstream}')" = origin/main ]
expect "the bundle's remote is still there, as bundle" \
  [ "$(git -C "$work/b" config --get remote.bundle.url)" = "$work/foo-tcz.bundle" ]

: > "$CALLS"
commit "$work/b" second
pushed "again, with a new commit: pushed" "$work/b" "$gl" "$gh"
expect "both hosts have it" both_at "$work/b"
expect "with no call to glab or gh: both projects are public" [ ! -s "$CALLS" ]
expect "and origin as it was" origin_is "$work/b" "$gl.git" "$gl.git" "$gh.git"
commit "$work/b" third
git -C "$work/b" push -q > /dev/null 2>&1 || true
expect "a plain git push reaches both too" both_at "$work/b"

# --- A newer bundle, pulled from where the first one was
git clone -q "$work/b" "$work/newer"
commit "$work/newer" "from a newer bundle"
git -C "$work/newer" bundle create -q "$work/foo-tcz.bundle" HEAD main
git -C "$work/b" pull -q --ff-only bundle main > /dev/null 2>&1 || true
push "$work/b" "$gl" "$gh" || true
expect "a newer bundle's commit, pulled from bundle, reaches both" both_at "$work/newer"

# --- One host refuses: the second, then the first
# accepts HOST yes|no: whether it takes a push.
accepts()
{
  case $2 in yes) answer=0 ;; *) answer=1 ;; esac
  printf '#!/bin/sh\nexit %s\n' "$answer" > "$hosts/$1.git/hooks/pre-receive"
  chmod +x "$hosts/$1.git/hooks/pre-receive"
}
for h in github gitlab; do
  case $h in github) other=gitlab ;; gitlab) other=github ;; esac
  old=$(at "$h")
  accepts "$h" no
  commit "$work/b" "$h refuses this one"
  if push "$work/b" "$gl" "$gh"; then result "$h refuses: status 1" 1; else result "$h refuses: status 1" 0; fi
  expect "$other has HEAD all the same" [ "$(at "$other")" = "$(git -C "$work/b" rev-parse HEAD)" ]
  expect "and it says which one hasn't, and where it's at" \
    grep -q "FAILED: https://$h.example.invalid/test/foo-tcz has main at $old, not at" "$work/push.log"
  accepts "$h" yes
  push "$work/b" "$gl" "$gh" || true
  expect "the next run finishes" both_at "$work/b"
done

# --- An origin that's one of the two already
git -C "$work/source" bundle create -q "$work/foo-tcz.bundle" HEAD main
new_hosts gitlab
git clone -q "$gl.git" "$work/from-gitlab"
refused "GitHub's repository missing, GitLab's there" "signed in with: $gh. Nothing" "$work/from-gitlab" "$gl" "$gh"
push "$work/from-gitlab" --create "$gl" "$gh" || true
expect "--create makes the missing one only" \
  [ "$(grep 'repo create' "$CALLS")" = "gh repo create github.example.invalid/test/foo-tcz --public" ]
expect "cloned from GitLab: origin gets GitHub, and both have HEAD" both_at "$work/from-gitlab"
expect "and still fetches from GitLab" origin_is "$work/from-gitlab" "$gl.git" "$gl.git" "$gh.git"
new_hosts gitlab github
git clone -q "$gh_ssh" "$work/from-github"
commit "$work/from-github" second
push "$work/from-github" "$gl" "$gh" || true
expect "cloned from GitHub over SSH: that address kept, GitLab's added" \
  origin_is "$work/from-github" "$gh_ssh" "$gl.git" "$gh_ssh"
expect "and both have HEAD" both_at "$work/from-github"

# --- SSH, private projects, one host
new_hosts
clone s
PROTOCOL=ssh
push "$work/s" --create "$gl" "$gh" || true
expect "git_protocol ssh: SSH addresses" origin_is "$work/s" "$gl_ssh" "$gl_ssh" "$gh_ssh"
expect "and both have HEAD" both_at "$work/s"
new_hosts gitlab github
settings github
clone p
commit "$work/p" second
pushed "a private project: pushed" "$work/p" "$gl" "$gh"
expect "with a note: it needs to be public" grep -q "note: $gh is private" "$work/push.log"
expect "for that one only" [ "$(grep -c 'note:' "$work/push.log")" -eq 1 ]
expect "and nothing created" [ "$(grep -c 'repo create' "$CALLS")" -eq 0 ]
PROTOCOL=https
new_hosts
clone o
push "$work/o" --create "$gl" '' || true
expect "GitLab alone: created and pushed, nothing on GitHub" \
  [ "$(at gitlab) $(at github)" = "$(git -C "$work/o" rev-parse HEAD) none" ]
expect "and gh isn't called" [ "$(grep -c '^gh ' "$CALLS")" -eq 0 ]

# --- make push, in a copy of this repository's Makefile and tools
new_hosts
m=$work/mirror
mkdir -p "$m/tools"
cp "$REPO/Makefile" "$REPO/config.mk" "$m/"
cp "$REPO/tools/push.sh" "$m/tools/"
git init -q "$m"
git -C "$m" add -A
git -C "$m" commit -q -m mirror
make_push() { PATH="$work/bin:$PATH" make -C "$m" --no-print-directory push "$@" > "$work/make.log" 2>&1; }
if make_push MIRROR_GITLAB="$gl" MIRROR_GITHUB="$gh"; then
  result "make push, projects missing: refused" 1
else
  expect "make push, projects missing: refused, nothing created" [ "$(grep -c 'repo create' "$CALLS")" -eq 0 ]
fi
if make_push MIRROR_GITLAB="$gl" MIRROR_GITHUB="$gh" CREATE=yes; then
  expect "make push CREATE=yes: both hosts have HEAD" both_at "$m"
else
  result "make push CREATE=yes: both hosts have HEAD" 1
  cat "$work/make.log"
fi

[ "$status" -eq 0 ] || die "some checks failed."
say "all checks passed."
