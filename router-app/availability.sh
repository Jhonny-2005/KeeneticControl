#!/bin/sh
PATH=/opt/bin:/opt/sbin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH LC_ALL=C
umask 077
STATE=/opt/var/keenetic-monitor
RUN=/tmp/keenetic-monitor
CONFIG=$STATE/availability.json
mkdir -p "$STATE" "$RUN"
if [ "${1:-}" = --cron-result ]; then
  job=${2:-}; start=${3%%.*}; rc=${4:-}
  case "$job" in xkeen|zapret2) ;; *) exit 1 ;; esac
  case "$start" in ''|*[!0-9]*) exit 1 ;; esac
  case "$rc" in ''|*[!0-9]*) exit 1 ;; esac
  read -r up _ < /proc/uptime
  end=${up%%.*}
  duration=$((end - start))
  target="$STATE/cron-result-$job.json"
  trap 'rm -f "$target.tmp.$$"' EXIT
  jq -cn --arg job "$job" --argjson rc "$rc" --argjson duration "$duration" --argjson end "$(date +%s)" \
    '{job:$job,exitCode:$rc,duration:$duration,finishedAt:$end}' > "$target.tmp.$$" && mv -f "$target.tmp.$$" "$target"
  exit $?
fi
[ -s "$CONFIG" ] || exit 0
exec 8>"$RUN/service-check.lock"
flock -n 8 || exit 0
mkdir -p "$RUN/availability.lock" || exit 1
cp "$CONFIG" "$RUN/availability.lock/config" || exit 1
APP=/opt/share/keenetic-monitor
INIT=/opt/etc/init.d
lan=$(cat "$APP/LAN_IP") || exit 1
settings=$(jq -er 'select(.services|type=="array") |
  [(.autoRestart==true or .selectiveRestart==true),(.network==true),(.target // "-"),(.services|unique|join(",")),((.observeOnly//[])|join(",")),(.forceOptional==true)]|join("|")' "$RUN/availability.lock/config") || exit 1
IFS='|' read -r auto network target services observe force_optional <<EOF
$settings
EOF
now=$(date +%s)
mode=$1
events="$STATE/availability-events.jsonl"
work="$RUN/availability.lock"
db="$RUN/service-health.json"
[ -s "$db" ] || echo '[]' > "$db"
: > "$work/probes"
: > "$work/messages"
cleanup() {
  [ "$held" != yes ] || rmdir "$RUN/action.lock"
  rm -f "$work"/config "$work"/probes "$work"/messages "$work"/next "$work"/out "$work"/jobs "$work"/result
  rmdir "$work" 2>/dev/null
}
trap cleanup EXIT
# One socket inventory per pass. Local probes bypass all proxy variables.
sockets() { inventory=$(netstat -lntup 2>/dev/null | awk '$1=="tcp"||$1=="udp" {sub(/^.*:/,"",$4);sub(/^.*\//,"",$NF);printf "|%s:%s:%s||%s::%s|",$1,$4,$NF,$1,$NF}'); }
sockets
socket() {
  case "$2/$3" in
    */'.*') case "$inventory" in *"|$1:$2:"*) return 0;; esac ;;
    'any/'*) case "$inventory" in *"|$1::$3|"*) return 0;; esac ;;
    *) case "$inventory" in *"|$1:$2:$3|"*) return 0;; esac ;;
  esac
  return 1
}
bounded() {
  if [ "$1" = nc ] && [ "$3" = 445 ]; then
    "$@" <&7 > "$work/result" 2>/dev/null 8>&- &
  else
    "$@" </dev/null > "$work/result" 2>/dev/null 8>&- &
  fi
  task=$!
  (sleep "$limit" 8>&-; kill -TERM "$task" 2>/dev/null) </dev/null >/dev/null 2>&1 &
  timer=$!
  wait "$task" 2>/dev/null; code=$?
  kill "$timer" 2>/dev/null; wait "$timer" 2>/dev/null
  return "$code"
}
http() {
  code=$(curl -q -s --noproxy '*' -m 3 --connect-timeout 1 -o "$work/result" -w '%{http_code}' "http://$1")
  case "$code" in 2??|30[12378]|401|403) detail="HTTP $code";; *) detail="HTTP $code"; return 1;; esac
}
web() {
  if [ -z "$1" ] || [ "$1" = 0 ]; then detail='Порт ещё не обнаружен'; return 1; fi
  detail="TCP $1 · нет ожидаемого процесса"
  socket tcp "$1" "$2" || return 1
  http "$lan:$1/"
}
# Only aggregate lease statistics survive this pass. A quiet LAN is not a failure.
lease_stats() {
  [ -z "$leases" ] || return 0
  bounded ndmc -c 'show ip dhcp bindings' || return 1
  leases=$(awk '
    /Command::.*error/ {bad=1}
    $1=="lease:" {rows++}
    $1=="expires:" && $2=="infinity" {fixed++}
    $1=="expires:" && $2~/^[0-9]+$/ {numeric++;if ($2+0>0) {live++;if ($2+0>ttl) ttl=$2+0}}
    END{if(bad || rows!=fixed+numeric) exit 1; print live+0,fixed+0,ttl+0}' "$work/result") || return 1
}
dhcp_test() {
  detail='ndhcps · UDP 67'
  socket udp 67 ndhcps || return 1
  detail='DHCP · запрос таблицы аренд'
  lease_stats || return 1
  read -r live fixed ttl <<EOF
$leases
EOF
  last=0; seen=0
  [ ! -s "$RUN/lease-observation" ] || read -r last seen < "$RUN/lease-observation"
  expiry=$((now+ttl))
  if [ "$ttl" -gt 0 ] && [ "$last" -gt 0 ] && [ "$expiry" -gt $((last+15)) ]; then seen=$now; fi
  if [ "$ttl" -le 0 ]; then expiry=0; seen=0; fi
  echo "$expiry $seen" > "$RUN/lease-observation"
  detail="UDP 67 · активных аренд $live · бессрочных $fixed"
  if [ "$live" -eq 0 ]; then detail="$detail · нет данных о новой выдаче"
  elif [ "$seen" -gt 0 ] && [ "$seen" -le "$now" ]; then detail="$detail · обновление $(((now-seen)/60)) мин назад"; fi
}
# MS-SMB2 2.2.3. Only NEGOTIATE, no session setup, credentials or writes.
smb_request() {
  printf '\000\000\000\154\376SMB\100\000\000\000\000\000\000\000\000\000\001\000'
  head -c 48 /dev/zero
  printf '\044\000\004\000\001\000\000\000\000\000\000\000'
  head -c 16 /dev/urandom
  printf '\000\000\000\000\000\000\000\000\002\002\020\002\000\003\002\003'
  sleep 1
}
smb_test() {
  detail='SMB · нет ответа на согласование версии'
  smb_request | (exec 7<&0; bounded nc "$lan" 445 <&7)
  hex=$(hexdump -v -n 74 -e '1/1 "%02x"' "$work/result")
  [ "${#hex}" = 148 ] || return 1
  # Magic, header size, STATUS_SUCCESS, command, response size, dialect.
  case "$hex" in 00??????fe534d424000????000000000000*4100????????) ;; *) return 1;; esac
  case "$hex" in
    *0202) dialect=2.0.2;; *1002) dialect=2.1;; *0003) dialect=3.0;; *0203) dialect=3.0.2;; *) return 1;;
  esac
  detail="SMB $dialect · версия согласована"
}
vpn_test() {
  detail='OpenConnect · параметры локального сервера'
  oc=/var/run/ocserv/ocserv.conf
  [ -r "$oc" ] || return 1
  meta=$(awk -F= '/^(tcp-port|server-cert|listen-proxy-proto|listen-host|camouflage)[ =]/{
    gsub(/[ \t"]/, "", $1);gsub(/[ \t"]/, "", $2);a[$1]=$2}
    END{if(a["listen-host"]!="127.0.0.1")exit 1;print a["tcp-port"],a["server-cert"],(a["listen-proxy-proto"]=="true"),(a["camouflage"]=="true")}' "$oc") || return 1
  read -r port cert proxy masked <<EOF
$meta
EOF
  case "$port" in ''|*[!0-9]*) return 1;; esac
  socket tcp "$port" ocserv-main || return 1
  vhost=${cert##*/}; vhost=${vhost%.certs.pem}
  case "$vhost" in ''|*[!a-zA-Z0-9.-]*) return 1;; esac
  [ "$cert" = "/var/run/ocserv/certs/$vhost.certs.pem" ] && [ -f "$cert" ] || return 1
  set --
  [ "$proxy" != 1 ] || set -- --haproxy-protocol
  detail='OpenConnect · TLS или форма входа недоступны'
  # The configured URL is passed only through stdin. Never expose it to ps or logs.
  code=$(awk -v v="$vhost" -v p="$port" -v m="$masked" '
    /^camouflage_secret[ =]/{sub(/^[^=]*=[ ]*/,"");gsub(/"/,"");key=$0}
    END{if(m && key !~ /^[A-Za-z0-9_.=+%-]+$/)exit 1
    printf "url = \"https://%s:%s/%s\"\n",v,p,(m?"?"key:"")}' "$oc" |
    curl -qs -K - --proto '=https' --noproxy '*' -m 4 --connect-timeout 2 "$@" \
      --resolve "$vhost:$port:127.0.0.1" --cacert "$cert" \
      -H 'Content-Type: application/xml' -H 'X-Transcend-Version: 1' -H 'User-Agent: OpenConnect' \
      -d '<config-auth client="vpn" type="init"><version who="vpn">9.0</version><device-id>linux-64</device-id></config-auth>' \
      -o "$work/result" -w '%{http_code}') || return 1
  [ "$code" = 200 ] && grep -q '<config-auth' "$work/result" && grep -q '<form ' "$work/result" || return 1
  detail='OpenConnect · TLS и форма входа'
}
deep_test() {
  cache="$RUN/deep-$id"
  if [ "$mode" != --manual ] && [ -s "$cache" ] && read -r stamp saved < "$cache" &&
     [ "$now" -ge "$stamp" ] && [ $((now-stamp)) -lt 3600 ]; then
    detail="$saved · $(((now-stamp)/60)) мин назад"
    return 0
  fi
  rm -f "$cache"
  "$1" || return 1
  echo "$now $detail" > "$cache"
}
probe() {
  limit=3
  case "$id" in
    xkeen)
      detail='Mihomo · процесс'; pidof mihomo >/dev/null || return 1
      port=$(awk '/^external-controller:/ {gsub(/["\047]/,"",$2);n=split($2,a,":");print a[n];exit}' /opt/etc/mihomo/config.yaml)
      case "$port" in ''|*[!0-9]*) detail='Mihomo · только процесс'; return 0;; esac
      http "127.0.0.1:$port/version" || return 1
      [ "$code" != 401 ] || { detail='API защищён · HTTP 401'; return 0; }
      detail='Mihomo · API /version'; grep -q '"version"' "$work/result" ;;
    zapret2)
      detail='nfqws2 · процесс'; pids=$(pidof nfqws2) || return 1
      [ -r /proc/net/netfilter/nfnetlink_queue ] || return 0
      detail='nfqws2 · привязка очереди NFQUEUE'
      awk -v ids=" $pids " 'index(ids," "$2" "){ok=1} END{exit !ok}' /proc/net/netfilter/nfnetlink_queue ;;
    xkeen-ui) web "$detected_port" xkeen-ui ;;
    z2r-ui) web "$detected_port" uhttpd ;;
    entware-httpd) web "$detected_port" uhttpd ;;
    monitor)
      http '127.0.0.1:4173/cgi-bin/api.sh?action=health' || return 1
      detail='API панели · health'; grep -Eq '"ok":[ ]*true' "$work/result" ;;
    validator)
      detail='PID и команда валидатора'
      pid=$(cat /opt/var/run/z2r-strategy-validator.pid 2>/dev/null)
      case "$pid" in ''|*[!0-9]*) return 1;; esac
      tr '\000' '\n' < "/proc/$pid/cmdline" | grep -Fxq /opt/zator/lua/strategy-validator.sh ;;
    dns)
      detail='DNS · UDP и TCP 53'; socket udp 53 ndnproxy && socket tcp 53 ndnproxy || return 1
      command -v drill >/dev/null || return 0
      detail='DNS · A example.org'
      bounded drill @127.0.0.1 example.org A || return 1
      ms=$(awk '/rcode: NOERROR/ {ok=1} /ANSWER: [1-9]/ {answer=1} /Query time:/ && $4~/^[0-9]+$/ {ms=$4}
        END{if(!ok || !answer)exit 1;print ms}' "$work/result") || return 1
      if [ -n "$ms" ]; then detail="$detail · $ms мс"; fi ;;
    nginx) pidof nginx >/dev/null && http "$lan:80/" ;;
    ssh|ssh-os)
      port=$detected_port; [ "$id" = ssh ] || port=22
      detail="Dropbear · TCP $port"
      socket tcp "$port" dropbear || return 1
      last=0
      [ ! -s "$RUN/banner-$id" ] || read -r last < "$RUN/banner-$id"
      if [ "$mode" != --manual ] && [ "$now" -ge "$last" ] && [ $((now-last)) -lt 21600 ]; then return 0; fi
      detail="SSH · приветствие TCP $port"
      bounded nc "$lan" "$port" </dev/null
      if grep -q '^SSH-' "$work/result"; then echo "$now" > "$RUN/banner-$id"
      else rm -f "$RUN/banner-$id"; return 1; fi ;;
    smb) detail='tsmb-server · TCP 445'; pidof tsmb-server >/dev/null && socket tcp 445 '.*' && deep_test smb_test ;;
    dhcp) dhcp_test ;;
    dhcpc) detail='ndhcpc · UDP 68'; socket udp 68 ndhcpc ;;
    telnet) detail='telnetd · TCP 23'; socket tcp 23 telnetd ;;
    upnp) detail='miniupnpd · UDP 1900'; socket udp 1900 miniupnpd ;;
    mdns) detail='avahi-daemon · UDP 5353'; socket udp 5353 avahi-daemon ;;
    ndm)
      case ",$services," in
        *,dhcp,*) detail='ndm · ответ CLI'; lease_stats && return 0 ;;
      esac
      detail='ndm · запрос версии'; bounded ndmc -c 'show version' && grep -qi 'release' "$work/result" ;;
    vpn)
      detail='OpenConnect · локальный TCP'
      socket tcp any ocserv-main && deep_test vpn_test || return 1
      count=0
      for dev in /sys/class/net/oc[0-9]*; do
        [ -d "$dev" ] || continue
        read -r rx < "$dev/statistics/rx_bytes" && read -r tx < "$dev/statistics/tx_bytes" &&
          [ "$rx" -gt 0 ] && [ "$tx" -gt 0 ] && count=$((count+1))
      done
      if [ "$count" -gt 0 ]; then detail="$detail · двусторонний трафик на $count тунн."; fi
      return 0 ;;
    ttyd) web "$detected_port" ttyd ;;
    cron|ntce|wifi)
      case "$id" in cron) proc=crond;; ntce) proc=ntced;; wifi) proc=bndstrg;; esac
      detail="$proc · процесс"; pidof "$proc" >/dev/null ;;
    *) return 1 ;;
  esac
}
[ ! -x "$APP/discover.sh" ] || "$APP/discover.sh"
script_for() {
  script=; detected_port=
  if [ ! -s "$RUN/integrations" ]; then
    [ "$id" != monitor ] || script=S82keenetic-monitor
    return 0
  fi
  while read -r key name num; do
    if [ "$key" = "$id" ]; then script=$name; detected_port=$num; return 0; fi
  done < "$RUN/integrations"
  case "$id" in xkeen|zapret2|xkeen-ui|z2r-ui|cron|ssh|validator|entware-httpd|ttyd|monitor) script=missing ;; esac
}
paused() { [ -f "$RUN/watchdog-suspend-$id" ] || { [ -n "$script" ] && [ ! -x "$INIT/$script" ]; }; }
# Reuse the scheduled worker. Cache only feature flags, never the running configuration.
optional_inventory() {
  feature_time=0; vpn_server=unknown; traffic_engine=unknown
  if [ -s "$RUN/optional-v1" ]; then read -r feature_time vpn_server traffic_engine < "$RUN/optional-v1"; fi
  if [ "$mode" != --manual ] && [ "$feature_time" -gt 0 ] && [ "$now" -ge "$feature_time" ] && [ $((now-feature_time)) -lt 1800 ]; then return; fi
  info=$(ndmc -c 'show running-config' 2>/dev/null | awk '
    /^service / {seen=1}
    /^service (ocserv|openconnect)( |$)/ {vpn=1}
    /^service ntce( |$)/ {ntce=1}
    END{if(seen)print vpn+0,ntce+0}')
  if [ -n "$info" ]; then
    vpn_server=${info% *}; traffic_engine=${info#* }
    echo "$now $info" > "$RUN/optional-v1.tmp" && mv "$RUN/optional-v1.tmp" "$RUN/optional-v1"
  fi
}
vpn_links() {
  ndmc -c 'show interface' 2>/dev/null | awk '
    function add(){
      if(id~/^(Wireguard|OpenVPN|OpenConnect|SSTP|L2TP|PPTP|IPSec|IKEv2)[0-9]+$/ && state=="up" && !seen[id]++){
        total++; if(connected=="yes") good++; else failed=failed (failed?" ":"") id
      }
    }
    $1=="id:" {add();id=$2;connected=state="";if(id~/^Bridge[0-9]+$/)valid=1}
    $1=="state:" {state=$2}
    $1=="connected:" {connected=$2}
    END {add();if(valid || total)print total+0,good+0,substr(failed,1,128)}'
}
case ",$services," in *,vpn,*|*,ntce,*) optional_inventory ;; esac
for id in xkeen zapret2 xkeen-ui z2r-ui cron ssh validator entware-httpd ttyd monitor ndm dns dhcp dhcpc nginx smb vpn ssh-os telnet upnp mdns ntce wifi; do
  case ",$services," in *",$id,"*) ;; *) continue;; esac
  script_for
  detail='Проверка приостановлена'
  if paused; then status=paused
  elif [ "$id" = vpn ] && [ "$force_optional" != true ]; then
    links=$(vpn_links)
    read -r total good inactive <<EOF
