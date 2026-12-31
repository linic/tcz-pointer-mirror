<!--
SPDX-License-Identifier: GPL-2.0-or-later
SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>
-->

# tcz-pointer-mirror

A free mirror for [Tiny Core Linux](http://tinycorelinux.net/)
extensions that publishers release on GitLab and GitHub. The mirror
holds no `.tcz` file of theirs: it reads the trusted projects'
releases, checks each release's GPG signature, and writes a signed
*pointer* per extension, naming the release links where the file is.
GitLab Pages and GitHub Pages serve the pointers and the small files,
one tree per target. A 16 KiB extension, `tcz-pointer-fetch.tcz`,
teaches `tce-load` to follow pointers, to check their signature, target
and sha256, to try the next link when one fails, and to take the
official extensions from the official mirror. A second one,
`pointer-mirrors.tcz`, holds the mirrors' addresses and public keys.

## How it works

```
  publisher (tcz-kit)                    mirror operator (Debian)
  make release, make publish             make scan, make publish-site
    │                                      │
    ▼                                      │ 1. git ls-remote: the tags
  ┌──────────────────────────┐             │ 2. SHA256SUMS + .sig, gpgv
  │ GitLab release 36.2      │◄────────────┤ 3. each .tcz, checked
  │ GitHub release 36.2      │◄────────────┘ 4. pointers merged, signed
  │  protoc.tcz, .md5.txt,   │                  with the mirror's key
  │  protoc.tcz.pointer,     │                         │
  │  SHA256SUMS(.sig)        │                         ▼
  └──────────────────────────┘          site/tinycore/17.x/x86/tcz/ ...
             ▲                          on GitLab Pages and GitHub Pages
             │ 6. the file, from the            │
             │    first link whose bytes match  │ 5. the pointer
             │                                  ▼
             └────────────────────── your Tiny Core machine:
                                     tce-load -wi protoc
                                     (tcz-pointer-fetch, on 9 patched lines)
```

A pointer is a text file next to the extension on the mirror:

```
version tcz-pointer/1
name protoc.tcz
target tinycore
size 9150464
sha256 ...
source https://gitlab.com/linichotmailca/protobuf-tcz/-/releases/36.2
url https://gitlab.com/linichotmailca/protobuf-tcz/-/releases/36.2/downloads/protoc.tcz
url https://github.com/linic/protobuf-tcz/releases/download/36.2/protoc.tcz
signature ed25519 ...
```

Because `tcz-pointer-fetch` checks the signature, the size and the hash, it
doesn't have to trust the hosts: one that is down or serves the wrong
bytes only makes it try the next link. [docs/DESIGN.md](docs/DESIGN.md)
explains it and every other choice;
[docs/POINTER-FORMAT.md](docs/POINTER-FORMAT.md) is the format.

## Use it (on Tiny Core 17.x)

The site's front page, https://linichotmailca.gitlab.io/tcz-pointer-mirror/
(it reads well in lynx), gives the steps for a new user. In short:

```sh
tce-load -wi openssl ca-certificates             # https, from the official mirror
# tcz-pointer-fetch.tcz and pointer-mirrors.tcz, with their .md5.txt
# (and the client's .dep), from their GitLab or GitHub releases into
# tce/optional, md5sum -c, and each md5 compared with the other host's
tce-load -i tcz-pointer-fetch pointer-mirrors
echo https://linichotmailca.gitlab.io/tcz-pointer-mirror/tinycore/ > /opt/tcemirror
tce-load -wi gurk                                # anything, from either host
```

`tce-load` never gets `tcz-pointer-fetch.tcz` or `pointer-mirrors.tcz`
from a pointer mirror: one that could serve them could add its own
key. They're installed, and updated, by hand. Each is a package of its
own, tcz-pointer-fetch-tcz and pointer-mirrors-tcz, released on GitLab
and GitHub. The site doesn't hold them: its front page gives each
host's link to the newest release, and the other host's md5 shows a
copy that someone changed.

The site has one tree per *target*, what the extensions need to run:
`tinycore/` is official Tiny Core's libraries and CPU level,
`tinycore-pentium2/` the same libraries built for a Pentium II or
newer. `tcz-pointer-fetch` tries the trees of the targets the machine
runs, best first: `TCZ_TARGETS` in `/etc/os-release`, which each
product writes, or a `targets` line in `/opt/tcz-pointer-fetch.conf`.
Stock Tiny Core writes none, so it takes `tinycore` only, unless you
add `targets tinycore-pentium2 tinycore` on a Pentium II or newer.
`tcz-pointer-fetch --mirrors` shows the list.

`tcz-pointer-fetch` patches `tce-load`, `tce-update`, `tce-fetch.sh`,
`provides.sh` and `depends-on.sh` when it loads (and at each boot,
from `onboot.lst`), and creates `/opt/tcz-pointer-fetch.conf` with the
official mirror as fallback. Back up `/opt` (`filetool.sh -b`) to keep
`/opt/tcemirror`. `tcz-pointer-patch revert` undoes the patch.
Details: tcz-pointer-fetch-tcz's docs/CLIENT.md.

## Run the mirror (on Debian)

Once: the mirror's key, made on the machine that runs the scan and
never copied to CI; this repository pushed to GitLab and to GitHub,
each with Pages ([docs/HOSTING.md](docs/HOSTING.md) has the steps and
the limits).

```sh
sudo apt install git gnupg curl openssl squashfs-tools
make keygen KEY=~/.config/tcz-pointer-mirror/key.pem
export MIRROR_KEY=~/.config/tcz-pointer-mirror/key.pem
gpg --armor --export YOUR_KEY_ID > publishers/linic.asc     # commit it
make push CREATE=yes   # both projects (config.mk), created public if they aren't there, then pushed
```

The key's public half, `key.pem.pub`, goes to pointer-mirrors-tcz as
its `mirror.pub.pem`: that package is what Tiny Core machines trust.
Each client is released from its own repository with tcz-kit (`make`,
then `make publish`); `CLIENTS_GITLAB` and `CLIENTS_GITHUB` in
`config.mk` say where, for the front page. The scan doesn't read them.

Then, after each release you trust:

```sh
make scan              # read what's new in repos, write site/
make publish-site      # check every link answers, commit site/, push to both hosts
```

`make scan` remembers what it read (`build/cache`). `LEVEL` says what it
asks again about those releases:

| | Asks the hosts for | Use it |
|---|---|---|
| `make scan` | new releases only, on new lines of `repos` and on old ones | after a release |
| `make scan LEVEL=2` | also each old release's `SHA256SUMS`: notices one deleted, or published again under the same tag | once a week, and after deleting a release |
| `make scan LEVEL=3` | every file again, from every host, and checks it | when you doubt a host, or the cache |

A line removed from `repos`, or a key replaced in `publishers/`, counts at
every level.

`repos` lists the projects the mirror trusts, each with its
publisher's GPG key (in `publishers/`) and the extension names it may
publish. The two clients are never in a tree, whoever publishes
them. A release whose `SHA256SUMS` isn't signed by that key is
skipped. For each extension and target the scan takes the highest
version, merges the GitLab and GitHub copies of the same file into one
pointer, and signs it. If two copies of one version differ, or a file
it downloads isn't the one `SHA256SUMS` lists, the scan stops and
`site/` stays as it was.

GitLab.com takes 60 requests an hour from an address without an
account. The scan reads GitHub's copies first, and asks GitLab for
little. When a host refuses, the scan goes on with the other one, whose
copies are the same files. It waits only when nothing else is left to
read, then goes on by itself:

```
scan.sh: gitlab.com answers 429, too many requests from this address, until 11:30:35 (60 min): going on with the rest
scan.sh: waiting for gitlab.com until 11:30:35 (60 min), as it asks: 4 project(s) left
```

Ctrl-C is safe then: the next scan starts from the cache. GitLab gives
a full hour whenever it is asked, so trying again sooner can work.

The pushes publish `site/` through `.gitlab-ci.yml` and the GitHub
Pages workflow; neither holds a secret. Every day, a scheduled job
asks for every link again and emails you if one stopped working.
`make help` lists the targets.

Publishers make their releases with
[tcz-kit](https://gitlab.com/linichotmailca/tcz-kit): `make release`
writes the unsigned pointers listed in `SHA256SUMS`, `make publish`
puts the same release on GitLab and GitHub.

## Learn from it

[docs/LEARN.md](docs/LEARN.md) does it all by hand, in steps you type
yourself: make an extension, write a pointer with `sha256sum` and
`echo`, serve two "hosts" with `python3 -m http.server`, break one on
purpose and watch `tcz-pointer-fetch` refuse it, look at the 9 lines it
changes in `tce-load`, then run the real thing in QEMU and read the
request log.

## Why it's built this way

[docs/DESIGN.md](docs/DESIGN.md) takes each choice in turn: what it is,
why, and what it costs. The short version:

- The `.tcz` files stay in the publishers' releases, outside git, so
  no Git LFS quota and no Pages size limit applies to them.
- Tiny Core trusts one key, the mirror's; the mirror trusts each
  publisher's GPG key only for the projects and names `repos` gives it.
- Every download is checked against the pointer's hash, so any host
  can serve a file and a bad one can only make a download fail.
- The scan runs on the operator's machine, so the mirror's key never
  sits in CI.
- Official extensions come from the official mirror, so the trees
  only hold the publishers' own. The client and the mirrors' keys are
  packages of their own, installed by hand, never from a pointer
  mirror.
- A pointer says its target, and a machine takes only the targets it
  runs.
- `tce-load` changes on 9 exact lines, all or nothing, and the change
  reverts to the same bytes.

## How to check

The tests need the client: a clone of tcz-pointer-fetch-tcz next to
this repository (`git clone https://gitlab.com/linichotmailca/tcz-pointer-fetch-tcz.git ../tcz-pointer-fetch-tcz`),
or another place given as `CLIENT_DIR=`. Then, at any time, from the
repository:

```sh
make check                          # shellcheck on every script
make test 2>&1 | tee ../test.log    # the host tests: fake hosts and publishers
make test-qemu 2>&1 | tee ../qemu.log   # official Tiny Core 17.1 on an emulated Pentium II
make test-real                      # the client against the real GitHub, GitLab and official mirror
tail -n 1 ../test.log; grep 'passed' ../qemu.log
```

And a video of a new user installing from the live mirror, typed in
Tiny Core (it needs ffmpeg and a clone of
[qemu-lab](https://gitlab.com/linichotmailca/qemu-lab) next to this
repository, or `LAB_DIR=`):

```sh
make video                          # build/video.mp4
```

The last time: `make check` clean, 70 host checks and 16 QEMU checks
passed, `make test-real` 8 of 8, and `make video` passed every check
of its guest, a video of about 6 minutes. What each test covers, and
what isn't tested, is in [docs/TESTING.md](docs/TESTING.md).

## Repository layout

```
config.mk                 the mirror's URLs, its two projects, the clients' hosts: the only settings
repos                     the trusted projects, keys and names
publishers/               the publishers' GPG public keys
Makefile                  make scan, publish-site, verify, test, ... (make help)
tools/                    the mirror's side (Debian, POSIX sh)
  scan.sh                 releases in repos -> signed trees in site/
  add-extension.sh        pointer + small files for each .tcz, into a tree
  make-tcz.sh             a directory -> NAME.tcz + .info .list .md5.txt
  make-pointer.sh         a file + URLs -> NAME.tcz.pointer (--sign)
  make-front-page.sh      site/index.html: install the clients, check them, the trees
  upload-dir.sh           a copy for any web server (the tests' hosts)
  update-dbs.sh           info.lst, md5.db.gz, tags.db.gz, ... (reproducible)
  make-index-html.sh      each tree's page
  verify-site.sh          download every URL of every pointer, check it
  ask.sh                  one request, for scan.sh and verify-site.sh; the wait when a host says to
  keygen.sh               the mirror's Ed25519 key
  push.sh                 the branch to both projects (make push), checked on each
site/                     what GitLab Pages and GitHub Pages serve: the trees, index.html
tests/                    fake hosts, host tests, QEMU tests, the video
docs/                     DESIGN, POINTER-FORMAT, CLIENT, HOSTING, LEARN, TESTING
.github/workflows/        Pages, daily verify, tests
.gitlab-ci.yml            GitLab Pages, daily verify
```

## Licence

GPL-2.0-or-later (`LICENSE`), with an SPDX header in each file and
`REUSE.toml` for the files that can't carry one.
