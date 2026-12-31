# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

# A Tiny Core extension mirror made of pointers: site/ holds, for each
# target, the pointers and small files of the extensions published in
# the releases listed in repos, each pointer signed with the mirror's
# key. GitLab Pages and GitHub Pages serve site/; the .tcz files stay
# in their releases. Settings are in config.mk. "make help" lists the
# targets.
#
# Examples:
#   make keygen KEY=~/.config/tcz-pointer-mirror/key.pem   once
#   export MIRROR_KEY=~/.config/tcz-pointer-mirror/key.pem
#   make scan             read the new releases, write site/
#   make scan LEVEL=2     and notice those deleted or replaced
#   make push CREATE=yes  once: create both projects, public, and push
#   make publish-site     commit site/, push it to both hosts
#   make verify           check every URL of every pointer
#
# The two clients, tcz-pointer-fetch.tcz and pointer-mirrors.tcz, are
# packages of their own (tcz-pointer-fetch-tcz and pointer-mirrors-tcz).
# The site doesn't hold them: its front page tells a new user how to
# get them from their releases. The tests use a clone of
# tcz-pointer-fetch-tcz next to this one (CLIENT_DIR).

include config.mk

SITE     = site
TCZ_SUB  = $(TC_SERIES)/$(TC_ARCH)/tcz
BUILD    = build
# The targets site/ has trees for: site/TARGET/17.x/x86/tcz.
TREES    = $(patsubst $(SITE)/%/$(TCZ_SUB),%,$(wildcard $(SITE)/*/$(TCZ_SUB)))

.PHONY: all help scan dbs verify verify-quick push publish-site keygen check test test-qemu test-real video clean

all: help

help: ## List the targets
	@grep -hE '^[a-z-]+:.*## ' $(MAKEFILE_LIST) \
		| awk -F ':.*## ' '{ printf "  make %-22s %s\n", $$1, $$2 }'

# What is asked again about the releases already read (tools/scan.sh):
# 1, nothing; 2, each SHA256SUMS; 3, every file, from every host.
LEVEL    = 1

scan: ## Read the new releases, write site/ (LEVEL=2: check the old ones too, LEVEL=3: download all again)
	@test -n "$(MIRROR_KEY)" || { echo "Set MIRROR_KEY, the mirror's private key: export MIRROR_KEY=~/.config/tcz-pointer-mirror/key.pem" >&2; exit 1; }
	tools/scan.sh --level $(LEVEL) --cache $(BUILD)/cache \
		$(REPOS) $(PUBLISHERS) $(MIRROR_KEY) $(SITE) $(TCZ_SUB)
	$(MAKE) dbs

dbs: ## Rebuild each tree's index files and the pages
	$(foreach t,$(TREES),tools/update-dbs.sh $(SITE)/$(t)/$(TCZ_SUB) &&) true
	$(foreach t,$(TREES),tools/make-index-html.sh $(SITE)/$(t) $(TCZ_SUB) $(addsuffix $(t)/,$(MIRROR_URLS)) &&) true
	tools/make-front-page.sh $(SITE) $(TCZ_SUB) $(CLIENTS_GITLAB) $(CLIENTS_GITHUB) $(MIRROR_URLS)

verify: ## Download every URL of every pointer and check it
	$(foreach t,$(TREES),tools/verify-site.sh $(SITE)/$(t)/$(TCZ_SUB) &&) true

verify-quick: ## Only check that every URL answers with the right size
	$(foreach t,$(TREES),tools/verify-site.sh --quick $(SITE)/$(t)/$(TCZ_SUB) &&) true

push: ## Push the branch to MIRROR_GITLAB and MIRROR_GITHUB, and check each has it (CREATE=yes makes those missing, public)
	tools/push.sh $(if $(filter yes,$(CREATE)),--create) '$(MIRROR_GITLAB)' '$(MIRROR_GITHUB)'

publish-site: verify-quick ## Commit site/ and push it to both projects (make push)
	git add -A $(SITE)
	git diff --cached --quiet -- $(SITE) || git commit -m "Site: scanned" -- $(SITE)
	$(MAKE) push

keygen: ## Make the mirror's key: make keygen KEY=~/.config/tcz-pointer-mirror/key.pem
	@test -n "$(KEY)" || { echo "Set KEY, e.g. make keygen KEY=$$HOME/.config/tcz-pointer-mirror/key.pem"; exit 1; }
	tools/keygen.sh $(KEY)

check: ## shellcheck every script
	shellcheck -x -s sh tools/*.sh tests/*.sh tests/host/*.sh tests/push/*.sh tests/qemu/*.sh tests/qemu/guest/*.sh tests/video/*.sh

# The tests need the client: a clone of tcz-pointer-fetch-tcz.
CLIENT_DIR ?= ../tcz-pointer-fetch-tcz
export CLIENT_DIR
CLIENT_FILES = $(CLIENT_DIR)/root/usr/local/bin/tcz-pointer-fetch
$(CLIENT_FILES):
	@echo "No $@: clone tcz-pointer-fetch-tcz next to this repository, or set CLIENT_DIR" >&2; exit 1

test: $(CLIENT_FILES) ## Fast tests on this machine (fake GitHub/GitLab, busybox)
	tests/host/run.sh
	tests/push/run.sh

test-qemu: $(CLIENT_FILES) ## Full test: official Tiny Core 17.x in QEMU, fake hosts
	tests/qemu/run.sh

test-real: $(CLIENT_FILES) ## Download real GitHub and GitLab files inside Tiny Core
	tests/qemu/run.sh real

# make video films with qemu-lab: a clone of qemu-lab.
LAB_DIR ?= ../qemu-lab
export LAB_DIR

video: ## A video of a new user installing from the live mirror, typed in Tiny Core: build/video.mp4
	tests/video/run.sh

clean: ## Remove build/ and the tests' output
	rm -rf $(BUILD) tests/out
