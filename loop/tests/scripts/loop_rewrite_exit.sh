#!/usr/bin/env bash
# A loop script rewritten in place while main runs must still exit with main's
# status and run nothing from the new content (#1202). Each case is a stub main
# followed by the real script's last line.
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail=0
for s in agent product ops; do
  for want in 0 3; do
    f=$tmp/$s.sh
    {
      echo 'set -euo pipefail'
      echo 'main() {'
      # Same inode, longer content: every offset in it is a runnable command.
      echo "  for _ in {1..200}; do echo 'echo GARBAGE'; done > \"\$0\""
      echo "  return $want"
      echo '}'
      tail -n 1 "$ROOT/scripts/$s.sh"
    } > "$f"
    out=$(bash "$f" 2>&1); rc=$?
    if [ $rc -eq $want ] && [ -z "$out" ]; then echo "ok: $s returns $want"
    else echo "FAIL: $s want rc=$want, got rc=$rc: $(head -n 3 <<<"$out")"; fail=1; fi
  done
done
exit $fail
