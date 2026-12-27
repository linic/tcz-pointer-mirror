#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Writes SITE/index.html, the page a new user reads first, in a
# browser or in lynx on Tiny Core: what the mirror is, how to get the
# two clients from their own releases and check them against a second
# host, the targets' trees, the pointer format in short, and how to
# update the clients. Plain HTML: headings, paragraphs, lists and
# <pre>, so it reads the same in a text browser. Run by "make dbs".
#
# usage: tools/make-front-page.sh SITE SUB GITLAB GITHUB MIRROR_URL...
#   SUB         17.x/x86/tcz
#   GITLAB      where the clients' GitLab projects are, without /:
#               https://gitlab.com/linichotmailca
#   GITHUB      the same on GitHub: https://github.com/linic
#   MIRROR_URL  each copy of the site's base URL, with its /
#
# The clients are tcz-pointer-fetch.tcz (project tcz-pointer-fetch-tcz)
# and pointer-mirrors.tcz (project pointer-mirrors-tcz). This site
# holds neither: the page gives each host's link to its newest
# release, which stays right after every release of a client, so the
# page needs no scan of them.
##################################################################

set -eu

die() { echo "make-front-page.sh: $*" >&2; exit 1; }

# gitlab_file PROJECT FILE, github_file PROJECT FILE: FILE in the
# project's newest release.
gitlab_file() { echo "$gitlab/$1/-/releases/permalink/latest/downloads/$2"; }
github_file() { echo "$github/$1/releases/latest/download/$2"; }

# get_steps NAME PROJECT HOST OTHER FILE...: the commands that
# download NAME's FILEs from HOST (gitlab or github), check NAME's md5,
# and compare that md5 with OTHER's: the same unless one host's copy
# was changed.
get_steps()
{
  g_name=$1 g_project=$2 g_host=$3 g_other=$4
  shift 4
  echo "<pre>cd /etc/sysconfig/tcedir/optional"
  for f in "$@"; do
    echo "wget -O $f $("${g_host}_file" "$g_project" "$f")"
  done
  echo "md5sum -c $g_name.md5.txt"
  echo "wget -q -O /tmp/$g_name.md5.txt $("${g_other}_file" "$g_project" "$g_name.md5.txt")"
  echo "cmp $g_name.md5.txt /tmp/$g_name.md5.txt &amp;&amp; echo \"$g_name: the same on both hosts\"</pre>"
}

# client_section NAME PROJECT WHAT FILE...: how to get NAME, one way
# or the other.
client_section()
{
  c_name=$1 c_project=$2 c_what=$3
  shift 3
  cat << EOF

<h3>$c_name</h3>
<p>$c_what Its sources and releases: <a href="$gitlab/$c_project">$gitlab/$c_project</a>
and <a href="$github/$c_project">$github/$c_project</a>.</p>
<p>From GitLab, checked against GitHub:</p>
EOF
  get_steps "$c_name" "$c_project" gitlab github "$@"
  echo "<p>Or from GitHub, checked against GitLab:</p>"
  get_steps "$c_name" "$c_project" github gitlab "$@"
}

