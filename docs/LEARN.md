<!--
SPDX-License-Identifier: GPL-2.0-or-later
SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>
-->

# Learning by doing: pointers by hand

This walks through the whole idea with commands you type yourself, on
Debian, without `make`. Each step shows one concept; the scripts in
`tools/` and the client, tcz-pointer-fetch-tcz, only automate them.
Clone that next to this repository, start in this repository's top
directory, and remember where both are:

```sh
REPO=$(pwd)
CLIENT=$REPO/../tcz-pointer-fetch-tcz
TF=$CLIENT/root/usr/local/bin/tcz-pointer-fetch
```

You need: `busybox`, `python3`, `openssl`, `squashfs-tools`, `curl`
(`sudo apt install busybox-static python3 openssl squashfs-tools curl`).

## 1. An extension is a squashfs image

```sh
mkdir -p /tmp/learn/root/usr/local/bin
printf '#!/bin/sh\necho "hi from hi.tcz"\n' > /tmp/learn/root/usr/local/bin/hi
chmod 755 /tmp/learn/root/usr/local/bin/hi
mksquashfs /tmp/learn/root /tmp/learn/hi.tcz -comp gzip -b 4096 -all-root -noappend -quiet
unsquashfs -lls /tmp/learn/hi.tcz
```

`tce-load` mounts that image and links its files into `/`.
`tools/make-tcz.sh` does the same with Tiny Core's rules (permissions,
fixed timestamps, the `.info`), and linic/tcl-core-protoc's
`docs/how-a-tcz-is-made.md` explains each option.

## 2. Three facts identify a file

```sh
cd /tmp/learn
wc -c < hi.tcz
sha256sum hi.tcz
md5sum hi.tcz > hi.tcz.md5.txt
```

The size and the sha256 are enough to recognize these exact bytes
among all files that exist: changing one bit changes the sha256
completely, and nobody knows how to make a different file with the
same sha256. md5 is still what `tce-load` checks, but it's broken in
that sense (people *can* make two files with the same md5), so it
can't be trusted on its own.

## 3. A pointer by hand

Pretend the file is on two hosts. Start a tiny web server playing both
(one directory, two URL paths), and an index:

```sh
mkdir -p /tmp/learn/www/hostA /tmp/learn/www/hostB /tmp/learn/www/index/17.x/x86/tcz
cp hi.tcz /tmp/learn/www/hostA/hi-v1.tcz
cp hi.tcz /tmp/learn/www/hostB/hi-v1.tcz
cd /tmp/learn/www && python3 -m http.server 8000 &
```

Now write the pointer. Every line is `key value`:

```sh
cd /tmp/learn
INDEX=www/index/17.x/x86/tcz
{
  echo "version tcz-pointer/1"
  echo "name hi.tcz"
  echo "target tinycore"
  echo "size $(wc -c < hi.tcz)"
  echo "sha256 $(sha256sum hi.tcz | cut -d ' ' -f 1)"
  echo "url http://127.0.0.1:8000/hostA/hi-v1.tcz"
  echo "url http://127.0.0.1:8000/hostB/hi-v1.tcz"
} > $INDEX/hi.tcz.pointer
cp hi.tcz.md5.txt $INDEX/
cat $INDEX/hi.tcz.pointer
```

That's all a pointer is. `tools/make-pointer.sh hi.tcz hi.tcz URL...`
writes the same thing.

Notice what is *not* on the index: `hi.tcz` itself. The index only
knows what the file is and where it is.

## 3b. Sign it, as the mirror does

The hashes make the hosts untrusted, but the pointer itself must be
trusted: whoever can change it can point at their own file. So a
mirror signs every pointer, with an Ed25519 key, and tcz-pointer-fetch
refuses any pointer that a key it trusts didn't sign:

```sh
cd /tmp/learn
openssl genpkey -algorithm ed25519 -out key.pem
openssl pkey -in key.pem -pubout -out key.pub
openssl pkeyutl -sign -inkey key.pem -rawin -in $INDEX/hi.tcz.pointer | openssl base64 -A > sig
echo "signature ed25519 $(cat sig)" >> $INDEX/hi.tcz.pointer
echo "trusted-key /tmp/learn/key.pub" > /tmp/learn/conf
```

The signature covers every byte above its line. `tools/keygen.sh` and
`tools/make-pointer.sh --sign KEY` do the same; on Tiny Core, the
mirror's public key comes in `pointer-mirrors.tcz`.

## 4. Fetch it like tce-load would

`tcz-pointer-fetch` normally builds its list of mirrors from
`/opt/tcemirror` and `pointer-mirrors.tcz`; on Debian, give it in
environment variables, with the index as a pointer mirror's tree:

```sh
mkdir -p /tmp/learn/dl && cd /tmp/learn/dl
export TCZ_POINTER_FETCH_MIRRORS=http://127.0.0.1:8000/index/17.x/x86/tcz
export TCZ_POINTER_FETCH_TREES=$TCZ_POINTER_FETCH_MIRRORS
export TCZ_POINTER_FETCH_CONF=/tmp/learn/conf
busybox sh "$TF" -c $TCZ_POINTER_FETCH_MIRRORS/hi.tcz
md5sum -c ../hi.tcz.md5.txt
```

You'll see it ask for `hi.tcz.pointer`, check its signature against
`key.pub`, download from host A, and print `verified size sha256`. The python server's log shows the
requests in order.

## 5. Break things on purpose

**A host serving the wrong bytes.** Change one byte on host A:

```sh
printf 'X' | dd of=/tmp/learn/www/hostA/hi-v1.tcz bs=1 seek=200 conv=notrunc
cd /tmp/learn/dl
rm -f hi.tcz && busybox sh "$TF" -c $TCZ_POINTER_FETCH_MIRRORS/hi.tcz
```

