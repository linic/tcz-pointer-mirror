# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

# Everything specific to your mirror is in this file. The Makefile
# reads it and passes the values to the scripts in tools/ as
# arguments, so no script repeats a URL or a name.

# The Tiny Core version and architecture this index serves. tce-load
# looks for extensions in MIRROR/$(TC_SERIES)/$(TC_ARCH)/tcz/.
TC_SERIES = 17.x
TC_ARCH = x86

# Where site/ is published, each with one tree per target under it
# (BASE/tinycore/, BASE/tinycore-pentium2/...). The first is the one
# the site's pages tell users to write in /opt/tcemirror; the others
# serve the same files.
MIRROR_URLS = https://linichotmailca.gitlab.io/tcz-pointer-mirror/ https://linic.github.io/tcz-pointer-mirror/

# The projects whose releases this mirror trusts, and their
# publishers' GPG public keys (tools/scan.sh says the format).
REPOS = repos
PUBLISHERS = publishers

# The mirror's Ed25519 private key (make keygen), which signs every
# pointer the scan writes. A path on this machine, set in the
# environment (export MIRROR_KEY=~/.config/tcz-pointer-mirror/key.pem),
# never in this file or in CI.
MIRROR_KEY ?=

# Where the two clients' projects are, tcz-pointer-fetch-tcz and
# pointer-mirrors-tcz: the front page tells a new user to get them
# from these hosts' newest releases.
CLIENTS_GITLAB = https://gitlab.com/linichotmailca
CLIENTS_GITHUB = https://github.com/linic

# This repository's two projects. make push (and make publish-site,
# once site/ is committed) puts the branch on both, through origin's
# two push addresses; each host's Pages job then publishes site/.
MIRROR_GITLAB = https://gitlab.com/linichotmailca/tcz-pointer-mirror
MIRROR_GITHUB = https://github.com/linic/tcz-pointer-mirror
