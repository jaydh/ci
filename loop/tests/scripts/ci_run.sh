#!/usr/bin/env bash
# scripts/ci-run.sh prints a "== failure summary" block for any failed CI step.
cd "$(dirname "$0")/../.." || exit 1
fails=0
check() { [ "$2" = "$3" ] && echo "ok   $1" || { echo "FAIL $1: got '$2', want '$3'"; fails=$((fails+1)); }; }
lines() { printf '%s\n' "$@"; }
# run <output lines...>: the summary of a step that printed them and failed.
run() {
  scripts/ci-run.sh bash -c 'printf "%s\n" "$@"; exit 3' _ "$@" \
    | awk 'on { print } $0 == "== failure summary" { on = 1 }'
}

out=$(scripts/ci-run.sh bash -c 'echo out; echo err >&2'); check "success: status" $? 0
check "success: output only" "$out" "$(lines out err)"
out=$(scripts/ci-run.sh bash -c 'echo boom; exit 3'); check "failure: status kept" $? 3
check "failure: output then summary" "$out" "$(lines boom '== failure summary' boom)"

compile=('error[E0308]: mismatched types' ' --> src/a.rs:2:5' '  |' '2 |     "x"' '  |     ^^^ expected `u32`')
got=$(run '   Compiling a v0.1.0' "${compile[@]}" '' 'For more information about this error.' \
  'error: could not compile `a` (lib) due to 1 previous error')
check "compile error: whole diagnostic" "$got" \
  "$(lines "${compile[@]}" 'error: could not compile `a` (lib) due to 1 previous error')"

clippy=('error: unneeded `return` statement' ' --> src/b.rs:3:5' '  = note: `-D warnings`')
got=$(run '    Checking b v0.1.0' $'\e[1m\e[31merror\e[0m: unneeded `return` statement' "${clippy[@]:1}" '' 'noise')
check "clippy: diagnostic, colors stripped" "$got" "$(lines "${clippy[@]}")"

fmt=('Diff in /w/src/c.rs:1:' ' fn main() {' '-let x=1;' '+    let x = 1;' ' }')
check "fmt: diff" "$(run "${fmt[@]}")" "$(lines "${fmt[@]}")"

check "script tests: FAIL lines" "$(run 'ok   a' 'FAIL b: nope' 'ok   c')" 'FAIL b: nope'

got=$(run '=== restore' 'Fatal: unable to open repository' '=== tail of /w/f1.log' 'daemon noise')
check "no match: output before the daemon logs" "$got" "$(lines '=== restore' 'Fatal: unable to open repository')"

got=$(run $(seq 100))
check "no match: only the end" "$got" "$(seq 71 100)"
exit $fails
