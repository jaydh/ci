#!/usr/bin/env bash
# loop-setup (setup.sh) retries the whole Claude Code install and fails unless
# the installed binary runs (#1006).
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# The single-quoted `sh -c` script of setup.sh's install command.
install_script() {
  awk -v q="'" '
    !on && $0 ~ ("^ *sh -c " q "$") { on = 1; next }
    on && sub(q "$", "") { print; exit }
    on { print }
  ' "$1"
}

script=$(install_script setup.sh)
[[ $script == *claude.ai/install.sh* ]] || { echo "no install script in setup.sh"; exit 1; }

mkdir "$tmp/bin"
printf '#!/bin/sh\n' >"$tmp/bin/sleep"
# Fake curl: counts calls and acts out $MODE; from call $GOOD_AT on it serves
# an installer that works.
cat >"$tmp/bin/curl" <<'FAKE'
#!/bin/sh
n=$(($(cat "$HOME/calls" 2>/dev/null || echo 0) + 1))
echo "$n" >"$HOME/calls"
good='mkdir -p "$HOME/.local/bin"; printf "#!/bin/sh\necho 1.0\n" >"$HOME/.local/bin/claude"; chmod +x "$HOME/.local/bin/claude"'
if [ "$n" -ge "$GOOD_AT" ]; then echo "$good"; exit 0; fi
case $MODE in
  curl) exit 92 ;;                      # the outer download fails
  installer) echo 'exit 1' ;;           # the installer's own download fails
  nobinary) echo 'true' ;;              # "succeeds" without installing
esac
FAKE
chmod +x "$tmp/bin/sleep" "$tmp/bin/curl"

# run_case MODE GOOD_AT WANT_STATUS WANT_CALLS
run_case() {
  local home="$tmp/$1-$2" status=0
  mkdir "$home"
  MODE=$1 GOOD_AT=$2 HOME=$home PATH="$tmp/bin:$PATH" sh -c "$script" >"$home/log" 2>&1 || status=$?
  if [ "$status" != "$3" ] || [ "$(cat "$home/calls")" != "$4" ]; then
    echo "$1 good_at=$2: status $status, $(cat "$home/calls") calls; want $3, $4"
    cat "$home/log"
    exit 1
  fi
}

for mode in curl installer nobinary; do
  run_case "$mode" 1 0 1
  run_case "$mode" 3 0 3
  run_case "$mode" 4 1 3
done
echo ok
