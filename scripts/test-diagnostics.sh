#!/bin/bash
set -eu
trap 'echo "Diagnostic test failed on line $LINENO" >&2' ERR
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
tar -xzf dist/keenetic-control.tar.gz -C "$root"
APP_DIR=$root
REMOTE_HOST=demo.example.org
api=$root/www/cgi-bin/api.sh
sed -n '/^panel_diagnostics() (/,/^network_json() {/p' "$api" | sed '$d' > "$root/check"
sed -n '/^dns_inventory() (/,/^)/p; /^conflict_status() (/,/^)/p; /^keenetic_log_rows() {/,/^}/p' "$api" |
  sed -e 's|/opt/bin/||g' -e "s|/proc/net/arp|$root/arp|" >> "$root/check"
sed -n '/^network_alerts() {/,/^}/p' "$root/telegram.sh" >> "$root/check"
sed -n '/^vpn_links() {/,/^}/p' "$root/availability.sh" >> "$root/check"
. "$root/check"
ndmc(){
 case "$2" in
 'show running-config') echo 'service http' ;;
 'show dns-proxy') cat <<'DNS'
proxy-name: System
dns_server = 127.0.0.1:40101 . # https://resolver.example.org/private@dnsm
Ip Port R.Sent A.Rcvd NX.Rcvd Med.Resp Avg.Resp Rank
127.0.0.1 40101 5 0 4 25ms 25ms 1
DNS
 ;;
 'show log 512')
   for i in 1 2; do
     echo "W [$(LC_ALL=C date '+%b %d %T')] ndm: Discovery::Arp::Explorer: \"Bridge0\": network conflict: hosts 02:00:00:00:00:01 and 02:00:00:00:00:02 have the same IPv4 address 192.0.2.1."
   done ;;
 'show interface') printf 'id: Bridge0\nstate: up\nid: Wireguard1\nconnected: yes\nstate: up\nid: OpenVPN0\nconnected: no\nstate: up\nid: SSTP0\nstate: down\n' ;;
 esac
}
panel_diagnostics | jq -e '.files=="ok" and .config.vpn==0 and .config.port==0'
echo changed >> "$root/www/styles.css"
panel_diagnostics | jq -e '.files=="changed"'
dns_inventory | jq -e '([.[]|select(.address=="127.0.0.1:40101")]|length)==0 and ([.[]|select(.port==40101)]|length==1 and .[0].provider=="resolver.example.org" and .[0].negative==4 and .[0].replies==0 and .[0].upstream)'
[ "$(vpn_links)" = "2 1 OpenVPN0" ]
echo '192.0.2.1 0 0x2 02:00:00:00:00:01 * br0' > "$root/arp"
conflict_status | jq -e '.[0].count==2 and .[0].ip=="192.0.2.1" and .[0].separate==false'
echo '192.0.2.2 0 0x2 02:00:00:00:00:02 * br0' >> "$root/arp"
conflict_status | jq -e '.[0].separate==true'
work=$root;run=$root;now=100
get(){ cat "$root/response"; }
enqueue(){ echo "$1" >> "$root/notices"; }
sample(){
  jq -cn --argjson n "$1" --argjson nx "$2" '{conflicts:[],servers:[{address:"127.0.0.1",port:41000,sent:$n,replies:0,negative:$nx}]}' > "$root/response"
  now=$((now+3600))
  network_alerts
}
sample 10 0; sample 40 30; sample 80 32
test ! -f "$root/notices"
sample 110 33;sample 160 33
test "$(grep -c 'мало ответов' "$root/notices")" = 1
sample 190 63
grep -q восстановилась "$root/notices"
echo 'PASS integrity, DNS, conflicts, tunnel detection and notifications'