`sha256 mismatch` from host A, then host B, and the right file. The
damaged host could not get its file accepted: the pointer decides
what's right, not the host. Now break host B too: the download fails,
and no `hi.tcz` is left behind. That's the whole safety argument of
this design in two commands.

**A host that's down.** Put a URL to a port nothing listens on first
in the pointer (`url http://127.0.0.1:9/x.tcz`): it's skipped.

**A changed pointer.** Swap its two `url` lines: harmless, but no
longer what was signed, so `tcz-pointer-fetch` refuses it before
downloading anything. Sign a pointer whose `name` line says
`other.tcz`, or whose `target` is `tinycore-pentium2`: signed, but
refused all the same, because it isn't the file asked for, or isn't
for a target this machine runs.

Put host A's file back (`cp /tmp/learn/hi.tcz /tmp/learn/www/hostA/hi-v1.tcz`)
when done.

## 6. The fallback mirror

Make a second "official" mirror with an extension of its own:

```sh
mkdir -p /tmp/learn/www/official/17.x/x86/tcz
cp /tmp/learn/hi.tcz /tmp/learn/www/official/17.x/x86/tcz/other.tcz
(cd /tmp/learn/www/official/17.x/x86/tcz && md5sum other.tcz > other.tcz.md5.txt)
export TCZ_POINTER_FETCH_MIRRORS="http://127.0.0.1:8000/index/17.x/x86/tcz http://127.0.0.1:8000/official/17.x/x86/tcz"
export TCZ_POINTER_FETCH_TREES=http://127.0.0.1:8000/index/17.x/x86/tcz
busybox sh "$TF" -c http://127.0.0.1:8000/index/17.x/x86/tcz/other.tcz
```

The URL names the index, which doesn't have `other.tcz`: no pointer,
no file, no `other.tcz.md5.txt` (404, 404, 404), so `tcz-pointer-fetch` moves
on to the official mirror. Now try `hi.tcz.dep`: the index has
`hi.tcz.md5.txt`, so it *owns* `hi.tcz`, and the missing `.dep` is
reported missing instead of being looked up elsewhere. Why that
matters is in DESIGN.md, section 9.

## 7. What changes in tce-load

Get Tiny Core's scripts out of `core.gz`, its root filesystem:

```sh
mkdir -p /tmp/learn/tc && cd /tmp/learn/tc
curl -fsSO http://repo.tinycorelinux.net/17.x/x86/release/distribution_files/core.gz
zcat core.gz | cpio -id usr/bin/tce-load usr/bin/tce-update usr/bin/tce-fetch.sh \
  usr/bin/provides.sh usr/bin/depends-on.sh
cp -R usr usr.orig
TCZ_POINTER_PATCH_ROOT=/tmp/learn/tc busybox sh $CLIENT/root/usr/local/bin/tcz-pointer-patch apply
diff -r usr.orig usr
```

Nine lines change, `wget` becomes `/usr/local/bin/tcz-pointer-fetch`, nothing
else. Run `apply` again (nothing happens), `revert` (back to the
original bytes), then edit one of those lines and try `apply`: the
script is reported `unknown` and left alone.

## 8. The real thing, in QEMU

```sh
make test-qemu
```

boots official Tiny Core 17.1 on an emulated Pentium II and does it
all with the real `tce-load`, over https: a publisher's releases on a
fake GitLab and GitHub, scanned into the mirror's signed trees; the
bootstrap, `tcz-pointer-fetch.tcz` and `pointer-mirrors.tcz` from the
(fake) official mirror; extensions through the merged pointers,
failover, an official dependency through the fallback, `tce-update`,
signatures, and a machine that runs `tinycore-pentium2` too.
Afterwards, read `tests/out/qemu-fake/fake/requests.log`: every
request the guest made, in order, is the conversation this design
consists of. `make test-real` does the same against the real
github.com, gitlab.com and repo.tinycorelinux.net.

## 9. The ideas, named

- **Content addressing.** Identify data by its hash, not its location.
  Locations become hints you can check. (Section 3 of DESIGN.md.)
- **Separate trust from transport.** The small thing you must trust
  (the pointer, signed) is separate from the big thing you
  transfer (the `.tcz`, from anywhere).
- **Immutable releases, publish last.** A new build is a new release,
  with its own links; the site points at it only after the release is
  complete and checked. Readers never see a half-published state.
  (Sections 4 and 23.)
- **One signer for what's merged.** Publishers sign what they built;
  the mirror checks that, then signs the pointers it puts together.
  The client trusts one key. (Sections 12 and 19.)
- **Positive absence.** Only "404 Not Found" counts as "not there";
  "I couldn't ask" is an error. (Section 9.)
- **Patch defensively.** Match exact text, refuse when it doesn't
  match, be idempotent and reversible, and replace files by renaming
  them when something may be reading them. (Sections 5 and 6.)
- **Reproducible output.** Same input, same bytes, so diffs and md5s
  mean something. (Section 15.)
- **Redundancy needs monitoring.** Otherwise it fails silently, one
  copy at a time. (Section 16.)

## 10. Ideas to take further

- **Rollback protection**: a signed, versioned list of all current
  pointers, so an old signed pointer can't be served again (DESIGN.md,
  section 12).
- **Choose the host per machine**: a `prefer gitlab.com` line in
  `/opt/tcz-pointer-fetch.conf` that moves matching URLs first, for a machine
  where GitHub is slow.
- **zsync through pointers**: publish `NAME.tcz.zsync` with the file's
  URL inside, so `tce-update` downloads only the changed blocks.
- **A third host**: a publisher's own web server, or Codeberg, as one
  more `url` in its release's pointers.
