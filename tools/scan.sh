#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Builds the whole index from the releases this mirror trusts: one
# tree per target, site/TARGET/17.x/x86/tcz/, each pointer signed with
# the mirror's key. "make scan" runs it on the operator's machine.
#
#   tools/scan.sh [--level N] [--cache DIR] REPOS PUBLISHERS MIRROR_KEY SITE SUB
#
# --level N: what is asked again about the releases already read, which
# the cache remembers:
#
#   1  nothing, the default. Only tags it hasn't read are read: those of a
#      new line in REPOS, and new ones on the old lines.
#   2  each release's SHA256SUMS. It notices a release that was deleted,
#      or published again under the same tag.
#   3  everything: each file is downloaded again from each host, and
#      checked, as if there were no cache.
#
# Whatever the level, the trees are made from every release of every
# line, and the signatures are checked with the keys PUBLISHERS holds
# now: a line removed, NAMES changed or a key replaced counts at once.
#
# REPOS lists the projects to read, one a line (# starts a comment):
#
#   HOST URL KEY NAMES TARGET
#   gitlab https://gitlab.com/linichotmailca/gurk-tcz linic.asc gurk.tcz tinycore
#   github https://github.com/linic/gurk-tcz linic.asc gurk.tcz tinycore
#
#   HOST    gitlab or github: how its release links are spelled
#   URL     the project, without .git
#   KEY     the publisher's GPG public key, a file in PUBLISHERS
#   NAMES   the extensions it may publish: comma-separated, * as in a
#           shell pattern (gurk*.tcz,rust.tcz), or * for all
#   TARGET  for a release without pointers (published before they
#           existed): what its extensions run on
#
# MIRROR_KEY is the mirror's Ed25519 private key, a file on this
# machine only. SITE is the site/ directory; SUB, 17.x/x86/tcz.
# --cache DIR: where downloaded files are kept (build/cache by
# default). Names in it, where SHA256 is 64 digits:
#   SHA256             a file, under its own sha256
#   SHA256.sig         the signature of the SHA256SUMS with that sha256
#   release-SHA256     which SHA256SUMS a release has (its sha256), under
#                      the sha256 of "URL TAG COMMIT"
#   upload-SHA256      the same for a GitLab upload, under the sha256 of
#                      its address
#
# For each project, GitHub's first, then in REPOS' order:
#   1. its tags, with git ls-remote: no account, and GitLab's limit on
#      requests without one doesn't count git's;
#   2. each tag's SHA256SUMS and SHA256SUMS.sig, from the cache or from
#      its release links. A tag without SHA256SUMS isn't a release: it
#      is skipped, and asked about again at the next scan, whatever
#      the level. A signature that doesn't check against KEY alone
#      (gpgv), or none: the release is skipped, with a warning;
#   3. for each .tcz SHA256SUMS lists that NAMES allows: its publisher
#      pointer if SHA256SUMS lists one (its target and URLs), else the
#      project's release link and TARGET; the .tcz and its companions
#      (.md5.txt, .info, .list, .dep). Each file comes from the cache,
#      or is downloaded and checked against SHA256SUMS.
# Then, for each extension name and target, the release with the
# highest version (tags ordered with sort -V). Its copies with the same
# version (on GitLab and on GitHub) become one pointer with every URL,
# in REPOS' order. Two copies of one version with two sha256 values
# stop the scan, naming both releases: one of them isn't what the
# other says it is.
#
# GitHub's projects are read first because GitLab.com takes 60 requests
# an hour without an account. A release on both hosts has the same
# files, so GitHub's copy fills the cache, and GitLab is only asked for
# its SHA256SUMS.
#
# A host that refuses (429, too many requests) doesn't stop the others:
# the project is put off, and the scan goes on with the next ones. If
# GitHub refuses, its files then come from GitLab. The projects put off
# are read again from the cache, and the scan waits, saying so, only
# once all those left need a host that refuses. Stopping it then loses
# nothing: the next one starts from the cache.
#
# The new trees are written next to SITE and moved in only once all of
# them are made, so a scan that stops leaves SITE as it was. Trees
# of targets that no release offers any more are removed.
#
# Needs git, curl 7.84 or newer, gpg and gpgv, openssl, sha256sum,
# md5sum and sort -V (GNU coreutils), unsquashfs (squashfs-tools, for a
# missing .list).
#
# Runs on the operator's machine (docs/DESIGN.md, "The scan").
##################################################################

