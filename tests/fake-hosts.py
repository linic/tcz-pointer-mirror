#!/usr/bin/env python3

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

"""Fake GitHub, GitLab, Pages and mirror servers for the tests.

One process serves several made-up hosts, told apart by the Host
header (the QEMU tests: the guest's /etc/hosts sends every *.test name
to this machine), or by the first path component when the request is
for an IP address (the host tests: http://127.0.0.1:PORT/github.test/...).

  pages.test     the index (site/), static files, as GitLab Pages
  pages2.test    the same, as the GitHub Pages copy
  mirror.test    a stand-in for repo.tinycorelinux.net, static files
  github.test    /OWNER/REPO/releases/download/TAG/FILE answers 302 to
                 assets.test with a random token and a query string,
                 the way GitHub redirects to its CDN: a release's file
                 when ROOT/github-releases/OWNER/REPO/TAG/FILE is
                 there, else ROOT/github-assets/FILE (any tag);
                 /OWNER/REPO/releases/latest/download/FILE answers 302
                 to the same path with the newest TAG, as GitHub does
  assets.test    serves those files, with Range support (resume)
  gitlab.test    /GROUP/PROJECT/-/releases/TAG/downloads/FILE, a
                 release link: 302 to /-/project/1/uploads/ID/FILE,
                 which serves ROOT/gitlab-releases/GROUP/PROJECT/TAG/FILE,
                 the way GitLab redirects a link to its upload. ID is 32
                 hexadecimal digits, another one when the file changes:
                 GitLab's are random, one per upload;
                 /GROUP/PROJECT/-/releases/permalink/latest/downloads/FILE
                 answers 302 to the newest TAG's link, as GitLab does; and
                 /api/v4/projects/ID/packages/generic/PKG/VER/FILE,
                 a generic package (Range too)
  broken.test    misbehaves on purpose:
                   /status/CODE/...   answers CODE
                   /corrupt/ASSET     the asset with its first byte changed
                   /short/ASSET       announces the full size, sends half
                   /html/...          200 with a web page (a captive portal)
                   /md5-500/...       500 for *.md5.txt, 404 for the rest

Files live under ROOT: ROOT/pages.test/, ROOT/mirror.test/,
ROOT/github-releases/, ROOT/github-assets/ASSET, ROOT/gitlab-releases/,
ROOT/gitlab-packages/PROJECT/PKG/VER/FILE. The newest TAG is the
highest version among the release's directories: the real hosts take
the newest release published, which is the same for releases made in
version order.
Every request is appended to ROOT/requests.log as
  host method path range status
so tests can check what was asked, in which order.

ROOT/limit.HOST, "LEFT SECONDS", makes HOST answer LEFT more requests,
then 429 with "Retry-After: SECONDS" until that time has passed since
the first refusal, as GitLab.com does to an address without an
account; the file is then removed.

Only the standard library: python3 is all it needs.
"""

import argparse
import hashlib
import html
import os
import re
import secrets
import ssl
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

