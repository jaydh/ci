#!/usr/bin/env bash
# The loops' job tools, run as root in a rust:*-trixie job container
# (jaydh/ci/loop-setup). Env: PACKAGES (extra apt packages), RUST_TARGETS,
# RUST_COMPONENTS.
set -euo pipefail
# shellcheck disable=SC2086  # PACKAGES is a word list
apt-get update -qq && apt-get install -y -qq sudo gh jq python3 python3-yaml $PACKAGES >/dev/null
# A rust-toolchain.toml asking for "stable" needs a toolchain by that name; the
# image's is named by version, and the sandbox user can't install one later.
# rustup won't link a toolchain under that reserved name, so install it here.
args=(--profile minimal)
[ -z "$RUST_COMPONENTS" ] || args+=(--component "$RUST_COMPONENTS")
[ -z "$RUST_TARGETS" ] || args+=(--target "$RUST_TARGETS")
rustup toolchain install stable "${args[@]}"
rustup default stable
# Claude Code refuses to run unattended as root, so the loops run as an
# unprivileged user with the runner's uid (owner of the checkout).
id agent >/dev/null 2>&1 || useradd -u 1001 -m -s /bin/bash agent
# shellcheck disable=SC2016  # expanded by the inner shell
setpriv --reuid=1001 --regid=1001 --init-groups env HOME=/home/agent \
  sh -c '
    # The installer downloads more than install.sh, so retry all of it.
    for i in 1 2 3; do
      if timeout -k 10 180 bash -o pipefail -c "curl -fsSL https://claude.ai/install.sh | bash" &&
        timeout -k 10 30 "$HOME/.local/bin/claude" --version; then
        exit 0
      fi
      echo "Claude Code install attempt $i of 3 failed" >&2
      if [ "$i" -lt 3 ]; then sleep $((i * 10)); fi
    done
    exit 1'
# Root-owned, so model code can't replace it (#1180).
install -m 0755 "$(readlink -f /home/agent/.local/bin/claude)" /usr/local/bin/claude
