#!/bin/sh
# Isolated transport and router data. No production token or Telegram calls.
set -eu
if [ -n "${BASH_VERSION:-}" ]; then trap 'echo "Telegram fixture failed at line $LINENO" >&2' ERR; fi
src=${1:-router-app/telegram.sh}
root=$(mktemp -d /tmp/kc-telegram-test.XXXXXX)
trap 'rm -rf "$root"' EXIT
mkdir "$root/app"
echo 192.168.1.1 > "$root/app/LAN_IP"
echo 1.17.1 > "$root/app/VERSION"
echo '{"fast":false,"alerts":true,"alertScope":"all","updates":true,"notes":true,"sites":["youtube","telegram"]}' > "$root/settings.json"
echo 123:dummy > "$root/token"
echo "$(( $(date +%s) + 3600 )) trial" > "$root/invite"
cat > "$root/mock" <<'MOCK'
date() {
  if [ "$1" = +%H ]; then echo 23; else command date "$@"; fi
}
telegram() {
  case "$1" in
    getUpdates) cat messages ;;
    sendMessage)
      [ ! -e fail ] || return 1
      echo sent >> deliveries
      cp "$2" out
      echo '{"message_id":13,"chat":{"id":7},"date":123}' ;;
    *) exit 1 ;;
  esac
}
get() {
  case "$1" in
    dns-summary) echo '[{"address":"1.1.1.1","upstream":true,"medianMs":14,"avgMs":17,"sent":10,"replies":9}]' ;;
    release-status) echo '{"repo":""}' ;;
    *) echo '{"installed":"1.0","latest":"1.0","webInstalled":"1.0","available":false}' ;;
  esac
}
post() {
  echo post >> requests
  if [ -f directfail ]; then echo '{"direct":{"status":"restricted","http":403},"mihomo":{"status":"ok","delayMs":54}}'
  else echo '{"direct":{"status":"ok","totalMs":22},"mihomo":{"status":"ok","delayMs":54}}'; fi
}
opkg() { [ "$1" = list-upgradable ]; }
MOCK
sed -e "s|^dir=.*|dir=$root|;s|^run=.*|run=$root/run|;s|^app=.*|app=$root/app|;s|/opt/var/keenetic-monitor/availability-events.jsonl|$root/events|" \
  -e '/^enqueue() {/i . "$dir/mock"' "$src" > "$root/bot"
