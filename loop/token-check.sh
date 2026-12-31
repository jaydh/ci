#!/usr/bin/env bash
# Fail in seconds, before any model work, if GH_TOKEN can't push: a read-only
# token otherwise costs a whole builder step that is then thrown away at
# `git push` (jaydanhoward#50).
set -euo pipefail
[ -n "${GH_TOKEN:-}" ] || { echo "AGENT_GH_TOKEN not set; the step script will skip"; exit 0; }
git config --global --add safe.directory "$GITHUB_WORKSPACE"
# shellcheck disable=SC2016  # expanded by git's shell
git -c credential.helper= \
  -c 'credential.helper=!f() { [ "$1" = get ] && printf "username=x-access-token\npassword=%s\n" "$GH_TOKEN"; }; f' \
  push --dry-run origin HEAD:refs/heads/agent/token-check \
  || { echo "::error::AGENT_GH_TOKEN cannot push to this repo (needs Contents: Read and write)"; exit 1; }
