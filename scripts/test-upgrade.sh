#!/bin/sh
# Real installer and archive, isolated filesystem, local release feed and fake daemon.
set -eu
repo_root=$PWD
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export root
bin=$root/bin
app=$root/opt/share/keenetic-monitor
state=$root/opt/var/keenetic-monitor
run=$root/run
export app state run
mkdir -p "$bin" "$app" "$state" "$run" "$root/opt/bin" "$root/opt/sbin" "$root/opt/etc/init.d" "$root/new"
sed -e "s|/opt/|$root/opt/|g;s|/tmp/keenetic-monitor|$run|g" \
  -e "s|^PATH=.*|PATH=$bin:/usr/bin:/bin|" -e 's/^\( *\)\[ "$(id -u)" = 0 \] .*/\1:/' install.sh > "$root/installer"
ln -s "$(command -v jq)" "$root/opt/bin/jq"
ln -s "$(command -v awk)" "$root/opt/bin/awk"
ln -s /bin/true "$root/opt/sbin/uhttpd"
ln -s /bin/true "$bin/ndmc"
ln -s /bin/true "$bin/netstat"
cat > "$bin/opkg" <<'EOF'
#!/bin/sh
[ "$1" = compare-versions ] && dpkg --compare-versions "$2" "$3" "$4"
EOF
cat > "$bin/crontab" <<'EOF'
#!/bin/sh
if [ "$1" = -l ]; then cat "$root/cron"; else cp "$1" "$root/cron"; fi
EOF
cat > "$bin/curl" <<'EOF'
#!/bin/sh
set -eu
args="$*"
out=
while [ $# -gt 0 ]; do
  if [ "$1" = -o ]; then shift; out=$1; fi
  shift
done
case "$args" in
  *releases/latest*|*releases/tags/*) cp "$root/release" "$out" ;;
  *releases?per_page*) cat "$root/list" > "$out" ;;
  *SHA256SUMS*) cp "$root/SHA256SUMS" "$out" ;;
  *keenetic-control.tar.gz*) cp "$root/keenetic-control.tar.gz" "$out" ;;
  *action=health*) jq -cn --arg v "$(cat "$app/VERSION")" '{version:$v}' ;;
  *action=snapshot*) [ ! -e "$root/bad-api" ] || exit 1;
    echo '{"connected":true,"services":[{"id":"monitor","status":"up"}]}' |
      if [ -e "$root/partial" ]; then cat; else
        jq '.+{schema:3,now:1,model:"test",logs:[],packages:[],upgrades:[],processes:[],listeners:[],indices:[],feeds:[]}'
      fi ;;

  *--head*) exit 0 ;;
  *) echo '<div id="viewContent">' > "$out" ;;
esac
EOF
cat > "$root/opt/etc/init.d/S82keenetic-monitor" <<'EOF'
#!/bin/sh
case "$1" in
  start) touch "$root/running" ;;
  status) test -f "$root/running" ;;
  stop) test -s "$state/availability.json" && ls "$state"/release-backups/kc-*/SHA256SUMS >/dev/null || exit 1
        rm -f "$root/running"; echo stop >> "$root/stops" ;;
esac
EOF
chmod +x "$bin/curl" "$bin/opkg" "$bin/crontab" "$root/opt/etc/init.d/S82keenetic-monitor"
tar xzf dist/keenetic-control.tar.gz -C "$root/new"
cp "$root/new/www/index.html" "$root/candidate.html"
sed -i '/name="kc-preview"/d' "$root/new/www/index.html"
cp "$root/opt/etc/init.d/S82keenetic-monitor" "$root/new/init.d/"
cat >> "$root/new/init.d/S82keenetic-monitor" <<'EOF'
if [ "$1" = start ] && [ -f "$root/fail" ]; then
  echo damaged > "$state/availability.json"
  echo changed > "$state/managed-dns/old"
  touch "$state/managed-dns/extra"
  echo bad > "$root/cron"
  exit 1
fi
EOF
make_release() {
  echo "$1" > "$root/new/VERSION"
  (cd "$root/new"; tar czf "$root/keenetic-control.tar.gz" $(find . -type f | sed 's|^./||'))
  (cd "$root"; sha256sum keenetic-control.tar.gz > SHA256SUMS)
  printf '{"tag_name":"v%s","draft":false,"prerelease":false,"assets":[{"name":"SHA256SUMS"},{"name":"keenetic-control.tar.gz"}]}\n' "$1" > "$root/release"
}
printf '%s\n' '#!/bin/sh' 'echo "inet 192.168.1.1/24"' > "$bin/ip"
chmod +x "$bin/ip"
api=router-app/cgi-bin/api.sh
# Run the real process parser over an isolated proc fixture.
(
  mkdir -p "$root/proc/42"
  printf '%s\n' 'cpu 123 0 10 987 0 0 0 0' > "$root/proc/stat"
  printf '100 0\n' > "$root/proc/uptime"
  printf 'MemTotal: 102400 kB\n' > "$root/proc/meminfo"
  printf 'Uid: 0 0 0 0\nVmRSS: 5120 kB\n' > "$root/proc/42/status"
  printf '/opt/bin/worker\n' > "$root/proc/42/cmdline"
  printf '42 (test worker) S 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 12345678 20 21\n' > "$root/proc/42/stat"
  sed -n '/^process_json() {/,/^}/p' "$api" | sed 's|/opt/bin/awk|awk|;s|/proc/|./proc/|g;s|pid=stat_file;.*|pid=42|' > "$root/parser"
  cd "$root"
  bash -ec 'STATE_DIR=.; json_from_lines(){ jq -Rn "$1"; }; . ./parser; process_json' |
    jq -e 'length==1 and .[0].pid==42 and .[0].start=="12345678" and .[0].rssKb==5120 and .[0].name=="test worker" and .[0].entware' >/dev/null
)
(
  sed -n '/^listener_json() {/,/^}/p' "$api" | sed 's|/opt/bin/awk|awk|g' > "$root/listeners"
  . "$root/listeners"
  netstat() {
    printf '%s\n' 'tcp6 0 0 :::443 :::* LISTEN 37/web' 'tcp 0 0 127.0.0.1:111 127.0.0.1:222 ESTABLISHED 11/client' 'udp 0 0 0.0.0.0:53 0.0.0.0:* -'
  }
  json_from_lines() { jq -Rn "$1"; }
  listener_json | jq -e 'length==2 and .[0].pid==37 and .[0].process=="web" and .[0].address=="::" and .[1].pid==null' >/dev/null
)
sed -n '/^  settings=$(printf .*--argjson allowed /,/^      {fast,alerts/p' "$api" > "$root/bot-options"
sed -n '/^  availability_config=$(printf/,/^      {services:/p' "$api" | sed 's|/opt/bin/jq|jq|' > "$root/health-config"
sed -n "/^if .* = 'dns-probe' ]; then/,/^fi$/p" "$api" > "$root/dns-probe"
sed -n "/^if .* = 'network-probe' ]; then/,/^fi$/p" "$api" | sed 's|/opt/bin/||g' > "$root/network-probe"
sed -n '/^registry_validate() {/,/^}/p' "$api" > "$root/registry-functions"
sed -n '/^  registry_source=/,/^}/p' "$api" | sed '$d;s|/opt/bin/jq|jq|g' > "$root/assemble"
sed -n '/^site_file=/,/^service_probe() {/p' "$api" | sed '$d' > "$root/sites"
sed -n '/^if .* = .service-probe. ]; then/,/^fi$/p' "$api" >> "$root/probe"
cd "$root"
CATALOG_DIR=$state
STATE_DIR=$run
. ./sites
(
fail(){ exit 2; }
allowed='["telegram"]'
body='{"sites":["telegram"],"alerts":true,"fast":true,"notes":true,"updates":true}'
. ./bot-options
printf '%s' "$settings" | jq -e '.quietFrom==0 and .digestHour== -1 and .alertScope=="all" and .dnsHour==9'
body=$(printf '%s' "$body" | jq '.digestHour=0|.quietFrom=23|.quietTo=7|.alertScope="services"')
. ./bot-options
printf '%s' "$settings" | jq -e '.digestHour==0 and .quietFrom==23 and .quietTo==7 and .alertScope=="services"'
body=$(printf '%s' "$body" | jq '.quietTo=24')
if ( . ./bot-options ); then exit 1; fi
)
(
fail(){ exit 2; }
extra_ids='[]'
body='{"services":["monitor"],"autoRestart":true,"network":false,"target":"1.1.1.1","observeOnly":["monitor"]}'
. ./health-config
printf '%s' "$availability_config" | jq -e '.observeOnly==["monitor"] and .autoRestart==false and .selectiveRestart==true'
body='{"services":["monitor"],"autoRestart":true,"network":false,"target":"1.1.1.1","observeOnly":["unknown"]}'
if ( . ./health-config ); then exit 1; fi
)
(
action=network-probe
body='{"target":"203.0.113.8"}'
fail(){ exit 2; }
reply(){ echo "$2"; }
ip(){ [ "$*" = "-4 route get 203.0.113.8" ] && echo "$route_fixture"; }
ping(){ echo 'time=3.5 ms'; }
route_fixture='203.0.113.8 via 192.0.2.1 dev eth2.5 table 70 src 192.0.2.2'
( . ./network-probe ) > path.json
jq -e '.device=="eth2.5" and .source=="192.0.2.2" and .table=="70" and .gateway=="192.0.2.1" and (.probes|length)==2' path.json
route_fixture='203.0.113.8 dev tun0 src 192.0.2.2'
( . ./network-probe ) > path.json
jq -e '.device=="tun0" and .gateway=="" and (.probes|length)==1' path.json
route_fixture=''
( . ./network-probe ) > path.json
jq -e '.device=="" and (.probes|length)==1' path.json
body='{"target":"999.0.0.1"}'
if ( . ./network-probe ); then exit 1; fi
)
(
. ./registry-functions
registry_file=$root/registry.json
example='{"revision":0,"profile":"eco","items":[{"id":"custom-example","name":"Demo","detail":"","group":"panels","mode":"pinned","port":4242,"scheme":"https","process":"demo"}]}'
printf '%s' "$example" | registry_validate 0 > "$registry_file"
if printf '%s' "$example" | registry_validate 1 >/dev/null; then exit 1;fi
if printf '%s%s' "$example" "$example" | registry_validate 0 >/dev/null; then exit 1;fi
if echo "$example" | sed 's/4242/99999/' | registry_validate 0 >/dev/null; then exit 1; fi
STATE_DIR=$root
LOGS_CACHE=$root/logs-example
echo '[]' > "$LOGS_CACHE"
printf 'epoch 1 0\nmonitor S82keenetic-monitor 4173\n' > "$STATE_DIR/integrations"
now=1 iso_time='' uptime='' load='' cpu='' meminfo='' netdev='' disk='' opkg_refresh='' temperature_json=null
processes='[]' listeners='[]' feeds='[]' indices='[]' extra_services='[]'
entware='{}' firmware_data='{}' xkeen_update='{}' zator_update='{}'
known_services='[{"id":"monitor"}]' boot_states='{"monitor":"enabled"}'
. ./assemble > result.json
jq -e '.services[0].autostart=="enabled" and .registry.revision==1 and .integrations==["monitor"]' result.json
registry_file=$root/missing
. ./assemble > result.json
jq -e '.registry==null' result.json
)
echo '{"sites":[{"id":"telegram","route":"proxy","quick":true},{"id":"web-example.org","route":"direct","quick":false}]}' | site_validate "$site_file"
if echo '{"sites":[{"id":"web-127.0.0.1","route":"direct","quick":true}]}' | site_validate invalid-site; then exit 1; fi
(
action=dns-probe
fail(){ exit 2; }
reply(){ echo "$2"; }
drill(){ :; }
dns_inventory(){ echo '[{"address":"192.0.2.1","port":53}]'; }
dns_query(){ jq -cn --arg host "$1" --arg mode "$5" '{host:$host,mode:$mode}'; }
body='{"service":"web-example.org","address":"192.0.2.1","port":53}'
( . ./dns-probe ) > dns.json
jq -e '.udp.host=="example.org" and .udp.mode=="-u" and .tcp.mode=="-t"' dns.json
body='{"service":"telegram","address":"192.0.2.1","port":53}'
if ( . ./dns-probe ); then exit 1; fi
body='{"service":"web-example.org","address":"192.0.2.2","port":53}'
if ( . ./dns-probe ); then exit 1; fi
)
pidof(){ return 1; }
service_probe(){ echo '{"status":"ok"}'; }
xkeen_service_probe(){ exit 1; }
reply(){ echo "$2"; }
fail(){ exit 1; }
action=service-probe
body='{"service":"telegram"}'
(. ./probe) | jq -e '.direct.status=="skipped" and .mihomo.status=="missing"'
body='{"service":"web-example.org"}'
(. ./probe) | jq -e '.direct.status=="ok" and .mihomo.status=="skipped"'
touch running
echo local > "$app/install.sh"
echo 2.1.0 > "$app/VERSION"
echo 192.168.1.1 > "$app/LAN_IP"
echo 'Example/Control check' > "$state/release.conf"
echo saved > "$state/availability.json"
mkdir "$state/managed-dns"
echo previous > "$state/managed-dns/old"
echo selector > "$state/mihomo-group"
mkdir -p "$root/opt/etc/keenetic-control-bot"
echo '{}' > "$root/opt/etc/keenetic-control-bot/settings.json"
echo '0 1 * * * echo custom' > cron
make_release 2.2.0
jq -s '. + [.[0]+{draft:true},.[0]+{prerelease:true},.[0]+{tag_name:"bad"},.[0]+{assets:[]}]' release > list
sh installer --versions | jq -e '.versions|length==1'
sh installer --scheduled
test ! -f stops
echo 'Example/Control apply' > "$state/release.conf"
mkdir invalid
ln -s "$root/invalid" "$state/release-backups"
if sh installer --scheduled; then exit 1; fi
test ! -f stops
unlink "$state/release-backups"
printf '%s\n' '#!/bin/sh' 'echo "Filesystem 1024-blocks Used Available Capacity Mounted"; echo "/dev/test 1024 1014 10 99% /opt"' > "$bin/df"
chmod +x "$bin/df"
if sh installer --scheduled; then exit 1; fi
jq -e '.state=="failed" and .stage=="space" and .backup==""' "$run/upgrade-result.json"
test ! -f stops
test -z "$(ls -A "$state/release-backups")"
unlink "$bin/df"
touch fail
if sh installer --scheduled; then exit 1; fi
test -f running
test "$(cat "$app/VERSION")" = 2.1.0
test "$(cat "$state/availability.json")" = saved
grep -q custom cron
jq -e '.state=="rolledBack"' "$run/upgrade-result.json"
test "$(cat "$state/managed-dns/old")" = previous
test ! -e "$state/managed-dns/extra"
rm fail
touch bad-api
if sh installer --scheduled; then exit 1; fi
test -f running
test "$(cat "$app/VERSION")" = 2.1.0
jq -e '.state=="rolledBack" and .stage=="snapshot" and (.backup|startswith("kc-"))' "$run/upgrade-result.json"
rm bad-api
sh installer --scheduled
test "$(cat "$app/VERSION")" = 2.2.0
grep -q apply "$state/release.conf"
make_release 2.1.0
KC_EXPECTED_RELEASE=Example/Control@2.1.0 sh installer --switch 2.1.0
test "$(cat "$app/VERSION")" = 2.1.0
test "$(cat "$state/availability.json")" = saved
grep -q check "$state/release.conf"
grep -q custom cron
test -f running
test "$(cat "$state/mihomo-group")" = selector
test "$(cat "$root/opt/etc/keenetic-control-bot/settings.json")" = '{}'
test "$(find "$state/release-backups" -maxdepth 1 -name 'kc-*' | wc -l)" = 3
echo 'PASS checked snapshot, failed startup, rollback, automatic upgrade, manual downgrade and settings'

sh installer --backup-create > list
id=$(jq -er '.[]|select(.id|startswith("manual-"))|select(.bytes>0 and .version=="2.1.0")|.id' list)
automatic=$(jq -er '[.[]|select(.id|startswith("kc-"))][0].id' list)
sh installer --backup-keep "$automatic" > pinned-list
pinned=manual-${automatic#kc-}
jq -e --arg id "$pinned" 'any(.[]; .id==$id)' pinned-list
test ! -e "$state/release-backups/$automatic"
test -f "$state/release-backups/$pinned/SHA256SUMS"
sh installer --backup-full "$id" > full
sh installer --backup-export "$id" > panel
echo changed > "$state/mihomo-group"
echo '[]' > "$state/sites.json"
echo '{}' > "$state/registry.json"
sh installer --backup-check "$id" > preview
jq -e '.ok and .version=="2.1.0" and any(.changes[]; .group=="registry.json" and .action=="remove") and any(.changes[]; .group=="mihomo-group" and .action=="replace")' preview
if grep -E 'selector|changed|custom|192[.]168' preview; then exit 1; fi
test -f "$state/registry.json"
sh installer --backup-restore "$id"
test ! -e "$state/registry.json"
test -f "$state/release-backups/$pinned/SHA256SUMS"
test "$(cat "$state/mihomo-group")" = selector
jq -e 'length==2' "$state/sites.json"
grep -q custom cron
echo damaged > "$state/release-backups/$id/app/VERSION"
sh installer --backup-list | jq -e --arg id "$id" 'any(.[]; .id==$id and .version=="")'
sh installer --backup-check "$id" | jq -e '.ok==false and .reason=="integrity"'
if sh installer --backup-full "$id" >/dev/null; then exit 1; fi
if sh installer --backup-restore "$id"; then exit 1; fi
test -f running
sh installer --backup-delete "$id"
test ! -d "$state/release-backups/$id"
if sh installer --backup-delete '../'; then exit 1; fi
echo 'PASS manual backup, restore, integrity, deletion and site routes'

# Use tagged files with the same isolated daemon and local release feed.
(
  cp -a new candidate
  for f in owner.sh telegram.sh collector.sh availability.sh discover.sh z2r-maintenance.sh www/index.html www/app.js www/styles.css; do
    git -C "$repo_root" show "v2.9.0:router-app/$f" > "new/$f"
  done
  git -C "$repo_root" show v2.9.0:router-app/cgi-bin/api.sh > new/www/cgi-bin/api.sh
  git -C "$repo_root" show v2.9.0:install.sh > new/install.sh
  sed -i '/^if .*root\/fail/,$d' new/init.d/S82keenetic-monitor
  sed -e "s|/opt/|$root/opt/|g;s|/tmp/keenetic-monitor|$run|g" \
  -e "s|^PATH=.*|PATH=$bin:/usr/bin:/bin|" -e 's/^\( *\)\[ "$(id -u)" = 0 \] .*/\1:/' new/install.sh > old-installer
  echo 'Example/Control check' > "$state/release.conf"
  make_release 2.9.0
  KC_EXPECTED_RELEASE=Example/Control@2.9.0 sh installer --switch 2.9.0
  mv new old
  mv candidate new
  echo '{"revision":4,"apps":[]}' > "$state/registry.json"
  sha256sum "$state/registry.json" "$state/sites.json" "$root/opt/etc/keenetic-control-bot/settings.json" > conf-check
  make_release 3.0.0
  touch fail
  if sh old-installer --update; then exit 1; fi
  rm fail
  cmp old/www/app.js "$app/www/app.js"
  sha256sum -c conf-check
  KC_EXPECTED_RELEASE=Example/Control@3.0.0 sh old-installer --update
  cmp new/www/app.js "$app/www/app.js"
  sha256sum -c conf-check
  id29=$(jq -er .backup "$run/upgrade-result.json")
  sh installer --backup-restore "$id29"
  cmp old/www/app.js "$app/www/app.js"
  sha256sum -c conf-check
  touch partial
  if sh installer --update; then exit 1; fi
  rm partial
  jq -e '.state=="rolledBack" and .stage=="snapshot"' "$run/upgrade-result.json"
  cmp old/www/app.js "$app/www/app.js"
  sha256sum -c conf-check
  cp new/www/index.html stable.html
  cp candidate.html new/www/index.html
  if ! grep -q 'name="kc-preview"' new/www/index.html; then
    echo '<meta name="kc-preview" content="test">' >> new/www/index.html
  fi
  make_release 3.0.0
  if sh installer --update; then exit 1; fi
  sh installer --archive "$root/keenetic-control.tar.gz"
  cp stable.html new/www/index.html
  make_release 3.0.0
  sh installer --check | jq -e '.preview and .available and .version==.latest'
  sh installer --update
  sh installer --check | jq -e '.preview==false and .available==false and .version==.latest'
  sha256sum -c conf-check
  echo 'PASS 2.9.0 migration, rollback, restore, incomplete snapshot and preview to stable'
)

ln -s "$root/cron" "$app/unsafe-link"
if sh installer --backup-create; then exit 1; fi
test -f running
test ! -d "$run/release.lock"
test ! -d "$run/action.lock"
echo 'PASS unrestoreable backup rejected and locks released'
