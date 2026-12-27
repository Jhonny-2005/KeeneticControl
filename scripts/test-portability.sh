#!/bin/sh
# Use fixtures only. Do not start the real init script or alter the real crontab.
set -eu
src=${1:-/opt/share/keenetic-monitor}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir -p etc/init.d share/keenetic-monitor/www/cgi-bin var/spool/cron/crontabs run bin
touch etc/init.d/S82keenetic-monitor
sed -e 's|^init=.*|init=etc/init.d|' -e 's|^run=.*|run=run|' -e 's|netstat -lntp|echo|' \
 -e '/^  \[ ! -x \/opt\/sbin\/mihomo/d' -e '/^  \[ ! -d \/opt\/zator/d' "$src/discover.sh" > discover
sh discover --force
[ "$(wc -l < run/integrations)" -eq 2 ]
grep -q '^monitor S82keenetic-monitor 4173$' run/integrations
echo 'ARGS="-p 3210"' > etc/init.d/S77xkeen-ui
touch etc/init.d/K37-zapret2
sh discover --force
grep -q '^xkeen-ui S77xkeen-ui 3210$' run/integrations
grep -q '^zapret2 S37-zapret2 0$' run/integrations
rm etc/init.d/S77xkeen-ui etc/init.d/K37-zapret2
sh discover --force
sed -n '/^service_json() {/,/^}/p' "$src/www/cgi-bin/api.sh" > svc
validator_state(){ echo down; }
integrations(){ echo '{"monitor":{"port":4173}}'; }
. ./svc
LAN_IP=192.0.2.1
service_json '[]' '[]' '[]' '[{"protocol":"TCP","port":4173,"process":"uhttpd"}]' '{}' '' |
  jq -e 'length==1 and .[0].id=="monitor" and .[0].status=="up"' >/dev/null
# Unknown Entware scripts are read as data only, including disabled/conflicting entries.
printf '%s\n' 'PROCS="demo-daemon"' 'touch unexpected' > etc/init.d/S72demo
touch etc/init.d/K73stopped etc/init.d/K74duplicate etc/init.d/S74duplicate etc/init.d/S75local etc/init.d/S78local.bak
chmod +x etc/init.d/[SK]*
echo 'epoch invalid 0' > run/integrations
sh discover
test ! -e unexpected
test "$(wc -l < run/candidates.tsv)" = 5
sed -n '/^extra_service_json() {/,/^}/p' "$src/www/cgi-bin/api.sh" > extra
. ./extra
STATE_DIR=run
service_owner_index(){ printf 'S72demo\tdemo\nS73stopped\tdemo\nS74duplicate\tdemo\n'; }
extra_service_json '[{"name":"demo","version":"1"}]' '[{"name":"demo","available":"2"}]' \
  '[{"name":"demo-daemon","state":"S","entware":true}]' > extra.json
jq -e 'length==4 and ([.[] | select(.controllable)]|length==1) and
  any(.[];.name=="demo-daemon" and .status=="up" and .controllable and .updateVersion=="2") and
  any(.[];.name=="local" and .status=="unknown" and (.controllable|not))' extra.json
# Redirect every installer path into our own scratch tree.
sed -e "s|/opt/|$tmp/|g;s|/tmp/keenetic-monitor|$tmp/run|g" -e 's|^PATH=.*|PATH=bin:/opt/bin:/bin:/usr/bin|' "$src/install.sh" > installer
printf '#!/bin/sh\ncase "$1" in -l) cat var/spool/cron/crontabs/root;; *) cp "$1" var/spool/cron/crontabs/root;; esac\n' > bin/crontab
printf '#!/bin/sh\nexit 0\n' > etc/init.d/S82keenetic-monitor
chmod +x etc/init.d/S82keenetic-monitor bin/crontab
touch share/keenetic-monitor/VERSION share/keenetic-monitor/www/cgi-bin/api.sh share/keenetic-monitor/install.sh
chmod +x share/keenetic-monitor/install.sh
echo '5 8 * * * echo unrelated' > var/spool/cron/crontabs/root
sh installer --configure Example/Control check
sh installer --configure Example/Control apply
[ "$(wc -l < var/spool/cron/crontabs/root)" -eq 2 ]
grep -Fqx "APP=$tmp/share/keenetic-monitor" installer
grep -Fqx "INIT=$tmp/etc/init.d/S82keenetic-monitor" installer
sed -i "s|$tmp/share/|/opt/share/|g" var/spool/cron/crontabs/root
sh installer --uninstall
[ ! -d share/keenetic-monitor ]
[ ! -e etc/init.d/S82keenetic-monitor ]
[ "$(cat var/spool/cron/crontabs/root)" = '5 8 * * * echo unrelated' ]
echo PASS discovery, optional components, update scheduling and uninstall
