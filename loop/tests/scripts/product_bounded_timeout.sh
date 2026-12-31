#!/usr/bin/env bash
# Test bounded_timeout in scripts/product.sh. Run: tests/scripts/product_bounded_timeout.sh
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export LOGDIR="$TMP/logs" GH_TOKEN=x GITHUB_REPOSITORY=o/r HOME="$TMP/home"
mkdir -p "$HOME"; export GIT_CONFIG_GLOBAL="$TMP/gitconfig"
# shellcheck source=scripts/product.sh
. scripts/product.sh
set +e
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fails=$((fails+1)); fi; }
MODEL_TIMEOUT=1500 PRODUCT_JOB_LIMIT=1800
SECONDS=0; RUN_START=0;    check "fresh run keeps full timeout" "$(bounded_timeout)" 1500
SECONDS=1499; RUN_START=0; check "late start is capped" "$(bounded_timeout)" 211
SECONDS=1790; RUN_START=0; check "floor of 60s" "$(bounded_timeout)" 60
MODEL_TIMEOUT=100; SECONDS=0; check "smaller configured timeout wins" "$(bounded_timeout)" 100

# Script defaults must fit the job timeout in product.yml.
unset MODEL_TIMEOUT PRODUCT_JOB_LIMIT PRODUCT_BUDGET
job_s=$(( $(grep -E '^    timeout-minutes:' .github/workflows/product.yml | head -1 | awk '{print $2}') * 60 ))
SECONDS=0; RUN_START=0
check "default job limit matches product.yml" "$(grep -o 'PRODUCT_JOB_LIMIT:-[0-9]*' scripts/product.sh | head -1 | cut -d- -f2)" "$job_s"
budget=$(grep -o 'PRODUCT_BUDGET:-[0-9]*' scripts/product.sh | head -1 | cut -d- -f2)
check "default budget below job timeout" "$([ "$budget" -lt "$job_s" ] && echo yes)" yes
check "default model timeout fits job timeout" "$([ "$(bounded_timeout)" -le "$((job_s - 90))" ] && echo yes)" yes
exit $((fails > 0))
