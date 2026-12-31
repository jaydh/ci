#!/usr/bin/env bash
# watch_main in product.sh, with a stubbed gh: a green main closes stale "Fix
# failing CI on main" issues (not in-progress or differently titled ones); a red
# main files one only when none is open (#914); repeated intermittent failures
# keep it open or file one, with the run links (#973). Runner-infra failures
# don't count, and the latest is re-run once (#1114, #1175).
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

# RUNS: completed main CI runs as JSON, newest first, or "error". ISSUES: issues
# as JSON (state "open" unless given). The stub runs the script's own --jq
# filters over them.
export AGENT_LOGIN=bot
gh() {
  local verb="$1 $2" n=${3:-} filter='' comment='' body='' state='' limit=20 a
  local -a args=("$@")
  for ((a = 0; a < ${#args[@]}; a++)); do
    case ${args[a]} in
      --jq) filter=${args[a+1]} ;;
      --comment) comment=${args[a+1]} ;;
      --body) body=${args[a+1]} ;;
      --state) state=${args[a+1]} ;;
      --limit) limit=${args[a+1]} ;;
    esac
  done
  # The run ids linked in a body, so expectations stay short.
  ids() { grep -oE 'runs/[0-9]+' <<<"$1" | cut -d/ -f2 | paste -sd,; }
  case "$verb" in
    "run list")
      [ "$RUNS" != error ] || return 1
      if [[ " $* " == *" --json status "* ]]; then
        jq -r "$filter" <<<"[{\"status\":\"${NEWEST:-completed}\"}]"
      else jq ".[:$limit]" <<<"$RUNS" | jq -r "$filter"; fi ;;
    "run rerun") echo "rerun $n" >> "$CALLS"; return "${RERUN_RC:-0}" ;;
    "issue list")
      jq "map(select(\"$state\" == \"all\" or (.state // \"open\") == \"$state\"))" <<<"$ISSUES" | jq -r "$filter" ;;
    "issue close") echo "close $n $comment" >> "$CALLS" ;;
    "issue comment") echo "comment $n $(ids "$body")" >> "$CALLS" ;;
    "issue create") echo "create $(ids "$body")" >> "$CALLS" ;;
    "run view")
      [[ " $* " != *" --json jobs "* ]] || { [ -z "${NO_LOGS:-}" ] || printf '9\tcheck\n'; return 0; }
      [ -n "${NO_LOGS:-}" ] && return 0
      local v="RUN_LOG_$n"; echo "${!v:-$RUN_LOG}" ;;
    "api repos/o/r/actions/jobs/9/logs") return 1 ;;
    "api repos/o/r/check-runs/9/annotations") echo "failure: Process completed with exit code 137." ;;
    *) echo "unexpected: gh $*" >> "$CALLS" ;;
  esac
}
CALLS="$TMP/calls"
RUN_LOG="test result: FAILED"
# runs <id:s|f>...: newest first.
runs() {
  local r out=()
  for r in "$@"; do
    case ${r#*:} in s) c=success ;; f) c=failure ;; *) c=cancelled ;; esac
    out+=("{\"conclusion\":\"$c\",\"databaseId\":${r%:*}}")
  done
  local IFS=,; echo "[${out[*]}]"
}
GREEN=$(runs 42:s)
RED=$(runs 43:f)
T="Fix failing CI on main"
url() { echo "https://github.com/o/r/actions/runs/$1"; }
# issue <number> <title> <label> [state] [body] [agent comment]
issue() {
  jq -nc --argjson n "$1" --arg t "$2" --arg l "$3" --arg s "${4:-open}" --arg b "${5:-}" --arg c "${6:-}" \
    '{number: $n, title: $t, labels: [{name: $l}], state: $s, body: $b,
      comments: (if $c == "" then [] else [{author: {login: "bot"}, body: $c}] end)}'
}
fail=0
check() {  # check <name> <runs> <issues> <expected calls>
  RUNS=$2 ISSUES=$3; : > "$CALLS"
  watch_main >/dev/null 2>&1
  local got; got=$(cat "$CALLS")
  if [ "$got" = "$4" ]; then echo "ok: $1"; else echo "FAIL: $1: got '$got', want '$4'" >&2; fail=1; fi
}
closed() { echo "close $1 Main CI is green again ($(url 42)); closing. A later failure files a new issue."; }

check "green closes the stale issue" "$GREEN" "[$(issue 145 "$T" agent:needs-help)]" "$(closed 145)"
check "green leaves an in-progress one" "$GREEN" "[$(issue 1 "$T" agent:in-progress)]" ""
check "green leaves other titles" "$GREEN" "[$(issue 2 "$T: flaky test" agent:ready)]" ""
check "red with an open issue listing the run does nothing" "$RED" "[$(issue 145 "$T" agent:needs-help open "$(url 43)")]" ""
check "red with none files one with the run link" "$RED" "[]" "create 43"
check "failed run query does nothing" error "[$(issue 145 "$T" agent:needs-help)]" ""
check "a cancelled latest run is skipped" "$(runs 44:c 43:f)" "[]" "create 43"
check "only cancelled runs do nothing" "$(runs 44:c 43:c)" "[$(issue 145 "$T" agent:needs-help)]" ""

