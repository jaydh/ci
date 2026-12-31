#!/usr/bin/env bash
# Tests ci_rerun_once and ci_rerun_killed (product.sh): once-per-sha markers,
# rerequest failure logging, and what maybe_merge does with a killed run.
set -uo pipefail
. "$(dirname "$0")/unset-job-env.sh"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export LOGDIR="$TMP/logs" GH_TOKEN=x GITHUB_REPOSITORY=o/r HOME="$TMP/home"
mkdir -p "$HOME"
export GIT_CONFIG_GLOBAL="$TMP/gitconfig"
# shellcheck source=scripts/product.sh
. scripts/product.sh
set +e
fail=0
REPO=o/r; RUN="42 completed cancelled"
SHA=abcdef1234567890
COMMENTS=""; POST_RC=0
log() { echo "$*" >>"$TMP/log"; }
gh() {
  case "$1 $2" in
    "pr view") printf '%s' "$COMMENTS" ;;
    "pr comment") echo comment >>"$TMP/calls" ;;
    "api -X") echo post >>"$TMP/calls"; echo "HTTP 403: Resource not accessible" >&2; return "$POST_RC" ;;
    "api repos/"*) echo "$RUN" ;;
  esac
}
want() { [ "$2" = "$3" ] || { echo "FAIL: $1 => '$2', want '$3'" >&2; fail=1; }; }
reset() { : >"$TMP/log"; : >"$TMP/calls"; }

reset; ci_rerun_once 5 $SHA; want "success rc" $? 0
want "success posts and comments" "$(tr '\n' ' ' <"$TMP/calls")" "post comment "
want "success logs nothing" "$(cat "$TMP/log")" ""

reset; COMMENTS="x <!-- circle-ci-rerun sha=$SHA -->"; ci_rerun_once 5 $SHA; want "marker rc" $? 1
want "marker: no POST" "$(cat "$TMP/calls")" ""

reset; COMMENTS="<!-- circle-ci-rerun sha=other -->"; POST_RC=1; ci_rerun_once 5 $SHA; want "fail rc" $? 1
want "fail: no comment" "$(tr '\n' ' ' <"$TMP/calls")" "post "
grep -q "CI re-run for abcdef12 failed.*403" "$TMP/log" || { echo "FAIL: failure not logged: $(cat "$TMP/log")" >&2; fail=1; }

reset; COMMENTS=""; POST_RC=0; RUN="42 completed failure"; ci_rerun_once 5 $SHA; want "failed run rc" $? 1
want "failed run: no POST" "$(cat "$TMP/calls")" ""

# A runner kill (exit 137) ends as failure: maybe_merge re-runs it once, then
# sends it back. COMMENTS is now the posted comments, one per line.
killed='##[error]Error: failed to run script step: command terminated with non-zero exit code: error executing command [sh], exit code 137'
gh() {
  local filter="" body="" url="" post=0 args="$*"
  while [ $# -gt 0 ]; do
    case "$1" in repos/*) url=$1 ;; --jq) filter=$2 ;; --body) body=$2 ;; POST) post=1 ;; esac
    shift
  done
  case "$args" in
    "pr view"*)
      jq -Rs '{comments: [split("\n")[] | select(. != "") | {author: {login: "agent-bot"}, body: .}]}' "$TMP/comments" | jq -r "$filter" ;;
    "pr comment"*)
      [ "$COMMENT_RC" = 0 ] || return "$COMMENT_RC"
      printf '%s\n' "${body//$'\n'/ }" >>"$TMP/comments" ;;
    *) case "$url" in
         */rerun-failed-jobs) [ $post = 1 ] && echo rerun >>"$TMP/calls"; return "$POST_RC" ;;
         */workflows/ci.yml/runs*) echo "$RUN" ;;
         */jobs/*/logs) local j=${url%/logs}; printf '%s\n' "${LOGS[${j##*/}]}" ;;
         */runs/42/jobs*) jq -r "$filter" <<<"$JOBS" ;;
       esac ;;
  esac
}
AGENT_LOGIN=agent-bot
ci_state() { echo failure; }
ci_failed_jobs() { echo test; }
ci_failure_summary() { :; }
red_send_back() { echo sendback >>"$TMP/calls"; }
JOBS='{"jobs":[{"id":1,"conclusion":"failure"},{"id":2,"conclusion":"success"}]}'
TWO='{"jobs":[{"id":1,"conclusion":"failure"},{"id":2,"conclusion":"failure"}]}'
declare -a LOGS
RUN="42 completed failure"; POST_RC=0; COMMENT_RC=0
merge() { : >"$TMP/calls"; maybe_merge 5 $SHA; tr '\n' ' ' <"$TMP/calls"; }
fresh() { : >"$TMP/comments"; }

fresh; LOGS[1]=$killed
want "first kill re-runs" "$(merge)" "rerun "
want "second kill sends back" "$(merge)" "sendback "

fresh; LOGS[1]="test a ... ok
##[error]Process completed with exit code 101."
want "test failure sends back" "$(merge)" "sendback "
LOGS[1]="test a ... FAILED
$killed"
want "failed test then kill sends back" "$(merge)" "sendback "
LOGS[1]=$killed; LOGS[2]="error: could not compile \`x\`"; JOBS_ONE=$JOBS; JOBS=$TWO
want "another job's real failure sends back" "$(merge)" "sendback "
LOGS[2]=$killed
want "all jobs killed re-runs" "$(merge)" "rerun "
JOBS=$JOBS_ONE

fresh; COMMENT_RC=1
want "no marker, no re-run" "$(merge)" "sendback "
COMMENT_RC=0; POST_RC=1
want "refused re-run sends back" "$(merge)" "rerun sendback "

[ $fail = 0 ] && echo ok
exit $fail
