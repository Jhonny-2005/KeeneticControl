#!/bin/sh
# Only the paired private chat can request a read-only status report.
PATH=/opt/bin:/opt/sbin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH LC_ALL=C
umask 077
app=/opt/share/keenetic-monitor
dir=/opt/etc/keenetic-control-bot
run=/tmp/keenetic-monitor
[ "$1" = validate ] || [ "$1" = stop ] || [ ! -e "$dir/disabled" ] || exit 0
[ "$1" = validate ] || [ -s "$dir/token" ] && [ ! -L "$dir" ] && [ ! -L "$dir/token" ] || exit 1
cd "$dir" || exit 1
mkdir -p "$run" queue || exit 1
if [ "$1" = validate ]; then IFS= read -r token || exit 1; else token=$(cat token); fi
case "$token" in *[!0-9A-Za-z:_-]*|'') exit 1 ;; esac
# Only an explicitly configured localhost tunnel or a matching Telegram tunnel.
telegram_curl() {
  tunnel=$(cat /opt/var/keenetic-monitor/telegram-port 2>/dev/null)
  if [ -z "$tunnel" ] && [ -r /opt/etc/mihomo/config.yaml ]; then
    tunnel=$(awk -F, '$1~/^[[:space:]]*-[[:space:]]*tcp$/ && $2~/^127[.]0[.]0[.]1:[0-9]+$/ && $3=="api.telegram.org:443" {sub(/^.*:/,"",$2);print $2;exit}' /opt/etc/mihomo/config.yaml)
  fi
  case "$tunnel" in ''|0|*[!0-9]*) ;; *) set -- --connect-to "api.telegram.org:443:127.0.0.1:$tunnel" "$@" ;; esac
  exec curl -qfs --proto '=https' --noproxy '*' "$@"
}
settings() {
  alert_scope=all quiet_from=0 quiet_to=0 dns_hour=9 digest_hour=-1
  fast=true alerts=true updates=true notes=true dns_freq=daily selected=youtube,chatgpt,telegram,whatsapp
  if [ -s settings.json ]; then
    options=$(jq -er '[.fast,.alerts,.updates,.notes,(.sites|if length==0 then "-" else join(",") end),(.dnsReport // "daily"),(.alertScope // "all"),(.quietFrom//0),(.quietTo//0),(.dnsHour//9),(.digestHour//-1)]|@tsv' settings.json) || return
    read -r fast alerts updates notes selected dns_freq alert_scope quiet_from quiet_to dns_hour digest_hour <<EOF
$options
EOF
  fi
}
event_log() {
  log=$run/telegram.log
  if [ -f "$log" ] && [ "$(wc -c < "$log")" -gt 16384 ]; then
    tail -n 50 "$log" > "$log.$$" && mv -f "$log.$$" "$log"
  fi
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$log"
}
alive() {
  pid=$(cat "$run/listener.pid" 2>/dev/null)
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  tr '\000' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q 'telegram.sh listen '
}
settings
case "$1" in
  stop)
    if alive; then kill -TERM "$pid"; fi
    exit 0 ;;
  start)
    if [ "$fast" = true ] && [ -s owner ] && ! alive; then
      nohup "$app/telegram.sh" listen </dev/null >/dev/null 2>&1 &
    fi
    exit 0 ;;
  listen)
    exec 9>"$run/listener.lock"
    flock -n 9 || exit 0
    echo "$$" > "$run/listener.pid"
    trap 'rm -f "$run/listener.pid" "$run/incoming.$$" "$run/poll.$$"' EXIT
    trap 'if [ -n "$child" ]; then kill "$child" 2>/dev/null; fi; exit 0' TERM INT HUP
    event_log 'Ожидание команд запущено'
    backoff=5
    while [ -s owner ] && [ "$fast" = true ]; do
      offset=$(cat offset 2>/dev/null || echo 0)
      case "$offset" in ''|*[!0-9]*) exit 1 ;; esac
      printf '{"offset":%s,"limit":40,"timeout":50,"allowed_updates":["message"]}' "$offset" > "$run/poll.$$"
      printf 'url = "https://api.telegram.org/bot%s/getUpdates"\n' "$token" |
        telegram_curl \
          --connect-timeout 8 --max-time 65 -K - -H 'Content-Type: application/json' --data-binary "@$run/poll.$$" \
          -o "$run/incoming.$$" 9>&- &
      child=$!
      if wait "$child" && jq -e '.ok==true and (.result|type=="array")' "$run/incoming.$$" >/dev/null; then
        child=''
        if [ -f "$run/bot-poll-error" ]; then event_log 'Связь с Telegram восстановлена'; rm -f "$run/bot-poll-error"; fi
        date +%s > "$run/poll-ok"
        backoff=5
        if grep -q '"update_id"' "$run/incoming.$$"; then
          jq -c '.result' "$run/incoming.$$" | "$app/telegram.sh" consume 9>&- || sleep 3
        fi
      else
        child=''
        if [ ! -f "$run/bot-poll-error" ]; then event_log 'WARNING Нет ответа Telegram API'; date +%s > "$run/bot-poll-error"; fi
        sleep "$backoff" 9>&- &
        child=$!
        wait "$child"; child=''
        [ "$backoff" -ge 60 ] || backoff=$((backoff*2))
      fi
      rm -f "$run/incoming.$$"
      if [ -f /opt/var/keenetic-monitor/availability.json ] && ! pidof crond >/dev/null; then
        stamp=$(cat "$run/cron-fallback" 2>/dev/null || echo 0)
        epoch=$(date +%s)
        if [ $((epoch-stamp)) -ge 300 ]; then
          echo "$epoch" > "$run/cron-fallback"
          "$app/availability.sh" 9>&- </dev/null >/dev/null 2>&1 &
        fi
      fi
    done
    exit 0 ;;
  incident)
    [ "$alerts" = true ] && [ "$alert_scope" != sites ] && [ -s owner ] || exit 0
    file="$(date +%s)-$$-services"
    { date '+Keenetic Control · %d.%m %H:%M'; cat; } > "queue/.$file" && mv "queue/.$file" "queue/$file" || exit 1 ;;
  tick)
    if [ "$fast" = true ] && [ -s owner ]; then
      "$app/telegram.sh" start
      skip_poll=1
      set -- tick
      if [ ! -s pending-test ] && [ ! -s pending-status ] && [ -z "$(ls queue)" ]; then exit 0; fi
    fi ;;
