<!--
SPDX-License-Identifier: GPL-2.0-or-later
SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>
-->

# Why it's built this way

Each section is one decision: what was chosen, why, and what it costs.
"Tested" means the QEMU tests (official Tiny Core 17.1
on an emulated Pentium II) or the host tests show it; see
[TESTING.md](TESTING.md).

## 1. The .tcz files stay in the publishers' releases, not in git

Keeping every `.tcz` in a Git repository, through Git LFS, and serving
the repository with GitHub Pages hits four limits:

- **LFS quota.** LFS storage and bandwidth have a monthly free quota;
  downloads count against the repository owner's bandwidth, and LFS
  stops serving files once it's used up.
- **LFS file size**: 2 GB.
- **Pages size**: a published Pages site may not exceed 1 GB.
- **Git history**: every version of every binary stays in the history
  forever. Clones get slower; the 1 GB recommended repository size
  comes closer with each release.

Releases have a different deal. On GitHub, each asset must be under
2 GiB, a release holds up to 1000 assets, and GitHub says there is no
limit on the total size of a release, nor on the bandwidth used to
download them. On GitLab, a release's files are uploads of its
project. ([HOSTING.md](HOSTING.md) has the sources and the caveats.)

A publisher already makes a release for each version, with its
`SHA256SUMS` signed: that's where the `.tcz` files are. So the mirror
uploads nothing. Its repository keeps only small text files:
pointers, `.info`, `.list`, `.dep`, `.md5.txt`, the index databases.
They are what Pages serves, they diff nicely, and the repository stays
small whatever is published.

The cost: the mirror's files depend on the publishers keeping their
releases, on two platforms. The pointers' hashes make serving them
safe (section 3), the daily check notices when a link stops working
(section 16), and a deleted release only rolls its extensions back
(section 20).

## 2. A pointer stands next to the .tcz, never instead of it

A pointer served *as* `NAME.tcz` (which is what Pages does with a Git
LFS pointer) gives stock `tce-load` about 130 bytes of text, and its
`md5sum -c` fails. A client that knows pointers would then have to
recognize one by its shape: one file name with two possible meanings.

Here the pointer has its own name, `NAME.tcz.pointer`. A client that
knows pointers asks for it first; stock `tce-load` never sees it, and
gets an honest 404 for `NAME.tcz`, which a pointer mirror doesn't
serve.

The cost: one more request per extension, even on mirrors that have no
pointers (it's a 404, a few hundred bytes).

## 3. The hash decides, not the host

This is the idea everything else rests on. The pointer comes from the
index; it carries the size and the sha256 of the file. The file itself can then come from anywhere: the client checks
it against those hashes, and only accepts an exact match. The hosts
become interchangeable and untrusted:

- **Several hosts are free redundancy.** If GitHub is down, the GitLab
  copy is just as good, because "just as good" is checked, not assumed.
  Tested: a 500, a captive-portal web page and a corrupted copy are each
  rejected, then the next URL is installed.
- **Adding a host is safe.** A third mirror run by a friend, a
  SourceForge copy, your own web server: a bad one can only make
  downloads fail, never succeed with the wrong file.
- **Plain http is acceptable for the files** (not for the pointer).
- **Resuming across hosts is safe**: half a file from GitHub and the
  other half from GitLab is the same file, and if it isn't, the hash
  says so (section 11).

This is called content addressing. It's how Git itself, Nix, and
container registries work.

The order of the URLs in the pointer is the order they're tried, so
it's also where you put the cheapest or fastest host first. Pages'
own bandwidth (a soft 100 GB per month) is spared by listing an index
copy, when there is one, last.

## 4. Release links, which name a version

A pointer's URLs are the releases' own download links:
`PROJECT/-/releases/TAG/downloads/NAME` on GitLab, which redirects to
the file, and `PROJECT/releases/download/TAG/NAME` on GitHub. Each
names a version, so a new build is a new release and a new URL, and
nothing is overwritten:

- **No half-published state.** The publisher makes the new release,
  then the mirror's next scan publishes the new pointer. Until then,
  users get the old pointer and the old file, which are still there.
  At no moment does a pointer point to a file it doesn't describe.
- **No stale caches.** A CDN may cache a URL; the file behind a
  release link is the one `SHA256SUMS` lists, and the scan checks
  that (section 19).
- **Nothing to clean up.** The mirror owns no upload, so no file piles
  up on its side, and GitHub's limit of 1000 assets per release is the
  publisher's, per version.

The links are known before anything is uploaded, so a publisher's tool
writes them in the release's own pointers (tcz-kit's `make release`
does), and the mirror can write them for a release that has none.