set -eu
export LC_ALL=C

TOOLS=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=tools/ask.sh
. "$TOOLS/ask.sh"
# A host that refuses is handled here: ask doesn't wait.
ASK_WAIT=no
# scan_project's exit status when its project is put off.
PUT_OFF=75

die()
{
  echo "scan.sh: $*" >&2
  exit 1
}

# say, warn: a message, once. A project put off is read again from its
# first tag, and would repeat them.
say()
{
  if grep -qxF -e "$*" "$work/said"; then return 0; fi
  echo "$*" >> "$work/said"
  echo "scan.sh: $*"
}

warn()
{
  say "WARNING: $*" >&2
}

usage()
{
  die "usage: tools/scan.sh [--level 1|2|3] [--cache DIR] REPOS PUBLISHERS MIRROR_KEY SITE SUB"
}

valid_target()
{
  case $1 in
    ''|[!a-z0-9]*|*[!a-z0-9._-]*) return 1 ;;
  esac
}

sha256_of()
{
  sha256sum "$1" | cut -d ' ' -f 1
}

# hash_of TEXT: TEXT's sha256, a file name for anything.
hash_of()
{
  printf '%s' "$1" | sha256sum | cut -d ' ' -f 1
}

###################################################### the cache

# from_cache SUM FILE: the file with that sha256, into FILE; 1 if the
# cache hasn't got it. It is hashed again, so a damaged one isn't used.
from_cache()
{
  [ -f "$cache/$1" ] && [ "$(sha256_of "$cache/$1")" = "$1" ] && cp "$cache/$1" "$2"
}

# remember NAME FILE: puts FILE in the cache, and NAME says which it is.
# remembered NAME FILE: that file, into FILE; 1 if there is none.
remember()
{
  sum=$(sha256_of "$2")
  { cp "$2" "$cache/$sum.part" && mv "$cache/$sum.part" "$cache/$sum" && echo "$sum" > "$cache/$1"; } \
    || die "can't write to $cache"
}

remembered()
{
  [ -f "$cache/$1" ] && from_cache "$(head -n 1 "$cache/$1")" "$2"
}

# done_now URL, was_done URL: what this scan already asked for. A
# project put off is read again from its first tag: what it asked for
# isn't asked again, even at levels 2 and 3.
done_now() { : > "$work/done/$(hash_of "$1")"; }
was_done() { [ -e "$work/done/$(hash_of "$1")" ]; }

# usable URL: may the cache stand for URL? At level 3, only if this scan
# put it there.
usable() { [ "$level" -lt 3 ] || was_done "$1"; }

###################################################### the hosts

# request FILE URL [CURL-OPTION...]: ask, for a host that may refuse.
request()
{
  may_ask "$refusal"
  ask "$@" || case $? in
    2) refused "$refusal" ;;
    *) die "couldn't download $2: $ask_error" ;;
  esac
}

# A refusal is a file, "UNTIL HOST": one for a host's web requests
# ($refusal), and one for git's ($refusal.git), which GitLab counts
# apart.
#
# may_ask REFUSAL: puts the project off if the host still refuses,
# without asking it.
may_ask()
{
  [ -f "$1" ] || return 0
  read -r until _ < "$1"
  [ "$until" -le "$(date +%s)" ] || put_off "$1"
}

# refused REFUSAL: the host has just refused, until ask_until.
refused()
{
  echo "$ask_until $ask_host" > "$1"
  ask_say "$ask_host answers 429, too many requests from this address," \
    "until $(ask_clock "$ask_until"): going on with the rest"
  put_off "$1"
}

# put_off REFUSAL: ends scan_project, saying what it needs.
put_off()
{
  cat "$1" >> "$work/needs"
  exit "$PUT_OFF"
}

# fetch URL FILE: 0 when it came, 1 when the server says it isn't
# there (404), a stop on anything else.
fetch()
{
  request "$2" "$1" --location
  case $ask_code in
    200) return 0 ;;
    404) rm -f "$2"; return 1 ;;
    *) die "$1: the server answered $ask_code" ;;
  esac
}

# The release links of a project's tag.
downloads_of()
{
  case $1 in
    gitlab) echo "$2/-/releases/$3/downloads" ;;
    github) echo "$2/releases/download/$3" ;;
  esac
}

