<!--
SPDX-License-Identifier: GPL-2.0-or-later
SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>
-->

# site/

The site: what GitLab Pages and GitHub Pages publish. One tree per
target, `TARGET/17.x/x86/tcz/`, which `tce-load` reads when
`/opt/tcemirror` is `BASE/TARGET/`. `make scan` writes it; don't edit
it by hand.

It's empty in a fresh clone. `make scan` reads every release in
`repos` and writes the trees, with the signed pointers, the small
files, the index files and the pages. No `.tcz` is kept here, not
even the two clients: `index.html` tells a new user how to get them
from their own releases. `make publish-site` commits and pushes it.

What a tree looks like, for one extension:

```
tinycore/17.x/x86/tcz/protoc.tcz.pointer    target, size, sha256, release links, signature
tinycore/17.x/x86/tcz/protoc.tcz.md5.txt    tce-load checks the download with it
tinycore/17.x/x86/tcz/protoc.tcz.info       description (tce-ab, Apps browser)
tinycore/17.x/x86/tcz/protoc.tcz.list       the files it installs
tinycore/17.x/x86/tcz/protoc.tcz.tree       its dependency tree
tinycore/17.x/x86/tcz/info.lst md5.db.gz sizelist.gz tags.db.gz dep.db.gz provides.db.gz
tinycore/index.html                         the tree's page
index.html                                  the front page: get the clients, check them, the trees
```
