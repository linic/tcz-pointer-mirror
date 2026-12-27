<!--
SPDX-License-Identifier: GPL-2.0-or-later
SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>
-->

# Publishers' keys

The GPG public keys (`gpg --export --armor`) of the publishers whose
releases this mirror trusts, one file each, named in `repos`' KEY
column. The scan checks each release's `SHA256SUMS.sig` against the
one key its line names, alone (`gpgv`), so a key here vouches only for
the projects `repos` gives it.

A key's file is the publisher's word about which key is theirs: take
it from the publisher, not from a release it's meant to check.
