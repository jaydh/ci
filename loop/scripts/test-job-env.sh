#!/usr/bin/env bash
# Tests must not inherit agent job variables (#1206): every bash
# scripts/test-*.sh sources unset-job-env.sh first, and that drops everything
# the Agent, Product and Ops workflows set.
set -uo pipefail
. "$(dirname "$0")/unset-job-env.sh"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
fail=0

for t in "$ROOT"/scripts/test-*.sh; do
  head -1 "$t" | grep -q bash || continue  # the sh tests only render the chart
  # The first command after the comments and `set` must be the source line.
  first=$(grep -vE '^(#|set |$)' "$t" | head -1)
  [ "$first" = '. "$(dirname "$0")/unset-job-env.sh"' ] \
    || { echo "FAIL: ${t##*/} does not source unset-job-env.sh first" >&2; fail=1; }
done

# Names set by the workflows' env: blocks and on the script's command line.
names=$({
  sed -nE 's/^ {10}([A-Z][A-Z0-9_]*):( .*)?$/\1/p' "$ROOT"/.github/workflows/{agent,product,ops}.yml
  # The loop action sets SANDBOX_USER on the scripts' command line.
  grep -ohE 'SANDBOX_USER=' "$ROOT"/.github/workflows/{agent,product,ops}.yml "$ROOT"/run.sh | tr -d =
} | sort -u)
for want in AGENT_SLOT AGENT_SLOTS SANDBOX_USER GH_TOKEN; do
  grep -qx "$want" <<<"$names" || { echo "FAIL: did not find $want in the workflows" >&2; fail=1; }
done
for n in $names; do
  # shellcheck disable=SC2016  # expanded by the inner shell
  env "$n=leak" bash -c '. "$1"; [ -z "${!2+set}" ]' _ "$ROOT/scripts/unset-job-env.sh" "$n" \
    || { echo "FAIL: unset-job-env.sh keeps $n" >&2; fail=1; }
done
[ "$(SANDBOX_TEST_REQUIRED=1 bash -c '. "$1"; echo "${SANDBOX_TEST_REQUIRED-}"' _ "$ROOT/scripts/unset-job-env.sh")" = 1 ] \
  || { echo "FAIL: SANDBOX_TEST_REQUIRED was dropped" >&2; fail=1; }

[ "$fail" = 0 ] && echo ok
exit "$fail"