## 5. Patch tce-load, on 9 lines, rather than replace it

`tce-load` downloads with `wget "$MIRROR/$1"`. To get pointers into
that, three options:

- **Put a `wget` earlier in the PATH.** It doesn't work: `tce-load`
  starts with `useBusybox`, from `/etc/init.d/tc-functions`, which runs
  `alias wget="busybox wget"`. An alias wins over the PATH.
- **Ship a whole new tce-load.** It would have to follow every change
  Tiny Core makes to its own, for one feature.
- **Change the download lines only.** `tcz-pointer-patch` replaces the
  word `wget` with `/usr/local/bin/tcz-pointer-fetch` on exactly 9 lines: the
  `.md5.txt`, `.tcz` and `.dep` downloads in `tce-load`, two in
  `tce-update`, two in `tce-fetch.sh` (which `tce-ab`, `search.sh` and
  `tce-size` use), and the database download in `provides.sh` and in
  `depends-on.sh`. `tcz-pointer-fetch` takes the same options as `wget` on
  those lines, so everything around them keeps working.

A unified diff applied with `patch` could add hook points to
`tce-load` instead, but a diff applies with fuzz to a script it wasn't
made for. Exact lines either match or don't (section 6), and the
local checks that hooks would allow live in tcz-pointer-fetch instead
(section 13).

`/usr/bin/tce-load` lives in the RAM filesystem `core.gz` unpacks at
each boot, so the patch disappears at reboot, and comes back when
`tcz-pointer-fetch.tcz` loads from `onboot.lst` (its startup script applies it).
A broken patch can't survive a reboot.

## 6. Patch by exact lines, all or nothing, by renaming

`tcz-pointer-patch` doesn't use `patch` and a diff. It lists the 9 lines
exactly as they are in Tiny Core 17.x and, for each script:

- every listed line must appear **exactly once**, as written, either in
  its original form or already patched;
- if one doesn't, that script is left alone and the command fails
  (`unknown`): a script patched halfway is worse than one not patched;
- applying twice changes nothing; `revert` restores the original bytes
  (tested: byte for byte).

So on another Tiny Core version, or on a `tce-load` someone else
patched, it refuses instead of guessing.

It also replaces each script by **writing a new file and renaming it**
over the old one. The QEMU test found why: the first version rewrote
`/usr/bin/tce-load` in place, while the `tce-load` that was installing
`tcz-pointer-fetch.tcz` was still running. A shell reads its script as it
goes; after the rewrite, the running `tce-load` resumed at its old byte
offset, now in the middle of a longer line, and died with
`syntax error: unexpected "then"`. After a rename, the running shell
keeps reading the old file (unlinked, but still open), and the next
`tce-load` reads the new one.

## 7. https with what Tiny Core already has

Getting a file through an API (Git LFS's is a POST with a JSON body,
and a JSON answer to parse for the download URL) would need `curl` and
a JSON parser on every machine. Here, every download is a plain GET:

- **busybox wget does https** when `openssl.tcz` is installed: it runs
  `openssl s_client` and talks HTTP through it (it's how the official
  mirror's https support works; `getMirror` checks for `openssl` and
  `ca-certificates` before allowing an https mirror).
