#!/bin/sh
set -eu
api=${1:-/opt/share/keenetic-monitor/www/cgi-bin/api.sh}
dir=$(mktemp -d /tmp/log-test.XXXXXX)
trap 'rm -f "$dir/test.log" "$dir/target" "$dir/functions"; rmdir "$dir"' EXIT
sed -n '/^log_stamp() {/,/^if .*files-volumes/ p' "$api" |
  sed -e '$d' -e "s|/opt/var/log/xkeen-ui.log|$dir/test.log|g" > "$dir/functions"
grep -Fq "xkeen) path=$dir/test.log ;;" "$dir/functions"
LOGS_CACHE=$dir/cache
action=logs-clear
fail() { exit 2; }
audit_action() { :; }
action_reply() { :; }
run_clear() ( . "$dir/functions" )
printf 'test' > "$dir/test.log"
stamp=$(stat -t "$dir/test.log" | awk '{print $7 ":" $8 ":" $2 ":" $13 ":" $14}')
body=$(jq -cn --arg stamp "$stamp" '{id:"xkeen",stamp:$stamp}')
run_clear
[ ! -s "$dir/test.log" ]
printf 'new entry' > "$dir/test.log"
if run_clear; then exit 1; fi
[ -s "$dir/test.log" ]
mv "$dir/test.log" "$dir/target"
ln -s "$dir/target" "$dir/test.log"
if run_clear; then exit 1; fi
[ -s "$dir/target" ]
echo 'PASS clear, changed file and symlink'