release_page_of()
{
  case $1 in
    gitlab) echo "$2/-/releases/$3" ;;
    github) echo "$2/releases/tag/$3" ;;
  esac
}

# allowed NAME PATTERNS: NAMES' comma-separated shell patterns.
allowed()
{
  # Split on commas only, without expanding * against the files in
  # the current directory (set -f): the patterns match names, not files.
  old_ifs=$IFS
  IFS=,
  set -f
  for pattern in $2; do
    # shellcheck disable=SC2254
    case $1 in
      $pattern) IFS=$old_ifs; set +f; return 0 ;;
    esac
  done
  IFS=$old_ifs
  set +f
  return 1
}

# sum_of NAME: NAME's sha256 in the release's SHA256SUMS, empty if
# it isn't listed.
sum_of()
{
  awk -v n="$1" '{ f = $2; sub(/^\*/, "", f) } f == n { print $1; exit }' "$rel/SHA256SUMS"
}

# listed NAME FILE: NAME, which the release's SHA256SUMS lists, into
# FILE: from the cache, else downloaded, checked and cached.
listed()
{
  link=$downloads/$1
  sum=$(sum_of "$1")
  if usable "$link" && from_cache "$sum" "$2"; then return 0; fi
  case $1 in *.tcz) say "$1 ($tag): downloading $link" ;; esac
  part=$cache/$sum.part
  fetch "$link" "$part" || die "$link: listed in SHA256SUMS, not there"
  got=$(sha256_of "$part")
  [ "$got" = "$sum" ] || die "$link has sha256 $got, not SHA256SUMS' $sum"
  mv "$part" "$cache/$sum"
  done_now "$link"
  cp "$cache/$sum" "$2"
}

# The release's SHA256SUMS, into $rel; 1 if there is none.
#
# At level 1, the cache answers for a release it remembers. $commit, what
# the tag points at, is part of what it goes by: a tag moved to
# another commit is a new release.
#
# At levels 2 and 3 the host is asked, and a release that is gone is
# forgotten, so that level 1 doesn't bring it back.
fetch_sums()
{
  link=$downloads/SHA256SUMS
  release=release-$(hash_of "$url $tag $commit")
  asked=yes
  if was_done "$link"; then
    remembered "$release" "$rel/SHA256SUMS"
    return
  fi
  if [ "$level" -eq 1 ] && remembered "$release" "$rel/SHA256SUMS"; then
    asked=
    return 0
  fi
  if ask_sums; then
    remember "$release" "$rel/SHA256SUMS"
    done_now "$link"
  else
    forget "$release"
    done_now "$link"
    return 1
  fi
}

forget()
{
  rm -f "${cache:?}/${1:?}"
}

# Asks the host for SHA256SUMS. On GitLab, one request is enough for a
# file the cache has: a release link redirects to an upload,
# .../uploads/ID/SHA256SUMS, and every upload has an ID of its own, 32
# random digits. The same address is the same file; a file published
# again has another; a deleted release answers 404.
ask_sums()
{
  if [ "$host" = gitlab ]; then
    request "$rel/redirect" "$link"
    [ "$ask_code" != 404 ] || return 1
    address=$ask_next
    id=${address%/SHA256SUMS}
    id=${id##*/uploads/}
    case $id in
      *[!0-9a-f]*) ;;
      ????????????????????????????????)
        upload=upload-$(hash_of "$address")
        if [ "$level" -lt 3 ] && remembered "$upload" "$rel/SHA256SUMS"; then return 0; fi
        fetch "$address" "$rel/SHA256SUMS" || return 1
        remember "$upload" "$rel/SHA256SUMS"
        return 0
        ;;
    esac
    # Not an upload (a link to a package, say): downloaded each time.
  fi
  fetch "$link" "$rel/SHA256SUMS"
}