- **It follows redirects**, across hosts: GitHub's `302` to its CDN,
  GitLab's `302` from a release link to the file. Tested against
  the real github.com and gitlab.com.
- **It checks certificates, including the host name.** This was worth
  measuring rather than assuming: the QEMU test serves a valid
  certificate made for `other.test` from `pages.test`; busybox wget
  refuses it, and accepts it when `other.test` is what it asked for.

So `tcz-pointer-fetch.tcz` depends on `openssl.tcz` and `ca-certificates.tcz`
(4.7 MB with `gcc_libs.tcz`) and nothing else: no curl, no JSON, no API
token, no rate-limited API.

https matters for the **pointer**: the hashes in it are only as
trustworthy as the way it arrived. For the `.tcz` it's a nicety (the
hashes protect it), and for privacy.

## 8. One hash, sha256, through openssl

Tiny Core's busybox has `md5sum` and `sha1sum` but no `sha256sum`
or `sha512sum` (`busybox_extras.tcz` has them). `openssl dgst -sha256`
does the job, and `openssl.tcz` is already
needed for https, so the hash comes with no extra dependency.

Pointers carry `sha256` and no other hash. SHA-512 would add no
practical security (neither is broken, and SHA-256's margin against
collisions is far beyond reach), and it's the slower of the two on a
32-bit CPU like a Pentium II. Since every hash a pointer lists gets
checked, each extra one is another pass over the file on every
machine. sha256 is also what release checksums (`SHA256SUMS`) and
the hosts' APIs report.

Every hash in the pointer that `tcz-pointer-fetch` knows is checked, so older
pointers with md5 and sha512 lines still work; at least one must be
strong (not md5, not sha1); a hash it can't compute counts as a
mismatch. `tce-load` still runs its own `md5sum -c` afterwards,
against `NAME.tcz.md5.txt`.

## 9. Fallback mirrors: a pointer mirror holds only its own extensions

`tce-load` has one mirror, `/opt/tcemirror`. A mirror that has to be
complete on its own must copy every official extension its users
need, with their companion files: thousands of files per Tiny Core
version, to copy and keep in sync.

Here, `/opt/tcz-pointer-fetch.conf` lists fallback mirrors, the
official one by default:

```
fallback http://repo.tinycorelinux.net/
```

and `tcz-pointer-fetch` tries them after the pointer mirrors' trees.
A pointer mirror holds the publishers' extensions; `openssl.tcz` and
everything else comes from the official mirror, as before. Nothing to
copy, nothing to keep in sync. Tested: `app.tcz` from the mirror's
tree pulls its dependency `libzstd.tcz` from the official mirror.

Two rules keep this correct:

- **A mirror owns an extension when it has `NAME.tcz.md5.txt`.** Then
  every file of that extension comes from that mirror, and a file
  missing there is missing, period. Without this rule, an extension of
  yours with no dependencies (no `.dep`) would pick up the official
  mirror's `.dep` for a different extension with the same name.
  Tested.
- **Only a 404 moves on to the next mirror.** A timeout or a 500 on
  a mirror means "I couldn't ask", not "it isn't there"; falling back
  then could install the official extension of the same name instead
  of yours. So `tcz-pointer-fetch` stops (tested). Except toward
  another copy of the same pointer mirror, the same key's other base
  URL: it serves the same signed files, so asking it can't change the
  answer, only get one. That's what makes the second Pages host
  useful for the pointers too (tested: one copy down, in QEMU too;
  every copy down, and another mirror up, both stop).

The cost: more requests when something is missing (a 404, then a check
of the `.md5.txt`), and the rule that the `.md5.txt` must exist, which
`add-extension.sh` guarantees.

## 10. Merged index databases

`tce-update` compares your extensions with `md5.db.gz`; `search.sh`
reads `tags.db.gz`; `tce-size` reads `sizelist.gz`. With two mirrors,
each has its own. For these three, `tcz-pointer-fetch` downloads them from every
mirror and merges them, primary first, one line per extension. So
`tce-update` sees both your extensions and the official ones, and only
offers what changed. Tested: after hello 2 is published, `tce-update
query` lists `hello.tcz` and nothing else, and `tce-update update`
downloads it through its pointer.