once=$(runs 42:s 41:f 40:s)
twice=$(runs 42:s 41:f 40:s 39:f)
check "one failure then green closes" "$once" "[$(issue 5 "$T" agent:ready open "$(url 41)")]" "$(closed 5)"
check "an unlisted failure is recorded before closing" "$once" "[$(issue 5 "$T" agent:ready)]" "comment 5 41
$(closed 5)"
check "one failure then green files nothing" "$once" "[]" ""
check "intermittent failures keep the issue open" "$twice" \
  "[$(issue 5 "$T" agent:ready open "$(url 41) $(url 39)")]" ""
check "a kept issue gets the new link" "$twice" "[$(issue 5 "$T" agent:ready open "$(url 39)")]" "comment 5 41"
check "links in agent comments count as listed" "$twice" "[$(issue 5 "$T" agent:ready open "$(url 39)" "$(url 41)")]" ""
check "intermittent failures with no issue file one" "$twice" "[]" "create 41,39"
check "a second failure after a closed issue files one" "$twice" \
  "[$(issue 5 "$T" agent:ready closed "$(url 39)")]" "create 41,39"
check "failures already dealt with are not refiled" "$twice" \
  "[$(issue 5 "$T" agent:ready closed "$(url 41) $(url 39)")]" ""
check "a longer run id does not count as listed" "$(runs 42:s 4:f 3:f)" \
  "[$(issue 5 "$T" agent:ready closed "$(url 41) $(url 3)")]" "create 4,3"

# Cancelled runs don't take a place among the last 10 (#1091).
cancelled=$(printf '%s:c ' {100..129})
# shellcheck disable=SC2086
check "cancelled runs don't push failures out of the window" \
  "$(runs 200:s 199:f $cancelled 98:f)" "[]" "create 199,98"
check "the window is 10 passed or failed runs" \
  "$(runs 20:s 19:f 18:s 17:s 16:s 15:s 14:s 13:s 12:s 11:s 10:f)" "[]" ""
check "the 10th passed or failed run counts" \
  "$(runs 20:s 19:f 18:s 17:s 16:s 15:s 14:s 13:s 12:s 11:f)" "[]" "create 19,11"
# fresh <id> <attempt> <age in hours>: one failed run.
fresh() {
  jq -nc --argjson n "$1" --argjson a "$2" --argjson h "$3" \
    '[{conclusion: "failure", databaseId: $n, attempt: $a, updatedAt: (now - $h * 3600 | floor | todate)}]'
}
check "a fresh code failure files" "$(fresh 43 1 1)" "[]" "create 43"
RUN_LOG="Converting circular structure to JSON ... constructor 'ClientRequest'"
check "a latest infra failure is re-run, not filed" "$(fresh 43 1 1)" "[]" "rerun 43"
check "a re-run that failed again files" "$(fresh 43 2 1)" "[]" "create 43"
check "an old latest infra failure is re-run too" "$(fresh 43 1 7)" "[]" "rerun 43"
RERUN_RC=1
check "a failed re-run request waits for rerun-infra" "$(fresh 43 1 1)" "[]" "rerun 43"
check "an old one that can't be re-run files" "$(fresh 43 1 7)" "[]" "rerun 43
create 43"
unset RERUN_RC
NEWEST=queued
check "no re-run while a newer run is pending" "$(fresh 43 1 1)" "[]" ""
unset NEWEST
check "the run before a pending re-run decides" \
  "$(jq -c ". + $(runs 42:s)" <<<"$(fresh 43 1 1)")" "[$(issue 145 "$T" agent:ready)]" "rerun 43
$(closed 145)"

kill137="command terminated with non-zero exit code: error executing command [sh -e x.sh], exit code 137"
RUN_LOG=$kill137
check "older infra failures don't count, and the stale issue closes" "$twice" \
  "[$(issue 5 "$T" agent:ready open "$(url 41) $(url 39)")]" "$(closed 5)"
check "infra-only failures file nothing" "$twice" "[]" ""
RUN_LOG_39="test result: FAILED"
check "a real test failure among infra ones still files" "$(runs 41:f 39:f)" "[]" "rerun 41
create 39"
unset RUN_LOG_39
RUN_LOG="test a::b ... FAILED
$kill137"
check "a failed test before a kill files" "$RED" "[]" "create 43"
RUN_LOG="##[error]context deadline exceeded
##[error]Executing the custom container implementation failed."
check "a container hook timeout is re-run" "$RED" "[]" "rerun 43"
RUN_LOG="assertion: context deadline exceeded"
check "a deadline outside the hook files" "$RED" "[]" "create 43"
RUN_LOG=$kill137
NO_LOGS=1
check "a run whose logs can't be fetched files" "$RED" "[]" "create 43"
unset NO_LOGS

# killed <binary>: a log cut off while that test binary was running.
killed() {
  printf '     Running unittests src/lib.rs (target/debug/deps/core-0a1b)\ntest result: ok.\n'
  printf '     Running tests/%s.rs (target/debug/deps/%s-9f8e)\ntest x ... ok\n%s\n' "$1" "$1" "$kill137"
}
thrice=$(runs 43:f 42:f 41:f)
RUN_LOG=$(killed sync)
check "the same binary killed in three runs files" "$thrice" "[]" "create 43,42,41"
check "two such kills file nothing" "$(runs 43:f 42:f 41:s)" "[]" "rerun 43"
check "a pass breaks the streak" "$(runs 43:f 42:f 41:s 40:f)" "[]" "rerun 43"
RUN_LOG_42=$(killed other)
check "kills in different binaries file nothing" "$thrice" "[]" "rerun 43"
unset RUN_LOG_42
RUN_LOG=$kill137
check "kills outside any test binary file nothing" "$thrice" "[]" "rerun 43"
exit $fail
