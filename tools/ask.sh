#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Asks a host for a URL, and says so whenever it waits or tries again.
# Sourced by tools/scan.sh and tools/verify-site.sh, not run.
#
#   ask FILE URL [CURL-OPTION...]
#
# Writes the answer to FILE and sets:
#   ask_code    its HTTP status (200, 404, ...)
#   ask_length  its Content-Length, or empty
#   ask_next    where it redirects to, or empty (without --location)
#   ask_error   why there was no answer, when ask returns 1
# Any answer returns 0, a 404 or a 500 too: the caller judges ask_code.
#
# - 429, too many requests: waits the time the host asks for, then asks
#   again, as often as it takes. GitLab.com takes 60 requests an hour
#   from an address without an account (docs/HOSTING.md), and then
#   answers "Retry-After: 3600".
# - No answer, or a server error (408, 5xx): ASK_TRIES tries in all, a
#   few seconds apart.
#
# curl's --retry does both too, but with --silent it sleeps without a
# word, for an hour if that is what Retry-After says.
##################################################################

ASK_TRIES=${ASK_TRIES:-5}       # tries when there is no good answer
ASK_PAUSE=${ASK_PAUSE:-10}      # seconds between them
ASK_REMIND=${ASK_REMIND:-600}   # while waiting, a line this often

ask_say()
{
  echo "${0##*/}: $*" >&2
}

ask()
{
  ask_file=$1
  ask_url=$2
  shift 2
  ask_try=1
  while :; do
    ask_status=0
    ask_answer=$(curl --silent --output "$ask_file" \
      --write-out '%{http_code}|%header{retry-after}|%header{content-length}|%{redirect_url}|%{errormsg}' \
      "$@" "$ask_url") || ask_status=1
    # The scripts that source this file read these.
    # shellcheck disable=SC2034
    IFS='|' read -r ask_code ask_after ask_length ask_next ask_error << EOF
$ask_answer
EOF
    case $ask_status-$ask_code in
      0-429)
        ask_wait
        ;;
      1-*|0-408|0-5??)
        [ "$ask_try" -lt "$ASK_TRIES" ] || return "$ask_status"
        ask_say "$ask_url: ${ask_error:-the server answered $ask_code}: trying again in $ASK_PAUSE s"
        sleep "$ASK_PAUSE"
        ask_try=$((ask_try + 1))
        ;;
      *)
        return 0
        ;;
    esac
  done
}

# Waits the ask_after seconds the host gave: five minutes if it gave no
# number. It follows the clock instead of adding up its sleeps, so the time
# a suspended laptop slept counts.
ask_wait()
{
  case $ask_after in ''|*[!0-9]*) ask_after=300 ;; esac
  ask_host=${ask_url#*://}
  ask_host=${ask_host%%/*}
  ask_until=$(($(date +%s) + ask_after))
  ask_clock=$(date -d "@$ask_until" +%H:%M:%S)
  ask_say "$ask_host answers 429, too many requests from this address:" \
    "waiting until $ask_clock ($(((ask_after + 59) / 60)) min), as it asks"
  while ask_left=$((ask_until - $(date +%s))); [ "$ask_left" -gt 0 ]; do
    if [ "$ask_left" -gt "$ASK_REMIND" ]; then
      sleep "$ASK_REMIND"
      ask_say "still waiting for $ask_host, until $ask_clock"
    else
      sleep "$ask_left"
    fi
  done
  ask_say "asking $ask_host again"
}
