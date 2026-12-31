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
#   answers "Retry-After: 3600". With ASK_WAIT=no, it returns 2 at once
#   instead, for a caller that has something else to do meanwhile:
#   ask_host is the host, ask_until the time it gave, in seconds since
#   1970. ask_wait HOST UNTIL then waits.
# - No answer, or a server error (408, 5xx): ASK_TRIES tries in all, a
#   few seconds apart.
#
# curl's --retry does both too, but with --silent it sleeps without a
# word, for an hour if that is what Retry-After says.
##################################################################

ASK_TRIES=${ASK_TRIES:-5}       # tries when there is no good answer
ASK_PAUSE=${ASK_PAUSE:-10}      # seconds between them
ASK_REMIND=${ASK_REMIND:-600}   # while waiting, a line this often
ASK_UNSAID=${ASK_UNSAID:-300}   # the wait, when the host doesn't say
ASK_WAIT=${ASK_WAIT:-yes}       # no: return 2 on a 429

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
        ask_refused
        [ "$ASK_WAIT" != no ] || return 2
        ask_say "$ask_host answers 429, too many requests from this address:" \
          "waiting until $(ask_clock "$ask_until"), as it asks"
        ask_wait "$ask_host" "$ask_until"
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

# From ask_url and ask_after, Retry-After's seconds: ask_host, ask_until.
# Two seconds more than the host said: date gives whole seconds, so
# without them the next request could come a moment early, and be refused
# for another hour.
ask_refused()
{
  case $ask_after in ''|*[!0-9]*) ask_after=$ASK_UNSAID ;; esac
  ask_host=${ask_url#*://}
  ask_host=${ask_host%%/*}
  ask_until=$(($(date +%s) + ask_after + 2))
}

# ask_clock UNTIL: "11:30:35 (60 min)", minutes rounded up, but for the
# two seconds.
ask_clock()
{
  echo "$(date -d "@$1" +%H:%M:%S) ($((($1 - $(date +%s) + 57) / 60)) min)"
}

# ask_wait HOST UNTIL: waits, with a line now and then. It follows the
# clock instead of adding up its sleeps, so the time a suspended laptop
# slept counts.
ask_wait()
{
  while ask_left=$(($2 - $(date +%s))); [ "$ask_left" -gt 0 ]; do
    if [ "$ask_left" -gt "$ASK_REMIND" ]; then
      sleep "$ASK_REMIND"
      ask_say "still waiting for $1, until $(ask_clock "$2")"
    else
      sleep "$ask_left"
    fi
  done
  ask_say "asking $1 again"
}
