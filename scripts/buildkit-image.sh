#!/usr/bin/env bash
# Build an image on the remote BuildKit and push it (or write OUTPUT instead).
#
# Env (from buildkit-image/action.yml): REGISTRY, IMAGE, TAGS (newline or
# space separated), CONTEXT, FILE, TARGET, PLATFORMS, BUILD_ARGS (one
# KEY=VALUE per line), PULL, PUSH, OUTPUT, SKIP_IF_EXISTS, REG_USER,
# REG_PASSWORD.
set -euo pipefail
: "${TAGS:?tags is required}"
read -r -d '' -a tags <<<"$TAGS" || true  # newline or space separated
[ "${#tags[@]}" -gt 0 ] || { echo "at least one tag is required" >&2; exit 1; }
ref() { printf '%s/%s:%s' "$REGISTRY" "$IMAGE" "$1"; }

# Already in the registry (content-addressed tags): nothing to do.
# Credentials go to curl on stdin (-K -), not argv, which other processes can read.
if [ "$SKIP_IF_EXISTS" = true ] && printf 'user = "%s:%s"\n' "$REG_USER" "$REG_PASSWORD" | curl -sf -o /dev/null -K - \
    -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json, application/vnd.docker.distribution.manifest.list.v2+json' \
    "https://$REGISTRY/v2/$IMAGE/manifests/${tags[0]}"; then
  echo "$(ref "${tags[0]}") already exists; not building"
  echo "built=false" >> "$GITHUB_OUTPUT"
  echo "ref=$(ref "${tags[0]}")" >> "$GITHUB_OUTPUT"
  exit 0
fi

args=(build --provenance=false --platform "$PLATFORMS")
for t in "${tags[@]}"; do args+=(-t "$(ref "$t")"); done
[ -z "$FILE" ] || args+=(-f "$FILE")
[ -z "$TARGET" ] || args+=(--target "$TARGET")
[ "$PULL" != true ] || args+=(--pull)
while IFS= read -r a; do [ -z "$a" ] || args+=(--build-arg "$a"); done <<<"$BUILD_ARGS"
if [ -n "$OUTPUT" ]; then args+=(--output "$OUTPUT")
elif [ "$PUSH" = true ]; then args+=(--push)
fi
args+=("$CONTEXT")
echo "+ docker buildx ${args[*]}"
docker buildx "${args[@]}"
echo "built=true" >> "$GITHUB_OUTPUT"
echo "ref=$(ref "${tags[0]}")" >> "$GITHUB_OUTPUT"