# Is the release's SHA256SUMS signed by its publisher? Checked at every
# scan, against the key publishers/ holds now. Only a signature that
# checked is cached, under the sha256 of the SHA256SUMS it signs, so the
# same release on the other host needs no second download.
signed()
{
  sig=$cache/$(sha256_of "$rel/SHA256SUMS").sig
  link=$downloads/SHA256SUMS.sig
  if usable "$link" && [ -f "$sig" ] \
    && gpgv --keyring "$keyring" "$sig" "$rel/SHA256SUMS" > /dev/null 2>&1; then
    return 0
  fi
  if ! fetch "$link" "$rel/SHA256SUMS.sig"; then
    warn "$url $tag: no SHA256SUMS.sig: skipped"
    return 1
  fi
  if ! gpgv --keyring "$keyring" "$rel/SHA256SUMS.sig" "$rel/SHA256SUMS" > /dev/null 2>&1; then
    warn "$url $tag: SHA256SUMS isn't signed by $key: skipped"
    return 1
  fi
  cp "$rel/SHA256SUMS.sig" "$sig"
  done_now "$link"
}

# One .tcz of a release: its record, in $records, and its files in a
# directory of its own.
take()
{
  name=$1
  want=$(sum_of "$name")
  count=$((count + 1))
  rec=$work/rec/$line/$count
  mkdir -p "$rec"
  : > "$rec/urls"
  target=$default_target
  source=$(release_page_of "$host" "$url" "$tag")
  if [ -n "$(sum_of "$name.pointer")" ]; then
    listed "$name.pointer" "$rec/pointer"
    grep -qx "name $name" "$rec/pointer" || die "$downloads/$name.pointer names another file"
    grep -qx "sha256 $want" "$rec/pointer" || die "$downloads/$name.pointer has another sha256 than SHA256SUMS"
    target=$(sed -n 's/^target //p' "$rec/pointer")
    [ -n "$target" ] || target=tinycore
    [ "$(grep -c '^target ' "$rec/pointer")" -le 1 ] || die "$downloads/$name.pointer has two targets"
    from_pointer=$(sed -n 's/^source //p' "$rec/pointer")
    [ -z "$from_pointer" ] || source=$from_pointer
    sed -n 's/^url //p' "$rec/pointer" | while read -r u; do
      case $u in
        http://*|https://*) echo "$u" ;;
        *) warn "$downloads/$name.pointer: '$u' isn't an absolute URL: left out" ;;
      esac
    done > "$rec/urls"
  fi
  valid_target "$target" || die "$name in $source: target '$target' can't be a directory name"
  grep -qxF "$downloads/$name" "$rec/urls" || echo "$downloads/$name" >> "$rec/urls"

  listed "$name" "$rec/$name"
  if [ -f "$rec/pointer" ]; then
    grep -qx "size $(wc -c < "$rec/$name" | tr -d ' ')" "$rec/pointer" \
      || die "$downloads/$name.pointer's size isn't the file's"
  fi
  for suffix in md5.txt info list dep; do
    companion=$name.$suffix
    [ -z "$(sum_of "$companion")" ] || listed "$companion" "$rec/$companion"
  done
  echo "$source" > "$rec/source"
  printf '%s %s %s %s %s %s\n' "$name" "$target" "$tag" "$want" "$line/$count" "$line" >> "$records.$line"
}

# The project's tags, into $refs: "COMMIT refs/tags/TAG" a line. Listed
# once a scan.
list_tags()
{
  if [ ! -f "$work/refs/$line" ]; then
    may_ask "$refusal.git"
    if ! GIT_TERMINAL_PROMPT=0 git ls-remote --tags "$url.git" > "$work/refs/part" 2> "$work/refs/error"; then
      cat "$work/refs/error" >&2
      # git doesn't pass Retry-After on.
      if grep -q 'returned error: 429' "$work/refs/error"; then
        ask_url=$url.git ask_after=
        ask_refused
        refused "$refusal.git"
      fi
      die "can't list $url.git's tags: is the project there, and public?"
    fi
    mv "$work/refs/part" "$work/refs/$line"
  fi
  refs=$(cat "$work/refs/$line")
}

