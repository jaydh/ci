#!/usr/bin/env bash
# buildkit-image.sh and harbor-login.sh against stub docker and curl.
# The check strings are single-quoted on purpose: check() evals them later.
# shellcheck disable=SC2016,SC2034
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cat > "$tmp/bin/docker" <<'S'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CALLS"
S
# The stub registry "has" only the tag "exists"; it records curl's argv.
cat > "$tmp/bin/curl" <<'S'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CALLS.curl"
stdin=""; case " $* " in *" -K - "*) stdin=$(cat); printf '%s\n' "$stdin" >> "$CALLS.curlstdin" ;; esac
case "$*" in
  *service/token*) echo '{"token":"anon-token"}'; exit 0 ;;
esac
# Neither basic auth nor a bearer token: a Bearer challenge.
if [ -z "$stdin" ]; then
  printf 'HTTP/1.1 401 Unauthorized\r\nWww-Authenticate: Bearer realm="https://reg.example/service/token",service="reg",scope="repository:library/app:pull"\r\n\r\n'
  exit 0
fi
case "$*" in *manifests/exists*) exit 0 ;; *) exit 22 ;; esac
S
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH" CALLS="$tmp/calls" RUNNER_TEMP="$tmp"
fail=0
check() { if eval "$2"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }
run() {
  : > "$CALLS"; : > "$GITHUB_OUTPUT"
  env REGISTRY=reg.example IMAGE=library/app TAGS="${TAGS:-1.0 latest}" CONTEXT=. FILE="${FILE:-}" TARGET="${TARGET:-}" \
    PLATFORMS=linux/amd64 BUILD_ARGS="${BUILD_ARGS:-}" PULL="${PULL:-false}" PUSH="${PUSH:-true}" OUTPUT="${OUTPUT:-}" \
    SKIP_IF_EXISTS="${SKIP:-false}" REG_USER="${USER_-u}" REG_PASSWORD="${PASS_-p@ss w\"rd}" "$ROOT/scripts/buildkit-image.sh" >/dev/null 2>&1
}
export GITHUB_OUTPUT="$tmp/out"

run
check "pushes every tag" 'grep -q -- "-t reg.example/library/app:1.0 -t reg.example/library/app:latest" "$CALLS" && grep -q -- "--push" "$CALLS"'
check "provenance off" 'grep -q -- "--provenance=false" "$CALLS"'
check "outputs built and ref" 'grep -qx built=true "$GITHUB_OUTPUT" && grep -qx ref=reg.example/library/app:1.0 "$GITHUB_OUTPUT"'
FILE=d/Dockerfile TARGET=smoke PULL=true BUILD_ARGS=$'A=1\nB=two words' run
check "file, target, pull, build args" 'grep -q -- "-f d/Dockerfile --target smoke --pull --build-arg A=1 --build-arg B=two words" "$CALLS"'
OUTPUT=type=cacheonly run
check "output replaces push" 'grep -q -- "--output type=cacheonly" "$CALLS" && ! grep -q -- "--push" "$CALLS"'
PUSH=false run
check "push false builds only" '! grep -q -- "--push" "$CALLS" && grep -q "^build" "$CALLS"'
: > "$CALLS.curl"; SKIP=true TAGS="exists latest" run
check "existing tag skips the build" '! grep -q "^build" "$CALLS" && grep -qx built=false "$GITHUB_OUTPUT"'
check "password not in curl argv" '! grep -q "p@ss" "$CALLS.curl" && grep -q "p@ss" "$CALLS.curlstdin"'
SKIP=true TAGS="missing" run
check "missing tag builds" 'grep -q "^build" "$CALLS" && grep -qx built=true "$GITHUB_OUTPUT"'

: > "$CALLS.curl"; : > "$CALLS.curlstdin"; USER_='' PASS_='' SKIP=true TAGS="exists" run
check "no credentials: anonymous token for the existence check" 'grep -q "Bearer anon-token" "$CALLS.curlstdin" && ! grep -q "^user" "$CALLS.curlstdin" && grep -qx built=false "$GITHUB_OUTPUT"'
: > "$CALLS.curlstdin"; USER_='' PASS_='' SKIP=true TAGS="missing" PUSH=false run
check "no credentials: missing tag builds" 'grep -q "^build" "$CALLS" && grep -qx built=true "$GITHUB_OUTPUT"'
USER_='' PASS_='' run; rc=$?
check "no credentials: refuses to push" '[ "$rc" != 0 ] && ! grep -q -- "--push" "$CALLS"'
USER_='' PASS_='' PUSH=false run; rc=$?
check "no credentials: builds without pushing" '[ "$rc" = 0 ] && grep -q "^build" "$CALLS"'

# harbor-login.sh
: > "$tmp/env"
GITHUB_ENV="$tmp/env" REGISTRY=reg.example REG_USER=u REG_PASSWORD='p@ss w"rd' "$ROOT/scripts/harbor-login.sh" >/dev/null
dir=$(sed -n 's/^DOCKER_CONFIG=//p' "$tmp/env")
check "login exports a fresh DOCKER_CONFIG" '[ -n "$dir" ] && [ "$dir" != "$HOME/.docker" ] && [ -f "$dir/config.json" ]'
check "config is private" '[ "$(stat -c %a "$dir")" = 700 ] && [ "$(stat -c %a "$dir/config.json")" = 600 ]'
check "auth decodes to user:password" '[ "$(python3 -c "import json,base64,sys; print(base64.b64decode(json.load(open(sys.argv[1]))[\"auths\"][\"reg.example\"][\"auth\"]).decode())" "$dir/config.json")" = "u:p@ss w\"rd" ]'
exit $fail
