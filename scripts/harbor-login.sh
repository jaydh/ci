#!/usr/bin/env bash
# Write registry credentials to a fresh DOCKER_CONFIG directory (never the
# default ~/.docker) and export it for the rest of the job.
#
# Env: REGISTRY, REG_USER, REG_PASSWORD. The values come in through env, never
# pasted into script text, so a password with shell metacharacters is safe
# and GitHub can mask it.
set -euo pipefail
: "${REGISTRY:?registry is required}" "${REG_USER:?username is required}" "${REG_PASSWORD:?password is required}"
dir=$(mktemp -d "${RUNNER_TEMP:-/tmp}/docker-config.XXXXXX")
chmod 0700 "$dir"
auth=$(printf '%s:%s' "$REG_USER" "$REG_PASSWORD" | base64 -w0)
umask 077
printf '{"auths":{"%s":{"auth":"%s"}}}\n' "$REGISTRY" "$auth" > "$dir/config.json"
echo "DOCKER_CONFIG=$dir" >> "$GITHUB_ENV"
echo "logged in to $REGISTRY as $REG_USER (config in $dir)"