# One line of REPOS, run in a subshell: it exits with PUT_OFF when its
# host refuses, and is run again later, from the start.
scan_project()
{
  host=$1
  url=${2%/}
  key=$3
  names=$4
  default_target=$5
  case $host in gitlab|github) ;; *) die "$repos: '$host' is neither gitlab nor github" ;; esac
  case $url in http://*/*|https://*/*) ;; *) die "$repos: '$url' isn't a project URL" ;; esac
  [ -f "$publishers/$key" ] || die "$repos: no $publishers/$key, $url's publisher key"
  valid_target "$default_target" || die "$repos: '$default_target' can't be a target"
  server=${url#*://}
  server=${server%%/*}
  refusal=$work/refused/$host-$server
  keyring=$work/keys/$line.gpg
  gpg --dearmor < "$publishers/$key" > "$keyring"
  count=0
  rm -rf "${work:?}/rec/${line:?}"
  : > "$records.$line"
  : > "$work/known/$line"

  list_tags
  tags=$(printf '%s\n' "$refs" | sed -n 's|^[0-9a-f]*	refs/tags/||p' | sed 's/\^{}$//' | sort -u)
  for tag in $tags; do
    case $tag in *[!A-Za-z0-9._+-]*) warn "$url: tag '$tag' skipped: not a plain name"; continue ;; esac
    commit=$(printf '%s\n' "$refs" | awk -v r="refs/tags/$tag" '$2 == r { print $1; exit }')
    downloads=$(downloads_of "$host" "$url" "$tag")
    rel=$work/release
    rm -rf "$rel"
    mkdir -p "$rel"
    fetch_sums || continue
    # Not remembered: the next scan reads it again.
    signed || { forget "$release"; continue; }
    # The sha256 values name files in the cache: 64 hexadecimal digits.
    awk 'NF != 2 || length($1) != 64 || $1 ~ /[^0-9a-f]/ { exit 1 }' "$rel/SHA256SUMS" \
      || die "$url $tag: SHA256SUMS has a line that isn't SHA256 FILE"
    # Plain names, without spaces: checked below.
    # shellcheck disable=SC2013
    for name in $(awk '{ f = $2; sub(/^\*/, "", f) } f ~ /\.tcz$/ { print f }' "$rel/SHA256SUMS"); do
      case $name in *[!A-Za-z0-9._+-]*|.*) die "$url $tag: SHA256SUMS names '$name': only plain file names" ;; esac
      case " $PROTECTED " in
        *" $name "*)
          warn "$url $tag: $name is a client, installed by hand from its own releases, never through a pointer: left out"
          continue
          ;;
      esac
      if allowed "$name" "$names"; then
        take "$name"
      else
        warn "$url $tag: $name isn't one of its allowed names ($names): left out"
      fi
    done
    if [ -n "$asked" ]; then say "$url $tag: read"; else echo "$tag" >> "$work/known/$line"; fi
  done
}

# For each name and target: the highest version, its copies merged, in
# the order of their lines in REPOS (the records' last word).
write_trees()
{
  # Names and targets without spaces: checked as they were taken.
  # shellcheck disable=SC2013
  for group in $(awk '{ print $1 "/" $2 }' "$records" | sort -u); do
    name=${group%/*}
    target=${group#*/}
    best=$(awk -v n="$name" -v t="$target" '$1 == n && $2 == t { print $3 }' "$records" | sort -V | tail -n 1)
    chosen=$(awk -v n="$name" -v t="$target" -v v="$best" '$1 == n && $2 == t && $3 == v' "$records" | sort -k 6,6n)
    sums=$(printf '%s\n' "$chosen" | awk '{ print $4 }' | sort -u)
    if [ "$(printf '%s\n' "$sums" | wc -l)" -ne 1 ]; then
      printf '%s\n' "$chosen" | while read -r _ _ _ sum n _; do
        echo "  $sum from $(cat "$work/rec/$n/source")" >&2
      done
      die "$name $best for $target: two different files with one version"
    fi
    first=$(printf '%s\n' "$chosen" | head -n 1 | awk '{ print $5 }')
    set --
    for n in $(printf '%s\n' "$chosen" | awk '{ print $5 }'); do
      while read -r u; do
        case " $* " in *" $u "*) ;; *) set -- "$@" "$u" ;; esac
      done < "$work/rec/$n/urls"
    done
    urls=
    for u in "$@"; do urls="$urls --url $u"; done
    source=$(cat "$work/rec/$first/source")
    case $source in https://*) ;; *) source= ;; esac
    # $urls: URLs without spaces, read from pointers that checked.
    # shellcheck disable=SC2086
    "$TOOLS/add-extension.sh" --no-dbs --sign "$mirror_key" --target "$target" \
      ${source:+--source-url "$source"} $urls "$new/$target/$sub" "$work/rec/$first" "$name" > /dev/null
    say "$target: $name $best ($# URL(s))"
  done
}