`provides.db.gz` and `dep.db.gz` are merged too, by record rather than
by line: each record is an extension name, its files (or its
dependencies), and a blank line, and the first record seen for a name
wins. `provides.sh` and `depends-on.sh` download them with their own
`wget` line, so those two lines are patched as well. Without that,
they would see the primary mirror only: a search for a file from an
official extension, such as `libssl.so`, would find nothing.

## 11. Resume, but verify

A download may well be cut. A cut download leaves
`NAME.tcz.part`; the next URL continues it with an HTTP range request
(tested: a host that sends half the file and hangs up, then GitHub
answers `206` with the rest). It works across hosts because they serve
the same bytes (section 3).

When it goes wrong, the hash says so: a `.part` that doesn't verify
after resuming is downloaded again from the start, once, from the same
URL (tested with a `.part` full of zeros). A download that *finished*
but is too short (a web page instead of the file) is discarded, not
resumed: busybox wget returns success for it, and failure for a cut
connection, which is how `tcz-pointer-fetch` tells them apart.

## 12. The mirror signs every pointer

The hashes make the file hosts untrusted. The pointer itself still has
to be trusted: if someone pushes to the mirror's repository, or takes
over a Pages domain, they can publish a pointer to their own file,
with its correct hashes.

So every pointer the mirror serves is signed, with one Ed25519 key of
the mirror's (`make keygen`), by the scan (section 18), and
`tcz-pointer-fetch` refuses:

- every pointer without a valid signature from a key it trusts: the
  mirrors' keys from `pointer-mirrors.tcz` (section 24), or a
  `trusted-key` line of its conf. With no key at all, it refuses every
  pointer (tested, including a signed pointer whose URLs were
  reordered);
- a plain `.tcz` in a pointer mirror's tree (it must come through a
  signed pointer), while the fallback mirrors keep their usual rules
  (tested).

With that, the index host is untrusted too: the GitHub Pages and the
GitLab Pages copies are equally good, and an attacker needs the
mirror's private key, which never leaves the machine that runs the
scan. Ed25519 because signatures are 64 bytes and `openssl.tcz` (3.5)
verifies them (tested in the guest).

The mirror signs, not each publisher: a pointer that merges GitLab's
and GitHub's copies of a file (section 21) is a new text, and only its
signer can vouch for it. Publishers sign their release's `SHA256SUMS`
with GPG, which the mirror checks (section 19), so Tiny Core needs no
gnupg and trusts one key per mirror, not one per publisher.

What it costs, and doesn't cover:

- **Trust on first use.** The public key has to reach the Tiny Core
  machine somehow: `pointer-mirrors.tcz` brings it, installed by hand,
  never by `tce-load` from a pointer mirror (section 24), and checked
  against both of the mirror's releases (section 25), so whoever
  controls the site alone can't swap it.
- **Rollback.** A signed pointer stays valid forever: an attacker could
  serve last year's signed pointer for an extension with a known bug.
  The format would need expiry dates or a signed index with a version
  to stop that. Not done here.
- **`.dep`, `.md5.txt`, `.info` are not signed.** A changed `.dep` can
  only add dependencies, which then need signed pointers too (or come
  from the official mirror); a changed `.md5.txt` makes downloads fail.
  Annoying, not dangerous.
- **One key signs everything.** Whoever holds it can sign any file for
  any name. It lives on one machine, backed up offline.

## 13. verify.d hooks

Extra hash checks and extra download methods are built in (any hash
in the pointer; any URL in the pointer). What stays is local,
pluggable checks: `tcz-pointer-fetch` runs every
executable in `/usr/local/etc/tcz-pointer-fetch/verify.d/`, in order, after a
download passed its hashes, with the file, its name and the pointer.
A non-zero exit rejects it. Another extension can add a check by
shipping a file there.

