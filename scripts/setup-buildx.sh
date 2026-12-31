#!/usr/bin/env bash
# Attach buildx to a remote BuildKit (the homelab's rootless buildkitd), so jobs
# need only the docker CLI: no daemon, no privileged mode.
#
# Env: BUILDKIT_HOST (tcp://...), BUILDER_NAME. Installs the docker CLI and the
# buildx plugin from Docker's apt repo when they're missing (Debian trixie
# doesn't package buildx); the repo key is checked against Docker's published
# fingerprint.
set -euo pipefail

if ! docker buildx version >/dev/null 2>&1; then
  command -v apt-get >/dev/null || { echo "docker buildx is missing and this image has no apt-get" >&2; exit 1; }
  # shellcheck source=/dev/null
  . /etc/os-release
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends ca-certificates curl gnupg >/dev/null
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL "https://download.docker.com/linux/${ID}/gpg" -o /etc/apt/keyrings/docker.asc
  gpg --show-keys --with-colons /etc/apt/keyrings/docker.asc \
    | grep -q '^fpr:::::::::9DC858229FC7DD38854AE2D88D81803C0EBFCD88:'
  echo "deb [signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/${ID} ${VERSION_CODENAME} stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends docker-ce-cli docker-buildx-plugin >/dev/null
fi
docker --version

if ! docker buildx inspect "$BUILDER_NAME" >/dev/null 2>&1; then
  docker buildx create --name "$BUILDER_NAME" --driver remote "$BUILDKIT_HOST" >/dev/null
fi
docker buildx use "$BUILDER_NAME"
docker buildx inspect --bootstrap "$BUILDER_NAME" | sed -n '1,6p'
