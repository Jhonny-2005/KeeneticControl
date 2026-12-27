#!/bin/sh
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed -e "s|/opt/share/keenetic-monitor|$tmp/app|g;s|/opt/var/keenetic-monitor|$tmp/state|g;s|/tmp/keenetic-monitor|$tmp/run|g;s|/opt/etc/|$tmp/etc/|g" \
    -e '/^PATH=/d; /^\[ "$(id -u)" = 0 \]/d' router-app/owner.sh > "$tmp/owner"
cd "$tmp"
mkdir app state
echo 'Example/Control check' > state/release.conf
cat > app/install.sh <<'STUB'
#!/bin/sh
case "$1" in
  --status) if [ -f status ]; then cat status; exit; fi; echo '{"available":true,"busy":false,"error":"","repo":"Example/Control","latest":"2.0.5"}' ;;
  --switch) echo "$KC_EXPECTED_RELEASE $2" > switched ;;
  --configure) test ! -f reject-config ;;
  --update) echo "$KC_EXPECTED_RELEASE" >> updates ;;
  *) exit 1 ;;
esac
STUB
chmod +x app/install.sh
submit() { printf '%s' "$1" | sh owner release-install 2>/dev/null; }
ok='{"action":"release-install","version":"2.0.5","repo":"Example/Control"}'
if submit "$(echo "$ok" | sed 's/Example/Other/')"; then exit 1; fi
if submit "$(echo "$ok" | sed 's/2.0.5/2.0.6/')"; then exit 1; fi
if submit "$(echo "$ok" | jq '.op="settings"')"; then exit 1; fi
submit "$ok"
if submit "$ok"; then exit 1; fi
sleep 3
test "$(cat updates)" = 'Example/Control@2.0.5'
echo 'PASS release confirmation, repository, version, unexpected fields and duplicate requests'

mkdir -p etc/keenetic-monitor-private
touch etc/keenetic-monitor-private/rci-token
if echo '{"action":"owner-apply","op":"ndmc"}' | sh owner apply 2>/dev/null; then exit 1; fi
test -f etc/keenetic-monitor-private/rci-token
echo '{"action":"owner-apply","op":"ndmc","confirmed":true}' | sh owner apply | grep -qx OK
test ! -e etc/keenetic-monitor-private/rci-token
echo 'PASS confirmed owner action without SSH in temporary settings'

echo '{"repo":"Example/Control","versions":[{"version":"2.0.1"}]}' > run/releases.json
switch() { printf '{"action":"release-switch","repo":"Example/Control","version":"%s"}' "$1" | sh owner release-switch 2>/dev/null; }
if switch 2.0.0; then exit 1; fi
switch 2.0.1
sleep 3
test "$(cat switched)" = 'Example/Control@2.0.1 2.0.1'
echo 'PASS selected version restricted to cached releases'

mkdir bin
export PATH="$tmp/bin:$PATH"
printf '#!/bin/sh\necho "inet 192.0.2.1/24"\n' > bin/ip
printf '#!/bin/sh\nexit 0\n' > app/discover.sh
chmod +x bin/ip app/discover.sh
echo 192.0.2.1 > app/LAN_IP
echo old > state/mihomo-group
settings='{"action":"owner-apply","confirmed":true,"op":"settings","repo":"Example/Control","mode":"check","lan":"192.0.2.1","remote":"panel.example.org","port":"443","group":"new"}'
touch reject-config
if echo "$settings" | sh owner apply; then exit 1; fi
test "$(cat state/mihomo-group)" = old
test ! -e app/REMOTE_HOST
rm reject-config
echo "$settings" | sh owner apply | grep -qx OK
test "$(cat state/mihomo-group)" = new
test "$(cat app/REMOTE_HOST)" = panel.example.org
test "$(cat state/telegram-port)" = 443
echo 'PASS owner settings saved together and reverted after failure'

echo '{"version":"2.0.5","available":true,"busy":false,"error":"","repo":"Example/Control","latest":"2.0.5"}' > status
if submit "$ok"; then exit 1; fi
sed -i 's/^{/{"preview":true,/' status
submit "$ok"
sleep 3
test "$(wc -l < updates)" -eq 2
echo 'PASS same version only from preview'