`tcz-pointer-fetch.tcz` ships one, `10-squashfs`, which checks that a `.tcz`
starts with `hsqs`, the squashfs magic number. The hashes prove you get
what the publisher published; this catches a publisher who published
the wrong thing (tested: right hashes, not a squashfs, refused).

A hook failure stops the download instead of trying the next URL: it
judges the file, and every URL serves the same file.

## 14. Bootstrapping

Stock `tce-load` can't read pointers, so the first steps must work
without them:

```sh
tce-load -wi openssl ca-certificates          # official mirror, plain http
# the two clients from their GitLab or GitHub releases into tce/optional,
# md5sum -c, and each md5 compared with the other host's (the front page)
tce-load -i tcz-pointer-fetch pointer-mirrors
echo https://linichotmailca.gitlab.io/tcz-pointer-mirror/tinycore/ > /opt/tcemirror
```

The two extensions are ordinary `.tcz` files, so stock `tce-load`
installs them from `tce/optional`. tcz-pointer-fetch.tcz's `.dep`
lists `openssl.tcz` and `ca-certificates.tcz`, already loaded by the
first line. Where they come from, and why by hand, is section 25.

Why not serve everything over http and skip step 1? GitHub Pages on
`github.io` only serves https (http redirects to it), which stock
busybox wget can't follow without openssl. With a custom domain and
"Enforce HTTPS" off, http would work; the signatures would still
protect the pointers, but nothing would be private.

Tested from start to finish in the QEMU test, over https, with the
front page's own steps copied from the page, and the patch applied by
`tcz-pointer-fetch.tcz`'s startup script.

## 15. Reproducible output

Two builds of the same input give the same bytes, so `git diff` only
shows real changes, and `tce-update` (which compares md5s) never sees a
rebuild as an update:

- `tools/make-tcz.sh` uses the lessons of tcl-core-protoc: gzip, 4 KiB
  blocks, `-all-root`, every timestamp set to the date of the last
  changelog line (tested: two builds, same md5);
- `tools/update-dbs.sh` sorts with `LC_ALL=C` and compresses with
  `gzip -n` (no time stamp in the header). Tested: run twice, same
  bytes.

## 16. Check the hosts every day

Redundancy hides failures: if the GitHub copy disappears, users get
the GitLab copy and nobody notices, until GitLab fails too.
`tools/verify-site.sh` downloads every URL of every pointer and checks
size and sha256 (`--quick` only checks the size from the headers). The
GitHub workflow `verify.yml` runs it with `--quick` daily (a failed
scheduled run emails you), and so can a GitLab pipeline schedule.
Tested: it reports a host serving a modified file. A host that answers
429 isn't broken: it is waited for (section 26).

## 17. Shell, like the rest

Everything that runs on Tiny Core is busybox `ash` (`tcz-pointer-fetch` is
about 600 lines, a comment above each part), and everything on the
mirror's side is POSIX `sh` plus `git`, `curl`, `gpgv` and `openssl`,
checked with `shellcheck`. Only the tests' fake servers are Python,
because writing an https server with redirects and range requests in
shell would not be readable.

## 18. The scan runs on the operator's machine

`make scan` (`tools/scan.sh`) reads every trusted release and writes
`site/`; `make publish-site` checks that every link answers, commits
`site/` and pushes it to GitLab and GitHub. Both run on the operator's
machine, with the mirror's key in a file there (`MIRROR_KEY`). The
hosts' CI only copies `site/` to Pages, so it holds no secret: a key in
CI could be used by anyone with maintainer rights on the project, or by
a bad CI image, to sign anything.

The scan reads the hosts with what needs no account: `git ls-remote
--tags` for the tags, and plain downloads of each release's files. So
it needs no token, and runs the same in CI, should the mirror move
there later. The cost is GitLab.com's limit on requests without an
account, which section 26 lives with.

