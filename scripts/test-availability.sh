#!/bin/sh
# Isolated failure simulation. No service scripts, messages or production state.
set -eu
src=${1:-$PWD/router-app/availability.sh}
root=$(mktemp -d /tmp/kc-health-test.XXXXXX)
trap 'rm -rf "$root"' EXIT
cd "$root"
mkdir app init state run
echo 127.0.0.1 > app/LAN_IP
echo '{"services":["monitor"],"autoRestart":true,"network":false,"target":"1.1.1.1"}' > state/availability.json
cat > init/S82keenetic-monitor <<'MOCK'
#!/bin/sh
echo "$1" >> calls
[ ! -f fix ] || touch running
MOCK
printf '#!/bin/sh\ncat >> messages\n' > app/telegram.sh
chmod +x init/S82keenetic-monitor app/telegram.sh
sed -e 's|^STATE=.*|STATE=state|' -e 's|^APP=.*|APP=app|' -e 's|^RUN=.*|RUN=run|' -e 's|^INIT=.*|INIT=init|' -e 's/^sockets() .*/sockets() { : > "$work\/out"; }/' -e '/^probe() {/,/^}/c\
probe() { detail=test; [ -f running ]; }' -e 's/^      sleep 3$/      :/' "$src" > check
db=run/service-health.json
age() { jq '.[0].countedAt-=300' "$db" > temp; mv temp "$db"; }
sh check
sh check
[ ! -f messages ] && [ ! -f calls ] || exit 1
age
sh check --manual
[ ! -f calls ]
grep -q 'Сбой' messages
sh check
[ "$(wc -l < calls)" -eq 1 ]
sh check
[ "$(wc -l < calls)" -eq 1 ]
[ "$(grep -c 'Сбой' messages)" -eq 1 ]
touch fix
jq '.[0].lastRestart-=1000' "$db" > temp; mv temp "$db"
sh check
jq -e '.[0]|.status=="up" and .incident==false and .restartTotal==2' "$db" >/dev/null
grep -q 'Восстановлено автоматически' messages
rm running
touch run/watchdog-suspend-monitor
sh check
jq -e '.[0].status=="paused"' "$db" >/dev/null
rm run/watchdog-suspend-monitor
sh check
age
sh check --manual
touch running
sh check
grep -q 'Восстановлено ·' messages
rm running
sh check
age
jq '.[0].lastRestart-=1000 | .[0].tries=[.[0].checkedAt,.[0].checkedAt-900,.[0].checkedAt-1800]' "$db" > temp; mv temp "$db"
sh check
[ "$(wc -l < calls)" -eq 2 ]
mkdir run/action.lock
jq '.[0].tries=[]' "$db" > temp; mv temp "$db"
sh check
[ "$(wc -l < calls)" -eq 2 ]
rmdir run/action.lock
echo PASS health checks, incident, cooldown, recovery, manual pause

printf 'S71demo\tS\tkc-test-missing\nS72local\tK\tlocal\n' > run/candidates.tsv
touch init/S71demo
chmod +x init/S71demo
echo '{"services":["entware-S71demo","entware-S72local"],"autoRestart":true,"network":false,"target":"1.1.1.1"}' > state/availability.json
sh check
jq -e 'length==2 and any(.[];.service=="entware-S71demo" and .status=="down") and any(.[];.service=="entware-S72local" and .status=="paused")' "$db"
jq 'map(.checkedAt-=180|.countedAt-=180)' "$db" > temp; mv temp "$db"
sh check
jq -e 'any(.[];.incident and .restartTotal==0)' "$db"
test "$(wc -l < calls)" = 2
echo PASS extra services never restart automatically
