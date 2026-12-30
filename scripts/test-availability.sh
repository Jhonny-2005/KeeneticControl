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

# Per-service exclusions preserve monitoring. Simulate three failed attempts
# and expire all hourly limits to prove the circuit stays open.
rm -f "$db" fix running calls messages
echo '{"services":["monitor"],"observeOnly":["monitor"],"autoRestart":false,"selectiveRestart":true,"network":false}' > state/availability.json
sh check
age
sh check
jq -e '.[0].incident' "$db"
test ! -f calls
grep -q 'Сбой' messages
echo '{"services":["monitor"],"autoRestart":false,"selectiveRestart":true,"observeOnly":["zapret2"],"network":false}' > state/availability.json
echo 'ENABLED=no' >> init/S82keenetic-monitor
sh check
test ! -f calls
sed -i '/^ENABLED=no$/d' init/S82keenetic-monitor
for n in 1 2 3; do
  jq '.[0].lastRestart=0 | .[0].tries=[]' "$db" > temp; mv temp "$db"
  sh check
  test "$(wc -l < calls)" -eq "$n"
done
jq -e '.[0].blocked==3 and .[0].incident' "$db"
grep -q 'Три попытки' messages
jq '.[0].lastRestart=0 | .[0].tries=[]' "$db" > temp; mv temp "$db"
sh check
test "$(wc -l < calls)" -eq 3
test "$(grep -c 'Сбой' messages)" -eq 1
touch running
sh check --manual
jq -e '.[0].blocked==0 and (.[0].incident|not)' "$db"
tail -n 5 state/availability-events.jsonl | jq -se '.[0].status=="down" and .[1].attempt==1 and .[3].attempt==3 and .[4].status=="up"'
rm running
touch fix
sh check
age
sh check
test "$(wc -l < calls)" -eq 4
tail -n 2 state/availability-events.jsonl | jq -se '.[0].status=="down" and .[1].result=="up" and .[0].since==.[1].since'
sh check
test "$(grep -c 'Восстановлено автоматически' messages)" = 1
echo PASS per-service exclusions, failed start limit, recovery and ordered incident events

# Controlled network transitions. No real packets.
sed -i 's|^PATH=.*|PATH=./mock:/usr/bin:/bin|' check
mkdir mock
printf '#!/bin/sh\nexit 0\n' > mock/ip
printf '#!/bin/sh\n[ -f reply ]\n' > mock/ping
chmod +x mock/ip mock/ping
echo '{"services":["monitor"],"autoRestart":false,"network":true,"target":"192.0.2.4"}' > state/availability.json
touch running
: > messages
sh check
sh check
! grep -q '192.0.2.4' messages
age_ping(){ printf '192.0.2.4 %s %s\n' "$(($(date +%s)-300))" "$1" > run/ping-target; }
age_ping 1
sh check --manual
! grep -q '192.0.2.4' messages
sh check
age_ping 2
sh check
test "$(grep -c '192.0.2.4' messages)" = 1
touch reply
age_ping 2
sh check
test "$(grep -c '192.0.2.4' messages)" = 2
echo 'PASS network incident confirmation and recovery'

# A migrated selection must not turn absent optional components into incidents.
cat > mock/ndmc <<'EOF'
#!/bin/sh
case "$2" in
  'show running-config') echo 'service dhcp' ;;
  'show interface')
    echo 'id: Bridge0'
    if [ -f tunnel ]; then
      printf 'id: Wireguard1\nstate: up\nconnected: %s\n' "$(cat tunnel)"
    fi ;;
esac
EOF
chmod +x mock/ndmc
echo '{"services":["vpn","ntce"],"network":false,"autoRestart":false}' > state/availability.json
echo '[{"service":"vpn","status":"down","incident":true,"failures":497}]' > "$db"
sh check --manual
jq -e 'length==2 and all(.[];.status=="paused" and .incident==false and .failures==0)' "$db"
echo yes > tunnel
sh check --manual
jq -e '.[]|select(.service=="vpn")|.status=="up" and (.detail|contains("1/1"))' "$db"
echo no > tunnel
sh check --manual
jq -e '.[]|select(.service=="vpn")|.status=="down" and (.detail|contains("Wireguard1"))' "$db"
echo 'PASS migrated VPN, absent components and detected tunnel transitions'