The cost: nothing updates while the operator is away. A new release
waits for the next scan, so the operator runs it after each release
they trust, and at level 2 once a week to catch a deleted one (section
26). If the machine is lost, the site keeps serving what it has, and
the key's offline backup lets another machine take over.

## 19. A list of trusted projects, each with its key

`repos` names each project the mirror trusts, one line each: the host,
the project, its publisher's GPG public key (a file in `publishers/`),
the extension names it may publish (shell patterns), and the target of
its releases made before pointers existed. For each tag, the scan
fetches `SHA256SUMS` and `SHA256SUMS.sig`, and checks the signature
with `gpgv` against that one key alone. Then every file it takes is
checked against `SHA256SUMS`: the publisher's pointer, each `.tcz`, its
`.md5.txt`, `.info`, `.list` and `.dep`. Each is downloaded once, then
kept in a cache by sha256 (section 26).

- **A tag without `SHA256SUMS` isn't a release**, and is ignored.
- **A release signed by another key is skipped**, with a warning
  (tested).
- **A name the project may not publish is left out** (tested), so one
  publisher can't take another's extension name.
- **A downloaded file that isn't the one `SHA256SUMS` lists stops the
  scan** (tested): it's a broken or attacked host, which the operator
  should see before publishing. The scan downloads one copy, GitHub's
  when both hosts have the release; at level 3 it downloads and checks
  every host's (26).

The cost: a project appears on the mirror only once the operator adds
its line, and its key file is the operator's to get from the
publisher, not from the release it's meant to check.

## 20. The highest version, per extension and target

For each extension name and target, the scan takes the release with
the highest version among the trusted releases that offer it (tags
ordered with `sort -V`):

- **per extension**, so a release that fixes one extension doesn't hide
  the others: `greet.tcz` stays at release 1 when release 2 only holds
  `hello.tcz` (tested);
- **by version, not by date**, so a fix to an older line (0.10.1 after
  0.11.0) doesn't replace the newer one;
- **deleting a release rolls its extensions back** to the next
  highest release: at the next scan if its tag is deleted too, else at
  the next one of level 2 (tested, both).

## 21. GitLab's and GitHub's copies, merged