cd "$root"
message() {
  jq -n --arg text "$1" --argjson uid "$2" --arg typ "$3" \
    '[{update_id:22,message:{chat:{type:$typ,id:$uid},from:{id:$uid,is_bot:false},text:$text}}]' > messages
  if [ "$1" = Статус ]; then sh bot consume < messages; else sh bot tick; fi
}
sh bot test
message trial 7 group
message incorrect 8 private
[ ! -e owner ] && [ -f pending-test ] || exit 1
message '/start trial' 7 private
[ "$(cat owner)" = 7 ] && [ ! -f invite ] && [ -s run/bot-test.json ] || exit 1
jq -e '.chat_id=="7" and (.text|contains("YouTube")) and (.text|contains("Entware"))' out >/dev/null
message /status 8 private
message Status 7 group
[ ! -f run/bot-status.json ]
echo "[{\"service\":\"dns\",\"checkedAt\":$(date +%s),\"status\":\"down\",\"incident\":true}]" > run/service-health.json
message Статус 7 private
jq -e '.text|contains("dns · сбой")' out >/dev/null
jq -e '.text|contains("22 мс / 54 мс") and contains("14 / 17 мс") and contains("9/10")' out >/dev/null
echo 'test-incident' | sh bot incident
jq -e '.text|contains("test-incident")' out >/dev/null
message Статус 7 private
[ -f run/bot-status.json ]
jq -e '.reply_markup.keyboard[0][0].text=="Статус" and (.text|contains("YouTube")) and (.text|contains("ChatGPT")|not)' out >/dev/null
message Status 7 private
jq -e '.text|contains("Текущий статус")' out >/dev/null
touch fail
if echo 'delayed-incident' | sh bot incident; then exit 1; fi
ls queue/*-services >/dev/null
echo '[]' > messages
rm fail
sh bot tick
jq -e '.text|contains("delayed-incident")' out >/dev/null
[ -z "$(ls queue)" ]
touch fail
if message /status 7 private; then exit 1; fi
ls queue/*-status >/dev/null
rm fail
echo '[]' > messages
sh bot tick
[ -z "$(ls queue)" ]
touch directfail
sh bot check
jq -e '(.text|contains("ограничение 403")) and (.text|contains("Mihomo")|not)' out >/dev/null
rm out
sh bot check
[ ! -f out ]
rm directfail
sh bot check
jq -e '.text|contains("доступ восстановлен")' out >/dev/null
sed -i 's/"fast":false/"fast":false,"dnsReport":"hourly"/' settings.json
sh bot check
jq -e '.text|contains("DNS · профиль")' out >/dev/null
rm out
sh bot check
[ ! -f out ]
# A status request should not wait for, or repeat, a running hourly probe.
now=$(date +%s)
for site in youtube telegram; do
  jq -n --argjson now "$now" '{checkedAt:$now,direct:{status:"ok",totalMs:13},mihomo:{status:"ok",delayMs:27}}' > "run/access-pair-$site.json"
done
(exec 7>run/telegram-hourly.lock; flock -n 7; sh bot status)
jq -e '.text|contains("13 мс / 27 мс")' out >/dev/null
echo 'PASS pairing, test report, private status and delivery retry'

# Only the owner may ask for a read-only summary. Quick commands never POST a probe.
rm -f out
before=$(wc -l < requests)
message /updates 8 private
message /services 7 group
message /help 9 private
message /unknown 7 private
test ! -e out
message /help 7 private
jq -e '(.text|contains("/events")) and (.reply_markup.keyboard|flatten|length)==10' out >/dev/null
message Службы 7 private
jq -e '.text|contains("dns") and contains("сбой")' out >/dev/null
message Сайты 7 private
jq -e '.text|contains("YouTube") and contains("Сайты · отчёт")' out >/dev/null
message DNS 7 private
jq -e '.text|contains("14 / 17 мс")' out >/dev/null
message /updates 7 private
jq -e '.text|contains("Entware")' out >/dev/null
printf '%s\n' 'invalid' '{"type":"restart","time":5,"service":"monitor","result":"up"}' > events
message /network 9 private
message VPN 7 group
message Проблемы 7 private
jq -e '.text|contains("dns") and contains("сбой")' out >/dev/null
message /vpn 7 private
jq -e '.text|contains("Нет свежей проверки OpenConnect и VPN-интерфейсов")' out >/dev/null
jq --argjson t "$(date +%s)" '.+[{service:"vpn",status:"up",detail:"Туннели 1/1",checkedAt:$t}]' run/service-health.json > temp
mv temp run/service-health.json
message /vpn 7 private
jq -e '.text|contains("Туннели 1/1") and contains("работает")' out >/dev/null
printf '{"type":"network","address":"192.0.2.1","ms":17,"ok":true,"time":%s}\n' "$(date +%s)" >> events
message Сеть 7 private
jq -e '.text|contains("17 мс") and contains("dns")' out >/dev/null
message Инциденты 7 private
jq -e '.text|contains("monitor · автовосстановление")' out >/dev/null
test "$before" = "$(wc -l < requests)"
jq '.quietFrom=22|.quietTo=7|.digestHour=23|.dnsHour=23|.dnsReport="daily"|.alertScope="sites"' settings.json > temp
mv temp settings.json
rm -f out run/dns-sent
echo 'test-incident' | sh bot incident
test ! -e out
before=$(wc -l < deliveries)
sh bot check
jq -e '.disable_notification==true and (.text|contains("Ежедневный отчёт") and contains("DNS · профиль") and contains("Entware"))' out >/dev/null
sh bot check
test "$(wc -l < deliveries)" -eq "$((before+1))"
jq '.quietFrom=7|.quietTo=22|.alertScope="services"' settings.json > temp; mv temp settings.json
echo 'test-recovery' | sh bot incident
jq -e '.disable_notification==false and (.text|contains("test-recovery"))' out >/dev/null
rm -f out
touch directfail
sh bot check
test ! -e out
echo PASS read-only keyboard, private commands, scheduled digest, merged DNS report, filtering and quiet hours
