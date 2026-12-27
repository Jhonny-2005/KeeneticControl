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
  --status) echo '{"available":true,"busy":false,"error":"","repo":"Example/Control","latest":"2.0.5"}' ;;
  --switch) echo "$KC_EXPECTED_RELEASE $2" > switched ;;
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