STATIC = {"pages.test", "pages2.test", "mirror.test"}
HOSTS = STATIC | {"github.test", "assets.test", "gitlab.test", "broken.test"}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "fake-hosts"

    # ------------------------------------------------------------ plumbing

    def log_message(self, fmt, *args):
        pass

    def record(self, status):
        line = "%s %s %s %s %d\n" % (
            self.vhost, self.command, self.vpath,
            self.headers.get("Range", "-").replace(" ", ""), status)
        with self.server.log_lock:
            with open(os.path.join(self.server.root, "requests.log"), "a") as log:
                log.write(line)

    def split_host(self):
        """Sets self.vhost, self.vpath and self.base (the URL prefix
        that reaches a given vhost, for redirects)."""
        host = (self.headers.get("Host") or "").split(":")[0]
        path = self.path
        scheme = "https" if self.server.tls else "http"
        if host in HOSTS:
            self.vhost, self.vpath = host, path
            port = self.server.server_address[1]
            default = 443 if self.server.tls else 80
            suffix = "" if port == default else ":%d" % port
            self.base = lambda h: "%s://%s%s" % (scheme, h, suffix)
        else:
            parts = path.split("/", 2)
            self.vhost = parts[1] if len(parts) > 1 else ""
            self.vpath = "/" + (parts[2] if len(parts) > 2 else "")
            netloc = self.headers.get("Host")
            self.base = lambda h: "%s://%s/%s" % (scheme, netloc, h)

    def send(self, status, body=b"", headers=None, head_only=False):
        self.send_response(status)
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        if "Content-Length" not in (headers or {}):
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body and not head_only:
            self.wfile.write(body)
        self.record(status)

    def not_found(self):
        self.send(404, b"Not Found\n", {"Content-Type": "text/plain"},
                  self.command == "HEAD")

    def send_file(self, path, mutate=None, short=False):
        """A file, with Range support. mutate(bytes) can alter it."""
        if not os.path.isfile(path):
            return self.not_found()
        with open(path, "rb") as f:
            data = f.read()
        if mutate:
            data = mutate(data)
        size = len(data)
        start = 0
        status = 200
        headers = {"Content-Type": "application/octet-stream",
                   "Accept-Ranges": "bytes"}
        wanted = self.headers.get("Range", "")
        if wanted.startswith("bytes="):
            first = wanted[6:].split("-")[0]
            start = int(first) if first else 0
            if start >= size:
                headers["Content-Range"] = "bytes */%d" % size
                return self.send(416, b"", headers, True)
            status = 206
            headers["Content-Range"] = "bytes %d-%d/%d" % (start, size - 1, size)
        body = data[start:]
        headers["Content-Length"] = str(len(body))
        if short:
            # Announce everything, send half, hang up: a cut connection.
            self.send_response(status)
            for key, value in headers.items():
                self.send_header(key, value)
            self.end_headers()
            self.wfile.write(body[: len(body) // 2])
            self.wfile.flush()
            self.close_connection = True
            self.record(status)
            return
        self.send(status, body, headers, self.command == "HEAD")

    def safe_join(self, *parts):
        path = os.path.normpath(os.path.join(self.server.root, *parts))
        if not path.startswith(os.path.normpath(self.server.root) + os.sep):
            raise ValueError("path outside the root")
        return path

    # ------------------------------------------------------------ hosts

    def limited(self):
        """Answers 429 and returns True when ROOT/limit.HOST says so."""
        path = os.path.join(self.server.root, "limit." + self.vhost)
        with self.server.log_lock:
            if self.vhost not in HOSTS or not os.path.isfile(path):
                self.server.lifts.pop(self.vhost, None)
                return False
            with open(path) as f:
                left, seconds = (int(x) for x in f.read().split())
            if left > 0:
                with open(path, "w") as f:
                    f.write("%d %d\n" % (left - 1, seconds))
                return False
            lifts = self.server.lifts.setdefault(self.vhost, time.time() + seconds)
            if time.time() >= lifts:
                del self.server.lifts[self.vhost]
                os.remove(path)
                return False
        self.send(429, b"Rate limit exceeded\n", {"Retry-After": str(seconds)},
                  self.command == "HEAD")
        return True

    def do_GET(self):
        self.split_host()
        if self.limited():
            return
        try:
            handler = {
                "github.test": self.github,
                "assets.test": self.assets,
                "gitlab.test": self.gitlab,
                "broken.test": self.broken,
            }.get(self.vhost, self.static)
            handler()
        except (ValueError, IndexError):
            self.not_found()

    do_HEAD = do_GET

    def static(self):
        if self.vhost not in STATIC:
            return self.not_found()
        path = urllib.parse.unquote(self.vpath.split("?")[0])
        self.send_file(self.safe_join(self.vhost, path.lstrip("/")))

    def newest_tag(self, *parts):
        # The highest version among ROOT/PARTS.../TAG directories.
        try:
            tags = [t for t in os.listdir(self.safe_join(*parts))
                    if os.path.isdir(self.safe_join(*parts, t))]
        except OSError:
            return None
        def key(tag):
            return [(0, int(x), "") if x.isdigit() else (1, 0, x) for x in re.split(r"[.-]", tag)]
        return max(tags, key=key) if tags else None

    def github(self):
        # /OWNER/REPO/releases/latest/download/FILE: to the newest tag's.
        parts = self.vpath.split("?")[0].split("/")
        if len(parts) == 7 and parts[3:6] == ["releases", "latest", "download"]:
            tag = self.newest_tag("github-releases", parts[1], parts[2])
            if tag is None:
                return self.not_found()
            location = "%s/%s/%s/releases/download/%s/%s" % (
                self.base("github.test"), parts[1], parts[2], urllib.parse.quote(tag), parts[6])
            return self.send(302, b"", {"Location": location}, True)
        # /OWNER/REPO/releases/download/TAG/FILE
        if len(parts) != 7 or parts[3:5] != ["releases", "download"]:
            return self.not_found()
        owner, repo, tag, name = parts[1], parts[2], parts[5], parts[6]
        token = secrets.token_hex(8)
        if os.path.isfile(self.safe_join("github-releases", owner, repo, tag, name)):
            target = "r/%s/%s/%s/%s" % tuple(urllib.parse.quote(p) for p in (owner, repo, tag, name))
        elif os.path.isfile(self.safe_join("github-assets", name)):
            target = urllib.parse.quote(name)
        else:
            return self.not_found()
        location = "%s/%s/%s?sig=%s&expires=3600" % (
            self.base("assets.test"), token, target, secrets.token_hex(16))
        self.send(302, b"", {"Location": location}, True)

    def assets(self):
        # /TOKEN/ASSET?... or /TOKEN/r/OWNER/REPO/TAG/FILE?...
        parts = [urllib.parse.unquote(p) for p in self.vpath.split("?")[0].split("/")]
        if len(parts) == 3:
            return self.send_file(self.safe_join("github-assets", parts[2]))
        if len(parts) == 7 and parts[2] == "r":
            return self.send_file(self.safe_join("github-releases", *parts[3:7]))
        self.not_found()

    # /api/v4/projects/ID/packages/generic/PKG/VER/FILE
    def gitlab_package_path(self):
        parts = self.vpath.split("?")[0].split("/")
        if len(parts) != 10 or parts[1:4] != ["api", "v4", "projects"] \
                or parts[5:7] != ["packages", "generic"]:
            return None
        project = urllib.parse.unquote(parts[4])
        names = [urllib.parse.unquote(p) for p in parts[7:10]]
        return self.safe_join("gitlab-packages", project, *names)

    def gitlab(self):
        path = self.gitlab_package_path()
        if path:
            return self.send_file(path)
        plain = urllib.parse.unquote(self.vpath.split("?")[0])
        # /-/project/1/uploads/ID/FILE: where a release link leads.
        if plain.startswith("/-/project/1/uploads/"):
            return self.send_file(self.server.uploads.get(plain.split("/")[5], ""))
        # /PROJECT.../-/releases/TAG/downloads/FILE: a release link.
        if "/-/releases/" in plain:
            project, rest = plain.lstrip("/").split("/-/releases/", 1)
            parts = rest.split("/")
            # permalink/latest/downloads/FILE: to the newest tag's link.
            if len(parts) == 4 and parts[0:3] == ["permalink", "latest", "downloads"]:
                tag = self.newest_tag("gitlab-releases", project)
                if tag is None:
                    return self.not_found()
                location = "%s/%s/-/releases/%s/downloads/%s" % (
                    self.base("gitlab.test"), urllib.parse.quote(project), urllib.parse.quote(tag),
                    urllib.parse.quote(parts[3]))
                return self.send(302, b"", {"Location": location}, True)
            if len(parts) == 3 and parts[1] == "downloads":
                tag, name = parts[0], parts[2]
                path = self.safe_join("gitlab-releases", project, tag, name)
                if os.path.isfile(path):
                    with open(path, "rb") as f:
                        upload = hashlib.md5(path.encode() + f.read()).hexdigest()
                    self.server.uploads[upload] = path
                    location = "%s/-/project/1/uploads/%s/%s" % (
                        self.base("gitlab.test"), upload, urllib.parse.quote(name))
                    return self.send(302, b"", {"Location": location}, True)
        self.not_found()

    def broken(self):
        parts = self.vpath.split("?")[0].split("/")
        kind = parts[1] if len(parts) > 1 else ""
        if kind == "status" and len(parts) > 2:
            code = int(parts[2])
            return self.send(code, b"broken.test says %d\n" % code)
        if kind == "md5-500":
            if self.vpath.split("?")[0].endswith(".md5.txt"):
                return self.send(500, b"broken.test says 500\n")
            return self.not_found()
        if kind == "html":
            page = "<html><body>Please log in to the Wi-Fi %s</body></html>" % html.escape(self.vpath)
            return self.send(200, page.encode(), {"Content-Type": "text/html"})
        if kind in ("corrupt", "short") and len(parts) == 3:
            path = self.safe_join("github-assets", urllib.parse.unquote(parts[2]))
            if kind == "corrupt":
                return self.send_file(path, mutate=lambda d: bytes([d[0] ^ 1]) + d[1:])
            return self.send_file(path, short=True)
        self.not_found()


def serve(root, address, port, cert=None, key=None):
    server = ThreadingHTTPServer((address, port), Handler)
    server.root = os.path.abspath(root)
    server.log_lock = threading.Lock()
    server.uploads = {}  # ID -> the file, once a release link led there
    server.lifts = {}    # host -> when its limit lifts
    server.tls = bool(cert)
    if cert:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        server.socket = context.wrap_socket(server.socket, server_side=True)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return thread


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--root", required=True)
    parser.add_argument("--address", default="127.0.0.1")
    parser.add_argument("--http-port", type=int)
    parser.add_argument("--https-port", type=int)
    parser.add_argument("--cert")
    parser.add_argument("--key")
    parser.add_argument("--wrong-name-port", type=int,
                        help="an extra https port that presents --wrong-cert")
    parser.add_argument("--wrong-cert")
    parser.add_argument("--wrong-key")
    parser.add_argument("--ready-file", help="written once every port listens")
    args = parser.parse_args()

    os.makedirs(args.root, exist_ok=True)
    threads = []
    if args.http_port:
        threads.append(serve(args.root, args.address, args.http_port))
    if args.https_port:
        threads.append(serve(args.root, args.address, args.https_port,
                             args.cert, args.key))
    if args.wrong_name_port:
        threads.append(serve(args.root, args.address, args.wrong_name_port,
                             args.wrong_cert, args.wrong_key))
    if args.ready_file:
        with open(args.ready_file, "w") as f:
            f.write("ready\n")
    for thread in threads:
        thread.join()


if __name__ == "__main__":
    main()
