#!/usr/bin/env bash
# Run one loop (ROLE: agent, product or ops) from this action's own copy of the
# scripts: the version the caller pinned, never the repository's working tree.
# Root until the exec: sets up the sandbox user, then drops to the agent user.
set -euo pipefail
case "$ROLE" in agent|product|ops) ;; *) echo "unknown loop role '$ROLE'" >&2; exit 1 ;; esac
here=$(cd "$(dirname "$0")" && pwd)
[ -f .github/loop/config.sh ] || echo "::warning::no .github/loop/config.sh in this repo; using the loop defaults"
chown -R agent "$GITHUB_WORKSPACE"
# Creates the user that runs model-written code (#1180).
"$here/scripts/sandbox-setup.sh"
exec setpriv --reuid=1001 --regid=1001 --init-groups \
  env HOME=/home/agent PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  SANDBOX_USER=sandbox LOOP_CONFIG="$PWD/.github/loop/config.sh" "$here/scripts/$ROLE.sh"