$links
EOF
    status=up; detail=''
    if [ "$vpn_server" = 1 ] || socket tcp any ocserv-main; then
      probe || status=down
    elif [ "$vpn_server" = unknown ] && [ -z "$total" ]; then
      status=paused; detail='Нет данных о конфигурации VPN'
    elif [ -z "$total" ]; then
      status=paused; detail='Интерфейсы VPN недоступны'
    elif [ "$total" -eq 0 ]; then
      status=paused; detail='VPN не включён · автоопределение'
    fi
    if [ "${total:-0}" -gt 0 ]; then
      detail="${detail:+$detail · }Туннели $good/$total${inactive:+ · нет связи: $inactive}"
      if [ "$good" -ne "$total" ]; then status=down; fi
    fi
  elif [ "$id" = ntce ] && [ "$force_optional" != true ] && [ "$traffic_engine" = 0 ] && ! pidof ntced >/dev/null 2>&1; then
    status=paused; detail='Анализ трафика не включён · автоопределение'
  elif probe; then status=up
  else status=down; fi
  case "$id:$status" in vpn:down|smb:down) rm -f "$RUN/deep-$id";; esac
  printf '%s\t%s\t%s\n' "$id" "$status" "$detail" >> "$work/probes"
done
# Additional services are opt-in, process-only, never automatic restart targets.
case "$services" in *entware-S*)
  if [ -r "$RUN/candidates.tsv" ]; then
    awk -F '\t' -v selected=",$services," '
      index(selected,",entware-" $1 ",") && $1~/^S[0-9][0-9][a-zA-Z0-9_.-]+$/ {
        count[$1]++; active[$1]=($2=="S"); name[$1]=($3=="-"?substr($1,4):$3)
      }
      END {for(file in count) if(name[file]~/^[a-zA-Z0-9_][a-zA-Z0-9_.+-]*$/)
        print file,name[file],(active[file] && count[file]==1?1:0)}' "$RUN/candidates.tsv" |
    while read -r init_name daemon active; do
      status=paused
      if [ "$active" = 1 ] && [ -x "$INIT/$init_name" ] && [ ! -L "$INIT/$init_name" ]; then
        status=down
        for pid in $(pidof "$daemon" 2>/dev/null); do
          case "$(readlink "/proc/$pid/exe")" in /opt/*) status=up; break;; esac
        done
      fi
      printf 'entware-%s\t%s\tПроцесс %s · без автоперезапуска\n' "$init_name" "$status" "$daemon" >> "$work/probes"
    done
  fi ;;
esac
jq -c --argjson now "$now" --rawfile tests "$work/probes" '
  INDEX(.[];.service) as $old |
  [$tests|split("\n")[]|select(length>0)|split("\t") as [$id,$status,$detail] |
    ($old[$id] // {}) |
    .previous=(.status // "") | .started=(.downSince//0) | .service=$id | .detail=$detail | .status=$status |
    .failures=(if $status!="down" then 0 elif .previous!="down" or $now<(.checkedAt//0) or $now-(.checkedAt//0)>900 then 1
               elif $now-(.countedAt//0)>=120 then .failures+1 else .failures end) |
    .countedAt=(if .failures==1 and (.previous!="down" or $now<(.checkedAt//0) or $now-(.checkedAt//0)>900) or $now-(.countedAt//0)>=120 then $now else .countedAt end) |
    .checkedAt=$now |
    .lastSuccess=(if $status=="up" then $now else (.lastSuccess//0) end) |
    .downSince=(if $status!="down" then 0 elif .previous=="down" and .started>0 and .started<=$now then .started else $now end) |
    .change=(if $status!="down" and .incident then $status elif .failures>=2 and (.incident|not) then "down" else "" end) |
    .incident=($status=="down" and (.incident==true or .failures>=2)) |
    .blocked=(if $status=="up" then 0 else (.blocked//0) end) |
    .tries=[.tries[]? | select($now-.<3600) | if .>$now then $now else . end] |
    .lastRestart=([(.lastRestart//0),$now]|min) |
    .restartTotal=(.restartTotal//0)]' "$db" > "$work/next" || exit 1
mv -f "$work/next" "$db" || exit 1
if grep -q '"change":"[dup]' "$db"; then
  jq -c '.[]|select(.change!="")|{type:"service",service,status:.change,time:.checkedAt,detail,since:(if .change=="down" then .downSince else .started end)}' "$db" >> "$events"
  jq -r '.[]|select(.change!="")|[.service,.change,.detail]|@tsv' "$db" > "$work/jobs"
else : > "$work/jobs"; fi
label() {
  case "$id" in
    xkeen) name=Mihomo;; zapret2) name=Zapret2;; z2r-ui) name=Z2R;; xkeen-ui) name='XKeen UI';;
    monitor) name='Keenetic Control';; ndm) name=KeeneticOS;; ssh-os) name='SSH KeeneticOS';;
    ssh) name='SSH Entware';; smb) name=SMB;; dhcp) name=DHCP;; vpn) name=VPN;; wifi) name='Band Steering';; *) name=$id;;
  esac
}
while read -r id change detail; do
  label
  case "$change" in down) mark='⚠️ Сбой';; paused) mark='⏸ Наблюдение приостановлено';; *) mark='✅ Восстановлено';; esac
  printf '%s · %s · %s\n' "$mark" "$name" "$detail" >> "$work/messages"
done < "$work/jobs"
if [ "$auto" = true ] && [ "$1" != --manual ] && grep -q '"incident":true' "$db" && [ ! -d "$RUN/release.lock" ]; then
  jq -r --argjson now "$now" '.[]|select(.incident and .failures>=2 and .blocked<3 and (.tries|length)<3 and $now-(.lastRestart//0)>=900)|[.service,.blocked,.downSince]|@tsv' "$db" > "$work/jobs"
  while read -r id attempts since; do
    case ",$observe," in *",$id,"*) continue;; esac
    case "$id" in xkeen|zapret2|xkeen-ui|z2r-ui|monitor) ;; *) continue;; esac
    script_for
    paused && continue
    case "$id:$detected_port" in xkeen-ui:0|z2r-ui:0|xkeen-ui:|z2r-ui:) continue;; esac
    case "$script" in S[0-9][0-9]?*) ;; *) continue;; esac
    case "$script" in *[!A-Za-z0-9_.+-]*) continue;; esac
    [ -x "$INIT/$script" ] && [ -f "$INIT/$script" ] && [ ! -L "$INIT/$script" ] || continue
    grep -Eq "^[[:space:]]*ENABLED=[\"']?no([\"']|[[:space:]]|$)" "$INIT/$script"
    [ "$?" -eq 1 ] || continue
    mkdir "$RUN/action.lock" 2>/dev/null || break
    held=yes
    sockets
    action=start
    case "$id" in
      xkeen) pidof mihomo >/dev/null && action=skip ;;
      zapret2) pidof nfqws2 >/dev/null && action=skip ;;
      monitor) socket tcp 4173 '.*' && action=skip ;;
      z2r-ui) socket tcp "$detected_port" '.*' && action=skip ;;
      xkeen-ui) if socket tcp "$detected_port" '.*' && ! socket tcp "$detected_port" xkeen-ui; then action=skip
                elif pidof xkeen-ui >/dev/null; then action=restart; fi ;;
    esac
    if [ "$action" != skip ] && ! paused && ! probe && [ ! -d "$RUN/release.lock" ] && cmp -s "$CONFIG" "$work/config"; then
      # Commit the attempt first, including if the worker is interrupted.
      if ! jq -c --arg id "$id" --argjson now "$now" '
        map(if .service==$id then .lastRestart=$now | .tries+=[$now] | .restartTotal+=1 |
          .blocked+=1 | .restartResult="pending" else . end)' "$db" > "$work/next" ||
        ! mv -f "$work/next" "$db"; then exit 1; fi
      limit=45
      bounded "$INIT/$script" "$action" </dev/null
      rc=$?
      sleep 3
      sockets
      result=error
      if probe; then result=up; fi
      jq -c --arg id "$id" --arg result "$result" --arg detail "$detail" --argjson code "$rc" --argjson now "$now" '
        map(if .service==$id then .restartResult=$result | .restartCode=$code | .detail=$detail | .change="" |
          if $result=="up" then .status="up"|.incident=false|.blocked=0|.failures=0|.lastSuccess=$now|.downSince=0 else . end
        else . end)' "$db" > "$work/next" && mv -f "$work/next" "$db" || exit 1
      label
      if [ "$result" = up ]; then msg='✅ Восстановлено автоматически'; elif [ "$attempts" -ge 2 ]; then msg='⛔ Три попытки не помогли. Восстановление на паузе до успешной проверки'
      else msg="⚠️ Проверка после запуска не пройдена · попытка $((attempts+1))/3"; fi
      printf '%s · %s\n' "$msg" "$name" >> "$work/messages"
      # Fixed allow-listed IDs, result enum and numeric fields only.
      printf '{"type":"restart","service":"%s","result":"%s","time":%s,"since":%s,"code":%s,"attempt":%s}\n' "$id" "$result" "$now" "$since" "$rc" "$((attempts+1))" >> "$events"
    fi
    rmdir "$RUN/action.lock"; held=no
  done < "$work/jobs"
fi
if [ "$network" = true ]; then
  gateway=$(ip route show default 2>/dev/null | awk '/^default via / {print $3; exit}')
  [ "$target" != "-" ] || target=
  [ "$gateway" != "$target" ] || gateway=''
  for kind in gateway target; do
    if [ "$kind" = gateway ]; then address=$gateway; label='Шлюз'; else address=$target; label='Контрольный адрес'; fi
    [ -n "$address" ] || continue
    output=$(ping -c 1 -W 2 "$address" 2>&1); rc=$?
    ms=$(printf '%s\n' "$output" | awk 'match($0,/time[=<][0-9.]+/) {print substr($0,RSTART+5,RLENGTH-5); exit}')
    case "$ms" in ''|*[!0-9.]*) ms='' ;; esac
    jq -cn --arg address "$address" --arg ms "$ms" --argjson ok "$([ "$rc" -eq 0 ] && echo true || echo false)" --argjson time "$now" '{type:"network",address:$address,ok:$ok,ms:(if $ms=="" then null else ($ms|tonumber) end),time:$time}' >> "$events"
    # Reuse the scheduled ping. Manual checks cannot open or resolve incidents.
    [ "$mode" != --manual ] || continue
    file="$RUN/ping-$kind"
    previous='' stamp=0 misses=0
    if [ -s "$file" ]; then read -r previous stamp misses < "$file" || stamp=0; fi
    case "$stamp" in ''|*[!0-9]*) stamp=0 ;; esac
    if [ "$previous" != "$address" ] || [ "$now" -lt "$stamp" ] || [ $((now-stamp)) -gt 720 ]; then
      misses=0
    elif [ $((now-stamp)) -lt 240 ]; then continue
    fi
    case "$misses" in 1|2) ;; *) misses=0 ;; esac
    if [ "$rc" = 0 ]; then
      if [ "$misses" = 2 ]; then printf '✅ %s %s · ответ на ping восстановлен\n' "$label" "$address" >> "$work/messages"; fi
      misses=0
    elif [ "$misses" = 1 ]; then
      printf '⚠️ %s %s · два пропуска ping подряд. Проверьте маршрут и доступность ICMP.\n' "$label" "$address" >> "$work/messages"
      misses=2
    elif [ "$misses" = 0 ]; then misses=1; fi
    printf '%s %s %s\n' "$address" "$now" "$misses" > "$file"
  done
fi
if [ -s "$work/messages" ]; then
  "$APP/telegram.sh" incident 8>&- < "$work/messages" || :
fi
if [ -s "$events" ] && [ "$(wc -l < "$events")" -gt 2016 ]; then tail -n 2016 "$events" > "$events.tmp.$$" && mv -f "$events.tmp.$$" "$events"; fi
