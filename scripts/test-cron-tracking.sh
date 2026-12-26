#!/bin/sh
set -eu
api=${1:-router-app/cgi-bin/api.sh}
testdir=$(mktemp -d)
trap 'rm -rf "$testdir"' EXIT
sed -n '/^cron_job_lines() {/,/^}/p' "$api" > "$testdir/functions"
. "$testdir/functions"
cat > "$testdir/before" <<'CRON'
# 30 19 * * * /opt/sbin/xkeen -ug
PATH=/opt/bin:/opt/sbin
54 19 */2 * * /opt/zapret2/ipset/get_config.sh
30  19 * * * /opt/sbin/xkeen -ug
30 19 * * * /opt/sbin/xkeen -ug > /dev/null
CRON
for id in xkeen zapret2; do
  cron_job_lines edit "$id" true < "$testdir/before" > "$testdir/after"
  [ "$(cron_job_lines list < "$testdir/after" | awk -F'|' -v id="$id" '$1==id && $2==1 {n++} END{print n+0}')" = 1 ]
  cron_job_lines edit "$id" false < "$testdir/after" > "$testdir/restored"
  cmp -s "$testdir/before" "$testdir/restored"
done
cat "$testdir/before" "$testdir/before" > "$testdir/duplicates"
if cron_job_lines edit xkeen true < "$testdir/duplicates" > /dev/null; then exit 1; fi
cron_job_lines edit xkeen true < "$testdir/before" > "$testdir/after"
# Execute only local fixture programs. The recorder itself deliberately fails.
cd "$testdir"
printf '%s\n' '#!/bin/sh' 'exit 37' > job
printf '%s\n' '#!/bin/sh' 'printf "%s %s %s\n" "$1" "$2" "$4" > observed' 'exit 1' > recorder
chmod +x job recorder
sed -n '/--cron-result/ { s/^.*read km_start/read km_start/; s|/opt/sbin/xkeen -ug|./job|; s|/opt/share/keenetic-monitor/availability.sh|./recorder|; p; }' after > run.sh
rc=0
sh run.sh || rc=$?
[ "$rc" = 37 ] && [ "$(cat observed)" = '--cron-result xkeen 37' ] || exit 1
echo 'Cron fixtures passed.'