esac
exec 8>"$run/telegram.lock"
case "$1" in
  check) exec 7>"$run/telegram-hourly.lock"; flock -n 7 || exit 0 ;;
  status|test|consume|keyboard) flock -w 90 8 || exit 1 ;;
  *) flock -n 8 || exit 0 ;;
esac
now=$(date +%s)
work=$(mktemp -d "$run/bot.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
trap 'exit 1' INT TERM HUP
telegram() {
  # Keep the secret out of process arguments, audit logs and request bodies.
  printf 'url = "https://api.telegram.org/bot%s/%s"\n' "$token" "$1" |
    telegram_curl \
      --connect-timeout 6 --max-time 18 -K - -H 'Content-Type: application/json' --data-binary "@$2" |
    jq -ce 'select(.ok==true) | .result'
}
host=$(cat "$app/LAN_IP"):4173
origin="http://$host"
if [ -s "$app/REMOTE_HOST" ]; then host=127.0.0.1; origin="https://$(cat "$app/REMOTE_HOST")"; fi
get() { get_limit=50; [ "$1" != dns-summary ] || get_limit=4; curl -qfs --noproxy '*' --max-time "$get_limit" -H "Host: $host" -H "Origin: $origin" "http://127.0.0.1:4173/cgi-bin/api.sh?action=$1"; }
post() {
  curl -qfs --noproxy '*' --max-time 160 -H "Host: $host" -H "Origin: $origin" -H 'Content-Type: application/json' \
    --data-binary "$1" http://127.0.0.1:4173/cgi-bin/api.sh
}
enqueue() {
  [ -n "$1" ] || return
  printf '%s\n' "$1" > "queue/.$now-$2.tmp" && mv -f "queue/.$now-$2.tmp" "queue/$now-$2"
}
deliver() {
  [ -s owner ] || return 0
  recipient=$(cat owner)
  case "$recipient" in ''|*[!0-9]*) return 1 ;; esac
  quiet=false
  if [ "$quiet_from" != "$quiet_to" ]; then
    hour=$(date +%H); hour=${hour#0}
    if [ "$quiet_from" -lt "$quiet_to" ]; then
      if [ "$hour" -ge "$quiet_from" ] && [ "$hour" -lt "$quiet_to" ]; then quiet=true; fi
    elif [ "$hour" -ge "$quiet_from" ] || [ "$hour" -lt "$quiet_to" ]; then quiet=true; fi
  fi
  for f in queue/[0-9]*; do
    [ -s "$f" ] || continue
    jq -n --arg id "$recipient" --argjson silent "$quiet" --rawfile msg "$f" '
      {chat_id:$id,disable_notification:$silent,
       text:(if ($msg|length)>3800 then $msg[:3730]+"\n… Подробности в веб-панели." else $msg end),
       link_preview_options:{is_disabled:true},reply_markup:{
         keyboard:[[{"text":"Статус"},{"text":"Службы"}],[{"text":"Сайты"},{"text":"DNS"}],
                   [{"text":"Обновления"},{"text":"Инциденты"}],[{"text":"Сеть"},{"text":"VPN"}],[{"text":"Проблемы"},{"text":"Помощь"}]],
         resize_keyboard:true,is_persistent:true}}' > "$work/send" || return 1
    telegram sendMessage "$work/send" > "$work/receipt" || return 1
    jq -e --arg recipient "$recipient" '(.chat.id|tostring)==$recipient and .message_id>0' "$work/receipt" >/dev/null || return 1
    case "$f" in
      *-test|*-status) jq '{message_id,date}' "$work/receipt" > "$run/bot-${f##*-}.json" ;;
    esac
    rm -f "$f"
    event_log "Telegram · сообщение отправлено (${f##*-})"
    sleep 1
  done
}
pair() {
  if [ ! -s owner ]; then
    [ -s invite ] || return 0
    read -r until_time secret < invite
    if [ "$now" -ge "$until_time" ]; then rm -f invite; return 0; fi
  fi
  offset=$(cat offset 2>/dev/null || echo 0)
  jq -n --argjson n "$offset" '{offset:$n,limit:40,timeout:0,allowed_updates:["message"]}' > "$work/request"
  if [ "$1" = consume ]; then cat > "$work/updates" || return 1
  else telegram getUpdates "$work/request" > "$work/updates" || return 1; fi
  rm -f "$run/bot-poll-error"
  [ "$(jq length "$work/updates")" -gt 0 ] || return 0
  if [ ! -s owner ]; then
    id=$(jq -r --rawfile key invite '
      ($key | split(" ")[1] | split("\n")[0]) as $code |
      [.[] | .message | select(.chat.type=="private" and .from.is_bot==false and .from.id==.chat.id and .chat.id>0 and
        ((.text // "" | split("\n")|join(" ")|split(" ")|map(select(length>0))|join(" ")) as $text |
          ($text==("/start "+$code) or $text==$code))) | .chat.id][0] // empty' "$work/updates")
    case "$id" in ''|*[!0-9]*) ;; *)
      printf '%s\n' "$id" > owner.tmp && mv owner.tmp owner || return 1
      rm -f invite
      enqueue 'Keenetic Control · Личный чат подключён. Проверки каждый час. Уведомления приходят при сбоях, восстановлении и появлении обновлений.' 00welcome
      [ ! -s state.json ] || [ -s pending-test ] || jq -r 'to_entries[] | select(.value!="" and .value!="ok") | .value' state.json > "$work/current"
      [ ! -s "$work/current" ] || enqueue "Сейчас требуют внимания:
$(cat "$work/current")" summary
      for component in xkeen zator zapret2 xkeen-ui mihomo; do
        [ "$notes" = true ] && [ "$updates" = true ] || break
        if [ -s state.json ] && jq -e --arg k "$component" '(.[$k] // "")!=""' state.json >/dev/null; then
          welcome_notes=$(get "release-notes&component=$component" | jq -r 'select(.key) | .key+"\n"+(.body[:1200] // "")+"\nhttps://github.com/"+(.key|split("/")|.[0:2]|join("/"))+"/releases/tag/"+.tag')
          [ -z "$welcome_notes" ] || enqueue "$welcome_notes" "welcome-$component"
        fi
      done
      ;;
    esac
  fi
  if [ -s owner ]; then
    # Match only known, read-only commands in the paired user's private chat.
    jq -r --arg who "$(cat owner)" '
      [.[]|.message|select(.chat.type=="private" and (.chat.id|tostring)==$who and
        .from.id==.chat.id and .from.is_bot==false and (.text|type)=="string")|
        (.text|ascii_downcase|split(" ")|map(select(length>0))|join(" ")|ltrimstr("/")) as $cmd |
        ({"статус":"status","Статус":"status","СТАТУС":"status","status":"status",
          "Сайты":"sites","сайты":"sites","sites":"sites","dns":"dns",
          "Службы":"services","службы":"services","services":"services",
          "Обновления":"updates","обновления":"updates","updates":"updates",
          "Инциденты":"events","инциденты":"events","events":"events",
          "Сеть":"network","сеть":"network","network":"network","vpn":"vpn",
          "Проблемы":"issues","проблемы":"issues","issues":"issues",
          "Помощь":"help","помощь":"help","help":"help","start":"help"}[$cmd]//empty)]|unique[]' "$work/updates" > "$work/commands" || return 1
    while read -r cmd; do
      case "$cmd" in
        status) echo status > pending-status || return 1 ;;
        *) quick_reply "$cmd" || return 1 ;;
      esac
    done < "$work/commands"
  fi
  jq '.[-1].update_id+1' "$work/updates" > offset.tmp && mv offset.tmp offset
}
# One read during the existing hourly check, independent of the web session.
network_alerts() {
  get network-alerts > "$work/net" || return 0
  [ -s "$run/net-baseline" ] || echo '{}' > "$run/net-baseline"
  jq -e --argjson now "$now" --slurpfile prev "$run/net-baseline" '
    select((.servers|type)=="array" or (.conflicts|type)=="array") |
    $prev[0] as $old |
    (if .servers==null then ($old.dns//{}) else
      reduce (.servers[] | select(.sent!=null and .replies!=null and .negative!=null)) as $s ({};
        ($s.address+":"+($s.port|tostring)+" "+($s.provider//"")) as $k |
        $old.dns[$k] as $p | ($s.replies+$s.negative) as $total |
        ($s.sent-($p.sent//$s.sent)) as $n | ($total-($p.total//$total)) as $answers |
        (if $n<0 or $answers<0 or $now-($p.at//0)>10800 then 0
         elif $n<20 then (if $p.streak==2 then 2 else 0 end)
         elif $answers*2<$n then ([2,1+($p.streak//0)]|min)
         elif $answers*10>=$n*9 then 0
         else (if $p.streak==2 then 2 else 0 end) end) as $streak |
        .[$k]={at:$now,sent:$s.sent,total:$total,streak:$streak,
          alarm:(if $n<20 or $answers<0 or $now-($p.at//0)>10800 then ($p.alarm//false) elif $answers*10>=$n*9 then false else (($p.alarm//false) or $streak==2) end)})
    end) as $dns |
    (if .conflicts==null then ($old.ip//{}) else
      reduce .conflicts[] as $c ({}; .[$c.ip]=(($c.separate|not) and ($c.count>=2 or ($old.ip[$c.ip]//false)))) end) as $ip |
    {dns:$dns,ip:$ip,changes:[
      ($dns|to_entries[] | .key as $k | select(.value.alarm!=($old.dns[$k].alarm//false)) |
       if .value.alarm then "⚠ DNS · мало ответов два интервала подряд · "+$k else "✅ DNS · доля ответов восстановилась · "+$k end),
      ($ip|to_entries[] | .key as $k | select(.value!=($old.ip[$k]//false)) |
       if .value then "⚠ Повторный конфликт IP · "+$k+" · проверьте аренды DHCP" else "✅ Для "+$k+" видны разные адреса устройств" end),
      (if .conflicts!=null then ($old.ip//{}|to_entries[]|.key as $k|select(.value and ($ip|has($k)|not))|
        "ℹ Конфликт "+$k+" больше не виден в журнале. Проверьте адреса устройств.") else empty end)
    ]}' "$work/net" > "$work/next-net" || return 0
  msg=$(jq -r '.changes[:12]|join("\n")' "$work/next-net")
  if [ -n "$msg" ]; then enqueue "Keenetic Control · Сеть
$msg" network || return 0; fi
  mv "$work/next-net" "$run/net-baseline"
}

dns_summary() {
  local_dns='Нет свежей проверки локального DNS'
  if [ -s "$run/service-health.json" ]; then
    row=$(jq -r --argjson now "$now" '.[]|select(.service=="dns" and .checkedAt<=$now and .checkedAt>$now-720)|
      (if .status=="up" then "✅" elif .status=="paused" then "⏸" else "⚠️" end)+" "+.detail+" · "+((($now-.checkedAt)/60|floor)|tostring)+" мин назад"' "$run/service-health.json")
    [ -z "$row" ] || local_dns=$row
  fi
  upstream=$(get dns-summary | jq -r 'select(type=="array") | [.[] | select(.upstream) |
    (.provider // .address)+" · "+(if .medianMs==null then "нет статистики" else
     "\(.medianMs) / \(.avgMs) мс" + (if .sent!=null and .replies!=null then " · \(.replies)/\(.sent)" else "" end) end)] | .[:8] | join("\n")')
  printf 'DNS · профиль System\n%s\nМедиана / среднее · ответы/запросы\n%s' "$local_dns" "${upstream:-Статистика серверов недоступна}"
}
quick_reply() {
  case "$1" in
    help) answer='Keenetic Control · Команды
/status — общая сводка, при необходимости с проверками
/services — состояние служб
/sites — последний отчёт сайтов
/dns — локальная проверка и статистика DNS
/updates — версии и доступные обновления
/events — последние события служб
/network — последние ping и состояние DNS
/vpn — сервер и настроенные интерфейсы VPN
/issues — активные сбои и перепроверки
/help — эта справка

Команды только для чтения. Настройки меняются в веб-панели.' ;;
    network|vpn|issues)
      answer=$(jq -er --arg kind "$1" --argjson now "$now" '
        select(type=="array") |
        [ .[]|select(if $kind=="network" then (.service=="dns" or .service=="dhcp" or .service=="dhcpc")
                     elif $kind=="vpn" then .service=="vpn"
                     else (.status=="down" or .incident==true) end) |
          (if .service=="vpn" then "VPN" else .service end)+" · "+
          (if (.checkedAt|type)!="number" or .checkedAt>$now+120 or $now-.checkedAt>720 then "данные устарели"
           elif .status=="up" then "✅ работает" elif .status=="paused" then "пауза"
           elif .incident then "🔴 сбой" else "перепроверка" end) +
          (if $kind=="vpn" and .detail then " · "+.detail[:150] else "" end) ] |
        if length>0 then join("\n") else empty end' "$run/service-health.json" 2>/dev/null)
      case "$1" in
        network)
          recent=$(tail -n 150 /opt/var/keenetic-monitor/availability-events.jsonl 2>/dev/null | jq -Rrn --argjson now "$now" '
            [inputs|fromjson?|objects|select(.type=="network" and (.time|type)=="number" and .time<=$now+120 and .time>=$now-720)] |
            group_by(.address)|map(max_by(.time))|sort_by(.time)|reverse|.[:2]|
            map("Ping "+.address+" · "+(if .ok then ((.ms//"—")|tostring)+" мс" else "нет ответа" end))|join("\n")')
          answer="Сеть · последние проверки
${answer:-Нет проверок служб сети}
${recent:-Свежих замеров ping нет}" ;;
        vpn) answer="VPN · ${answer:-Нет свежей проверки OpenConnect и VPN-интерфейсов}
Локальная проверка не подтверждает подключение клиента." ;;
        issues) answer="Проблемы служб
${answer:-Нет свежих данных о сбоях. Состояние всех служб — /services}" ;;
      esac ;;
    dns) answer=$(dns_summary) ;;
    services)
      answer=$(jq -er --argjson now "$now" '
        select(length>0) | "Службы · проверено "+(length|tostring)+"\n"+
        (sort_by(.status=="up")|map(
          (if .checkedAt>$now+120 or $now-.checkedAt>720 then "⌛ устарело" elif .status=="up" then "✅"
           elif .status=="paused" then "⏸" elif (.blocked//0)>=3 then "⛔ запуск приостановлен"
           elif .incident then "🔴 сбой" else "⚠️ перепроверка" end)+" · "+.service+
          (if .status=="down" then " · "+((.detail//"")[:85]) else "" end))|join("\n"))' "$run/service-health.json" 2>/dev/null)
      answer=${answer:-Проверок служб пока нет. Включите наблюдение в разделе «Сервисы».} ;;
    events)
      answer=$(tail -n 150 /opt/var/keenetic-monitor/availability-events.jsonl 2>/dev/null | jq -Rrn --argjson now "$now" '
        [inputs|fromjson?|objects|select((.type=="service" or .type=="restart") and (.time|type)=="number")] |
        reverse | .[:10] | map((if .time>$now then "время изменено" else "\((($now-.time)/60)|floor) мин назад" end)+
        " · "+.service+" · "+(if .type=="restart" then (if .result=="up" then "автовосстановление" else "неудачная попытка" end)
          elif .status=="up" then "восстановлено" elif .status=="paused" then "пауза" else "сбой" end))|join("\n")')
      answer="Последние события служб
${answer:-В журнале нет событий служб.}" ;;
    sites)
      answer=$(jq -er --arg selected "$selected" --argjson now "$now" '
        select(.selected==$selected and .sites!=null and .at<=$now) |
        "Сайты · отчёт "+((($now-.at)/60|floor)|tostring)+" мин назад\n"+.sites' "$run/bot-result.json" 2>/dev/null)
      answer=${answer:-Нет сохранённого отчёта для текущего набора сайтов. Дождитесь плановой проверки.} ;;
    updates)
      answer=$(cat "$run/bot-versions.txt" 2>/dev/null)
      answer=${answer:-Сводка версий появится после плановой проверки.} ;;
    *) return 1 ;;
  esac
  enqueue "$answer" "reply-$1"
}
case "$1" in
  validate)
    echo '{}' > "$work/empty"
    telegram getMe "$work/empty" | jq -e '.is_bot==true' >/dev/null || exit 1
    telegram getWebhookInfo "$work/empty" | jq -e '.url==""' >/dev/null || exit 1
    exit 0 ;;
  invite)
    [ ! -s owner ] || { echo 'Чат уже привязан.'; exit 1; }
    echo '{}' > "$work/empty"
    hook=$(telegram getWebhookInfo "$work/empty" | jq -er '.url') || exit 1
    [ -z "$hook" ] || { echo 'Бот уже использует webhook.'; exit 1; }
    name=$(telegram getMe "$work/empty" | jq -er '.username') || exit 1
    secret=$(tr -d '-' </proc/sys/kernel/random/uuid)
    [ "${#secret}" = 32 ] || exit 1
    printf '%s %s\n' "$((now+86400))" "$secret" > invite.tmp && mv invite.tmp invite || exit 1
    printf 'https://t.me/%s?start=%s\n' "$name" "$secret"
    exit 0 ;;
  test)
    echo test > pending-test || exit 1
    [ -s owner ] || { echo waiting; exit 0; }
    ;;
  incident) deliver; exit $? ;;
  keyboard)
    [ -s owner ] || exit 1
    enqueue 'Команды готовы. Нажмите «Помощь», чтобы посмотреть список.' keyboard
    deliver; exit $? ;;
  tick|consume)
    if [ "$skip_poll" != 1 ]; then pair "$1" || echo "$now" > "$run/bot-poll-error"; fi
    if [ ! -s owner ] || { [ ! -s pending-test ] && [ ! -s pending-status ]; }; then
      deliver; exit $?
    fi ;;
  check) ;;
  status) [ -s owner ] || exit 1 ;;
  *) exit 2 ;;
esac
request=''
if [ "$1" = status ]; then request=status
elif [ "$1" != check ] && [ -s owner ]; then
  [ ! -s pending-status ] || request=status
  [ ! -s pending-test ] || request=test
fi
failed=''
changed=''
[ -s state.json ] && cp state.json "$work/state" || echo '{}' > "$work/state"
remember() {
  jq --arg k "$1" --arg v "$2" '.[$k]=$v' "$work/state" > "$work/new" && mv "$work/new" "$work/state"
}
previous() { jq -r --arg k "$1" '.[$k] // ""' "$work/state"; }
dns_text=''
digest=false
if [ "$1" = check ] && [ -s owner ]; then
  hour=$(date +%H); hour=${hour#0}
  if [ "$alerts" = true ] && [ "$alert_scope" != sites ]; then network_alerts; fi
  if [ "$digest_hour" = "$hour" ]; then
    today=$(date +%Y%m%d)
    if [ "$(cat "$run/digest-sent" 2>/dev/null)" != "$today" ]; then digest=true; fi
  fi
  case "$dns_freq" in
    daily) [ "$hour" != "$dns_hour" ] || stamp=$(date +%Y%m%d) ;;
    hourly) stamp=$(date +%Y%m%d%H) ;;
  esac
  if [ -n "$stamp" ] && [ "$(cat "$run/dns-sent" 2>/dev/null)" != "$stamp" ]; then
    dns_text=$(dns_summary)
    if [ "$digest" != true ]; then
      enqueue "Keenetic Control · $(date '+%d.%m %H:%M')
$dns_text" dns && echo "$stamp" > "$run/dns-sent"
    fi
  fi
fi
sites=''
: > "$work/routes"
site_ids='youtube chatgpt telegram whatsapp github yandex google play gosuslugi entware gmail instagram vk music rutube steam cloudflare'
if [ -f /opt/var/keenetic-monitor/sites.json ]; then
  site_ids=$(jq -r '.[].id' /opt/var/keenetic-monitor/sites.json)
fi
for site in $site_ids; do
  case ",$selected," in *",$site,"*) ;; *) continue ;; esac
  case "$site" in
    youtube) label='YouTube' ;;
    chatgpt) label='ChatGPT' ;;
    telegram) label='Telegram' ;;
    whatsapp) label='WhatsApp' ;;
    github) label='GitHub' ;;
    yandex) label='Яндекс' ;;
    google) label='Google' ;;
    play) label='Google Play' ;;
    gosuslugi) label='Госуслуги' ;;
    entware) label='Entware' ;;
    gmail) label='Gmail' ;;
    instagram) label='Instagram' ;;
    vk) label='VK' ;;
    music) label='Яндекс Музыка' ;;
    rutube) label='RuTube' ;;
    steam) label='Steam' ;;
    cloudflare) label='Cloudflare' ;;
    web-*) label=${site#web-} ;;
  esac
  data=''
  if [ "$request" = status ] && [ "$1" != check ]; then
    data=$(jq -ce --argjson now "$now" 'select(.checkedAt<=$now and .checkedAt>$now-3900)' "$run/access-pair-$site.json" 2>/dev/null)
  fi
  if [ -z "$data" ] && [ "$request" = status ] && [ -e "$run/telegram-hourly.lock" ]; then
    # While an hourly pass runs, do not start a second series of slow probes.
    if ! (exec 6>"$run/telegram-hourly.lock"; flock -n 6); then data='{}'; fi
  fi
  if [ -z "$data" ]; then
    for attempt in 1 2; do
      data=$(post "{\"action\":\"service-probe\",\"service\":\"$site\",\"route\":\"pair\",\"retry\":$([ "$attempt" = 2 ] && echo true || echo false)}")
      printf '%s' "$data" | jq -e '(.direct.status=="ok" or .direct.status=="skipped") and (.mihomo.status=="ok" or .mihomo.status=="absent" or .mihomo.status=="skipped")' >/dev/null && break
      [ "$attempt" = 2 ] || sleep 2
    done
  fi
  [ -n "$data" ] || data='{}'
  printf '%s\t%s\t%s\n' "$site" "$label" "$data" >> "$work/routes"
done
if [ "$1" = check ]; then
  flock -w 90 8 || exit 1
  [ ! -s state.json ] || cp state.json "$work/state"
fi
# Parse all routes in one pass. Each route owns its incident state.
jq -Rn --argjson now "$now" '
  def reason: if .status=="missing" then "Mihomo не запущен" elif .status=="absent" then "—" elif .status=="ok" then "\(.delayMs // .totalMs // "—") мс"
    elif .status=="restricted" then "ограничение \(.http)"
    elif .status=="http" then "HTTP \(.http)"
    elif .status=="controller" then "нет API" elif .status=="policy" then "нет прокси"
    elif .status=="probe-failed" then "нет подтверждения"
    elif .status=="timeout" then "таймаут" elif .status=="dns" then "ошибка DNS"
    elif .status=="tls" then "ошибка TLS" elif .status=="connect" then "нет связи"
    else "нет данных" end;
  [inputs | split("\t") as [$id,$label,$raw] | (try ($raw|fromjson) catch {}) as $p |
    {label:$label,age:([0,(($now-($p.checkedAt//$now))/60|floor)]|max),
     paths:[["direct","mihomo"][] as $key | $p[$key] as $r | select($r.status!="absent" and $r.status!="skipped") |
       {key:("path_"+$id+"_"+$key),name:($label+" · "+(if $key=="direct" then "напрямую" else "Mihomo" end)),
        ok:($r.status=="ok"),reason:($r|reason)}]}]' < "$work/routes" > "$work/parsed" || exit 1
sites=$(jq -r 'if length==0 then "Сайты не выбраны" else "Напрямую / Mihomo · давность до \([.[].age]|max // 0) мин\n"+
  (map(.label+(if (.paths|length)==1 then (if (.paths[0].key|endswith("_mihomo")) then " (Mihomo)" else " (напрямую)" end) else "" end)+" · "+(.paths | map((if .ok then "" else "⚠️ " end)+.reason)|join(" / "))) |join("\n")) end' "$work/parsed")
if [ "$1" = check ] || [ "$request" = test ]; then
  changed=$(jq -r --slurpfile old "$work/state" '[.[].paths[] | ($old[0][.key]//"") as $before |
    if .ok and $before!="" and $before!="ok" then "✅ "+.name+" · доступ восстановлен"
    elif (.ok|not) and ($before=="" or $before=="ok") then "⚠️ "+.name+" · "+.reason
    else empty end] | if length>0 then "\n"+join("\n") else "" end' "$work/parsed")
  jq --slurpfile checks "$work/parsed" 'del(.youtube,.chatgpt,.telegram,.whatsapp,.github,.yandex,.google,.play,.gosuslugi,.entware,.gmail,.instagram,.vk,.music,.rutube,.steam,.cloudflare) |
    with_entries(select(.key|startswith("path_")|not)) +
    (reduce $checks[0][].paths[] as $p ({}; .[$p.key]=(if $p.ok then "ok" else $p.name+" · "+$p.reason end)))' "$work/state" > "$work/new" && mv "$work/new" "$work/state"
fi
send_report() {
  [ -n "$request" ] || return 0
  summary=''
  if [ -s "$run/service-health.json" ]; then
    summary=$(jq -r --argjson now "$now" '
      if length==0 then empty elif $now-.[0].checkedAt>720 then "Службы · данные устарели"
      else "Службы · успешно \([.[]|select(.status=="up")]|length) из \(length)" +
        ([.[] | select(.status!="up") | "\n" + .service + " · " +
          (if .status=="paused" then "пауза" elif (.blocked//0)>=3 then "сбой · автоматика на паузе" elif .incident then "сбой" else "повторная проверка" end)] | join(""))
      end' "$run/service-health.json")
  fi
  if [ "$request" != digest ] && [ -z "$dns_text" ]; then dns_text=$(dns_summary); fi
  heading='Текущий статус'
  if [ "$request" = digest ]; then heading='Ежедневный отчёт'; fi
  [ "$request" != test ] || heading='Тест уведомлений'
  enqueue "Keenetic Control · $heading
$(date '+%d.%m.%Y %H:%M %Z')

$sites
$summary

$dns_text

$(cat "$run/bot-versions.txt")

Команда для проверки: /status" "$request" || return 1
  if [ "$request" = test ]; then rm -f pending-test; fi
  if [ "$request" != digest ]; then rm -f pending-status; fi
}
if [ "$request" = status ] && [ "$1" != check ] && [ -s "$run/bot-versions.txt" ]; then
  send_report && deliver
  exit $?
fi
versions="Обновления · $(date '+%d.%m %H:%M')"
update() {
  key=$1; description=$2; notes_id=$3
  if [ -n "$description" ]; then
    versions="$versions
🟠 $description"
  fi
  [ "$(previous "$key")" != "$description" ] || return 0
  if [ -n "$description" ]; then
    extra=''
    if [ "$notes" = true ] && [ "$updates" = true ] && [ -n "$notes_id" ]; then
      if [ "$notes_id" = panel ]; then
        extra=$(jq -r '"\n\n"+((.notes // "")[:1100])+"\nhttps://github.com/"+.repo+"/releases/tag/v"+.latest' "$work/doc")
      else
        extra=$(get "release-notes&component=$notes_id" | jq -r 'select(.key) | "\n\n"+(.body[:1100] // "")+"\nhttps://github.com/"+(.key|split("/")|.[0:2]|join("/"))+"/releases/tag/"+.tag')
      fi
    fi
    [ "$updates" != true ] || [ ! -s owner ] || enqueue "Keenetic Control · доступно обновление
$description$extra" "$key" || exit 1
  fi
  remember "$key" "$description"
}
for id in keenetic zapret2 xkeen-ui mihomo xkeen zator config panel; do
  case "$id" in
    keenetic|panel) ;;
    config) [ -d /opt/zator ] || continue ;;
    *) grep -q "^$id " "$run/integrations" 2>/dev/null || continue ;;
  esac
  case "$id" in
    xkeen) doc=$(get xkeen-check); label=XKeen ;;
    zator) doc=$(get 'zator-check&refresh=1'); label=Zator ;;
    config) doc=$(get z2r-status); label='Конфиг Zapret2' ;;
    panel) doc=$(get release-status) || { failed="$failed Панель"; continue; }
           if [ -z "$(printf '%s' "$doc"|jq -r '.repo // empty')" ]; then
             versions="$versions
• Панель $(cat "$app/VERSION") · источник не задан"
             continue
           fi
           doc=$(post '{"action":"release-check"}'); label='Keenetic Control' ;;
    *) doc=$(get "component-check&component=$id&refresh=1")
       case "$id" in keenetic) label=KeeneticOS ;; zapret2) label=nfqws2 ;; xkeen-ui) label='XKeen UI' ;; mihomo) label=Mihomo ;; esac ;;
  esac
  printf '%s' "$doc" > "$work/doc"
  if [ ! -s "$work/doc" ] || ! jq -e '(.installed // .version // "")!="" and (.latest // "")!="" and (.error // "")==""' "$work/doc" >/dev/null; then failed="$failed $label"; continue; fi
  cur=$(jq -r '.installed // .version' "$work/doc")
  new=$(jq -r '.latest' "$work/doc")
  available=$(jq -r '.available==true' "$work/doc")
  note=$id
  case "$id" in
    keenetic) note=''
      if jq -e '.installedBuild!=.latestBuild' "$work/doc" >/dev/null; then
        available=true
        if [ "$cur" = "$new" ]; then cur=$(jq -r .installedBuild "$work/doc"); new=$(jq -r .latestBuild "$work/doc"); fi
        label='KeeneticOS (установка только через Keenetic)'
      fi ;;
    config) note='' ;;
    zator)
      web=''
      if jq -e '.webAvailable' "$work/doc" >/dev/null; then web="Z2R WebUI · $(jq -r .webInstalled "$work/doc") → $new"; fi
      if [ -z "$web" ]; then versions="$versions