# wait_for_host LEFT: the LEFT projects all need a host that refuses.
# Waits for the one that comes back first.
wait_for_host()
{
  read -r until name << EOF
$(sort -n "$work/needs" | head -n 1)
EOF
  [ "$until" -gt "$(date +%s)" ] || return 0
  ask_say "waiting for $name until $(ask_clock "$until"), as it asks: $1 project(s) left"
  ask_wait "$name" "$until"
}

# The client and the list of mirrors it trusts: tcz-pointer-fetch
# never takes them from a pointer mirror, so none is written, whoever
# publishes them. A new user installs them by hand from their own
# releases, as the front page says.
PROTECTED="tcz-pointer-fetch.tcz pointer-mirrors.tcz"

main()
{
  cache=build/cache
  level=1
  while [ $# -gt 0 ]; do
    case $1 in
      --level) [ $# -ge 2 ] || usage; level=$2; shift 2 ;;
      --cache) [ $# -ge 2 ] || usage; cache=$2; shift 2 ;;
      --*) usage ;;
      *) break ;;
    esac
  done
  [ $# -eq 5 ] || usage
  case $level in 1|2|3) ;; *) usage ;; esac
  repos=$1
  publishers=$2
  mirror_key=$3
  site=$4
  sub=$5
  [ -f "$repos" ] || die "no $repos: the list of trusted projects"
  [ -d "$publishers" ] || die "no $publishers: the publishers' keys"
  [ -f "$mirror_key" ] || die "no $mirror_key: the mirror's private key (make keygen)"
  cache=$(mkdir -p "$cache" && cd "$cache" && pwd)

  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  # sh doesn't run the EXIT trap when Ctrl-C ends it: exit does.
  trap 'exit 130' INT TERM
  new=$work/site
  records=$work/records
  : > "$work/said"
  mkdir "$work/done" "$work/keys" "$work/known" "$work/refs" "$work/refused"
  # Line 0: nothing, for an empty REPOS.
  : > "$records.0"
  : > "$work/known/0"
  # REPOS: five words a line; # and blank lines skipped. Each line gets
  # its number, and GitHub's lines go first.
  awk '!/^[[:space:]]*(#|$)/ { print ($1 != "github"), ++n, $0 }' "$repos" | sort -k 1,1n -k 2,2n > "$work/repos"
  # In turns: each reads the lines it can, and keeps the others for the
  # next one.
  while [ -s "$work/repos" ]; do
    : > "$work/later"
    : > "$work/needs"
    while read -r order line h u k n t extra; do
      [ -z "${extra:-}" ] || die "$repos: more than five words on the line for $u"
      [ -n "$t" ] || die "$repos: fewer than five words on the line for $u"
      # Not "( ... ) || status=$?": set -e doesn't work inside that.
      set +e
      (set -e; scan_project "$h" "$u" "$k" "$n" "$t") < /dev/null
      status=$?
      set -e
      case $status in
        0) ;;
        "$PUT_OFF") echo "$order $line $h $u $k $n $t" >> "$work/later" ;;
        *) exit "$status" ;;
      esac
    done < "$work/repos"
    before=$(wc -l < "$work/repos")
    left=$(wc -l < "$work/later")
    mv "$work/later" "$work/repos"
    # A line that was read may have cached what another needs, so the
    # others are tried again before waiting.
    [ "$left" -lt "$before" ] || wait_for_host "$left"
  done

  cat "$records".* > "$records"
  known=$(cat "$work"/known/* | wc -l)
  [ "$known" -eq 0 ] \
    || say "$known release(s) read before, not asked about again (--level 2 notices one deleted or replaced)"

  write_trees
  [ -d "$new" ] || die "no release offered anything: nothing to write (is REPOS empty?)"
  for tree in "$new"/*; do
    "$TOOLS/update-dbs.sh" "$new/$(basename "$tree")/$sub" > /dev/null
  done

  # Every tree is made: replace the old ones.
  mkdir -p "$site"
  for old in "$site"/*; do
    [ -d "$old/$sub" ] || continue
    valid_target "$(basename "$old")" || continue
    rm -rf "$old"
  done
  for tree in "$new"/*; do
    mv "$tree" "$site/"
    say "wrote $site/$(basename "$tree")/$sub"
  done
}

main "$@"
