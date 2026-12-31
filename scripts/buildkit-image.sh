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

ACCEPT='application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json, application/vnd.docker.distribution.manifest.list.v2+json'
# manifest_exists TAG: true if the registry has it. With credentials, basic
# auth (sent to curl on stdin, -K -, not argv, which other processes can read).
# Without (a Dependabot PR gets no Actions secrets), an anonymous pull token
# from the registry's Bearer challenge: enough for a public project.
manifest_exists() {
  local url="https://$REGISTRY/v2/$IMAGE/manifests/$1" challenge realm service scope token
  if [ -n "$REG_USER" ] && [ -n "$REG_PASSWORD" ]; then
    printf 'user = "%s:%s"\n' "$REG_USER" "$REG_PASSWORD" | curl -sf -o /dev/null -K - -H "Accept: $ACCEPT" "$url"
    return
  fi
  challenge=$(curl -s -o /dev/null -D - -H "Accept: $ACCEPT" "$url" | tr -d '\r' | sed -n 's/^[Ww][Ww][Ww]-[Aa]uthenticate: *Bearer //p')
  [ -n "$challenge" ] || return 1
  realm=$(sed -n 's/.*realm="\([^"]*\)".*/\1/p' <<<"$challenge")
  service=$(sed -n 's/.*service="\([^"]*\)".*/\1/p' <<<"$challenge")
  scope=$(sed -n 's/.*scope="\([^"]*\)".*/\1/p' <<<"$challenge")
  token=$(curl -sf -G "$realm" --data-urlencode "service=$service" --data-urlencode "scope=$scope" \
    | sed -n 's/.*"token": *"\([^"]*\)".*/\1/p') || return 1
  [ -n "$token" ] || return 1
  printf 'header = "Authorization: Bearer %s"\n' "$token" | curl -sf -o /dev/null -K - -H "Accept: $ACCEPT" "$url"
}

# Already in the registry (content-addressed tags): nothing to do.
if [ "$SKIP_IF_EXISTS" = true ] && manifest_exists "${tags[0]}"; then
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
elif [ "$PUSH" = true ]; then
  if [ -z "$REG_USER" ] || [ -z "$REG_PASSWORD" ]; then
    echo "::error::no registry credentials to push $(ref "${tags[0]}") (Dependabot PRs get only Dependabot secrets)" >&2
    exit 1
  fi
  args+=(--push)
fi
args+=("$CONTEXT")
echo "+ docker buildx ${args[*]}"
docker buildx "${args[@]}"
echo "built=true" >> "$GITHUB_OUTPUT"
echo "ref=$(ref "${tags[0]}")" >> "$GITHUB_OUTPUT"
