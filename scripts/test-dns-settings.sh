#!/bin/sh
# Run with Entware sh/awk/jq/flock. All configurations and writes are fixtures.
set -eu
PATH=/opt/bin:/opt/sbin:$PATH
api=${1:-router-app/cgi-bin/api.sh}
testdir=$(mktemp -d)
trap 'rm -rf "$testdir"' EXIT
sed -n '/^benchmark_providers()/,/^benchmark_missing()/ { /^benchmark_missing()/!p; }' "$api" > "$testdir/functions"
STATE_DIR=$testdir
CATALOG_DIR=$testdir
. "$testdir/functions"
dns_private=$testdir/private
dns_token_file=$dns_private/rci-token
cfg=$testdir/config
printf '%s\n' '! $$$ Model: fixture' 'ip name-server 1.1.1.1' 'ip name-server 8.8.8.8 "" on Wireguard0' 'dns-proxy' > "$cfg"
good=true
ndmc() {
  case "$2" in
    'show running-config')
      if [ -f "$testdir/miss-read" ]; then rm "$testdir/miss-read"; return 1; fi
      cat "$cfg" ;;
    'system configuration save') : ;;
    'ip name-server 9.9.9.9') sed -i '/^dns-proxy/i ip name-server 9.9.9.9' "$cfg" ;;
    'no ip name-server 9.9.9.9') sed -i '/^ip name-server 9[.]9[.]9[.]9$/d' "$cfg" ;;
    'dns-proxy tls upstream 9.9.9.9 853 sni dns.quad9.net')
      echo '    tls upstream 9.9.9.9 853 sni dns.quad9.net' >> "$cfg"
      if [ -f "$testdir/interrupt" ]; then touch "$testdir/miss-read"; fi ;;
    'no dns-proxy tls upstream 9.9.9.9 853') sed -i '/^    tls upstream 9[.]9[.]9[.]9 /d' "$cfg" ;;
    'dns-proxy https upstream https://dns.quad9.net/dns-query dnsm') echo '    https upstream https://dns.quad9.net/dns-query dnsm' >> "$cfg" ;;
    'no dns-proxy https upstream https://dns.quad9.net/dns-query') sed -i '/^    https upstream /d' "$cfg" ;;
    *) echo 'Unexpected mock command' >&2; return 1 ;;
  esac
}
dns_inventory() { echo '[{"address":"77.88.8.8","port":53,"upstream":true}]'; }
dns_resolves() { [ "$good" = true ]; }
benchmark_sample() { echo 7; }
audit_action() { :; }
action_reply() { echo ok; }
fail() { echo "rejected: $1"; exit 0; }
run_change() (
  body=$(jq -cn --arg op "$1" --arg kind "$2" --arg ip "$3" '{operation:$op,kind:$kind,ip:$ip,confirmed:true}')
  change_dns_setting
)
reject() {
  message=$(run_change "$@")
  case "$message" in rejected:*) : ;; *) echo "Unexpected success: $*" >&2; exit 1 ;; esac
}
jq -cn '{state:"done",rows:[("UDP","DoH","DoT")|{ip:"9.9.9.9",protocol:.,samples:[7,8,9]}]}' > "$bench_last"
cp "$cfg" "$testdir/original"
for kind in DNS DoH DoT; do
  [ "$(run_change add "$kind" 9.9.9.9)" = ok ]
  reject add "$kind" 9.9.9.9
  [ "$(run_change remove "$kind" 9.9.9.9)" = ok ]
  cmp "$cfg" "$testdir/original"
done
touch "$testdir/interrupt"
[ "$(run_change add DoT 9.9.9.9)" = ok ]
[ "$(run_change remove DoT 9.9.9.9)" = ok ]
rm "$testdir/interrupt"
(
  dns_inventory() { return 1; }
  reject add DNS 9.9.9.9
)
cmp "$cfg" "$testdir/original"
reject remove DNS 1.1.1.1
reject add DNS 8.8.8.8
reject add DNS 77.88.8.8
reject add DNS 192.0.2.1
reject add DoH 1.1.1.1
good=false
reject add DoH 9.9.9.9
cmp "$cfg" "$testdir/original"
[ ! -e "$dns_owned/9.9.9.9.DoH" ]
good=true
[ "$(run_change add DoT 9.9.9.9)" = ok ]
good=false
reject remove DoT 9.9.9.9
[ -f "$dns_owned/9.9.9.9.DoT" ]
good=true
[ "$(run_change remove DoT 9.9.9.9)" = ok ]
cmp "$cfg" "$testdir/original"
mkdir -m 700 "$dns_private"
printf 'fixture-token\n' > "$dns_token_file"
chmod 600 "$dns_token_file"
curl() {
  IFS= read -r header
  [ "$header" = 'X-NDMA-TKN: fixture-token' ] || return 1
  jq -Rn '{parse:{prompt:"(config)",message:[inputs]}}' < "$cfg"
}
[ "$(dns_settings | jq -r .mode)" = RCI ]
chmod 644 "$dns_token_file"
if dns_settings >/dev/null; then echo 'Accepted insecure token file' >&2; exit 1; fi
sed -n '/^run_dns_benchmark()/,/^)/p' "$api" > "$testdir/benchmark"
. "$testdir/benchmark"
benchmark_providers() { echo 'Fixture|9.9.9.9|dns.quad9.net|https://dns.quad9.net/dns-query|Test'; }
jq -n '{state:"running",rows:[]}' > "$bench_live"
# The archive destination is unwritable, while the RAM progress file remains usable.
bench_last="$cfg/not-a-directory/report.json"
run_dns_benchmark 2>/dev/null
jq -e '.state=="unsaved" and (.rows|length)==4' "$bench_live" >/dev/null
echo 'DNS fixtures passed: add/remove DNS, DoH, DoT; ownership, scope, active DNS, benchmark, rollback and RCI transport.'
