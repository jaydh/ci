#!/usr/bin/env bash
# Each case writes one workflow and checks whether workflow_lint.py accepts it.
set -uo pipefail
LINT=$(cd "$(dirname "$0")/.." && pwd)/scripts/workflow_lint.py
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail=0
SHA=de0fac2e4500dabe0009e67214ff5f5447ce83dd
case_() { # name want(ok|bad) grep-for-in-output yaml
  local d="$tmp/$RANDOM$RANDOM"; mkdir -p "$d/.github/workflows"
  printf '%s\n' "$4" > "$d/.github/workflows/w.yml"
  mkdir -p "$d/.github/actions/x" && printf 'runs: {using: composite, steps: []}\n' > "$d/.github/actions/x/action.yml"
  out=$(python3 -I "$LINT" --root "$d" 2>&1); rc=$?
  if { [ "$2" = ok ] && [ $rc -eq 0 ]; } || { [ "$2" = bad ] && [ $rc -ne 0 ] && grep -q -- "$3" <<<"$out"; }; then
    echo "ok: $1"
  else
    echo "FAIL: $1 (rc=$rc): $out"; fail=1
  fi
}
GOOD="jobs:
  a:
    runs-on: arc-runner-set-k8s
    container: debian:trixie
    timeout-minutes: 10
    steps:
      - uses: actions/checkout@$SHA # v6.0.2
      - run: echo hi"
case_ "pinned, contained, timed out" ok "" "$GOOD"
case_ "tag pin rejected" bad "not pinned to a full commit SHA" "${GOOD/@$SHA/@v6}"
case_ "unknown owner rejected" bad "not allow-listed" "${GOOD/actions\/checkout@/someone\/checkout@}"
case_ "missing local action rejected" bad "no action.yml" "${GOOD/actions\/checkout@$SHA/.\/.github\/actions\/missing}"
case_ "docker image needs a digest" bad "pinned by digest" "${GOOD/actions\/checkout@$SHA/docker:\/\/alpine:3}"
case_ "docker image with digest" ok "" "${GOOD/actions\/checkout@$SHA/docker:\/\/alpine@sha256:$SHA$SHA}"
case_ "hosted runner rejected" bad "GitHub-hosted" "${GOOD/arc-runner-set-k8s/ubuntu-latest}"
case_ "no container rejected" bad "without a 'container:'" "${GOOD/    container: debian:trixie$'\n'/}"
case_ "no timeout rejected" bad "no 'timeout-minutes:'" "${GOOD/    timeout-minutes: 10$'\n'/}"
case_ "huge timeout rejected" bad "exceeds 120" "${GOOD/timeout-minutes: 10/timeout-minutes: 300}"
case_ "uncapped cargo rejected" bad "CARGO_BUILD_JOBS" "${GOOD/echo hi/cargo test}"
case_ "capped cargo allowed" ok "" "env:
  CARGO_BUILD_JOBS: \"4\"
  RUST_TEST_THREADS: \"2\"
${GOOD/echo hi/cargo test}"
case_ "a step can't uncap it" bad "CARGO_BUILD_JOBS" "env:
  CARGO_BUILD_JOBS: \"4\"
  RUST_TEST_THREADS: \"2\"
${GOOD/      - run: echo hi/      - run: cargo build
        env:
          CARGO_BUILD_JOBS: \"24\"}"
case_ "docker version rejected" bad "docker --version" "${GOOD/echo hi/docker version}"
case_ "reusable workflow call must be pinned" bad "not pinned" "jobs:
  a:
    uses: jaydh/ci/.github/workflows/x.yml@main"
case_ "pinned reusable workflow call" ok "" "jobs:
  a:
    uses: jaydh/ci/.github/workflows/x.yml@$SHA"
case_ "duplicate job key rejected" bad "duplicate key 'a'" "$GOOD
  a:
    runs-on: arc-runner-set-k8s
    container: debian:trixie
    timeout-minutes: 10
    steps:
      - run: echo again"
case_ "invalid YAML reported" bad "w.yml" "jobs: [unclosed"
case_ "existing local action allowed" ok "" "${GOOD/actions\/checkout@$SHA/.\/.github\/actions\/x}"
exit $fail