✓ Z2R WebUI · $(jq -r .webInstalled "$work/doc")"; fi
      update webui "$web" zator ;;
    mihomo|zapret2|xkeen-ui)
      if [ "$cur" != "$new" ]; then
        case "$cur" in alpha-*) available=true ;;
          *) opkg compare-versions "${cur#v}" '<<' "${new#v}" >/dev/null 2>&1 && available=true ;;
        esac
      fi ;;
  esac
  msg=''
  [ "$available" != true ] || msg="$label · $cur → $new"
  if [ -z "$msg" ]; then versions="$versions
✓ $label · $cur"; fi
  update "$id" "$msg" "$note"
done
if post '{"action":"opkg-update"}' | jq -e '.ok' >/dev/null && opkg list-upgradable > "$work/upgrades"; then
  packages=$(sort "$work/upgrades" | awk -F' - ' 'NF==3 {print $1 " · " $2 " → " $3}')
  [ -z "$packages" ] || packages="Entware
$packages"
  if [ -z "$packages" ]; then versions="$versions
✓ Entware · обновлений нет"; fi
  update packages "$packages" ""
else failed="$failed Entware"; fi
if [ -n "$failed" ]; then
  versions="$versions
⚠️ Нет данных ·$failed"
  [ -n "$(previous errors)" ] || changed="$changed