main()
{
  [ $# -ge 5 ] || die "usage: tools/make-front-page.sh SITE SUB GITLAB GITHUB MIRROR_URL..."
  site=$1
  sub=$2
  gitlab=${3%/}
  github=${4%/}
  shift 4
  base=$1

  mkdir -p "$site"
  {
    cat << EOF
<!DOCTYPE html>
<html lang="en"><head><meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Tiny Core extension mirror, with pointers</title>
<style>
body { font-family: sans-serif; max-width: 52em; margin: 2em auto; padding: 0 1em; line-height: 1.45; }
pre { background: #f2f1ed; padding: 0.6em 0.8em; overflow-x: auto; }
@media (prefers-color-scheme: dark) { body { background: #171716; color: #ecebe6; } pre { background: #262624; } a { color: #8fb6e0; } }
</style></head><body>
<h1>Tiny Core extension mirror, with pointers</h1>

<p>Extensions for <a href="http://tinycorelinux.net/">Tiny Core Linux</a> 17.x
that their publishers released on GitLab and GitHub. This site holds no
extension itself: for each one, a <em>pointer</em> names its release links,
its size and sha256, and is signed with this mirror's key. The extensions'
own small files (.md5.txt, .dep, .info, .list) are here too, so tce-load
works as usual once the client below is installed. Official extensions
still come from the official mirror.</p>

<h2>Start here, on Tiny Core 17.x</h2>
EOF
    cat << EOF

<p>1. https, from the official mirror:</p>
<pre>tce-load -wi openssl ca-certificates</pre>

<p>2. The two clients, into your extensions folder. This site doesn't hold
them: whoever controls it could change them and this page too. So get each
from its own releases, on GitLab or on GitHub, and check it against the other
host; someone changing one host's copy would need the other account too.</p>
EOF
    client_section tcz-pointer-fetch.tcz tcz-pointer-fetch-tcz \
      "The downloader: tce-load uses it for pointers." \
      tcz-pointer-fetch.tcz tcz-pointer-fetch.tcz.md5.txt tcz-pointer-fetch.tcz.dep
    client_section pointer-mirrors.tcz pointer-mirrors-tcz \
      "This mirror's addresses and public key, the ones tcz-pointer-fetch trusts." \
      pointer-mirrors.tcz pointer-mirrors.tcz.md5.txt
    cat << EOF
<p>Each release also has a SHA256SUMS signed with its publisher's GPG key,
SHA256SUMS.sig and the key, for a check with gnupg.tcz.</p>

<p>3. Load them, and use this mirror:</p>
<pre>tce-load -i tcz-pointer-fetch pointer-mirrors
echo ${base}tinycore/ &gt; /opt/tcemirror
filetool.sh -b</pre>
<p>Then <code>tce-load -wi NAME</code> as usual. <code>tcz-pointer-fetch --mirrors</code>
shows which mirrors it tries. Add both clients to onboot.lst to keep them
after a reboot.</p>
EOF
    cat << EOF

<h2>Targets</h2>
<p>A target says what an extension needs to run: the libraries and the lowest
CPU. Each has its own tree. tcz-pointer-fetch tries the trees of the targets
your machine runs, best first: TCZ_TARGETS in /etc/os-release, or a
<code>targets</code> line in /opt/tcz-pointer-fetch.conf. Stock Tiny Core writes
none, so it takes tinycore only; on a Pentium II or newer you can add
<code>targets tinycore-pentium2 tinycore</code>.</p>
<ul>
EOF
    for tree in "$site"/*/"$sub"; do
      [ -d "$tree" ] || continue
      target=${tree#"$site"/}
      target=${target%%/*}
      count=$(grep -c . "$tree/info.lst" 2> /dev/null || echo 0)
      echo "<li><a href=\"$target/\">$target</a>: $count extension(s)</li>"
    done
    cat << EOF
</ul>

<h2>Pointers</h2>
<p>A pointer is a text file next to the extension's .md5.txt, NAME.tcz.pointer:</p>
<pre>version tcz-pointer/1
name NAME.tcz
target tinycore
size BYTES
sha256 HEX
source https://gitlab.com/.../-/releases/VERSION
url https://gitlab.com/.../-/releases/VERSION/downloads/NAME.tcz
url https://github.com/.../releases/download/VERSION/NAME.tcz
signature ed25519 BASE64</pre>
<p>tcz-pointer-fetch checks the signature against the key in
pointer-mirrors.tcz, and the target against the machine's, then tries each
url in order and keeps the first file whose size and sha256 match. A host
that is down or serves the wrong bytes only makes it try the next one.</p>

<h2>Updating the clients</h2>
<p>tcz-pointer-fetch never updates itself or pointer-mirrors.tcz from a
pointer mirror: a mirror that could do that could add its own key. To
update them, repeat step 2 (<code>wget -O</code> replaces the old files),
then reboot: with both in onboot.lst, the new ones are loaded. The version
is in each .tcz.info after the download, and on the release pages.</p>

<h2>This site's copies</h2>
<ul>
EOF
    for url in "$@"; do echo "<li><a href=\"$url\">$url</a></li>"; done
    cat << EOF
</ul>
<p>The same signed files on each. If one can't be reached, tcz-pointer-fetch
asks the other.</p>
<p>Sources and documentation: tcz-pointer-mirror (this site, its scan and the
pointer format), on <a href="$gitlab/tcz-pointer-mirror">GitLab</a> and
<a href="$github/tcz-pointer-mirror">GitHub</a>.</p>
</body></html>
EOF
  } > "$site/index.html"
  echo "make-front-page.sh: $site/index.html"
}

main "$@"
