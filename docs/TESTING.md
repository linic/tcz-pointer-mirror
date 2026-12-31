<!--
SPDX-License-Identifier: GPL-2.0-or-later
SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>
-->

# Testing

Three levels, from seconds to a couple of minutes. All of them run
without root, and without a GitHub or GitLab account.

| Command | Where | Time | What's real, what's fake |
|---|---|---|---|
| `make check` | here | 2 s | `shellcheck -x -s sh` on every script |
| `make test` | here | 20 s | real tools, `scan.sh` with git and gpgv, and `tcz-pointer-fetch` under `busybox sh`; fake hosts and publishers over http; then `tools/push.sh` against local bare repositories |
| `make test-qemu` | official Tiny Core 17.1 in QEMU | ~1.5 min | real `tce-load`, busybox wget, openssl, https; fake hosts |
| `make test-real` | same | ~1.5 min | real repo.tinycorelinux.net, github.com, gitlab.com |

## The fake hosts

`tests/fake-hosts.py` (Python's standard library only) plays every
server the design talks to, on one port per protocol, telling them
apart by host name:

- `pages.test`: the site, as GitLab Pages and GitHub Pages would serve
  it;
- `github.test`: release downloads (`OWNER/REPO/releases/download/TAG/FILE`)
  answer `302` with a random token and a query string, to
  `assets.test`, the way github.com redirects to its CDN;
- `gitlab.test`: release links (`PROJECT/-/releases/TAG/downloads/FILE`)
  answer `302` to the project's upload, the way gitlab.com does;
  `PROJECT/-/releases/permalink/latest/downloads/FILE` and GitHub's
  `OWNER/REPO/releases/latest/download/FILE` answer `302` to the
  newest release's link (the highest version there), and
  anonymous generic package downloads;
- `mirror.test`: a stand-in for repo.tinycorelinux.net (plain http);
- `broken.test`: errors on purpose: any status code, a captive-portal
  web page, a file with one byte changed, a file cut in the middle of
  the transfer.

Downloads support range requests, so resuming is tested for real.
GitLab's uploads have an address of their own that changes with the
file, and a test can make a host refuse with 429 and `Retry-After`
after some requests (`limit.HOST` in the fakes' folder), as GitLab.com
does.
Every request goes to `requests.log` (`host method path range
status`), which the tests read to check what was asked, and in which
order.

The releases are folders the fake hosts serve, made by the test the
way tcz-kit makes them: the files, an unsigned pointer per `.tcz`,
`SHA256SUMS` signed with a throwaway GPG key in its own `GNUPGHOME`.
The projects' tags are bare git repositories on this machine, which
git reads in place of the hosts' through `insteadOf`. So `scan.sh`
runs for real: `git ls-remote`, curl, `gpgv`, `openssl`.

## make test (tests/host/run.sh)

70 checks. The index tools: copies in two hosts' folders, the
pointer's shape and URL order, the pointer's lines (target, sha256
only, source; bad ones refused), the index files, writing twice
changes no byte, `verify-site.sh` (noticing a modified file, a pointer
with no target, a file that doesn't match its `.md5.txt` and a host
answering 503; waiting for one that answers 429),
reproducible databases, signatures with `make-pointer.sh --sign`, and
`index.html`.

The scan, against four projects (one release on GitLab and GitHub
with two tags, an older release without pointers, a release signed by
another key): the highest version per extension, GitLab's and GitHub's
copies merged into one pointer signed by the mirror, an extension kept
from an older release, a release without pointers taking its own link
and `repos`' target in its own tree, a release signed by another key
skipped, a name the project may not publish left out, a tag that isn't
a release ignored, a `*` in `repos` not taken for the files in the
current directory, `tcz-pointer-fetch.tcz` in a release left out,
`tcz-pointer-fetch` reading the scanned site through a
pointer-mirrors list (hello 2 through the merged pointer, `big.tcz`
only once the machine runs `tinycore-pentium2`), one copy of the
mirror down and its other copy used, every copy down or another
mirror up stopping, two sha256 values for one version and a host
serving a changed `.tcz` each stopping the scan with the site
unchanged, a deleted release rolling back, and a tree no release offers
any more going away.

What the scan asks for, each time read in the fake hosts' log:

- a release on both hosts: read from GitHub, with GitLab asked only for
  `SHA256SUMS`;
- level 1: nothing about the releases already read; a line added to
  `repos`, only its releases; a new release on an old line, only that
  one; a tag moved to another commit, read again; a line removed, out;
- level 2: each `SHA256SUMS` alone, once on GitLab; a release published
  again under the same tag noticed, on one host or both; a deleted one
  rolled back, and not brought back by level 1;
- level 3: every file, once from each host, and a file only GitLab
  changed stopping the scan;
- all three writing the same bytes when nothing changed, and a damaged
  file in the cache downloaded again.

And a host that answers 429: GitHub refusing, and the files coming from
GitLab without a wait; the scan saying until when it waits, finishing
with the same bytes, and not asking twice for what it had; git refused
for a project's tags; the time to ask again never a moment early; and a
scan stopped while it waits leaving no work folder and the site as it
was.

The front page: each client's commands from GitLab and from GitHub,
each checked against the other host's md5, and the trees; those
commands run with busybox against the clients' fake releases (both
clients from either host, the newest release, the same md5 on both);
and with one host's copy changed, md5 and all, `md5sum -c` passing and
the other host's md5 stopping them, either way.

`tcz-pointer-fetch` (every pointer signed with a test key the client
trusts): the GitHub redirect, failover through a 404, a 500, a web
page and a corrupted copy in pointer order, every URL wrong (no file
left behind), resuming a cut download from the next URL (range
request, 206), a `.part` with wrong bytes (resume, mismatch, start
over), stdout output, the pointer rules (name, strong hash, version, one
valid target, an https source, unknown keys, CRLF, a pointer with no
target and md5 and sha512 lines), the `verify.d` hook, the fallback mirror, the
ownership rule, no fallback on errors other than 404 (on the pointer,
and on the `.md5.txt` ownership check, with and without trusted keys),
plain downloads, the merged `md5.db.gz` and `provides.db.gz` (by record), passing unknown options to
busybox wget, `tcz-pointer-fetch.tcz` never asked of a pointer mirror
that offers it, a plain `.tcz` in a pointer mirror's tree refused, the
signatures (accepted, modified, unsigned, no trusted key at all), a
pointer for a target the machine doesn't run, the mirror list
(`--mirrors`: pointer-mirrors.tcz's list, `/opt/tcemirror`,
`TCZ_TARGETS`, the conf's `targets` and `mirror-base`), and
`tcz-pointer-patch` on copies of Tiny Core's scripts (after
`make test-qemu` has downloaded `core.gz`).

The tests check themselves: with the hash comparison in `tcz-pointer-fetch`
disabled on purpose, the failover and bad-`.part` tests fail.

## The push (tests/push/run.sh)

`make test` runs it after the host tests: 48 checks of `tools/push.sh`
and `make push`, with two local bare repositories as GitLab and GitHub
(git reaches them at their https and SSH addresses through
`insteadOf`) and stand-ins for glab and gh. What it refuses with
nothing changed (no URL, an odd one, a detached HEAD, a folder of a
larger repository, an origin that's neither project, missing projects
without `--create`, glab not signed in); `--create` from a clone of a
bundle (both made, the bundle's remote kept as `bundle`, both hosts at
HEAD); a plain `git push` reaching both; one host refusing, then the
next run finishing; an origin cloned from either project; SSH
addresses; a private project; one host only; and `make push` with and
without `CREATE=yes`. The same checks as tcz-kit's for its `tcz-push`,
but for the kit's submodule.

## make test-qemu (tests/qemu/run.sh)

Builds `tcz-pointer-fetch.tcz` from a clone of tcz-pointer-fetch-tcz
(`CLIENT_DIR`, `../tcz-pointer-fetch-tcz` by default) and a test
`pointer-mirrors.tcz`, releases each as tcz-kit would on its own fake
GitLab and GitHub projects, plus a GitHub project whose
`tcz-pointer-fetch.tcz` was changed (md5 and all); writes the front
page; makes the sample extensions' releases on
the fake GitLab and GitHub (a throwaway GPG key, the tags in local git
repositories, one older release without pointers for
`tinycore-pentium2`); and scans them with `tools/scan.sh` into the
mirror's site, twice: after release 1, and once release 2 is out. A
second host, pages2.test, serves a copy of the site, as GitHub Pages
does GitLab Pages'. All
over https on port 18443, with a test CA made for the run. Then it
boots official Tiny Core 17.1 (`vmlinuz` and `core.gz` from
repo.tinycorelinux.net, md5-checked) on an emulated **Pentium II**
(`-cpu pentium2`: no SSE), 256 MB, with QEMU's
user networking. The guest reaches the fake hosts at `10.0.2.2`, which
QEMU maps to this machine's `127.0.0.1`: no root, no bridge. An
initramfs overlay runs `tests/qemu/guest/run.sh`
from a disk image and powers off; the host reads the output back with
`debugfs`.

The last run (QEMU 8.2.2, Ubuntu 24.04 host):

```
info  Tiny Core 17.1, kernel 6.18.35-tinycore,  Pentium II (Deschutes)
ok    stock tce-load: openssl and ca-certificates from http://mirror.test:18080/ (plain http)
ok    busybox wget fetches https (it runs openssl s_client)
ok    control: the other.test certificate works when other.test is asked for
ok    busybox wget refuses that valid certificate when pages.test is asked for (host name checked)
ok    the front page's commands from a host whose client was changed: the other host's md5 stops them
ok    stock tce-load installs tcz-pointer-fetch and pointer-mirrors as the site's front page says: from GitLab, then GitHub, each checked against the other; it patches tce-load, tce-update, tce-fetch.sh, provides.sh, depends-on.sh
ok    tcz-pointer-fetch --mirrors: the tinycore tree of each copy of the mirror (no TCZ_TARGETS in stock Tiny Core), then the official mirror
ok    tce-load -wi hello: hello.tcz and its dependency greet.tcz, through the mirror's signed pointers (GitLab's release link, 302)
ok    tce-load -wi app: app.tcz from the index, its official dependency libzstd.tcz from the fallback mirror
ok    tce-load -wi flaky: URL 1 answers 500, URL 2 sends a corrupted copy, URL 3 (GitLab) is installed
ok    tce-load -wi bad: every URL sends a wrong file; tce-load fails and nothing is installed
ok    the GitLab Pages copy out of reach: spare.tcz from the GitHub Pages copy (same key), not from the official mirror
ok    tce-update: only hello.tcz is out of date (md5.db merged with the official one); hello 2 comes through its pointer
ok    Tiny Core's openssl checks the mirror's Ed25519 signatures (key from pointer-mirrors.tcz): signed pointer accepted, modified one refused
ok    tcz-pointer-patch revert: tce-load is stock again, and then can't download a pointer-only extension
ok    TCZ_TARGETS in /etc/os-release: big.tcz, only in the tinycore-pentium2 tree, is refused, then installed once the machine says it runs that target
guest: 16 passed, 0 failed
```

The two client checks run the front page's commands, copied from the
page itself: once from a GitHub release whose `tcz-pointer-fetch.tcz`
was changed (with a matching `.md5.txt`, so `md5sum -c` passes and
only GitLab's md5 shows it), then for real, from GitLab as a first
install and from GitHub as an update.

The `TCZ_TARGETS` check writes the line into the stock image's
`/etc/os-release`, as a product would; a product image that writes it
itself is step 5's.

This test found two bugs the host tests couldn't: patching
`/usr/bin/tce-load` in place while that `tce-load` was running (it was
installing `tcz-pointer-fetch.tcz`) broke it (DESIGN.md, section 6);
and a `*` in `repos` matched the files in the scan's current directory
instead of every name.

## make test-real

The same boot, but the bootstrap and the fallback use the real
`http://repo.tinycorelinux.net/`, `tcz-pointer-fetch.tcz` is installed
by hand from the test disk (the real official mirror doesn't have it),
and two pointers, signed with a test key the guest trusts, point to
real files:

- a real release asset of linic/tcl-core-560z on github.com (302 to
  GitHub's CDN);
- a pointer whose first URL is a github.com release that doesn't exist
  (404) and whose second is a real gitlab.com release link (302 to a
  generic package, `%2F` and `%2E` in the URL): glab's
  `checksums.txt`.

```
ok    stock tce-load installs tcz-pointer-fetch by hand, from the test disk; it patches tce-load, tce-update, tce-fetch.sh, provides.sh, depends-on.sh
ok    a pointer to a real GitHub release asset (github.com, 302 to its CDN)
ok    a pointer whose GitHub URL is missing (404) and whose GitLab URL (release link, 302 to the package) works
ok    tce-load -wi libzstd: not on the index, so from the real official mirror (fallback)
guest: 8 passed, 0 failed
```

These files aren't squashfs images, so the `verify.d` hooks are
switched off for them. The network this ran on intercepts https with
its own certificate authority, so the run used `EXTRA_CA=` to make the
guest trust it; on an ordinary connection, leave it out.

## make video (tests/video/run.sh)

A new user installing from the live mirror, typed in Tiny Core, as a
video: `build/video.mp4`, with a chapter for each step. Stock Tiny
Core 17.1 boots on an emulated Pentium II, and each command is typed
at tc's prompt on the first screen, a key at a time:

1. `tce-load -wi openssl ca-certificates lynx`, from the official
   mirror;
2. lynx on the GitLab Pages copy, then on the GitHub Pages copy, a
   few pages of each;
3. `lynx -dump` of each copy into a file, and `cmp` of the two;
4. `sed` and `grep` pick the commands out of the page into
   `install.sh`: the "From GitLab" way for both clients, then step 3's
   `tce-load -i` and `/opt/tcemirror` lines. `filetool.sh -b` is left
   out: the machine boots with `norestore`, so there's nowhere to save;
5. `sh install.sh`;
6. `tcz-pointer-fetch --mirrors`, `tce-load -wi gurk` (through its
   pointer) and `gurk --version`.

It's a test too: the guest's script, `tests/video/guest.sh`, checks
what each step left (lynx loaded, both copies' pages the same and
holding step 3, two `md5sum -c` lines in `install.sh`, both clients
loaded, `/opt/tcemirror` set, gurk installed) and fails otherwise. A
failed run still gets its video, whole, ending where it stopped.

It films with [qemu-lab](https://gitlab.com/linichotmailca/qemu-lab),
which tests Tiny Core in QEMU: its `film/film.sh` boots the machine,
types the keys the guest asks for on its second serial port
(`extensions/guest/tcz-keys.sh`), takes a picture of the screen 8
times a second and makes the MP4. So it needs a clone of qemu-lab next
to this repository (or `LAB_DIR=`), ffmpeg, and the internet: the
official mirror, both Pages sites, and the releases on gitlab.com and
github.com. qemu-lab is a clone beside this one, not a submodule:
only this target uses it, and the mirror and its other tests work
without it.

`build/video/results/` keeps the serial console (`serial.log`), the
guest's output (`output.txt`) and the pictures.

The guest's script can't read a typed command's exit status, since the
command runs on tty1, not under the script: it waits until tty1's
shell has no child process left, then checks the files the command
made.

On a network that intercepts https with its own CA, `EXTRA_CA=` makes
the guest trust it, after ca-certificates is loaded. Such a proxy can
also answer lynx's HTTP/1.0 with "426 Upgrade Required", so with
`EXTRA_CA=` lynx asks for HTTP/1.1 too (`HTTP_PROTOCOL:1.1` in a copy
of lynx.cfg). Neither is typed, so the video shows what a user types
on an ordinary connection.

```
== the end
video.sh: done
exit status: 0
```

## Not tested

- **A scan of real releases, here**: `git ls-remote` against
  gitlab.com and github.com, and their release links' redirects, are
  exercised against the fakes. The live site that `make video` reads
  was written by `make scan` from the real releases.
- **A real machine.** The CPU model is a Pentium II, but the
  emulated machine is faster, and has an e1000 network card.
- **GitHub Pages and GitLab Pages, in the tests**: `make video` reads
  both live sites, but `make test` and `make test-qemu` don't.
- **The graphical Apps browser**, and `provides.sh` and
  `depends-on.sh` running in Tiny Core: their patched lines are
  checked against 17.1's scripts, and the merged `provides.db.gz` in
  the host tests, but not the commands themselves in QEMU (they ping
  8.8.8.8 first, which QEMU's user network doesn't answer).
- **A product writing `TCZ_TARGETS`** (millicore, pure32, pure64):
  the QEMU test writes the line in stock Tiny Core's `/etc/os-release`
  itself.
- **Tiny Core versions other than 17.x.**

## Running them

```sh
sudo apt install shellcheck busybox-static squashfs-tools python3 openssl curl \
  git gnupg qemu-system-x86 e2fsprogs cpio
make check test test-qemu
make test-real          # needs the internet
make video              # needs the internet, ffmpeg and a clone of qemu-lab
```

Output goes to `tests/out/` (`make clean` removes it). The QEMU
tests keep Tiny Core and the official extensions in
`tests/out/cache/`. Ports can be changed with `TEST_PORT=` (host) and
`HTTP_PORT= HTTPS_PORT= WRONG_PORT=` (QEMU); `CPU=` and `RAM=` change
the emulated machine.
