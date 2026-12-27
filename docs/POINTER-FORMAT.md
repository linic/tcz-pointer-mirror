<!--
SPDX-License-Identifier: GPL-2.0-or-later
SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>
-->

# The pointer format, version 1

A pointer is a small text file that stands next to an extension on a
mirror and says where the real file is, and how to recognize it:

```
version tcz-pointer/1
name protoc.tcz
target tinycore
size 9150464
sha256 81eb44f4003ddd0626cb847e43a34350d73df23cd2fa9233adb5466ce8dd34a0
source https://gitlab.com/linichotmailca/protobuf-tcz/-/releases/36.2
url https://gitlab.com/linichotmailca/protobuf-tcz/-/releases/36.2/downloads/protoc.tcz
url https://github.com/linic/protobuf-tcz/releases/download/36.2/protoc.tcz
signature ed25519 ...
```

(The digest and the URLs are made up for the example. A real pointer
has the file's sha256; `tools/make-pointer.sh` writes it.)

It answers five questions:

1. **Which file?** `name`.
2. **What does it need to run?** `target`: the libraries and the
   lowest CPU it was built for.
3. **How do I know I got the right bytes?** `size` and the hash.
4. **Where was it published?** `source`: the release with its sources
   and build method, to rebuild it and compare.
5. **Where can I get it?** The `url` lines, in order of preference.

The hashes are the important part. Because the reader checks them, it
doesn't have to trust any of the URLs: a host that is down, slow,
hacked, or behind a captive portal can make a download fail, but it
can't make a reader accept a different file. That's what makes it
safe to list several hosts, and to add or remove hosts at any time.

## Where it lives

For an extension `NAME.tcz` on a mirror, the pointer is
`NAME.tcz.pointer` in the same directory, for example
`https://linic.github.io/tcz-pointer-mirror/17.x/x86/tcz/protoc.tcz.pointer`.

It sits *next to* the other files of the extension (`NAME.tcz.md5.txt`,
`.dep`, `.info`, `.list`), not *instead of* `NAME.tcz`. The mirror may
or may not also have `NAME.tcz` itself. A reader that knows pointers
asks for the pointer first; one that doesn't (stock `tce-load`) asks for
`NAME.tcz` and gets it if it's there, a 404 if it isn't. No file ever has
two meanings.

## Syntax

- UTF-8 text (in practice ASCII), one entry per line.
- Each line is a **key**, **one space**, and a **value**: everything
  after that first space, to the end of the line.
- Lines ending in CR LF are accepted; the CR is ignored.
- Empty lines and lines starting with `#` are ignored.
- The file is at most 64 KiB. (A real one is a few hundred bytes.)

## Keys

| Key | Required | Repeats | Value |
|---|---|---|---|
| `version` | yes | no | `tcz-pointer/1`. Must be the first entry. |
| `name` | yes | no | The file name, e.g. `protoc.tcz`. Must equal the name the reader asked for. |
| `target` | yes for writers | no | What the file needs to run (see Targets). A reader treats a pointer without one as `tinycore`. |
| `size` | yes | no | The size in bytes, in decimal. |
| `sha256` | yes | no | Lowercase hex digest. |
| other hashes | no | no | `sha512`, `sha384`, `sha3-256`, `sha3-384`, `sha3-512`, `blake2b512`, `blake2s256`, `md5`, `sha1`: hex digests. |
| `source` | no | no | An `https://` URL: the release page the file was published in. |
| `url` | yes | yes | Where to download the file. Tried in order. |
| `signature` | on a mirror | no | `ed25519 BASE64`. Must be the last line. |

Keys a reader doesn't know are **ignored**. That's how a later version
of the format can add a key without breaking older readers, as long as
the meaning of the existing keys doesn't change.

### Targets

An extension runs on a machine when two things match: the libraries
it links against (the sonames, the highest glibc symbol version, the
busybox applets and users it expects) and the lowest CPU it was built
for. A target names one such pair:

- `tinycore`: the libraries of official Tiny Core 17.x and its CPU
  level. What a stock Tiny Core runs.
- `tinycore-pentium2`: the same libraries, built for a Pentium II or
  newer (`-march=pentium2`).

A target is lowercase letters, digits, `.`, `_` and `-`, starting with
a letter or a digit, because a mirror uses it as a directory name.
Compatibility goes one way: a machine that runs `tinycore-pentium2`
also runs `tinycore`, not the other way round. Which targets a machine
runs is the machine's own list, not something a pointer can claim:
`TCZ_TARGETS` in `/etc/os-release`, best first, written by the product
(`TCZ_TARGETS="tinycore-pentium2 tinycore"`), or the reader's own
setting. Without either, `tinycore`. A reader refuses a pointer whose
target isn't in that list.

A pointer without a `target` line is read as `tinycore`: that's what
every pointer meant before the key existed.

### Source

`source` points to the release page the file was published in. From
there, a third party finds the release's checksums, the source tarball
and the repository's build method, so that they can rebuild the file
and compare its sha256 with the pointer's. Downloads never use it: a
release page that's gone only leaves a dead link.

### Hashes

A writer includes `sha256` and no other hash. A reader checks every
hash a pointer lists, so each extra hash is one more pass over the
file on every machine that installs it, and SHA-512 is slower than
SHA-256 on a 32-bit CPU. tce-load's own md5 check uses
`NAME.tcz.md5.txt`, not the pointer.

A reader must check **every** hash it knows how to compute, and
**reject** the file if any of them doesn't match. It must find at least
one *strong* hash (anything but `md5` and `sha1`, which have known
collision attacks) among the ones it checked, or refuse the pointer.
A hash a reader can't compute (a tool missing) counts as a mismatch:
never accept a file unchecked.

Hex digits may be in either case in the file; readers compare
case-insensitively.

### URLs

- An absolute URL (`https://`, `http://`, `ftp://`) is used as is.
  Redirects are followed: GitHub release links answer `302` to a
  short-lived signed URL on GitHub's CDN, GitLab release links `302` to
  the release's file.
- Anything else is a URL **relative to the pointer's directory**, so
  `url protoc.tcz` means "the `protoc.tcz` next to this pointer on the
  same mirror". A relative URL must not contain `..`.
- A URL can't contain spaces (it would be percent-encoded anyway).

Plain `http://` is acceptable for the file itself: the hashes make it
tamper-evident. It is not private, though, and the pointer should come
over https (see [DESIGN.md](DESIGN.md#7-https-with-what-tiny-core-already-has)).

### Signature

The last line of every pointer a mirror serves is

```
signature ed25519 BASE64
```

where BASE64 encodes the 64-byte Ed25519 signature of **every byte of
the file before this line**, including the newline that ends the
previous line. Nothing may follow it, not even an empty line.

A publisher's pointer, in its release, has none: the release's
`SHA256SUMS.sig` covers it. Every pointer a mirror serves has one, by
the mirror's key, which signs it after merging the releases' URLs.

A reader must refuse a pointer without a valid signature from a key it
trusts: the mirrors' keys it was given (`pointer-mirrors.tcz`), never
a key a mirror serves. With no trusted key, it refuses every pointer.
`tools/make-pointer.sh --sign KEY` writes the line; OpenSSL checks it
with

```sh
sed '$d' NAME.tcz.pointer > body
sed -n '$s/^signature ed25519 //p' NAME.tcz.pointer | openssl base64 -d -A > sig
openssl pkeyutl -verify -pubin -inkey key.pub -rawin -in body -sigfile sig
```

## What a reader does

This is what `tcz-pointer-fetch` does (the reference reader), in order:

1. Download the pointer. A 404 means "no pointer": fall back to the
   plain file. Any other error stops here, because "I couldn't ask" is
   not the same answer as "there is none".
2. Check the syntax: `version tcz-pointer/1` first, `name` equal to the
   requested name, at most one `target` and one `source`, each well
   formed, a decimal `size`, at least one `url`, at least one strong
   hash, every known hash in hex.
3. Check the signature against the trusted keys, then that the
   target is one this machine runs.
4. For each `url`, in order:
   - download it to `NAME.tcz.part` (resuming a `.part` left by a
     previous URL: all URLs serve the same bytes);
   - if the download was cut short, keep the `.part` and go to the next
     URL;
   - otherwise the size must be exactly `size` and every known hash
     must match; if not, delete the `.part` (if it was a resumed one,
     first retry this URL once from the start) and go to the next URL.
5. On the first match, run the local extra checks (`verify.d` hooks)
   and rename `NAME.tcz.part` to `NAME.tcz`. If no URL gave a match,
   fail.

## What a writer does

`tools/make-pointer.sh [--target NAME] [--source-url URL] FILE NAME
URL...` is the reference writer: it prints `version`, `name`,
`target` (`tinycore` unless `--target` says otherwise), `size`,
`sha256`, `source` when `--source-url` is given, and the URLs, plus
the signature with `--sign`. `tools/add-extension.sh` calls it, and
`tools/scan.sh` calls that for every pointer it signs. tcz-kit's
`tcz-make-pointer` is a copy, which `make release` runs without
`--sign`.

## Compared with a Git LFS pointer

Git LFS pointers look similar:

```
version https://git-lfs.github.com/spec/v1
oid sha256:dfadb3bca91d6ea050b328ba2faa1fd1d941ffe7097f2146e8c1b3a44c533f04
size 208289792
```

An LFS pointer has a hash and a size, but no location: the location is
"the LFS server of this repository", reached through an API call
(`POST .../info/lfs/objects/batch`, then parse the JSON for `href`).
That ties every download to one host, its API, and its quota. A
tcz pointer adds the locations, so a plain HTTP GET is enough, and
there can be as many as you like.
