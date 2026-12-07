#!/usr/bin/env bash
# tack, with the GitHub token tack cannot find by itself.
#
# Comparing the revision of a `github:` pin asks api.github.com, where an
# anonymous caller gets 60 requests an hour; a full `tack update` runs into that
# and tack degrades to a commit lookup (it says so on stderr). nix.conf holds no
# github.com access-token here, and tack reads nix.conf only when
# TACK_NIX_CONF_TOKENS=1 is set, so the token comes from gh, which keeps it in
# the keyring. No gh, or a locked keyring, leaves the token unset and tack runs
# the same anonymous path as before.
#
# Usage: tack.sh <tack arguments>

set -uo pipefail

if [ -z "${GITHUB_TOKEN:-}${GH_TOKEN:-}" ] && command -v gh > /dev/null 2>&1; then
  token=$(gh auth token 2> /dev/null) || token=
  if [ -n "$token" ]; then
    export GITHUB_TOKEN="$token"
  fi
fi

exec tack "$@"
