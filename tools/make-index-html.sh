#!/bin/sh

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Writes a tree's page, TREE_DIR/index.html: what this mirror is, the
# commands to use it, and a table of its extensions (from each .info
# and pointer in TREE_DIR/TCZ_SUBDIR). The site's own page is
# tools/make-front-page.sh's. Run by "make dbs".
#
# usage: tools/make-index-html.sh TREE_DIR TCZ_SUBDIR MIRROR_URL...
#   example: tools/make-index-html.sh site/tinycore 17.x/x86/tcz https://linic.github.io/tcz-pointer-mirror/tinycore/
##################################################################

set -eu
export LC_ALL=C

escape()
{
  sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'
}

field()
{
  sed -n "s/^$1:[[:space:]]*//p" "$2" 2> /dev/null | head -n 1 | escape
}

main()
{
  [ $# -ge 3 ] || { echo "usage: tools/make-index-html.sh SITE_DIR TCZ_SUBDIR MIRROR_URL..." >&2; exit 1; }
  site=$1
  sub=$2
  shift 2
  first_mirror=$1
  tcz=$site/$sub

  {
    cat << EOF
<!DOCTYPE html>
<html lang="en"><head><meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Tiny Core extension mirror</title>
<style>
body { font-family: sans-serif; max-width: 60em; margin: 2em auto; padding: 0 1em; line-height: 1.4; }
pre { background: #f4f4f4; padding: .8em; overflow-x: auto; }
table { border-collapse: collapse; width: 100%; }
td, th { border-bottom: 1px solid #ddd; padding: .3em .5em; text-align: left; vertical-align: top; }
</style></head><body>
<h1>Tiny Core extension mirror</h1>
<p>A mirror for <a href="http://tinycorelinux.net/">Tiny Core Linux</a> $sub
extensions, hosted for free. This site holds only small files: for each
extension, a <em>pointer</em> with its target, size and sha256, and
the URLs of its copies in the releases it was published in, signed with
this mirror's key.
<code>tcz-pointer-fetch.tcz</code> teaches <code>tce-load</code> to follow them, and to
take the official extensions from the official mirror.</p>

<h2>Use it</h2>
<p>Install the two clients, tcz-pointer-fetch.tcz and pointer-mirrors.tcz,
as <a href="../">the site's front page</a> says: from the site, checked
against the mirror's releases. They're never served from this tree.
Then:</p>
<pre>
echo $first_mirror &gt; /opt/tcemirror
tce-load -wi EXTENSION      # from here, or from the official mirror
</pre>
EOF
    if [ $# -gt 1 ]; then
      echo "<p>The same index is also at:"
      shift
      for mirror in "$@"; do
        echo "<code>$mirror</code>"
      done
      echo "(put it in <code>/opt/tcemirror</code> if the first one is down).</p>"
    fi
    cat << EOF
<p>To keep the clients after a reboot, add both to <code>onboot.lst</code>
and back up <code>/opt</code> (<code>filetool.sh -b</code>).</p>

<h2>Extensions</h2>
<p>Files: <a href="$sub/">$sub/</a>.</p>
<table><tr><th>Extension</th><th>Version</th><th>Size</th><th>Copies</th><th>Description</th></tr>
EOF
    for md5 in "$tcz"/*.tcz.md5.txt; do
      [ -f "$md5" ] || continue
      name=$(basename "$md5" .md5.txt)
      info=$tcz/$name.info
      if [ -f "$tcz/$name.pointer" ]; then
        size=$(sed -n 's/^size //p' "$tcz/$name.pointer")
        hosts=$(sed -n 's|^url \([a-z]*://\)\{0,1\}\([^/]*\).*|\2|p' "$tcz/$name.pointer" \
          | sed 's/^.*\.tcz$/this site/' | paste -sd ' ' | escape)
      else
        size=$(wc -c < "$tcz/$name" | tr -d ' ')
        hosts="this site"
      fi
      echo "<tr><td><a href=\"$sub/$name.info\">$name</a></td><td>$(field Version "$info")</td>"
      echo "<td>$size</td><td>$hosts</td><td>$(field Description "$info")</td></tr>"
    done
    cat << EOF
</table>
<p>Made with <a href="https://github.com/linic/tcz-pointer-mirror">tcz-pointer-mirror</a>.</p>
</body></html>
EOF
  } > "$site/index.html"
  echo "make-index-html.sh: $site/index.html"
}

main "$@"
