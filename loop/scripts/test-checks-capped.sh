#!/usr/bin/env bash
# checks() must cap cargo parallelism so builders don't OOM the runner node (#722).
set -euo pipefail
. "$(dirname "$0")/unset-job-env.sh"
cd "$(dirname "$0")"
fn=$(sed -n '/^checks()/,/^}/p; /^loop_checks()/p' lib.sh)
eval "$fn"
dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT
cat > "$dir/cargo" <<'S'
#!/usr/bin/env bash
echo "$1 jobs=${CARGO_BUILD_JOBS:-unset} args=$*" >> "$CALLS"
S
cat > "$dir/python3" <<'S'
#!/usr/bin/env bash
S
chmod +x "$dir/cargo" "$dir/python3"
export CALLS="$dir/calls"; : > "$CALLS"
PATH="$dir:$PATH" CHECKS_CARGO_JOBS=2 CHECKS_TEST_THREADS=3 checks
grep -q '^clippy jobs=2' "$CALLS" || { echo "clippy not capped"; cat "$CALLS"; exit 1; }
grep -q '^test jobs=2 .*--test-threads=3' "$CALLS" || { echo "test not capped"; cat "$CALLS"; exit 1; }
echo ok