A publisher who publishes the same release on GitLab and GitHub
(tcz-kit's `make publish` does) gives the mirror two copies of each
file. The scan merges them into one pointer, with every link, in
`repos`' order, so a client that can't reach one host tries the other
(tested: one pointer, GitLab's link then GitHub's).

Same name, target and version with two different sha256 values stops
the scan, naming both releases (tested): one version means one file,
and two would be a broken build or a mistake the operator should see.

## 22. One tree per target

A target names what an extension needs to run: the libraries and the
lowest CPU. `tinycore` is official Tiny Core's; `tinycore-pentium2`
the same libraries, built for a Pentium II or newer. Each target has
its own tree, `site/TARGET/17.x/x86/tcz/`, because `tce-load` always
asks for `MIRROR/17.x/x86/tcz/` (on a Pentium II too), so the target
can only live in the mirror's base URL. A release's pointer says its
target; an older release takes the target `repos` gives it.

A tree goes at the scan that finds no release for it (tested).

On the machine, `tcz-pointer-fetch` tries each pointer mirror's tree
for each target the machine runs, best first: the conf's `targets`
line, else `TCZ_TARGETS` in `/etc/os-release`, which each product
writes, else `tinycore`. And it refuses a pointer whose own `target`
isn't one of them, even from the right tree (tested), so a file put in
the wrong tree can't reach a machine that can't run it. Stock Tiny
Core writes no `TCZ_TARGETS`, so it takes only `tinycore` builds,
unless its user adds the `targets` line: a Pentium II or newer can
then take `tinycore-pentium2` too (tested in QEMU, with the line in
`/etc/os-release`).

## 23. The site changes all at once, or not at all

The scan writes the new trees in a work folder, and only moves them
into `site/` once every release has been read and every pointer
signed. Any error stops it before that, so `site/` stays as it was
(tested: a conflict and a corrupted host file each leave the site
unchanged). A second scan of the same releases writes the same bytes
(tested), so `git diff site/` shows only real changes.

## 24. The client and the mirrors' keys never come from a pointer mirror on their own

`tcz-pointer-fetch.tcz` checks every pointer, and `pointer-mirrors.tcz`
(like Tiny Core's own `mirrors.tcz`) holds the mirrors' base URLs and
public keys. A pointer mirror that could serve either through
`tce-load` could add its own key, or a client that checks nothing, to
every machine at its next update. So:

- `tcz-pointer-fetch` never asks a pointer mirror for either of them,
  or their small files, only the plain mirrors (tested: a pointer
  mirror offering `tcz-pointer-fetch.tcz` with a valid signature is
  not asked);
- the scan writes no pointer for them, whatever release offers them
  (tested), and the site holds neither (25).

A new or changed mirror key is a new version of `pointer-mirrors.tcz`,
which every machine installs by hand: changing keys is slow.

## 25. A new user gets the clients from their releases, checked against the other host

A new user has nothing installed and nothing to check against, so the
first install is a trust on first use, whatever the source. To make
it as hard to fake as two separate accounts, each client is a package
of its own, tcz-pointer-fetch-tcz and pointer-mirrors-tcz, made and
released with tcz-kit like any other: the same release, the same
bytes, on GitLab and on GitHub, its `SHA256SUMS` signed by the
publisher's GPG key.

The site holds neither. Its front page (`index.html`, plain HTML that
reads well in lynx) gives, for each client, the commands to get it
from GitLab or from GitHub: download it and its `.md5.txt`, `md5sum
-c`, then get the other host's `.md5.txt` and `cmp` the two. Whoever
controls one account can change that host's file and its md5, but not
the other host's. A careful user can also check the GPG signature
with `gnupg.tcz`, against a fingerprint got another way.

The commands use each host's link to the newest release
(`-/releases/permalink/latest/downloads/FILE` on GitLab,
`releases/latest/download/FILE` on GitHub), so the page names no
version and stays right after every release of a client, with no
scan of them. Since `make publish` releases on both hosts at once,
both links give the same version; if one release failed, the two
md5s differ and the commands stop, the safe way round. A user sees
the version in the `.tcz.info` once it's downloaded.

Each client is its own package because the two change at different
times: a new mirror key or address is a new `pointer-mirrors.tcz`, and
nothing else. And each gets what any package made with tcz-kit gets:
the QEMU test on the official Tiny Core, reproducible builds, the
release checks. The mirror's own tests use a clone of
tcz-pointer-fetch-tcz next to this repository (`CLIENT_DIR`), so the
client is also tested end to end against a scanned site; they write a
test `pointer-mirrors.tcz` themselves, since it's two small files.

The cost: an update to either client is a manual step, the same as
the first install (24), and three repositories to keep in step. The
official mirror would still be the better source in the long run,
since its maintainers are a second party that neither of the
mirror's accounts is.

## 26. The scan asks for little, and has three levels

GitLab.com takes 60 requests an hour from an address without an account,
release links included, then answers 429 with `Retry-After: 3600`
([HOSTING.md](HOSTING.md) has the limits). A release of one extension is
8 files to read, and each GitLab link is two requests, the link and the
upload it redirects to: a handful of releases would use up the hour. So
the scan avoids asking for what it can know otherwise:

- **Every file is cached by sha256.** `SHA256SUMS` is signed and names
  each file's hash, so a file with that hash is the right one, whichever
  host it came from and whenever. The cached file is hashed again when
  it's used, so a damaged one is downloaded again (tested).
- **GitHub's projects are read first.** The same release on both hosts
  has the same files, so GitHub's copy fills the cache and GitLab isn't
  asked for them (tested). The pointers still list the links in `repos`'
  order.
- **The signature is cached by the hash of the `SHA256SUMS` it signs**,
  once `gpgv` accepted it. `gpgv` still runs at every scan, with the key
  `publishers/` holds then.
- **A release is remembered** by its project, tag and commit, with the
  `SHA256SUMS` it had.

What the scan does with a release it remembers is its level:

| Level | Asked again | Notices | Requests to GitLab |
|---|---|---|---|
| 1, the default | nothing | new releases, on new and old lines; a tag deleted or moved | 2 a new release, 0 an old one |
| 2 | `SHA256SUMS` | also a release deleted, or published again, with its tag as it was | 1 an old release |
| 3 | every file, on every host | also a host that changed a file | 2 a file |

Level 1 finds new releases on old lines with `git ls-remote`, which
GitLab doesn't count in the 60, rather than reading only the new lines
of `repos`: a new version of a project already listed is the most
common change of all, and would be missed.

Level 2 needs one request a release on GitLab, not two: the link
redirects to `.../uploads/ID/SHA256SUMS`, where ID is 32 random digits,
one per upload. The same address is a file the cache has; another
address is a new file; 404 is a deleted release (all three tested).

Every level makes the trees from all the releases of all the lines, the
remembered ones too. So they write the same bytes when nothing changed
(tested), and a line removed from `repos` counts at once. Without a
cache (a new machine, `make clean`), nothing is remembered and level 1
reads everything.

**When a host refuses**, the project is put off and the scan goes on.
If GitHub refuses, the files then come from GitLab, and the other way
round, since both fill the same cache; GitHub's project, tried again,
may have nothing left to ask for (tested). Only when every project left
needs a host that refuses does the scan wait, saying until when, with a
line every ten minutes. What a scan already asked for, it doesn't ask
for again after a wait, at level 3 either (tested), so a scan that needs
several hours of requests gets to its end. It waits as long as the host
asks, and two seconds more: a moment early would cost another hour.

The scan never leaves out the link of a host that refuses, since a
pointer with one link has no second host to fall back on. Stopping it by
hand while it waits loses nothing: the cache keeps what came, the work
folder is removed and `site/` hasn't changed (tested).

`curl --retry` waits too, but with `--silent` it says nothing, and it
can't go on with something else.

The costs: between two scans of level 2, a deleted release can stay in
the pointers. `make publish-site` finds it before pushing, because its
links no longer answer, and so does the daily check (16). A tag without
a release is asked about at every scan, since the release may come
later. And a scan of level 3 is long: past three or four releases it
includes a wait. A token would raise GitLab's limit to thousands an
hour, but it would be a secret for the scan to hold.

Tiny Core machines have the same limit, each for its own address.
There a 429 is only a link that failed: `tcz-pointer-fetch` takes the
next one, GitHub's (3).

## What protects against what

| Problem | What handles it |
|---|---|
| A file host is down, slow, or returns an error | the next URL (3) |
| A file host serves different bytes (bug, attack, portal) | the hashes (3, 8) |
| A download is cut | resume from the next URL, verified (11) |
| The index is unreachable for a moment | `tcz-pointer-fetch` stops instead of falling back (9) |
| The index (GitHub account, Pages domain) is taken over | the mirror's signatures (12) |
| A pointer mirror serving its own key or client | `tce-load` never gets them from it (24) |
| The site changing the clients a new user installs | their md5 compared with both releases (25) |
| A file for another CPU or libraries | the pointer's target, checked on the machine (22) |
| A project not trusted, or a release signed by another key | `repos` and `gpgv` (19) |
| A publisher using another's extension name | the names in `repos` (19) |
| Two different files with one version | the scan stops (21) |
| A wrong file published by you | `verify.d` checks (13), and only partly |
| A file disappears from a host | the daily check (16); a deleted release rolls back at level 2 (20, 26) |
| A host refuses because it was asked too much | the scan reads the other host, then waits, and says so (26); a machine takes the next URL (3) |
| Old signed pointers replayed | nothing yet (12) |
