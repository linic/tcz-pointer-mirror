<!--
SPDX-License-Identifier: GPL-2.0-or-later
SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>
-->

# Hosting: limits, and how to set up GitLab and GitHub

## What is stored where

| What | Where | Size |
|---|---|---|
| The site: per target, pointers, `.md5.txt`, `.info`, `.list`, `.dep`, `.tree`, the `*.db.gz`, `index.html` | `site/` in this repository, published by GitLab Pages and GitHub Pages | kilobytes per extension |
| Every `.tcz` | the publisher's own releases, on GitLab and on GitHub | anything under 2 GiB |
| The mirror's private key | a file on the operator's machine, and its offline backup | 119 bytes |

The mirror uploads nothing: it points at release links.

## The limits, as published (checked December 2026)

The date says when these pages were last read, so you know when to
read them again: both companies can change their terms.

**GitHub releases** ([About releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases)):
up to 1000 assets per release; each file under 2 GiB; "no limit on the
total size of a release, nor bandwidth usage". Downloads from public
repositories need no account. A publisher makes one release per
version, so the 1000-asset limit is per version.

**GitHub Pages** ([GitHub Pages limits](https://docs.github.com/en/pages/getting-started-with-github-pages/github-pages-limits)):
a published site may not be larger than 1 GB; a soft bandwidth limit of
100 GB per month; a soft limit of 10 builds per hour, which doesn't
apply when you publish with a custom Actions workflow (as here). The
site of a few hundred extensions is a few megabytes per target; no
`.tcz` file goes through Pages.

**GitLab releases**: a release's files are uploads of its project, and
its links (`PROJECT/-/releases/TAG/downloads/NAME`) redirect to them.
Public projects serve them without a token. The
[storage page](https://docs.gitlab.com/user/storage_usage_quotas/)
says a free project's 10 GiB limit covers the repository, LFS and
uploads; check it before publishing a lot of data there.

**GitLab Pages**: 1 GB per site ([GitLab.com settings](https://docs.gitlab.com/user/gitlab_com/)).

**Requests without an account**: GitLab.com takes 60 an hour from an IP
address ([rate limits](https://docs.gitlab.com/user/gitlab_com/rate_limits/)).
Release links count; git over https doesn't. Then it answers 429, with
`Retry-After: 3600` whenever it is asked, not a countdown. What asks it
for something:

| Command | Requests to gitlab.com |
|---|---|
| `make scan` | 2 for each new release, none for the others (DESIGN.md, 26) |
| `make scan LEVEL=2` | also 1 for each old release |
| `make scan LEVEL=3` | 2 for each file: about 16 for each release |
| `make verify-quick`, `make publish-site` | 2 for each GitLab link in the pointers |
| `make verify` | the same, with the downloads |

They wait when they're refused, and say until when. The address is
shared by everyone behind the same router, and in CI by everyone on the
same runner, so the 60 may already be spent.

GitHub's API takes 60 an hour too, but nothing here uses it: `git
ls-remote` and release downloads aren't API calls.

**Git LFS**, for comparison: a monthly storage and bandwidth quota,
after which LFS stops serving files until the next month. That's the
limit this design removes.

## Once, on the operator's machine (Debian)

```sh
sudo apt install git gnupg curl openssl squashfs-tools make
make keygen KEY=~/.config/tcz-pointer-mirror/key.pem
```

Back the key up offline, encrypted. Its public half, `key.pem.pub`,
is what Tiny Core machines trust: copy it to pointer-mirrors-tcz as
`mirror.pub.pem`, with the URLs of `MIRROR_URLS`, and release that
package (tcz-kit's `make`, `make publish`). Once machines trust the
key, changing it means a new `pointer-mirrors.tcz` on each of them.

The two clients are released from their own repositories,
tcz-pointer-fetch-tcz and pointer-mirrors-tcz, the same way as any
package, on both hosts. The site holds neither: the front page gives
each host's link to their newest release (`CLIENTS_GITLAB` and
`CLIENTS_GITHUB` in `config.mk`), and the commands to compare each md5
with the other host's.

Then, in `repos`, a line per trusted project (the file says the
format), and each publisher's GPG public key in `publishers/`, taken
from the publisher.

## Both projects, once

`MIRROR_GITLAB` and `MIRROR_GITHUB` in `config.mk` name them. With glab
and gh signed in:

```sh
make push CREATE=yes
```

`tools/push.sh` creates each project that isn't there, public, gives
`origin` both as push addresses (so a plain `git push` reaches both),
pushes, then asks each host which commit it has. Without `CREATE=yes`
it stops when a project is missing, with nothing changed, since a
typo in `config.mk` looks the same. It's a copy of tcz-kit's
`tcz-push`, which packages use. Then Pages, once on each host:

## GitLab

1. The project, `linichotmailca/tcz-pointer-mirror`, public.
2. `.gitlab-ci.yml` publishes `site/` on GitLab Pages on every push to
   the default branch that changes it. In *Deploy > Pages*, turn off
   "Use unique domain" to get
   `https://linichotmailca.gitlab.io/tcz-pointer-mirror/` instead of a
   generated host name.
3. *Build > Pipeline schedules*: a daily schedule runs the `verify`
   job.

No token and no CI variable: the pipeline only copies files.

## GitHub

1. The repository, `linic/tcz-pointer-mirror`, public.
2. *Settings > Pages > Build and deployment > Source*: **GitHub
   Actions**. The `Pages` workflow publishes `site/` on every push that
   changes it, at `https://linic.github.io/tcz-pointer-mirror/`.
3. The `Verify hosts` workflow runs daily by itself; the `Tests`
   workflow runs on every push.

No secret here either.

**Custom domain** (optional): in *Settings > Pages*, set the domain and
keep a `CNAME` DNS record to `linic.github.io`. Then use that URL in
`MIRROR_URLS` and in `/opt/tcemirror`. Keep "Enforce HTTPS" on: the
bootstrap installs openssl first, so clients don't need plain http.

## The loop

```sh
export MIRROR_KEY=~/.config/tcz-pointer-mirror/key.pem
make scan              # what's new in repos -> site/, signed
git diff --stat site   # what changed
make publish-site      # every link answers? commit site/, push to gitlab and github
make verify            # optional: download every link, check every hash
```

Run it after each release you trust, and with `make scan LEVEL=2` once a
week, so a deleted release rolls back. If `make publish-site` says a link
is gone, a release was deleted: `make scan LEVEL=2` takes it out. Nothing
is visible to users until the push.

## Other hosts

A publisher can add any web server to its own pointers: since the
pointer's hash protects the download, the server needn't be trusted,
nor even use https. The scan keeps every `url` of a publisher's
pointer, and adds the release link of the host it read the release
from.