⚠️ Не удалось получить данные:$failed"
  remember errors "Не удалось получить данные:$failed"
elif [ -n "$(previous errors)" ]; then
  changed="$changed
✅ Сбор данных восстановлен"
  remember errors ""
fi
if [ "$alerts" = true ] && [ "$alert_scope" != services ] && [ -n "$changed" ] && [ -s owner ]; then enqueue "Keenetic Control · $(date '+%d.%m %H:%M')$changed" sites || exit 1; fi
if ! cmp -s "$work/state" state.json; then cp "$work/state" state.tmp && mv state.tmp state.json; fi
printf '%s\n' "$versions" > "$run/bot-versions.tmp" && mv "$run/bot-versions.tmp" "$run/bot-versions.txt"
event_log "Проверка завершена${failed:+ · нет данных:$failed}"
if [ "$digest" = true ]; then request=digest; fi
send_report || exit 1
if [ "$digest" = true ]; then
  echo "$today" > "$run/digest-sent"
  if [ -n "$dns_text" ]; then echo "$stamp" > "$run/dns-sent"; fi
fi
jq -cn --argjson at "$now" --arg sites "$sites" --arg selected "$selected" --arg errors "$failed" '{at:$at,errors:$errors,sites:$sites,selected:$selected}' > "$run/bot-result.tmp" && mv "$run/bot-result.tmp" "$run/bot-result.json"
deliver
