# shellcheck shell=bash
# Loop settings for this repository, sourced by jaydh/ci's loop/scripts/lib.sh
# from the checkout of main (never from a PR's tree). This is the reference
# copy, with circle's values: it is also the loop tests' fixture.
LOOP_REPO=jaydh/circle
LOOP_BOT=circle-agent
LOOP_PRODUCT=circle
LOOP_DOC=docs/DESIGN.md
LOOP_HUMAN_WORK="real hardware, repo admin settings or homelab configuration (such as Helm values)"
LOOP_PROTECTED_SUMMARY="crypto, protocol, recovery, CI, agent tooling"
LOOP_STRICT_FOCUS="Verify every security property in DESIGN.md line by line, check for
weakened checks, key/nonce misuse, unbounded inputs,"
LOOP_REVIEW_JUDGE="does it fully do what the issue asks, match DESIGN.md, keep every
security property, have meaningful tests, and avoid needless complexity or
dependencies?"
LOOP_GROOM_BRIEF='Read docs/DESIGN.md (especially
"Audience and first product") and skim the code. Given what has shipped and
what is open, decide the next most valuable work for homelabbers'
LOOP_GROOM_EXTRA="Prefer finishing the path to a usable first release over new features."
LOOP_DIGEST_SHIPPED="what works now that didn't before, in user terms"

# The CLAUDE.md gate; runs in the sandbox with $jobs = the cargo job cap.
loop_checks() {
  python3 scripts/lint-workflows.py && cargo fmt --all --check \
    && CARGO_BUILD_JOBS=$jobs cargo clippy --workspace --all-targets --locked -- -D warnings \
    && CARGO_BUILD_JOBS=$jobs CIRCLE_REQUIRE_NODE=1 timeout --kill-after=30 "${CHECKS_TEST_TIMEOUT:-1800}" \
      cargo test --workspace --locked -- --test-threads="${CHECKS_TEST_THREADS:-4}"
}
