#!/usr/bin/env bash
# Test review_all ordering in scripts/product.sh with stubbed gh/review/maybe_merge.
# Run: tests/scripts/product_review_all.sh
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export LOGDIR="$TMP/logs" GH_TOKEN=x GITHUB_REPOSITORY=o/r HOME="$TMP/home"
mkdir -p "$HOME"
export GIT_CONFIG_GLOBAL="$TMP/gitconfig"
# shellcheck source=scripts/product.sh
. scripts/product.sh
set +e
AGENT_SLOTS=1; AGENT_SLOT=0   # one reviewer slot owns every PR

# Stubs. PRS: open PR numbers (unsorted on purpose); head sha is "sha<N>".
# REVIEWED: "<pr>:<verdict>" for PRs whose head commit already has a review.
gh() {
  case "$*" in
    "pr list"*) printf '%s\n' $PRS | sort -n ;;
    "pr view"*headRefOid*) echo "sha$3" ;;
  esac
}
last_review() {
  local e; for e in $REVIEWED; do [ "${e%%:*}" = "$1" ] && echo "sha$1 ${e##*:}"; done
  for e in $OLD; do [ "$e" = "$1" ] && echo "old$1 approve"; done
  return 0
}
ci_state() { echo "${CI:-success}"; }
red_send_back() { echo "sendback $1" >> "$CALLS"; }
review() { echo "review $1" >> "$CALLS"; case " $FAIL " in *" $1 "*) return 1 ;; esac; return 0; }
maybe_merge() { echo "merge $1" >> "$CALLS"; }
record_noverdict() { echo "noverdict $1" >> "$CALLS"; }
# COOL: PR numbers whose head commit is inside the no-verdict cooldown.
recently_failed() { case " $COOL " in *" $1 "*) return 0 ;; esac; return 1; }
pr_label() { echo "label $1 $2" >> "$CALLS"; }

fails=0
check() {  # check <name> <expected calls, space separated>
  local got; got=$(tr '\n' ' ' < "$CALLS" | sed 's/ $//')
  if [ "$got" = "$2" ]; then echo "ok   $1"; else echo "FAIL $1: got '$got', want '$2'"; fails=$((fails+1)); fi
}
run() { CALLS="$TMP/calls"; : > "$CALLS"; review_all 2>/dev/null; }

# OLD: PRs whose last review was of an earlier commit (need a re-review).
COOL=""
PRS="9 3 7 5"; REVIEWED="5:changes"; OLD=""; FAIL=""; CI=success
run; check "changes label applied, then oldest fresh PR reviewed" \
  "label 5 +changes-requested review 3"

PRS="9 3"; REVIEWED="3:approve"; OLD=""; CI=success
run; check "approved+green PR merged, one action per run" "merge 3"

PRS="9 3"; REVIEWED="3:approve"; CI=failure
run; check "approved, CI finished red: handed to maybe_merge" "merge 3"
CI=none
run; check "approved, CI never ran: sent back to the builder" "sendback 3"
for CI in queued running error; do
  run; check "approved, CI $CI: left alone, next PR reviewed" "review 9"
done
# pending_work must not count (and so re-trigger on) an unfinished approval.
PRS="3"
for CI in queued running error; do
  got=$(pending_work); [ "$got" = 0 ] && echo "ok   pending_work $CI" || { echo "FAIL pending_work $CI: $got"; fails=$((fails+1)); }
done
for CI in success failure cancelled none; do
  got=$(pending_work); [ "$got" = 1 ] && echo "ok   pending_work $CI" || { echo "FAIL pending_work $CI: $got"; fails=$((fails+1)); }
done
CI=success

PRS="1 2"; REVIEWED=""; OLD="1"
run; check "never-reviewed PR before re-review of a new commit" "review 2"

PRS="1"; REVIEWED=""; OLD="1"
run; check "re-review when only stale PRs remain" "review 1"

PRS="4 6 8"; REVIEWED=""; OLD=""; FAIL="4"
run; check "failed review falls through, stops after first success" "review 4 noverdict 4 review 6"

PRS="4 6 8 10"; FAIL="4 6 8 10"; unset PRODUCT_REVIEW_MAX_FAILS
run; check "stops after PRODUCT_REVIEW_MAX_FAILS (default 2) failures" \
  "review 4 noverdict 4 review 6 noverdict 6"

PRODUCT_REVIEW_MAX_FAILS=3
run; check "PRODUCT_REVIEW_MAX_FAILS is configurable" \
  "review 4 noverdict 4 review 6 noverdict 6 review 8 noverdict 8"
unset PRODUCT_REVIEW_MAX_FAILS

PRS="4 6"; FAIL=""; COOL="4"
run; check "PR in no-verdict cooldown is skipped" "review 6"

PRS="4"; COOL="4"
run; check "only cooling-down PRs: nothing reviewed" ""

PRS="4 6"; COOL="4"; REVIEWED="4:approve"
run; check "cooldown does not block merging an already-reviewed commit" "merge 4"
COOL=""

# ops.sh greps for the role prefix, so the whole list must be on that line.
PRS="9 3 7"; REVIEWED=""; OLD=""
CALLS="$TMP/calls"; : > "$CALLS"
got=$(AGENT_ROLE=product-0 review_all 2>&1 | grep -F 'open agent PRs to consider')
want="[product-0] open agent PRs to consider: 3 7 9"
if [ "$got" = "$want" ]; then echo "ok   open PR list on one line"; else echo "FAIL open PR list: got '$got', want '$want'"; fails=$((fails+1)); fi

[ $fails -eq 0 ]
