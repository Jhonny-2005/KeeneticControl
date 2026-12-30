#!/bin/sh

PATH=/opt/bin:/opt/sbin:/opt/usr/bin:/usr/sbin:/usr/bin:/sbin:/bin
LC_ALL=C
export PATH LC_ALL
umask 077
APP_DIR=/opt/share/keenetic-monitor
LAN_IP=192.168.1.1
if [ -r "$APP_DIR/LAN_IP" ]; then IFS= read -r LAN_IP < "$APP_DIR/LAN_IP"; fi
REMOTE_HOST=
if [ -r "$APP_DIR/REMOTE_HOST" ]; then IFS= read -r REMOTE_HOST < "$APP_DIR/REMOTE_HOST"; fi
REMOTE_HOST=$(printf '%s' "$REMOTE_HOST" | tr '[:upper:]' '[:lower:]')
STATE_DIR=/tmp/keenetic-monitor
mkdir -p "$STATE_DIR"
CATALOG_DIR=/opt/var/keenetic-monitor
CATALOG_DATA=$CATALOG_DIR/packages.tsv
CATALOG_LOCK=$STATE_DIR/catalog.lock
PACKAGE_CACHE=$STATE_DIR/entware-state.json
SNAPSHOT_CACHE=$STATE_DIR/snapshot-v2.json
SNAPSHOT_LOCK=$STATE_DIR/snapshot.lock
SNAPSHOT_TTL=15
RUNTIME_LOG=/tmp/keenetic-monitor/uhttpd.log
ACTION_LOG=$STATE_DIR/actions.jsonl
METRICS_HISTORY=$STATE_DIR/metrics-history.jsonl
ZATOR_CHECK_CACHE=$STATE_DIR/zator-check.json
LOGS_CACHE=$STATE_DIR/logs-v4.json

limit_runtime_log() {
  [ -f "$RUNTIME_LOG" ] || return 0
  runtime_log_size=$(wc -c < "$RUNTIME_LOG" 2>/dev/null | tr -d '[:space:]')
  case "$runtime_log_size" in ''|*[!0-9]*) return 0 ;; esac
  [ "$runtime_log_size" -le 262144 ] || : > "$RUNTIME_LOG"
}

audit_action() {
  audit_entry=$(/opt/bin/jq -cn --arg time "$(date '+%Y-%m-%d %H:%M:%S %z')" --arg action "$1" --arg target "$2" --arg result "$3" \
    '{time:$time,action:$action,target:$target,result:$result}') || return 0
  printf '%s\n' "$audit_entry" >> "$ACTION_LOG"
  audit_size=$(wc -c < "$ACTION_LOG" 2>/dev/null | tr -d '[:space:]')
  case "$audit_size" in ''|*[!0-9]*) return 0 ;; esac
  if [ "$audit_size" -gt 131072 ]; then
    tail -n 300 "$ACTION_LOG" > "$ACTION_LOG.tmp.$$" && mv -f "$ACTION_LOG.tmp.$$" "$ACTION_LOG"
  fi
}

audit_json() {
  if [ -s "$ACTION_LOG" ]; then tail -n 200 "$ACTION_LOG" | /opt/bin/jq -s 'reverse'; else printf '[]'; fi
}

reply() {
  printf 'Status: %s\r\n' "${1:-200 OK}"
  printf 'Content-Type: application/json; charset=utf-8\r\n'
  printf 'Cache-Control: no-store\r\n'
  printf 'X-Content-Type-Options: nosniff\r\n'
  printf 'Referrer-Policy: no-referrer\r\n\r\n'
  printf '%s\n' "$2"
}

fail() {
  reply "${2:-400 Bad Request}" "$(/opt/bin/jq -cn --arg error "$1" '{ok:false,error:$error}')"
  exit 0
}

action_reply() {
  result=$(/opt/bin/jq -cn "$@") || fail 'Не удалось сформировать ответ операции.' '500 Internal Server Error'
  rm -f "$SNAPSHOT_CACHE"
  reply '200 OK' "$result"
}

json_from_lines() {
  /opt/bin/jq -Rn "$@"
}

package_json() {
  (set -o pipefail
    opkg list-installed 2>/dev/null | json_from_lines '
      [inputs | split(" - ") | select(length >= 2) |
        {name:.[0],version:(if .[1]=="(null)" then "" else .[1] end)}]'
  )
}

package_state() {
  package_signature="$(catalog_signature)$(stat_signature /opt/lib/opkg/status)"
  [ -n "$package_signature" ] || return 1
  if [ -s "$PACKAGE_CACHE" ] &&
    /opt/bin/jq -e --arg signature "$package_signature" '.signature == $signature' "$PACKAGE_CACHE" >/dev/null 2>&1; then
    cat "$PACKAGE_CACHE"
    return
  fi

  package_installed=$(package_json) || return 1
  package_check_ok=false
  if package_upgrade_lines=$(opkg list-upgradable 2>/dev/null); then package_check_ok=true; fi
  package_result=$(printf '%s\n' "$package_upgrade_lines" | json_from_lines \
    --arg signature "$package_signature" --argjson packages "$package_installed" --argjson checked "$package_check_ok" '
      {signature:$signature,packages:$packages,upgradeCheckOk:$checked,upgrades:
        (if $checked then [inputs | split(" - ") | select(length == 3) | {name:.[0],installed:.[1],available:.[2]}] else [] end)}'
  ) || return 1
  if [ "$package_check_ok" = true ] && [ ! -d "$STATE_DIR/action.lock" ] &&
    [ "$package_signature" = "$(catalog_signature)$(stat_signature /opt/lib/opkg/status)" ]; then
    printf '%s\n' "$package_result" > "$PACKAGE_CACHE.$$" && mv -f "$PACKAGE_CACHE.$$" "$PACKAGE_CACHE"
    rm -f "$PACKAGE_CACHE.$$"
  fi
  printf '%s\n' "$package_result"
}

installed_dependents() {
  dependent_target=$1
  [ -r /opt/lib/opkg/status ] || return 1
  awk -v target="$dependent_target" '
    function check_deps(list, count, items, alternatives, i, j, dep) {
      count=split(list,items,",")
      for (i=1;i<=count;i++) {
        split(items[i],alternatives,"|")
        for (j in alternatives) {
          dep=alternatives[j]
          gsub(/^[ \t]+|[ \t]+$/, "", dep)
          sub(/[ \t]*\(.*/, "", dep)
          if (dep==target) found=1
        }
      }
    }
    $1=="Package:" {if (name!="" && found && name!=target) print name; name=$2; found=0; in_deps=0; next}
    $1=="Depends:" || $1=="Pre-Depends:" || $1=="Recommends:" {rest=$0; sub(/^[^:]+:[ \t]*/,"",rest); check_deps(rest); in_deps=1; next}
    in_deps && /^[ \t]/ {check_deps($0); next}
    {in_deps=0}
    END {if (name!="" && found && name!=target) print name}
  ' /opt/lib/opkg/status 2>/dev/null | sort -u
}

stat_signature() {
  stat -t "$@" 2>/dev/null | /opt/bin/awk 'NF >= 14 {printf "%s:%s:%s:%s:%s;", $1,$2,$8,$13,$14}'
}

catalog_signature() {
  stat_signature /opt/var/opkg-lists/*
}

catalog_cache_valid() {
  [ -s "$CATALOG_DATA" ] || return 1
  IFS="$(printf '\t')" read -r stored_signature catalog_built_at catalog_count < "$CATALOG_DATA" || return 1
  current_signature=$(catalog_signature)
  [ -n "$current_signature" ] && [ "catalog-v2:$current_signature" = "$stored_signature" ]
}

catalog_build() {
  mkdir -p "$CATALOG_DIR" || return 1
  catalog_signature_before=$(catalog_signature)
  [ -n "$catalog_signature_before" ] || return 1
  catalog_tmp="$CATALOG_DATA.rows.$$"
  catalog_ready="$CATALOG_DATA.ready.$$"
  : > "$catalog_tmp" || return 1
  for catalog_file in /opt/var/opkg-lists/*; do
    [ -f "$catalog_file" ] || continue
    (set -o pipefail
    gzip -dc "$catalog_file" 2>/dev/null | /opt/bin/awk -v feed="${catalog_file##*/}" '
      BEGIN { RS=""; FS="\n" }
      {
        name=""; version=""; section="other"; description=""
        for (i=1; i<=NF; i++) {
          if ($i ~ /^Package: /) name=substr($i,10)
          else if ($i ~ /^Version: /) version=substr($i,10)
          else if ($i ~ /^Section: /) section=substr($i,10)
          else if ($i ~ /^Description: /) description=substr($i,14)
          else if (description != "" && $i ~ /^ /) description=description " " substr($i,2)
        }
        if (name !~ /^[A-Za-z0-9][A-Za-z0-9+_.-]*$/ || version == "") next
        gsub(/[\t\r\n]+/, " ", description)
        gsub(/[[:space:]]+/, " ", description)
        printf "%s\t%s\t%s\t%s\t%s\n", name,version,section,description,feed
      }' >> "$catalog_tmp"
    ) || { rm -f "$catalog_tmp"; return 1; }
  done
  catalog_count=$(/opt/bin/awk -F '\t' '!seen[$1]++ {count++} END {print count+0}' "$catalog_tmp")
  case "$catalog_count" in ''|*[!0-9]*) rm -f "$catalog_tmp"; return 1 ;; esac
  [ "$catalog_count" -gt 0 ] || { rm -f "$catalog_tmp"; return 1; }
  catalog_signature_now=$(catalog_signature)
  [ "$catalog_signature_now" = "$catalog_signature_before" ] || { rm -f "$catalog_tmp"; return 1; }
  catalog_built_at=$(date +%s)
  if (printf 'catalog-v2:%s\t%s\t%s\n' "$catalog_signature_now" "$catalog_built_at" "$catalog_count" &&
      sort -t "$(printf '\t')" -k1,1 "$catalog_tmp"
     ) > "$catalog_ready" && mv -f "$catalog_ready" "$CATALOG_DATA"; then
    rm -f "$catalog_tmp"
    return 0
  fi
  rm -f "$catalog_tmp" "$catalog_ready"
  return 1
}

catalog_ensure() {
  catalog_cache_valid && return 0
  if mkdir "$CATALOG_LOCK" 2>/dev/null; then
    printf '%s\n' "$$" > "$CATALOG_LOCK/pid"
    if ! catalog_cache_valid; then catalog_build; catalog_result=$?; else catalog_result=0; fi
    rm -f "$CATALOG_LOCK/pid"
    rmdir "$CATALOG_LOCK" 2>/dev/null
    return "$catalog_result"
  fi
  catalog_wait=0
  while [ "$catalog_wait" -lt 15 ]; do
    if catalog_cache_valid; then return 0; fi
    catalog_pid=$(cat "$CATALOG_LOCK/pid" 2>/dev/null)
    case "$catalog_pid" in ''|*[!0-9]*) catalog_pid= ;; esac
    if [ -n "$catalog_pid" ] && ! kill -0 "$catalog_pid" 2>/dev/null; then
      rm -f "$CATALOG_LOCK/pid"
      rmdir "$CATALOG_LOCK" 2>/dev/null
      catalog_ensure
      return $?
    fi
    sleep 1
    catalog_wait=$((catalog_wait + 1))
  done
  return 1
}

catalog_search_json() {
  catalog_query=$1
  catalog_category=$2
  catalog_page=$3
  catalog_cache_valid || return 1
  catalog_state=$(package_state) || return 1
  export KEENETIC_CATALOG_QUERY="$catalog_query"
  /opt/bin/awk -F '\t' -v category="$catalog_category" -v page="$catalog_page" '
    BEGIN { q=tolower(ENVIRON["KEENETIC_CATALOG_QUERY"]); popular="|curl|git|htop|iperf3|mc|nano|nmap|tcpdump|tmux|"; offset=(page-1)*24 }
    NR == 1 { printf "__CATALOG_HEADER__\t%s\t%s\n", $2, $3; next }
    {
      name=$1
      if (category != "popular" && category != "all" && $3 != category) next
      if (q == "" && category == "popular") { if (index(popular, "|" name "|") == 0) next }
      else if (q != "" && index(tolower(name " " $4), q) == 0) next
      if (name == last_match) next
      last_match=name
      if (++total > offset && total <= offset+24) print $0
    }
    END { printf "__CATALOG_TOTAL__\t%d\n", total+0 }
  ' "$CATALOG_DATA" | /opt/bin/jq -Rn --arg query "$catalog_query" --arg category "$catalog_category" \
    --argjson page "$catalog_page" --argjson state "$catalog_state" '
    [inputs | split("\t")] as $rows
    | ($rows[0] // error("Missing catalog header")) as $header
    | ($rows[-1][1] | tonumber) as $total
    | ($state.packages | map({key:.name,value:.version}) | from_entries) as $installed
    | ($state.upgrades | map({key:.name,value:.available}) | from_entries) as $upgrades
    | {query:$query,category:$category,total:$total,page:$page,pageSize:24,
       catalogPackageCount:($header[2]|tonumber),catalogUpdatedAt:($header[1]|tonumber),
       truncated:($total > $page*24),
       items:[$rows[1:-1][] | .[0] as $name |
         {name:$name,version:.[1],section:.[2],description:.[3],feed:.[4],
          installedVersion:$installed[$name],installed:($installed|has($name)),
          availableVersion:$upgrades[$name],updateAvailable:($upgrades|has($name))}]}'
}

catalog_version() {
  wanted_package=$1
  catalog_ensure || return 1
  /opt/bin/awk -F '\t' -v wanted="$wanted_package" 'NR>1 && $1==wanted {print $2; found=1; exit} END {if (!found) exit 1}' "$CATALOG_DATA"
}

process_json() {
  sample_file=$STATE_DIR/process-sample.tsv
  sample_next="$sample_file.$$"
  if (
    set -o pipefail
    printf '%s\n' /proc/[0-9]*/stat | /opt/bin/awk \
      -v previous="$sample_file" -v next_sample="$sample_next" '
      BEGIN {
        if ((getline cpu < "/proc/stat") <= 0) exit 1
        close("/proc/stat")
        split(cpu, counters, /[[:space:]]+/)
        # guest and guest_nice are already included in user and nice.
        for (i=2; i<=9; i++) total += counters[i]
        if ((getline uptime < "/proc/uptime") <= 0) exit 1
        close("/proc/uptime")
        split(uptime, clocks, " ")
        seconds=clocks[1]+0
        if ((getline prior < previous) > 0) {
          split(prior, sample, " ")
          elapsed=seconds-sample[2]
          if (elapsed>0 && elapsed<=120 && total>sample[1]) {
            ticks_available=total-sample[1]
            while ((getline prior < previous)>0) {
              split(prior, sample, " ")
              old_start[sample[1]]=sample[2]
              old_ticks[sample[1]]=sample[3]
            }
          }
        }
        close(previous)
        printf "%.0f %.2f\n", total, seconds > next_sample
        for (i=1; i<=2; i++) {
          passwd=(i==1 ? "/etc/passwd" : "/opt/etc/passwd")
          while ((getline record < passwd)>0) {
            if (split(record, account, ":")>=3 && !(account[3] in users)) users[account[3]]=account[1]
          }
          close(passwd)
        }
        while ((getline record < "/proc/meminfo")>0) {
          if (record ~ /^MemTotal:/) { split(record, memory, " "); mem_total=memory[2]; break }
        }
        close("/proc/meminfo")
      }
      {
        # A process can exit after the shell expands the list of paths.
        stat_file=$0
        if ((getline stat_line < stat_file)<=0) { close(stat_file); next }
        close(stat_file)
        # Everything after the final closing parenthesis has fixed fields.
        details=stat_line
        if (!sub(/^.*\) /, "", details)) next
        if (split(details, fields, " ")<22) next
        pid=stat_file; sub(/^\/proc\//,"",pid); sub(/\/stat$/,"",pid)
        start=fields[20]
        ticks=fields[12]+fields[13]
        name=substr(stat_line, length(pid)+3, length(stat_line)-length(details)-length(pid)-4)
        gsub(/[[:cntrl:]]/, " ", name)
        rss=0; uid=""
        status="/proc/" pid "/status"
        while ((getline record < status)>0) {
          if (record ~ /^Uid:/) { split(record, value, " "); uid=value[3] }
          if (record ~ /^VmRSS:/) { split(record, value, " "); rss=value[2]+0; break }
        }
        close(status)
        if (uid=="") next
        user=(uid in users ? users[uid] : uid)
        path=""
        cmdline="/proc/" pid "/cmdline"
        getline path < cmdline
        close(cmdline)
        entware=(path ~ /^\/opt\// || name ~ /^(mihomo|xkeen-ui|nfqws2|uhttpd)$/)
        percent="null"
        if (ticks_available>0 && pid in old_start && old_start[pid]==start && ticks>=old_ticks[pid]) {
          percent=sprintf("%.2f",100*(ticks-old_ticks[pid])/ticks_available)
        }
        printf "%s %s %.0f\n", pid, start, ticks > next_sample
        printf "%s\t%s\t%s\t%.0f\t%.2f\t%s\t%s\t%s\t%s\n", pid,user,fields[1],rss,(mem_total>0 ? 100*rss/mem_total : 0),percent,name,entware,start
      }
    ' |
      json_from_lines '[inputs | split("\t") | {
        pid:(.[0]|tonumber),user:.[1],state:.[2],rssKb:(.[3]|tonumber),memoryPercent:(.[4]|tonumber),
        cpuPercent:(if .[5]=="null" then null else (.[5]|tonumber) end),
        name:.[6],start:.[8],entware:(.[7]=="1")
      }] | if length==0 then error("No processes sampled") else . end'
  ); then
    mv -f "$sample_next" "$sample_file" 2>/dev/null || rm -f "$sample_next"
    return 0
  fi
  rm -f "$sample_next"
  return 1
}

listener_json() {
  netstat -lntup 2>/dev/null | /opt/bin/awk '
    ($1 ~ /^tcp/ && $6 == "LISTEN") || $1 ~ /^udp/ {
      endpoint=$4; port=endpoint; sub(/^.*:/, "", port)
      address=endpoint; sub(/:[^:]*$/, "", address)
      protocol=(substr($1,1,3) == "tcp" ? "TCP" : "UDP")
      owner=($1 ~ /^tcp/ ? $7 : $6)
      pid=owner; sub(/\/.*/, "", pid)
      if (owner !~ /^[0-9]+\//) pid=""
      sub(/^[0-9]+\//, "", owner)
      if (owner == "-" || owner == "") owner="—"
      printf "%s\t%s\t%s\t%s\t%s\n", protocol,address,port,owner,pid
    }' | json_from_lines '[inputs | split("\t") | {protocol:.[0],address:.[1],port:(.[2]|tonumber),process:.[3],pid:(try (.[4]|tonumber) catch null)}]'
}

feed_json() {
  set --
  for conf in /opt/etc/opkg.conf /opt/etc/opkg/*.conf; do [ ! -r "$conf" ] || set -- "$@" "$conf"; done
  [ "$#" -gt 0 ] || { printf '[]'; return; }
  /opt/bin/awk '($1=="src/gz" || $1=="src") && NF>=3 {printf "%s\t%s\n",$2,$3}' "$@" | json_from_lines '[inputs | split("\t") | {name:.[0],url:.[1],community:((.[0] + .[1])|contains("magitrickle"))}] | unique_by(.name)'
}

index_json() {
  stat -t /opt/var/opkg-lists/* 2>/dev/null | /opt/bin/awk '
    $4 ~ /^8/ && $2>0 && $13 ~ /^[0-9]+$/ {
      name=$1; sub(/^.*\//,"",name); printf "%s\t%s\n",name,$13
    }' | json_from_lines --argjson now "$1" '
      [inputs | split("\t") | (.[1]|tonumber) as $modified |
        {name:.[0],modifiedAt:$modified,ageSeconds:([$now-$modified,0]|max)}]'
}

app_log_lines() {
  app_log_file=$1 app_log_source=$2 app_log_bytes=$3
  [ -r "$app_log_file" ] || return 0
  tail -c "$app_log_bytes" "$app_log_file" 2>/dev/null | tail -n 50 | /opt/bin/awk -v source="$app_log_source" '
    {
      line=$0; gsub(/\033\[[0-9;?]*[[:alpha:]]/, "", line); gsub(/[\t\r]/, " ", line)
      if (!length(line)) next
      lower=tolower(line); level="I"; time="—"
      if (lower ~ /(^|[^a-z])(panic|fatal|error|failed|failure|exception|oom|not found|not installed|cannot|permission denied|syntax error|bad interpreter)([^a-z]|$)/) level="E"
      else if (lower ~ /(^|[^a-z])(warn|warning|timeout|retry|deprecated)([^a-z]|$)/) level="W"
      if (match(line,/time="[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[^"]+Z"/)) {
        stamp=substr(line,RSTART+6,RLENGTH-7); time=substr(stamp,1,19) "Z"
      }
      else if (substr(line,1,4) ~ /^[0-9][0-9][0-9][0-9]$/) time=substr(line,1,19)
      else if (substr(line,1,1)=="[") { prefix=line; sub(/\].*/,"",prefix); if (prefix ~ /^\[[[:space:]]*[0-9]+([.][0-9]+)?$/) time=prefix }
      gsub(/\?[^[:space:]"]+/, "?…", line)
      if (length(line)>600) line=substr(line,1,600) "…"
      line_source=source
      if (source=="XKeen UI" && lower ~ /mihomo/) line_source="Mihomo"
      printf "%s\t%s\t%s\t%s\n",level,time,line_source,line
    }'
}

log_source_for_file() {
  case "$1" in
    /opt/var/log/xray/*) printf 'XRay\n' ;;
    /opt/var/log/mihomo/*) printf 'Mihomo\n' ;;
    /opt/var/log/nginx/*|/opt/var/log/nginx*.log) printf 'Nginx\n' ;;
    /opt/var/log/zapret2/*|/opt/var/log/nfqws2/*|/opt/var/log/zapret2*.log) printf 'Zapret2\n' ;;
    /opt/var/log/xkeen-ui.log) printf 'XKeen UI\n' ;;
    /tmp/nfqws2_*.err) printf 'Zapret2\n' ;;
    /tmp/keenetic-monitor/telegram.log) printf 'Telegram Bot\n' ;;
    /tmp/z2r-strategy-validator.log) printf 'Z2R Validator\n' ;;
    /tmp/z2r*.log|/opt/var/log/z2r*.log|/opt/var/log/zator/*.log) printf 'Z2R\n' ;;
    /opt/var/log/uhttpd*.log|/opt/var/log/uhttpd/*.log) printf 'Entware HTTPD\n' ;;
    /opt/var/log/cron*.log|/opt/var/log/crond*.log) printf 'Entware cron\n' ;;
    /opt/var/log/dropbear*.log) printf 'SSH\n' ;;
    /opt/var/log/ttyd*.log) printf 'ttyd\n' ;;
    /tmp/keenetic-monitor/*.log) printf 'Keenetic Control\n' ;;
    *)
      log_name=${1##*/}
      if [ "$log_name" = 'error.log' ]; then log_name=${1%/*}; log_name=${log_name##*/}; else log_name=${log_name%.log}; fi
      printf '%s\n' "$log_name"
      ;;
  esac
}

keenetic_log_rows() {
  /opt/bin/awk '
    function store(    row,slot) {
      if (!have) return
      gsub(/[\t\r]/," ",message)
      lower=tolower(message)
      if (source=="Nginx" && lower ~ /\[error\]|connect\(\) failed|upstream timed out|no live upstreams/) level="E"
      row=level "\t" time "\t" message "\t" source
      count++; recent[count%100]=row
      if(level ~ /^[CWE]$/) {slot=++warnings%32; important[slot]=row; position[slot]=count}
    }
    { gsub(/\033\[[0-9;?]*[[:alpha:]]/, "") }
    /^[A-Z][[:space:]]+\[/ {
      store()
      level=substr($0,1,1); rest=$0
      sub(/^[A-Z][[:space:]]+\[/,"",rest); time=rest; sub(/\].*/,"",time)
      message=$0; sub(/^[A-Z][[:space:]]+\[[^]]+\][[:space:]]*/,"",message)
      source="KeeneticOS"
      if (tolower(message) ~ /nginx/) {
        source="Nginx"
        lower=tolower(message)
        if (lower ~ /\[error\]|connect\(\) failed|upstream timed out|no live upstreams|open\(\).*failed/) level="E"
        else if (lower ~ /\[warn\]|warning/) level="W"
      } else {
        lower=tolower(message)
        if (lower ~ /strategy-validator/) source="Z2R Validator"
        else if (lower ~ /zator|z2r/) source="Z2R"
        else if (lower ~ /nfqws2|zapret2/) source="Zapret2"
        else if (lower ~ /xkeen-ui/) source="XKeen UI"
        else if (lower ~ /mihomo/) source="Mihomo"
        else if (lower ~ /xray/) source="XRay"
        else if (lower ~ /xkeen/) source="XKeen"
        else if (lower ~ /ndnproxy|dns::/) source="DNS"
        else if (lower ~ /ndhcps|ndhcpc|dhcp::/) source="DHCP"
        else if (lower ~ /tsmb-server|smbd|samba::/) source="SMB"
        else if (lower ~ /ocserv/) source="OpenConnect"
        else if (lower ~ /miniupnpd|upnp::/) source="UPnP"
        else if (lower ~ /avahi-daemon/) source="mDNS"
        else if (lower ~ /telnetd/) source="Telnet"
        else if (lower ~ /crond/) source="Entware cron"
        else if (lower ~ /dropbear|sshd/) source="SSH"
        else if (lower ~ /ttyd/) source="ttyd"
        else if (lower ~ /uhttpd/) source="Entware HTTPD"
        else if (lower ~ /keenetic-monitor/) source="Keenetic Control"
      }
      have=1; next
    }
    have && /^[[:space:]]/ && length(message)<1200 {sub(/^[[:space:]]+/,""); message=substr(message " " $0,1,1200)}
    END {
      store()
      start=count>100 ? count-99 : 1
      for(i=(warnings>32 ? warnings-31 : 1);i<=warnings;i++) if(position[i%32]<start) print important[i%32]
      for(i=start;i<=count;i++) print recent[i%100]
    }'
}

refresh_log_cache() {
  if [ -s "$LOGS_CACHE" ]; then
    logs_cache_now=$(date +%s)
    logs_cache_modified=$(stat -t "$LOGS_CACHE" 2>/dev/null | /opt/bin/awk 'NF >= 13 {print $13}')
    case "$logs_cache_modified" in ''|*[!0-9]*) logs_cache_modified=0 ;; esac
    logs_cache_age=$((logs_cache_now - logs_cache_modified))
    if [ "$logs_cache_age" -ge 0 ] && [ "$logs_cache_age" -lt 45 ]; then return 0; fi
  fi
  rows=$(ndmc -c 'show log 1024' 2>/dev/null | keenetic_log_rows)
  [ -n "$rows" ] || rows=$(ndmc -c 'show log' 2>/dev/null | keenetic_log_rows)
  router_logs=$(printf '%s\n' "$rows" | json_from_lines '[inputs|select(length>0)|split("\t")|{level:.[0],time:.[1],message:.[2],source:.[3]}]') || return 1

  kernel_logs=$(dmesg 2>/dev/null | tail -n 160 | /opt/bin/awk '
    {
      line=$0; gsub(/\033\[[0-9;?]*[[:alpha:]]/, "", line); lower=tolower(line)
      if (lower !~ /warn|error|fail|panic|oom|out of memory|call trace|i\/o error|timeout|corrupt/) next
      level=(lower ~ /panic|oom|out of memory|call trace|i\/o error|corrupt/ ? "E" : "W")
      time="—"; if (substr(line,1,1)=="[") { prefix=line; sub(/\].*/,"",prefix); if (prefix ~ /^\[[[:space:]]*[0-9]+([.][0-9]+)?$/) time="T+" prefix }
      gsub(/[\t\r]/," ",line); if (length(line)>600) line=substr(line,1,600) "…"
      printf "%s\t%s\tЯдро\t%s\n",level,time,line
    }' | json_from_lines '[inputs | split("\t") | {level:.[0],time:.[1],source:.[2],message:(.[3:]|join(" "))}]') || return 1

  app_logs=$(
    app_log_count=0
    for app_log_file in /tmp/nfqws2_*.err /tmp/keenetic-monitor/*.log /tmp/z2r*.log /opt/var/log/*.log /opt/var/log/*/*.log; do
      [ -f "$app_log_file" ] && [ ! -L "$app_log_file" ] || continue
      case "$app_log_file" in */access.log|*/access_log|/tmp/nginx/error.log) continue ;; esac
      [ "$app_log_count" -lt 12 ] || break
      app_log_source=$(log_source_for_file "$app_log_file")
      app_log_lines "$app_log_file" "$app_log_source" 32768
      app_log_count=$((app_log_count + 1))
    done | json_from_lines '[inputs | split("\t") | {level:.[0],time:.[1],source:.[2],message:(.[3:]|join(" "))}]'
  ) || return 1
  nginx_file_logs='[]'
  if [ -s /tmp/nginx/error.log ]; then
    nginx_file_logs=$(app_log_lines /tmp/nginx/error.log 'Nginx' 16384 | json_from_lines '[inputs | split("\t") | {level:.[0],time:.[1],source:.[2],message:(.[3:]|join(" "))}]') || nginx_file_logs='[]'
  fi
  logs_cache_tmp="$LOGS_CACHE.$$"
  printf '%s\n%s\n%s\n%s\n' "$router_logs" "$kernel_logs" "$app_logs" "$nginx_file_logs" | /opt/bin/jq -cs '
    add as $all |
    (
      ([$all[] | select(.source=="Nginx")][-40:]) +
      ([$all[] | select(.source=="KeeneticOS" and (.level=="C" or .level=="W" or .level=="E"))][-32:]) +
      ([$all[] | select(.source=="KeeneticOS")][-60:]) +
      ([$all[] | select(.source=="Ядро")][-40:]) +
      ([$all[] | select(.source!="Nginx" and .source!="KeeneticOS" and .source!="Ядро")] | group_by(.source) | map(.[-8:]) | add // [])
    )
    | reduce .[] as $entry ([]; if any(.[]; .source==$entry.source and .time==$entry.time and .message==$entry.message) then . else .+[$entry] end)
  ' > "$logs_cache_tmp" && mv -f "$logs_cache_tmp" "$LOGS_CACHE" && return 0
  rm -f "$logs_cache_tmp"
  return 1
}

temperature_value() {
  for zone in /sys/class/thermal/thermal_zone*; do
    [ -r "$zone/temp" ] || continue
    raw=$(cat "$zone/temp" 2>/dev/null)
    case "$raw" in ''|*[!0-9]*) continue ;; esac
    if [ "$raw" -gt 1000 ]; then raw=$((raw / 1000)); fi
    [ "$raw" -ge -20 ] && [ "$raw" -le 150 ] || continue
    printf '%s\n' "$raw"
    return 0
  done
}

dns_inventory() (
  set -o pipefail
  {
    awk '$1=="nameserver" {print "local",$2,53}' /etc/resolv.conf 2>/dev/null
    ndmc -c 'show dns-proxy' 2>/dev/null | awk '
      $1=="proxy-name:" {in_system=($2=="System"); if(in_system) seen=1; stats=0}
      in_system && $1=="dns_server" && $2=="=" && $3 ~ /^[0-9a-fA-F:.]+$/ && $3 !~ /^[0-9.]+:[0-9]+$/ {print "upstream",$3,53}
      in_system && $1=="dns_server" && $3 ~ /^[0-9.]+:[0-9]+$/ && $5=="#" {
        split($3,h,":"); name=$6
        if(name ~ /^https:\/\//) {sub(/^https:\/\//,"",name); sub(/\/.*/,"",name)}
        else if(name ~ /^tls:\/\//) {sub(/^tls:\/\//,"",name); sub(/\/.*/,"",name)}
        else next
        if(name ~ /^[A-Za-z0-9.-]+$/) print "proxy",h[1],h[2],name
      }
      in_system && $1=="Ip" && $2=="Port" {stats=1; next}
      stats && NF==8 && $2 ~ /^[0-9]+$/ && $6 ~ /^[0-9.]+ms$/ && $7 ~ /^[0-9.]+ms$/ {
        sub(/ms$/,"",$6); sub(/ms$/,"",$7); print "stats",$1,$2,$4,$6,$7,$3,$5
      }
      END {if(!seen) exit 1}'
  } | /opt/bin/jq -Rn '
    [inputs | split(" ") | select(length>=3) |
      {source:.[0],address:.[1],port:(.[2]|tonumber),replies:.[3],median:.[4],avg:.[5],sent:.[6],nx:.[7]}] |
    group_by([.address,.port]) | map(. as $rows | .[0] |
      ($rows | map(select(.source=="stats")) | first) as $stats |
      {address,port,local:any($rows[];.source=="local"),upstream:any($rows[];.source=="upstream" or .source=="proxy"),
       provider:([$rows[]|select(.source=="proxy")|.replies][0]),negative:($stats.nx|tonumber? // null),
       sent:($stats.sent|tonumber? // null),replies:($stats.replies|tonumber? // null),medianMs:($stats.median|tonumber? // null),avgMs:($stats.avg|tonumber? // null)} )'
)

# Report the answering resolver and the address from the same DNS message.
# Server and port, when supplied, come from the router inventory.
dns_query() {
  query_host=$1
  shift
  dns_tmp=$(mktemp "$STATE_DIR/dns.XXXXXX") || return 1
  trap 'rm -f "$dns_tmp"' EXIT
  read -r dns_start _ < /proc/uptime
  drill -c /etc/resolv.conf "$query_host" A "$@" > "$dns_tmp" 2>&1 & dns_pid=$!
  (sleep 4; kill -TERM "$dns_pid" 2>/dev/null) </dev/null >/dev/null 2>&1 & timer=$!
  wait "$dns_pid" 2>/dev/null; dns_rc=$?
  kill "$timer" 2>/dev/null || true
  wait "$timer" 2>/dev/null || true
  read -r dns_end _ < /proc/uptime
  awk '
    /rcode:/ {for(i=1;i<NF;i++) if($i=="rcode:") {code=$(i+1); sub(/,$/,"",code)}}
    /^;; ANSWER SECTION:/ {answer=1; next}
    /^;;/ {answer=0}
    answer && $3=="IN" && $4=="A" && $5 ~ /^[0-9.]+$/ && !ip {ip=$5}
    /^;; Query time:/ {ms=$4}
    /^;; SERVER:/ {server=$3}
    /Response ID did not match/ {err="id-mismatch"}
    END {printf "%s\t%s\t%s\t%s\t%s\n",code,ip,server,ms,err}
  ' "$dns_tmp" | /opt/bin/jq -Rn --argjson rc "$dns_rc" --argjson start "$dns_start" --argjson endTime "$dns_end" '
    input | split("\t") | {rcode:.[0],ip:.[1],server:.[2],ms:(.[3]|tonumber? // null),elapsedMs:(($endTime-$start)*1000|round),
    status:(if $rc>=128 then "timeout" elif .[4]!="" then .[4] elif .[0]=="" then "no-response" elif .[0]!="NOERROR" then .[0]
            elif .[1]=="" then "no-address" else "ok" end)}'
}

# Public endpoints are fixed here so that a scan has a reproducible scope.
benchmark_providers() {
  cat <<'DNS_PROVIDERS'
Cloudflare|1.1.1.1|one.one.one.one|https://cloudflare-dns.com/dns-query|Стандартный
Google|8.8.8.8|dns.google|https://dns.google/dns-query|Стандартный
Яндекс DNS|77.88.8.8|common.dot.dns.yandex.net|https://common.dot.dns.yandex.net/dns-query|Базовый
Quad9|9.9.9.9|dns.quad9.net|https://dns.quad9.net/dns-query|Защита от угроз
AdGuard DNS|94.140.14.14|dns.adguard-dns.com|https://dns.adguard-dns.com/dns-query|Блокировка рекламы и трекеров
OpenDNS|208.67.222.222|dns.opendns.com|https://dns.opendns.com/dns-query|Стандартный
Control D|76.76.2.0|p0.freedns.controld.com|https://freedns.controld.com/p0|Без фильтрации
CleanBrowsing|185.228.168.9|security-filter-dns.cleanbrowsing.org|https://doh.cleanbrowsing.org/doh/security-filter/|Защита от угроз
DNS4EU|86.54.11.1|protective.joindns4.eu|https://protective.joindns4.eu/dns-query|Защита от угроз
DNS.SB|185.222.222.222|dot.sb|https://doh.sb/dns-query|Стандартный
DNS_PROVIDERS
}

bench_live=$STATE_DIR/public-dns.json
bench_last=$CATALOG_DIR/public-dns-last.json
bench_lock=$STATE_DIR/public-dns.lock
bench_ca=/opt/etc/ssl/certs/ca-certificates.crt
dns_owned=$CATALOG_DIR/managed-dns
dns_private=/opt/etc/keenetic-monitor-private
dns_token_file=$dns_private/rci-token

# Only internal commands assembled from the built-in catalog reach this function.
dns_command() (
  set -o pipefail
  if [ -e "$dns_token_file" ] || [ -L "$dns_token_file" ]; then
    [ ! -L "$dns_private" ] && [ ! -L "$dns_token_file" ] && [ -f "$dns_token_file" ] &&
      ls -ldn "$dns_token_file" | awk 'NR==1 && $1=="-rw-------" && $3==0 {ok=1} END{exit !ok}' || return 1
    token=$(cat "$dns_token_file") || return 1
    case "$token" in ''|*[!A-Za-z0-9_+=/.-]*) return 1 ;; esac
    [ "${#token}" -le 512 ] || return 1
    data=$(jq -cn --arg cmd "$1" '{parse:$cmd}') || return 1
    printf 'X-NDMA-TKN: %s\n' "$token" | curl -qfsS --noproxy '*' --max-time 7 \
      -H @- -H 'Content-Type: application/json' --data-binary "$data" http://127.0.0.1:79/rci/ |
      jq -er '.parse | objects | select(.prompt and (any(.. | objects; .status?=="error" or .level?=="error")|not)) |
        (.message // [])[]?, " "'
  else
    ndmc -c "$1" 2>/dev/null | awk '/[Ee]rror\[[0-9]+\]/{bad=1} {print} END{exit bad}'
  fi
)

# Stream only DNS directives out of the running configuration. Preserve scope.
dns_config_lines() (
  set -o pipefail
  dns_command 'show running-config' | awk '
    /^! \$\$\$ (Agent|Model):/ {header=1}
    /^[^[:space:]]/ {proxy=($0=="dns-proxy")}
    /^ip name-server / {print; next}
    proxy && /^    (tls|https) upstream / {sub(/^    /,""); print "dns-proxy " $0}
    END {if(!header) exit 1}'
)

dns_settings() (
  set -o pipefail
  config=$(dns_config_lines) || return 1
  mode=ndmc; [ ! -e "$dns_token_file" ] || mode=RCI
  live=
  if [ "${1:-}" != config-only ]; then
    live=$(dns_inventory | jq -r '.[] | select(.upstream and .port==53) | .address') || return 1
  fi
  {
    benchmark_providers
    echo '#config'; printf '%s\n' "$config"
    echo '#active'; printf '%s\n' "$live"
    echo '#owned'
    for marker in "$dns_owned"/*; do [ ! -f "$marker" ] || printf '%s\n' "${marker##*/}"; done
  } | awk '
    /^#/ {section=$0; next}
    !section {split($0,c,"[|]"); ip=c[2]; ips[ip]=1; tls[ip]=c[3]; dot[c[3]]=ip; doh[c[4]]=ip; next}
    section=="#active" {active[$1]=1; next}
    section=="#owned" {owned[$1]=1; next}
    section=="#config" {
      gsub(/"/,""); ip=""; exact=0
      if($1=="ip" && $2=="name-server" && $3 in ips) {ip=$3; kind="DNS"; exact=(NF==3)}
      if($1=="dns-proxy" && $2=="https" && $4 in doh) {ip=doh[$4]; kind="DoH"; exact=(NF==4 || (NF==5 && $5=="dnsm"))}
      if($1=="dns-proxy" && $2=="tls" && ($4 in ips || $4 in dot)) {
        ip=($4 in ips ? $4 : dot[$4]); kind="DoT"
        exact=($4==ip && ((NF==7 && $5==853 && $6=="sni" && $7==tls[ip]) || (NF==6 && $5=="sni" && $6==tls[ip])))
      }
      if(ip!="") {key=ip "." kind; if(exact) configured[key]=1; else other[key]=1}
    }
    END {split("DNS DoH DoT",kinds," "); for(ip in ips) for(i=1;i<=3;i++) {
      k=kinds[i]; key=ip "." k
      state="available"
      if(k=="DNS" && active[ip]) state="active"
      if(other[key]) state="scoped"
      if(configured[key] && !other[key]) state=(owned[key] ? "managed" : "configured")
      if(configured[key] && other[key]) state="configured-scoped"
      print ip,k,state
    }}' | jq -Rn --arg mode "$mode" '{mode:$mode,entries:[inputs|split(" ")|{ip:.[0],kind:.[1],state:.[2]}]}'
)

dns_key_state() (
  set -o pipefail
  dns_settings "$@" | jq -er --arg ip "$ip" --arg kind "$kind" '.entries[] | select(.ip==$ip and .kind==$kind) | .state'
)

# The live proxy may be restarting while the configuration is already applied.
dns_readback() {
  if dns_state=$(dns_key_state config-only); then printf '%s\n' "$dns_state"; return 0; fi
  sleep 1
  dns_key_state config-only
}

dns_resolves() {
  for attempt in 1 2 3; do
    if dns_query example.com @127.0.0.1 | jq -e '.status=="ok" and .ip!="0.0.0.0" and (.ip|startswith("127.")|not)' >/dev/null; then return 0; fi
    [ "$attempt" = 3 ] || sleep 1
  done
  return 1
}

change_dns_setting() {
  selection=$(printf '%s' "$body" | jq -er 'select(.confirmed==true and
    (.operation=="add" or .operation=="remove") and (.kind=="DNS" or .kind=="DoH" or .kind=="DoT") and
    (.ip|type=="string" and length>0 and length<=15 and (explode|all(.[]; .==46 or (.>=48 and .<=57))))) |
    [.operation,.kind,.ip]|@tsv') || fail 'Подтвердите выбранную операцию DNS.'
  read -r op kind ip <<EOF
$selection
EOF
  provider=$(benchmark_providers | awk -F'|' -v ip="$ip" '$2==ip')
  [ -n "$provider" ] || fail 'Этого адреса нет в каталоге DNS.'
  IFS='|' read -r name ip dot doh profile <<EOF
$provider
EOF
  exec 8>"$STATE_DIR/dns-settings.lock"
  flock -n 8 || fail 'Другая операция DNS ещё выполняется.' '409 Conflict'
  mkdir -p "$dns_owned" || fail 'Недоступен каталог настроек DNS.' '503 Service Unavailable'
  marker=$dns_owned/$ip.$kind
  current=$(dns_key_state) || fail 'Не удалось прочитать конфигурацию KeeneticOS. Проверьте доступ к роутеру.' '503 Service Unavailable'
  case "$kind" in
    DNS) add="ip name-server $ip"; remove="no ip name-server $ip" ;;
    DoH) add="dns-proxy https upstream $doh dnsm"; remove="no dns-proxy https upstream $doh" ;;
    DoT) add="dns-proxy tls upstream $ip 853 sni $dot"; remove="no dns-proxy tls upstream $ip 853" ;;
  esac
  if [ "$op" = add ]; then
    [ "$current" = available ] || fail 'Адрес уже используется или настроен для отдельного интерфейса.' '409 Conflict'
    rm -f "$marker" || fail 'Не удалось обновить учёт записи DNS.'
    jq -e --arg ip "$ip" --arg kind "$kind" '.state=="done" and any(.rows[];
      .ip==$ip and (if $kind=="DNS" then .protocol=="UDP" else .protocol==$kind end) and
      (.samples|length==3 and all(.[];type=="number")))' "$bench_last" >/dev/null 2>&1 ||
      fail 'Сначала завершите сравнение DNS с тремя успешными ответами по выбранному протоколу.' '409 Conflict'
    scratch=$(mktemp -d "$STATE_DIR/check-dns.XXXXXX") || fail 'Не удалось подготовить проверку.'
    trap 'rm -rf "$scratch"' EXIT
    transport=$kind; [ "$kind" != DNS ] || transport=UDP
    sample=$(benchmark_sample github.com)
    case "$sample" in ''|*[!0-9.]*) fail 'Выбранный сервер сейчас не вернул корректный DNS-ответ.' '409 Conflict' ;; esac
    command=$add; undo=$remove; expected=configured
  else
    [ "$current" = managed ] || fail 'Можно убрать только запись, которую добавила панель.' '409 Conflict'
    command=$remove; undo=$add; expected=available
  fi
  command_status=0
  dns_command "$command" >/dev/null || command_status=$?
  after=$(dns_readback) || {
    audit_action dns-setting "$op $kind $ip" unverified
    fail 'Команда отправлена, но повторное чтение настроек не удалось. Проверьте запись DNS в KeeneticOS.' '503 Service Unavailable'
  }
  [ "$after" = "$expected" ] || fail 'KeeneticOS не подтвердил изменение записи DNS. Проверьте установленный компонент и настройки.' '409 Conflict'
  if [ "$command_status" = 0 ] && dns_resolves &&
    { [ "$op" = remove ] || touch "$marker"; } && dns_command 'system configuration save' >/dev/null; then
    if [ "$op" = remove ]; then rm -f "$marker" || fail 'DNS удалён, но метку записи не удалось очистить.'; fi
    audit_action dns-setting "$op $kind $ip" ok
    action_reply --arg mode "$op" '{ok:true,operation:$mode,resolved:true}'
  else
    if [ "$op" = add ]; then rm -f "$marker"; fi
    dns_command "$undo" >/dev/null && [ "$(dns_readback)" = "$current" ] && dns_command 'system configuration save' >/dev/null || {
      audit_action dns-setting "$op $kind $ip" rollback-unverified
      fail 'Не удалось подтвердить откат. Проверьте DNS в системном интерфейсе KeeneticOS.' '503 Service Unavailable'
    }
    audit_action dns-setting "$op $kind $ip" rollback
    fail 'Проверка DNS или сохранение не удались. Исходная запись восстановлена.' '503 Service Unavailable'
  fi
}

benchmark_missing() {
  for cmd in kdig drill curl hexdump flock; do command -v "$cmd" >/dev/null || echo "$cmd"; done
  [ -r "$bench_ca" ] || echo 'ca-bundle'
}

benchmark_status() {
  chosen=$bench_last
  interrupted=false
  if [ -s "$bench_live" ]; then
    chosen=$bench_live
    if jq -e '.state=="running"' "$chosen" >/dev/null && command -v flock >/dev/null && flock -n "$bench_lock" true; then interrupted=true; fi
  fi
  report=null; [ ! -s "$chosen" ] || report=$(cat "$chosen")
  missing=$(benchmark_missing | jq -Rn '[inputs]')
  jq -cn --argjson report "$report" --argjson missing "$missing" --argjson interrupted "$interrupted" \
    '{report:(if $interrupted and $report.state=="running" then $report+{state:"interrupted"} else $report end),missing:$missing}'
}

benchmark_sample() {
  domain=$1
  if [ "$transport" = DoH ]; then
    case "$domain" in
      github.com) wire=AAABAAABAAAAAAAABmdpdGh1YgNjb20AAAEAAQ ;;
      example.com) wire=AAABAAABAAAAAAAAB2V4YW1wbGUDY29tAAABAAE ;;
      ya.ru) wire=AAABAAABAAAAAAAAAnlhAnJ1AAABAAE ;;
    esac
    rc=0
    meta=$(curl -q -4 --noproxy '*' -sS --connect-timeout 2 --max-time 3 --max-filesize 65535 \
      -H 'Accept: application/dns-message' -o "$scratch/wire" -w '%{http_code} %{content_type} %{time_total}' \
      "$doh?dns=$wire" 2>"$scratch/error") || rc=$?
    case "$rc" in 0) ;; 28) echo timeout; return ;; 51|60|35) echo tls; return ;; *) echo connection; return ;; esac
    set -- $meta
    [ "$1" = 200 ] && [ "$2" = application/dns-message ] || { echo http; return; }
    hexdump -v -e '1/1 "%02x "' "$scratch/wire" > "$scratch/hex" &&
      drill -i "$scratch/hex" > "$scratch/packet" 2>/dev/null || { echo invalid; return; }
    millis=$(awk -v sec="$3" 'BEGIN{printf "%.1f",1000*sec}')
  else
    case "$transport" in
      UDP) set -- "@$ip" +notcp +ignore ;;
      TCP) set -- "@$ip" +tcp ;;
      DoT) set -- "@$ip" +tls "+tls-ca=$bench_ca" "+tls-hostname=$dot" "+tls-sni=$dot" ;;
    esac
    rc=0
    kdig -4 +timeout=2 +retry=0 "$@" "$domain" A > "$scratch/packet" 2>&1 || rc=$?
    if grep -Eqi 'reply ID.*different|ID mismatch' "$scratch/packet"; then echo id-mismatch; return; fi
    if [ "$rc" != 0 ]; then
      if grep -Eqi 'certificate|TLS handshake|verification' "$scratch/packet"; then echo tls
      elif grep -Eqi 'timed? out|timeout' "$scratch/packet"; then echo timeout
      else echo connection; fi
      return
    fi
    millis=$(awk '/^;; From / && $NF=="ms" {print $(NF-1)}' "$scratch/packet")
  fi
  # Only count a validated answer to our exact A question. Ignore other
  # sections, DNS errors, truncation and common blocking placeholders.
  awk -v q="$domain." -v ms="$millis" -v doh="$transport" '
    /HEADER.*(status: NOERROR;|rcode: NOERROR,)/ {ok=(doh!="DoH" || $0~/id: 0$/)}
    /^;; [Ff]lags:/ {qr=($0~/[ ;]qr[ ;]/ && $0!~/[ ;]tc[ ;]/)}
    /^;; QUESTION SECTION:/ {section=1; next}
    /^;; ANSWER SECTION:/ {section=2; next}
    section==1 && $1==";;" && $2==q && $3=="IN" && $4=="A" {question=1; next}
    /^;;/ {section=0}
    section==2 && $3=="IN" && $4=="A" && $5~/^[0-9.]+$/ && $5!="0.0.0.0" && $5!~/^127[.]/ {answer=1}
    END {if(ok && qr && question && answer && ms~/^[0-9]+([.][0-9]+)?$/) print ms; else print "invalid"}
  ' "$scratch/packet"
}

run_dns_benchmark() (
  set -e
  scratch=$(mktemp -d "$STATE_DIR/bench.XXXXXX")
  trap 'rm -rf "$scratch"' EXIT
  benchmark_providers > "$scratch/catalog"
  while IFS='|' read -r provider ip dot doh profile; do
    for transport in UDP TCP DoH DoT; do
      for query in github.com example.com ya.ru; do benchmark_sample "$query"; done > "$scratch/samples"
      jq -Rsc --arg name "$provider" --arg ip "$ip" --arg dot "$dot" --arg doh "$doh" --arg profile "$profile" --arg protocol "$transport" '
        split("\n")|map(select(length>0)) | map((tonumber? // .)) as $samples |
        {name:$name,ip:$ip,dot:$dot,doh:$doh,profile:$profile,protocol:$protocol,samples:$samples}' "$scratch/samples" > "$scratch/row"
      jq -c --slurpfile row "$scratch/row" '.rows += $row' "$bench_live" > "$scratch/next"
      mv -f "$scratch/next" "$bench_live"
    done
  done < "$scratch/catalog"
  jq -c --argjson at "$(date +%s)" '.state="done" | .finishedAt=$at' "$bench_live" > "$scratch/done"
  if mkdir -p "$CATALOG_DIR" && cp "$scratch/done" "$bench_last.new" && mv -f "$bench_last.new" "$bench_last"; then
    mv -f "$scratch/done" "$bench_live"
  else
    jq -c '.state="unsaved"' "$scratch/done" > "$scratch/next"
    mv -f "$scratch/next" "$bench_live"
  fi
)

xkeen_service_probe() {
  target_host=$1
  provider=$2
  config=/opt/etc/mihomo/config.yaml
  port=$(awk '/^external-controller:[[:space:]]/ {
    addr=$2; gsub(/["\047]/,"",addr); sub(/^.*:/,"",addr)
    if(addr ~ /^[0-9]+$/ && addr+0>0 && addr+0<=65535) print addr; exit
  }' "$config" 2>/dev/null)
  policy=
  delay=null
  status=controller
  if [ -n "$port" ] && netstat -lntp 2>/dev/null | awk -v p=":$port" '$6=="LISTEN" && $7~/^[0-9]+\/mihomo$/ && substr($4,length($4)-length(p)+1)==p {found=1} END{exit !found}'; then
    controller="http://127.0.0.1:$port"
    if [ "$provider" = comparison ]; then
      policy=$(head -n 1 "$CATALOG_DIR/mihomo-group" 2>/dev/null)
      if [ -z "$policy" ]; then
        policy=$(curl -q --noproxy '*' -fs --max-time 2 "$controller/proxies" | jq -r '.proxies as $all | [.proxies|to_entries[] |select(.value.type=="Selector" and (.value.now!=null))|select(($all[.value.now].type // "" |ascii_downcase) as $t | ["wireguard","vmess","vless","trojan","shadowsocks","socks5","http","hysteria2","tuic"] | index($t)!=null)|.key][0]//empty')
      fi
      status=policy
      if curl -q --noproxy '*' -fs --max-time 2 "$controller/proxies" |
        jq -e --arg p "$policy" '.proxies as $all | $all[$p].now as $node |
          ($all[$node].type // "" |ascii_downcase) as $kind |
          (["wireguard","vmess","vless","trojan","shadowsocks","shadowsocksr","socks5","http","hysteria","hysteria2","tuic","snell","anytls"]|index($kind))!=null' >/dev/null 2>&1; then
        status=ready
      fi
    elif rules=$(curl -q --noproxy '*' -fsS --max-time 2 "$controller/rules" 2>/dev/null); then
      # Recognise explicit domain rules and the paired domain/IP rule sets
      # used by XKeen. The group is read from the active rules on every test.
      policy=$(printf '%s' "$rules" | jq -r --arg host "$target_host" --arg p "$provider" '
        [.rules[] | select(.extra.disabled != true) |
         (.type|ascii_downcase) as $type | (.payload|ascii_downcase) as $v |
         select(($type=="domain" and $v==$host) or
                ($type=="domainsuffix" and ($host==$v or ($host|endswith("."+$v)))) or
                ($type=="ruleset" and ($v==$p or $v==$p+"@domain")) or
                ($type=="or" and $v=="((ruleset,"+$p+"@domain) || (ruleset,"+$p+"@ipcidr))")) |
         .proxy][0] // empty')
      status=policy
      [ -z "$policy" ] || status=ready
    fi
    if [ "$status" = ready ]; then
        encoded=$(printf '%s' "$policy" | jq -sRr @uri)
        response=$(curl -q --noproxy '*' -sS --max-time 10 -G "$controller/proxies/$encoded/delay" \
          --data-urlencode "url=https://$target_host${probe_path:-/}" --data-urlencode 'timeout=8000' --data-urlencode 'expected=200-399' -w '\n%{http_code}' 2>/dev/null)
        code=$(printf '%s\n' "$response" | tail -n 1)
        case "$code" in
          200) delay=$(printf '%s\n' "$response" | sed '$d' | jq -cer '.delay | numbers | select(.>=0)') && status=ok || { delay=null; status=controller; } ;;
          504) status=timeout ;;
          503) status=probe-failed ;;
          404) status=policy ;;
          *) status=controller ;;
        esac
    fi
  fi
  jq -cn --arg host "$target_host" --arg policy "$policy" --arg status "$status" --argjson delay "$delay" --argjson at "$(date +%s)" \
    '{route:"xkeen",host:$host,policy:$policy,status:$status,delayMs:$delay,checkedAt:$at}'
}

registry_file=$CATALOG_DIR/registry.json
registry_validate() {
  jq -ces --argjson revision "$1" '
    def plain($n): type=="string" and length<=$n and (explode|all(.>=32 and .!=127));
    def token: plain(80) and length>0 and (explode|all((.>=48 and .<=57) or (.>=65 and .<=90) or (.>=97 and .<=122) or .==45 or .==95 or .==46 or .==43));
    select(length==1)|.[0]|select(.revision==$revision and (.profile=="standard" or .profile=="eco" or .profile=="manual") and
      (.items|type=="array" and length<=64 and (map(.id)|unique|length)==length and
        all(.[]; (.id|token) and (.name|plain(60)) and (.detail|plain(140)) and
          (.group|IN("","proxy","filtering","panels","scheduler","access","terminal","entware","other")) and
          (.mode|IN("auto","hidden","pinned")) and (.port==null or (.port|type=="number" and floor==. and .>=1 and .<=65535)) and
          (.scheme|IN("","http","https")) and
          (if (.id|startswith("custom-")) then (.process|token) and (.name|length>0) else .process=="" end)))) |
    {revision:($revision+1),profile,items:[.items[]|{id,name,detail,group,mode,process,port,scheme}]}'
}
site_file=$CATALOG_DIR/sites.json
site_config() {
  if [ -f "$site_file" ]; then cat "$site_file"
  else jq -cn '["youtube","chatgpt","telegram","whatsapp","github","yandex","google","play","gosuslugi","entware","gmail","instagram","vk","music","rutube","steam","cloudflare"] | to_entries|map({id:.value,quick:(.key<4),route:"both"})'; fi
}
site_validate() {
  jq -ce '.sites | select(type=="array" and length<=32 and (map(.id)|unique|length)==length and
    all(.[]; (.quick|type)=="boolean" and (.route=="direct" or .route=="proxy" or .route=="both") and
    (.id|type=="string" and length>0 and length<=88 and (explode|all((.>=97 and .<=122) or (.>=48 and .<=57) or .==45 or .==46))))) |
    map({id,quick,route})' > "$1" || return 1
  jq -r '.[].id' "$1" | awk '
    /^(youtube|chatgpt|telegram|whatsapp|github|yandex|google|play|gosuslugi|entware|gmail|instagram|vk|music|rutube|steam|cloudflare)$/ {next}
    !/^web-/ {exit 1}
    {sub(/^web-/,""); n=split($0,d,"[.]")
     if(n<2 || d[n]!~/^[a-z][a-z]+$/ || d[n]~/^(localhost|local|lan|home|internal|invalid|test|arpa|onion)$/) exit 1
     for(i=1;i<=n;i++) if(length(d[i])>63 || d[i] !~ /^[a-z0-9]([a-z0-9-]*[a-z0-9])?$/) exit 1}'
}
site_host() {
  probe_path=/
  case "$service" in
    youtube) host=www.youtube.com ;;
    chatgpt) host=chatgpt.com ;;
    telegram) host=web.telegram.org ;;
    whatsapp) host=web.whatsapp.com ;;
    github) host=github.com ;;
    yandex) host=ya.ru ;;
    google) host=www.google.com ;;
    play) host=play.google.com ;;
    gosuslugi) host=www.gosuslugi.ru ;;
    entware) host=bin.entware.net
      [ "$action" != dns-probe ] || return 0
      feed=$(awk '$2=="entware" && $3~/^https?:\/\/bin[.]entware[.]net\/[a-zA-Z0-9._-]+\/?$/ {sub(/^https?:\/\/bin[.]entware[.]net/,"",$3);sub(/\/$/,"",$3);print $3;exit}' /opt/etc/opkg.conf /opt/etc/opkg/*.conf 2>/dev/null)
      [ -z "$feed" ] || probe_path=$feed/Packages.gz ;;
    gmail) host=mail.google.com ;;
    instagram) host=www.instagram.com ;;
    vk) host=vk.com ;;
    music) host=music.yandex.ru ;;
    rutube) host=rutube.ru ;;
    steam) host=store.steampowered.com ;;
    cloudflare) host=www.cloudflare.com ;;
    web-*) host=${service#web-}; case "$host" in *[!a-z0-9.-]*|'') fail 'Недопустимый домен.' ;; esac ;;
    *) fail 'Неизвестный сервис.' ;;
  esac
}
site_info() {
  running=false
  pidof mihomo >/dev/null 2>&1 && running=true
  site_config | jq -ce --argjson running "$running" '{sites:.,mihomo:$running}'
}

service_probe() {
  target_host=$1
  dns=null
  set --
  case "$service" in web-*) command -v drill >/dev/null || { echo '{"status":"dns"}'; return; } ;; esac
  if command -v drill >/dev/null 2>&1; then
    dns=$(dns_query "$target_host") || return 1
    ip=$(printf '%s' "$dns" | jq -r 'select(.status=="ok") | .ip')
    if [ -z "$ip" ]; then
      jq -cn --arg host "$target_host" --argjson dns "$dns" --argjson at "$(date +%s)" '{host:$host,checkedAt:$at,dns:$dns,status:"dns",totalMs:$dns.elapsedMs}'
      return
    fi
    case "$service" in web-*)
      printf '%s\n' "$ip" | awk -F. 'NF!=4{exit 1} {for(i=1;i<=4;i++)if($i!~/^[0-9]+$/ || $i>255)exit 1}
        $1==0||$1==10||$1==127||$1>=224||($1==169&&$2==254)||($1==192&&($2==168||$2==0))||($1==172&&$2>=16&&$2<=31)||($1==100&&$2>=64&&$2<=127)||($1==198&&($2==18||$2==19)){exit 1}' ||
        { echo '{"status":"private"}'; return; } ;;
    esac
    set -- --resolve "$target_host:443:$ip"
  fi
  # One HEAD, without redirects or a curl proxy. The original host is retained for TLS.
  timing=$(curl -q -4 --noproxy '*' -sI -o /dev/null --connect-timeout 4 --max-time 7 "$@" \
    -w '%{http_code} %{time_namelookup} %{time_connect} %{time_appconnect} %{time_starttransfer} %{time_total} %{remote_ip}' "https://$target_host${probe_path:-/}")
  rc=$?
  printf '%s\n' "$timing" | jq -Rn --arg host "$target_host" --argjson dns "$dns" --argjson at "$(date +%s)" --argjson rc "$rc" '
    def ms: (. * 1000 | round);
    input | split(" ") as $fields | ($fields[:6] | map(tonumber)) as $t |
    {host:$host,checkedAt:$at,dns:($dns // {server:"",ms:(if $t[1]>0 then ($t[1]|ms) else null end)}),
     status:(if $rc==6 then "dns" elif $rc==28 then "timeout" elif $rc==7 then "connect"
             elif ($rc==60 or $rc==35) then "tls" elif $rc!=0 then "transfer"
             elif $t[0]>=200 and $t[0]<400 then "ok" elif ($t[0]==401 or $t[0]==403 or $t[0]==429 or $t[0]==451) then "restricted" else "http" end),
     http:$t[0],curlCode:$rc,ip:$fields[6],
     tcpMs:(if $t[2]>0 then ($t[2]-$t[1]|ms) else null end),
     tlsMs:(if $t[3]>0 then ($t[3]-$t[2]|ms) else null end),
     firstByteMs:(if $t[4]>0 then (($t[4]|ms)+($dns.elapsedMs // 0)) else null end),
     totalMs:(($t[5]|ms)+($dns.elapsedMs // 0))}'
}

# No outbound tests. The hourly bot reads only router counters and recent conflict events.
conflict_status() (
  set -o pipefail
  yesterday=$(date -d "@$(($(date +%s)-86400))" '+%b %d' 2>/dev/null) || yesterday=''
  ndmc -c 'show log 512' 2>/dev/null | keenetic_log_rows |
    awk -F '\t' -v yesterday="$yesterday" -v now="$(date '+%b %d %H %M %S')" '
    BEGIN {
      split(yesterday,y," ");split(now,n," "); seconds=3600*n[3]+60*n[4]+n[5]
      while((getline row < "/proc/net/arp")>0){
        split(row,c," ")
        if(c[6]~/^br[0-9]+$/ && c[3]!="0x0") arp[c[6],tolower(c[4])]=c[1]
      }
    }
    $3~/Discovery::Arp::Explorer: .*network conflict: hosts .* have the same IPv4 address/ {
      split($2,t," "); split(t[3],h,":")
      age=seconds-(3600*h[1]+60*h[2]+h[3])
      if(t[1]==y[1] && t[2]+0==y[2]+0)age+=86400
      else if(t[1]!=n[1] || t[2]+0!=n[2]+0)next
      if(age<0 || age>7200)next
      bridge=$3; sub(/^.*"Bridge/,"",bridge); sub(/".*/,"",bridge)
      if(bridge !~ /^[0-9]+$/)next
      msg=$3;sub(/^.*network conflict: hosts /,"",msg);split(msg,v," ")
      ip=v[9];sub(/[.]$/,"",ip)
      if(ip !~ /^[0-9.]+$/)next
      a=arp["br" bridge,tolower(v[1])]; b=arp["br" bridge,tolower(v[3])]
      if(a && b && a!=b && (ip==a || ip==b)) split_ok[ip]=1
      hits[ip]++
    }
    END {for(ip in hits) print ip,hits[ip],split_ok[ip]+0}' |
    jq -Rn '[inputs|split(" ")|{ip:.[0],count:(.[1]|tonumber),separate:(.[2]=="1")}]'
)

panel_diagnostics() (
  cd "$APP_DIR" || return 1
  files=unknown
  if command -v sha256sum >/dev/null 2>&1; then
    expected=$(cat <<'KC_SUMS'
#KC_MANIFEST
KC_SUMS
)
    case "$expected" in
      \#*) ;;
      *)
        # Normalize the manifest itself before comparing the CGI digest.
        actual=$(awk '/^    expected=/ {inside=1;print;print "#KC_MANIFEST";next} /^KC_SUMS$/ {inside=0} !inside' www/cgi-bin/api.sh | sha256sum)
        if printf '%s\n' "$expected" | grep -v '  www/cgi-bin/api.sh$' | sha256sum -c - >/dev/null 2>&1 &&
           printf '%s\n' "$expected" | grep -Fxq "${actual%% *}  www/cgi-bin/api.sh"; then files=ok; else files=changed; fi ;;
    esac
  fi
  listeners=false
  /opt/etc/init.d/S82keenetic-monitor status >/dev/null 2>&1 && listeners=true
  missing=''
  for cmd in curl jq awk ndmc sha256sum netstat tar opkg uhttpd; do
    command -v "$cmd" >/dev/null 2>&1 || missing="$missing $cmd"
  done
  # Only booleans leave the CLI pipeline. Never return the running configuration.
  flags=$(ndmc -c 'show running-config' 2>/dev/null | awk -v host="$REMOTE_HOST" '
    /^service / {seen=1}
    /^service (ocserv|openconnect)( |$)/ {vpn=1}
    /^service ntce( |$)/ {ntce=1}
    /4173/ {port=1}
    host!="" && index(tolower($0),tolower(host)){domain=1}
    END{if(seen)printf "{\"vpn\":%d,\"ntce\":%d,\"port\":%d,\"domain\":%d}",vpn,ntce,port,domain}')
  jq -cn --argjson flags "${flags:-null}" --arg remote "$REMOTE_HOST" --arg files "$files" --argjson listeners "$listeners" --arg missing "$missing" --argjson at "$(date +%s)" \
    '{config:$flags,remote:($remote!=""),files:$files,listeners:$listeners,missing:($missing|split(" ")|map(select(length>0))),at:$at}'
)

network_json() {
  clients=$(awk 'NR>1 && $6 ~ /^br[0-9]+$/ && $4!="00:00:00:00:00:00" && $3!="0x0" {printf "%s\t%s\t%s\n",$1,tolower($4),$6}' /proc/net/arp 2>/dev/null | json_from_lines '[inputs | split("\t") | {ip:.[0],mac:.[1],interface:.[2]}] | unique_by([.interface,.ip,.mac]) | sort_by(.interface,.ip)') || return 1
  routes=$(ip -4 route show 2>/dev/null | awk '$1=="default" || / dev br[0-9]+([[:space:]]|$)/ {print; n++; if(n>=40) exit}' | json_from_lines '[inputs]') || routes='[]'
  dns_read_ok=true
  dns_servers=$(dns_inventory) || { dns_servers='[]'; dns_read_ok=false; }
  has_drill=false; command -v drill >/dev/null 2>&1 && has_drill=true
  probes='[]'
  set -- "$STATE_DIR"/access-pair-*.json
  if [ -f "$1" ]; then
    probes=$(jq -Rnc '[inputs|fromjson?|objects|select((.checkedAt|type)=="number" and .service and .direct and .mihomo)]' "$@" 2>/dev/null) || probes='[]'
  fi
  /opt/bin/jq -cn --argjson probes "$probes" --argjson clients "$clients" --argjson routes "$routes" --argjson servers "$dns_servers" --argjson drill "$has_drill" --argjson readOk "$dns_read_ok" \
    '{probes:$probes,clients:$clients,routes:$routes,dns:{servers:$servers,canQuery:$drill,readOk:$readOk}}'
}

zator_read_local() {
  zator_root=/opt/zator
  zator_env=$zator_root/extra_strats/cache/deploy/version.env
  zator_version=$(sed -n 's/^ZATOR_VERSION="\([^"]*\)"/\1/p' "$zator_env" 2>/dev/null | head -n 1)
  zator_web_version=$(sed -n 's/^WEBUI_VERSION="\([^"]*\)"/\1/p' "$zator_env" 2>/dev/null | head -n 1)
  zator_sha=$(sed -n 's/^ZATOR_SHA="\([^"]*\)"/\1/p' "$zator_env" 2>/dev/null | head -n 1)
  zator_web_sha=$(sed -n 's/^WEBUI_SHA="\([^"]*\)"/\1/p' "$zator_env" 2>/dev/null | head -n 1)
  zator_date=$(sed -n 's/^ZATOR_DATE="\([^"]*\)"/\1/p' "$zator_env" 2>/dev/null | head -n 1)
  zator_track=stable
  if [ -r /opt/z2r.conf ]; then
    configured=$(sed -n 's/^[[:space:]]*CHANNEL[[:space:]]*=[[:space:]]*//p' /opt/z2r.conf | tail -n 1 | tr -d '\r"' | tr '[:upper:]' '[:lower:]')
    case "$configured" in beta|stable) zator_track=$configured ;; esac
  fi
  [ -n "$zator_version" ] || zator_version=unknown
  [ -n "$zator_web_version" ] || zator_web_version=unknown
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$zator_version" "$zator_web_version" "$zator_sha" "$zator_web_sha" "$zator_date" "$zator_track"
}

read_zator_check() {
  local_data=$(zator_read_local)
  local_version=$(printf '%s\n' "$local_data" | cut -f1)
  local_web_version=$(printf '%s\n' "$local_data" | cut -f2)
  local_sha=$(printf '%s\n' "$local_data" | cut -f3)
  local_web_sha=$(printf '%s\n' "$local_data" | cut -f4)
  local_date=$(printf '%s\n' "$local_data" | cut -f5)
  channel=$(printf '%s\n' "$local_data" | cut -f6)
  if [ -s "$ZATOR_CHECK_CACHE" ]; then
    if /opt/bin/jq -e --arg sha "$local_sha" --arg webSha "$local_web_sha" --arg version "$local_version" --arg webVersion "$local_web_version" --arg channel "$channel" \
      '.installedSha==$sha and .installedWebSha==$webSha and .installed==$version and .webInstalled==$webVersion and .channel==$channel' "$ZATOR_CHECK_CACHE" >/dev/null 2>&1; then
      cat "$ZATOR_CHECK_CACHE"; return 0
    fi
  fi
  /opt/bin/jq -cn --arg installed "$local_version" --arg webInstalled "$local_web_version" --arg installedSha "$local_sha" --arg installedWebSha "$local_web_sha" --arg installedDate "$local_date" --arg channel "$channel" \
    '{installed:$installed,webInstalled:$webInstalled,installedSha:$installedSha,installedWebSha:$installedWebSha,installedDate:$installedDate,channel:$channel,latest:"",latestDate:"",available:false,webAvailable:false,checkedAt:0,checkRequired:true,error:"Проверка релиза ещё не выполнялась"}'
}

check_zator() {
  local_data=$(zator_read_local)
  local_version=$(printf '%s\n' "$local_data" | cut -f1); local_web_version=$(printf '%s\n' "$local_data" | cut -f2)
  local_sha=$(printf '%s\n' "$local_data" | cut -f3); local_web_sha=$(printf '%s\n' "$local_data" | cut -f4)
  local_date=$(printf '%s\n' "$local_data" | cut -f5); channel=$(printf '%s\n' "$local_data" | cut -f6)
  metadata=$(curl -fsSL --connect-timeout 4 --max-time 10 https://github.com/AloofLibra/zator/releases/download/latest/latest.json 2>/dev/null) || return 1
  release=$(printf '%s' "$metadata" | /opt/bin/jq -er '.release // empty' 2>/dev/null) || return 1
  if [ "$channel" != beta ] && printf '%s' "$release" | grep -qi beta; then
    releases=$(curl -fsS --connect-timeout 4 --max-time 10 'https://api.github.com/repos/AloofLibra/zator/releases?per_page=20' 2>/dev/null) || return 1
    for tag in $(printf '%s' "$releases" | /opt/bin/jq -r '.[] | select(.draft!=true and .prerelease!=true) | .tag_name' 2>/dev/null | /opt/bin/awk 'tolower($0) !~ /beta|latest/ {print}' | head -n 5); do
      case "$tag" in *[!A-Za-z0-9._+-]*) continue ;; esac
      candidate=$(curl -fsSL --connect-timeout 4 --max-time 8 "https://github.com/AloofLibra/zator/releases/download/$tag/latest.json" 2>/dev/null) || continue
      candidate_release=$(printf '%s' "$candidate" | /opt/bin/jq -r '.release // empty' 2>/dev/null)
      if [ -n "$candidate_release" ]; then metadata=$candidate; release=$candidate_release; break; fi
    done
  fi
  latest_sha=$(printf '%s' "$metadata" | /opt/bin/jq -r '.zatorSha // empty' 2>/dev/null)
  latest_web_sha=$(printf '%s' "$metadata" | /opt/bin/jq -r '.webuiSha // empty' 2>/dev/null)
  [ -n "$latest_sha" ] && [ -n "$latest_web_sha" ] || return 1
  latest_date=$(printf '%s' "$metadata" | /opt/bin/jq -r '.buildDate // .zatorDate // ""' 2>/dev/null)
  checked=$(date +%s)
  result=$(/opt/bin/jq -cn --arg installed "$local_version" --arg webInstalled "$local_web_version" --arg installedSha "$local_sha" --arg installedWebSha "$local_web_sha" --arg installedDate "$local_date" --arg channel "$channel" --arg latest "$release" --arg latestDate "$latest_date" --arg latestSha "$latest_sha" --arg latestWebSha "$latest_web_sha" --argjson checkedAt "$checked" \
    '{installed:$installed,webInstalled:$webInstalled,installedSha:$installedSha,installedWebSha:$installedWebSha,installedDate:$installedDate,channel:$channel,latest:$latest,latestDate:$latestDate,available:($installedSha!="" and $installedSha!=$latestSha),webAvailable:($installedWebSha!="" and $installedWebSha!=$latestWebSha),checkedAt:$checkedAt,source:"GitHub Releases",checkRequired:false}') || return 1
  printf '%s\n' "$result" > "$ZATOR_CHECK_CACHE.$$" && mv -f "$ZATOR_CHECK_CACHE.$$" "$ZATOR_CHECK_CACHE"
  printf '%s\n' "$result"
}

version_data() {
  opkg list-installed 2>/dev/null | /opt/bin/awk '$1=="xkeen" && $3!="(null)" {print $3; exit}'
}

xkeen_check_json() {
  xkeen_available=false
  if [ "$installed" != unknown ] && [ "$installed" != "$latest" ] &&
    opkg compare-versions "$installed" '<<' "$latest" >/dev/null 2>&1; then
    xkeen_available=true
  fi
  /opt/bin/jq -cn --arg installed "$installed" --arg latest "$latest" --argjson available "$xkeen_available" \
    --argjson checkedAt "$checked" '{installed:$installed,latest:$latest,available:$available,checkedAt:$checkedAt,source:"GitHub Releases"}'
}

check_xkeen() {
  installed=$(version_data)
  [ -n "$installed" ] || installed=unknown
  response=$(curl -fsS --connect-timeout 5 --max-time 12 -H 'Accept: application/vnd.github+json' https://api.github.com/repos/jameszeroX/xkeen/releases/latest 2>/dev/null)
  latest=$(printf '%s' "$response" | /opt/bin/jq -er '.tag_name // .name // empty' 2>/dev/null)
  [ -n "$latest" ] || return 1
  latest=${latest#v}
  case "$latest" in ''|*[!0-9A-Za-z._:+~-]*) return 1 ;; esac
  checked=$(date +%s)
  printf '%s\t%s\n' "$checked" "$latest" > "$STATE_DIR/xkeen-check.$$" &&
    mv -f "$STATE_DIR/xkeen-check.$$" "$STATE_DIR/xkeen-check"
  xkeen_check_json
}

read_xkeen_check() {
  installed=$1
  [ -n "$installed" ] || installed=unknown
  if [ -f "$STATE_DIR/xkeen-check" ]; then
    IFS="$(printf '\t')" read -r checked latest old_latest < "$STATE_DIR/xkeen-check"
    if [ -n "$old_latest" ]; then latest=$old_latest; fi
    case "$checked" in ''|*[!0-9]*) checked= ;; esac
    case "$latest" in ''|*[!0-9A-Za-z._:+~-]*) latest= ;; esac
    if [ -n "$checked" ] && [ -n "$latest" ]; then
      xkeen_check_json
      return
    fi
  fi
  /opt/bin/jq -cn --arg installed "$installed" '{installed:$installed,latest:"",available:false,checkedAt:0,source:"GitHub Releases",checkRequired:true}'
}

mihomo_version() {
  mihomo_pid=$(pidof mihomo 2>/dev/null | awk '{print $1}')
  case "$mihomo_pid" in
    ''|*[!0-9]*)
      mihomo_binary=/opt/sbin/mihomo
      mihomo_identity=$(stat -t "$mihomo_binary" 2>/dev/null | /opt/bin/awk 'END {if (NF>=15) print "file:" $(NF-13) ":" $(NF-7) ":" $(NF-2)}') ;;
    *)
      mihomo_binary=/proc/$mihomo_pid/exe
      mihomo_start=$(/opt/bin/awk '{print $22}' "/proc/$mihomo_pid/stat" 2>/dev/null)
      mihomo_identity="process:$mihomo_pid:$mihomo_start" ;;
  esac
  [ -x "$mihomo_binary" ] || return 1
  if [ -n "$mihomo_identity" ] && [ -r "$STATE_DIR/mihomo-version.cache" ]; then
    read -r mihomo_cached_identity mihomo_cached_version < "$STATE_DIR/mihomo-version.cache"
    if [ "$mihomo_identity" = "$mihomo_cached_identity" ] && [ -n "$mihomo_cached_version" ]; then printf '%s\n' "$mihomo_cached_version"; return 0; fi
  fi
  mihomo_detected=$("$mihomo_binary" -v 2>/dev/null | /opt/bin/awk '/^Mihomo / {for(i=1;i<=NF;i++) if($i=="Meta") {print $(i+1); exit}}')
  [ -n "$mihomo_detected" ] || return 1
  if [ -n "$mihomo_identity" ]; then
    printf '%s %s\n' "$mihomo_identity" "$mihomo_detected" > "$STATE_DIR/mihomo-version.cache.$$" && mv -f "$STATE_DIR/mihomo-version.cache.$$" "$STATE_DIR/mihomo-version.cache"
  fi
  printf '%s\n' "$mihomo_detected"
}
validator_state() (
  file=/opt/var/run/z2r-strategy-validator.pid
  [ -e "$file" ] || { echo down; return; }
  pid=$(cat "$file" 2>/dev/null)
  case "$pid" in ''|0*|*[!0-9]*) echo unknown; return ;; esac
  [ -d "/proc/$pid" ] || { echo down; return; }
  if tr '\000' '\n' < "/proc/$pid/cmdline" | awk -v script=/opt/zator/lua/strategy-validator.sh '
    NR==1 {shell=($0 ~ /(^|\/)(ba|a)?sh$/); worker=($0==script)}
    NR==2 && shell && $0==script {worker=1}
    END {exit !worker}'; then echo up; else echo unknown; fi
)

integrations() {
  if [ "${snapshot_force:-0}" = 1 ]; then "$APP_DIR/discover.sh" --force || return 1; else "$APP_DIR/discover.sh" || return 1; fi
  jq -Rn '[inputs|split(" ")|select(length==3)|{key:.[0],value:{script:.[1],port:(.[2]|tonumber)}}]|from_entries' "$STATE_DIR/integrations"
}
service_json() {
  service_packages=$1; service_upgrades=$2; service_processes=$3; service_listeners=$4; service_update=$5; service_mihomo=$6
  inventory=$(integrations) || return 1
  ttyd_present=false; command -v ttyd >/dev/null && ttyd_present=true
  validator_status=$(validator_state)
  /opt/bin/jq -cn --argjson packages "$service_packages" --argjson upgrades "$service_upgrades" --argjson processes "$service_processes" --argjson listeners "$service_listeners" --argjson update "$service_update" --arg cronBin "$(readlink -f /opt/sbin/crond)" --argjson ttydPresent "$ttyd_present" --argjson found "$inventory" --arg validatorStatus "$validator_status" --arg host "$LAN_IP" --arg mihomo "$service_mihomo" '
    def proc($name): any($processes[]; .name==$name and .state!="Z" and .state!="X");
    def tcpService($number; $owner):
      [$listeners[] | select(.protocol=="TCP" and .port==$number)] as $ports |
      if any($ports[]; .process==$owner) then "up"
      elif ($ports|length)>0 then "unknown"
      else "down" end;
    def packageVersion($name): ([ $packages[] | select(.name == $name) | .version ][0] // "");
    def packageUpdate($name): ([ $upgrades[] | select(.name == $name) ][0] // null);
    (packageVersion("xkeen") | if .=="" then "—" else . end) as $xver |
    (if $mihomo=="" then "не определена" else $mihomo end) as $mver |
    [
      {id:"xkeen",name:"XKeen · Mihomo",detail:("Прокси-клиент · Mihomo " + $mver),status:(if proc("mihomo") then "up" else "down" end),version:$xver,packageName:"xkeen",packageVersion:$xver,updateTracked:true,updateAvailable:($update.available == true or packageUpdate("xkeen") != null),updateVersion:(if $update.available == true then $update.latest else (packageUpdate("xkeen").available // "") end),updateMode:(if $update.available == true then "xkeen" else "opkg" end),controllable:true,group:"Прокси"},
      {id:"zapret2",name:"Zapret2 · nfqws2",detail:"Фильтрация сетевого трафика",status:(if proc("nfqws2") then "up" else "down" end),updateTracked:false,controllable:true,group:"Сеть"},
      {id:"xkeen-ui",name:"XKeen UI",detail:"Панель XKeen",port:$found["xkeen-ui"].port,status:tcpService($found["xkeen-ui"].port;"xkeen-ui"),updateTracked:false,controllable:true,group:"Панели"},
      {id:"z2r-ui",name:"Z2R",detail:"Панель Zator/Z2R",port:$found["z2r-ui"].port,status:tcpService($found["z2r-ui"].port;"uhttpd"),updateTracked:false,controllable:true,group:"Панели"},
      {id:"cron",name:"Entware cron",detail:"Расписание задач Entware, XKeen и Z2R",status:(if proc("crond") then "up" else "down" end),controllable:true,group:"Планировщик"},
      {id:"ssh",name:"SSH · Dropbear",detail:"Остановка SSH прервёт удалённое управление роутером",port:$found["ssh"].port,status:tcpService($found["ssh"].port;"dropbear"),packageName:"dropbear",packageVersion:packageVersion("dropbear"),updateTracked:true,updateAvailable:(packageUpdate("dropbear") != null),updateVersion:(packageUpdate("dropbear").available // ""),updateMode:"opkg",controllable:true,group:"Доступ"},
      {id:"validator",name:"Z2R Strategy Validator",detail:"Фоновая проверка стратегии Zapret2",status:$validatorStatus,controllable:true,group:"Сеть"},
      {id:"entware-httpd",name:"Entware uhttpd",detail:"Существующий веб-сервер Entware",port:$found["entware-httpd"].port,status:tcpService($found["entware-httpd"].port;"uhttpd"),packageName:"uhttpd_kn",packageVersion:packageVersion("uhttpd_kn"),updateTracked:true,updateAvailable:(packageUpdate("uhttpd_kn") != null),updateVersion:(packageUpdate("uhttpd_kn").available // ""),updateMode:"opkg",controllable:false,group:"Панели"},
      {id:"ttyd",name:"ttyd",detail:(if $ttydPresent then "Веб-терминал · ручное управление" else "Найден только сценарий запуска. Установите пакет ttyd в Entware и проверьте настройки доступа." end),port:$found["ttyd"].port,status:(if proc("ttyd") then tcpService($found["ttyd"].port;"ttyd") else "down" end),controllable:false,group:"Безопасность"},
      {id:"monitor",name:"Keenetic Control",detail:"Текущая панель мониторинга",port:4173,status:tcpService(4173;"uhttpd"),controllable:false,group:"Панели"}
    ] | map(select(.id as $k | $found|has($k)) |
      (if .port==0 then del(.port) elif .port and (.id=="xkeen-ui" or .id=="z2r-ui" or .id=="entware-httpd") then .href=("http://"+$host+":"+(.port|tostring)+"/") else . end) |
      (if .id=="cron" and $cronBin=="/opt/bin/busybox" then "busybox" elif .id=="ttyd" then "ttyd" else "" end) as $pkg |
      if $pkg!="" and packageVersion($pkg)!="" then . + {
        packageName:$pkg,packageVersion:packageVersion($pkg),updateTracked:true,
        updateAvailable:(packageUpdate($pkg)!=null),updateVersion:(packageUpdate($pkg).available // "")
      } else . end)'
}

# Keep the immutable opkg ownership index in RAM. Execute permissions and
# the current package set are checked on each snapshot.
service_owner_index() (
  signature=$(stat_signature /opt/lib/opkg/status /opt/lib/opkg/info)
  index=$STATE_DIR/service-owners.tsv
  if [ -n "$signature" ] && [ -f "$index" ] && IFS= read -r saved < "$index" && [ "$saved" = "$signature" ]; then
    tail -n +2 "$index"
    return
  fi
  tmp=$(mktemp "$STATE_DIR/service-owners.XXXXXX") || return 1
  trap 'rm -f "$tmp"' EXIT
  printf '%s\n' "$signature" > "$tmp" || return 1
  set -- /opt/lib/opkg/info/*.list
  [ -f "$1" ] || return 0
  /opt/bin/awk '
    /^\/opt\/etc\/init[.]d\/S[0-9][0-9][A-Za-z0-9._-]+$/ {
      owner=FILENAME; sub(/^.*\//,"",owner); sub(/[.]list$/,"",owner)
      script=$0; sub(/^.*\//,"",script)
      print script "\t" owner
    }' "$@" >> "$tmp" || return 1
  tail -n +2 "$tmp"
  if [ -n "$signature" ] && [ "$signature" = "$(stat_signature /opt/lib/opkg/status /opt/lib/opkg/info)" ]; then mv -f "$tmp" "$index"; fi
)

extra_service_json() {
  extra_packages=$1; extra_upgrades=$2; extra_processes=$3
  [ -f "$STATE_DIR/candidates.tsv" ] || { echo '[]'; return; }
  [ -s "$STATE_DIR/candidates.tsv" ] || { echo '[]'; return; }
  owners=$(service_owner_index) || return 1
  /opt/bin/jq -Rn --arg owners "$owners" --argjson packages "$extra_packages" --argjson upgrades "$extra_upgrades" --argjson processes "$extra_processes" '
    ($packages | map({key:.name,value:.version}) | from_entries) as $installed |
    ($upgrades | map({key:.name,value:.available}) | from_entries) as $updates |
    ($owners|split("\n")|map(split("\t")|select(length==2)|{key:.[0],value:.[1]})|from_entries) as $index |
    ([$processes[]|select(.entware and .state!="Z" and .state!="X")|.name|ascii_downcase]|unique) as $live |
    [inputs | split("\t") | select(length==3) |
      {script:.[0],prefix:.[1],process:(if .[2]=="-" then .[0][3:] else .[2] end)}] | group_by(.script) |
    map(length as $count | .[0] as $svc | $svc.script as $file |
      ($index[$file] // "") as $pkg | ($installed|has($pkg)) as $managed |
      ($svc.process | ascii_downcase) as $name |
      {id:("entware-"+$file),name:$svc.process,scriptName:$file,
       detail:((if $managed then "Пакет "+$pkg else "Локальная служба · только наблюдение" end) +
        (if $count>1 then " · конфликт S/K" elif $svc.prefix=="K" then " · автозапуск отключён" else "" end)),
       group:"Entware",status:(if ($live|index($name))!=null then "up" else "unknown" end),
       controllable:($managed and $count==1 and $svc.prefix=="S" and ($file|startswith("S0")|not))} +
      (if $managed then {packageName:$pkg,packageVersion:$installed[$pkg],updateTracked:true,
       updateAvailable:($updates|has($pkg)),updateVersion:($updates[$pkg] // ""),updateMode:"opkg"} else {} end))
  ' "$STATE_DIR/candidates.tsv"
}

firmware_json() {
  # /tmp is cleared on reboot, including firmware upgrades.
  firmware_cache="$STATE_DIR/firmware.json"
  if [ -s "$firmware_cache" ]; then cat "$firmware_cache"; return; fi
  firmware_data=$(ndmc -c 'show version' 2>/dev/null | /opt/bin/awk '
    /^[[:space:]]*(model|release|title):/ {
      key=$1; sub(/:$/,"",key)
      sub(/^[[:space:]]*[^:]+:[[:space:]]*/,"")
      print key "\t" $0
    }' | json_from_lines '[inputs | split("\t") | {key:.[0],value:.[1]}] | from_entries')
  if printf '%s' "$firmware_data" | /opt/bin/jq -e '.model and .release and .title' >/dev/null; then
    printf '%s\n' "$firmware_data" > "$firmware_cache.$$" && mv -f "$firmware_cache.$$" "$firmware_cache"
  fi
  printf '%s\n' "$firmware_data"
}

snapshot_uncached() {
  firmware_data=$(firmware_json)
  now=$(date +%s); iso_time=$(date '+%Y-%m-%d %H:%M:%S %z')
  uptime=$(cat /proc/uptime 2>/dev/null); load=$(cat /proc/loadavg 2>/dev/null)
  IFS= read -r cpu < /proc/stat; meminfo=$(cat /proc/meminfo 2>/dev/null)
  netdev=$(cat /proc/net/dev 2>/dev/null); disk=$(df -Pk /opt 2>/dev/null)
  entware=$(package_state) || return 1
  packages=$(printf '%s\n' "$entware" | /opt/bin/jq -c '.packages')
  upgrades=$(printf '%s\n' "$entware" | /opt/bin/jq -c '.upgrades')
  xkeen_version=$(printf '%s\n' "$packages" | /opt/bin/jq -r '.[] | select(.name=="xkeen") | .version')
  processes=$(process_json) && listeners=$(listener_json) || return 1
  feeds=$(feed_json); indices=$(index_json "$now"); (refresh_log_cache) || return 1
  opkg_refresh=
  if [ -s "$CATALOG_DIR/opkg-refresh.json" ]; then IFS= read -r opkg_refresh < "$CATALOG_DIR/opkg-refresh.json"; fi
  xkeen_update=$(read_xkeen_check "$xkeen_version")
  zator_update=$(read_zator_check)
  temperature=$(temperature_value)
  case "$temperature" in ''|*[!0-9]*) temperature_json=null ;; *) temperature_json=$temperature ;; esac
  mihomo_installed=$(mihomo_version)
  known_services=$(service_json "$packages" "$upgrades" "$processes" "$listeners" "$xkeen_update" "$mihomo_installed") || return 1
  boot_states=$(
    for pair in $(awk '$2~/^S[0-9][0-9]/{print $1":"$2}' "$STATE_DIR/integrations"); do
      boot_id=${pair%%:*}; boot_name=${pair#*:}; boot_on="/opt/etc/init.d/$boot_name"; boot_off="/opt/etc/init.d/K${boot_name#S}"
      boot_status=unknown
      if [ -e "$boot_on" ] || [ -L "$boot_on" ]; then
        if [ -e "$boot_off" ] || [ -L "$boot_off" ]; then boot_status=conflict
        elif [ ! -x "$boot_on" ] || grep -q '^ENABLED=no' "$boot_on" 2>/dev/null; then boot_status=manual
        else boot_status=enabled; fi
      elif [ -e "$boot_off" ] || [ -L "$boot_off" ]; then boot_status=disabled; fi
      printf '%s\t%s\n' "$boot_id" "$boot_status"
    done | /opt/bin/jq -Rn '[inputs | split("\t") | {key:.[0],value:.[1]}] | from_entries'
  )
  extra_services=$(extra_service_json "$packages" "$upgrades" "$processes") || return 1
  registry_source=/dev/null
  [ ! -f "$registry_file" ] || registry_source=$registry_file
  /opt/bin/jq -cn \
    --argjson version "$firmware_data" --arg time "$iso_time" \
    --argjson now "$now" --arg uptime "$uptime" --arg load "$load" --arg cpu "$cpu" --arg meminfo "$meminfo" \
    --arg netdev "$netdev" --arg disk "$disk" --argjson processes "$processes" --arg lan "${LAN_IP:-}" --argjson listeners "$listeners" \
    --argjson entware "$entware" --argjson feeds "$feeds" --argjson indices "$indices" --arg refresh "$opkg_refresh" \
    --slurpfile logs "$LOGS_CACHE" --rawfile inventory "$STATE_DIR/integrations" --rawfile registry "$registry_source" --argjson known "$known_services" --argjson boot "$boot_states" --argjson extra "$extra_services" --argjson xkeenUpdate "$xkeen_update" --argjson zatorUpdate "$zator_update" --argjson temperature "$temperature_json" \
    '{schema:3,lanIp:$lan,model:($version.model // ""),firmware:($version.release // ""),firmwareTitle:($version.title // ""),time:$time,now:$now,uptime:$uptime,load:$load,cpu:$cpu,meminfo:$meminfo,netdev:$netdev,disk:$disk,temperatureC:$temperature,processes:$processes,listeners:$listeners,packages:$entware.packages,upgrades:$entware.upgrades,upgradeCheckOk:$entware.upgradeCheckOk,opkgRefresh:(try ($refresh|fromjson) catch null),feeds:$feeds,indices:$indices,logs:$logs[0],integrations:($inventory|split("\n")|map(split(" ")[0]|select(.!=null and .!="" and .!="epoch"))),
      registry:(if $registry=="" then null else try ($registry|fromjson) catch {invalid:true} end),
      services:(($known|map(.+{autostart:($boot[.id] // "unknown")}))+$extra),xkeenUpdate:$xkeenUpdate,zatorUpdate:$zatorUpdate,connected:true}'
}

snapshot_cache_valid() {
  [ -s "$SNAPSHOT_CACHE" ] || return 1
  snapshot_now=$(date +%s)
  snapshot_modified=$(stat -t "$SNAPSHOT_CACHE" 2>/dev/null | /opt/bin/awk 'NF >= 13 {print $13}')
  case "$snapshot_modified" in ''|*[!0-9]*) return 1 ;; esac
  snapshot_age=$((snapshot_now - snapshot_modified))
  [ "$snapshot_age" -ge 0 ] && [ "$snapshot_age" -lt "$SNAPSHOT_TTL" ]
}

snapshot() {
  snapshot_force=${1:-0}
  snapshot_ok=true
  if [ "$snapshot_force" != 1 ] && snapshot_cache_valid; then cat "$SNAPSHOT_CACHE"; return 0; fi
  if mkdir "$SNAPSHOT_LOCK" 2>/dev/null; then
    printf '%s\n' "$$" > "$SNAPSHOT_LOCK/pid"
    if [ "$snapshot_force" != 1 ] && snapshot_cache_valid; then
      cat "$SNAPSHOT_CACHE"
    else
      snapshot_tmp="$SNAPSHOT_CACHE.$$"
      snapshot_ok=false
      if snapshot_uncached > "$snapshot_tmp" && [ -s "$snapshot_tmp" ]; then
        if mv -f "$snapshot_tmp" "$SNAPSHOT_CACHE"; then
          cat "$SNAPSHOT_CACHE"
        else
          cat "$snapshot_tmp"
        fi
        snapshot_ok=true
      fi
      rm -f "$snapshot_tmp"
    fi
    rm -f "$SNAPSHOT_LOCK/pid"
    rmdir "$SNAPSHOT_LOCK" 2>/dev/null
    [ "$snapshot_ok" != false ]
    return $?
  fi
  snapshot_wait=0
  while [ "$snapshot_wait" -lt 4 ]; do
    if [ ! -d "$SNAPSHOT_LOCK" ] && snapshot_cache_valid; then cat "$SNAPSHOT_CACHE"; return 0; fi
    snapshot_pid=$(cat "$SNAPSHOT_LOCK/pid" 2>/dev/null)
    case "$snapshot_pid" in ''|*[!0-9]*) snapshot_pid= ;; esac
    if [ -n "$snapshot_pid" ] && ! kill -0 "$snapshot_pid" 2>/dev/null; then
      rm -f "$SNAPSHOT_LOCK/pid"
      rmdir "$SNAPSHOT_LOCK" 2>/dev/null
      snapshot "$snapshot_force"
      return $?
    fi
    sleep 1
    snapshot_wait=$((snapshot_wait + 1))
  done
  return 1
}

# For the two known jobs, preserve the schedule and run the original command
# in cron's environment. The appended recorder cannot change its exit code.
cron_job_lines() {
  awk -v mode="$1" -v job="${2:-}" -v enabled="${3:-}" '
    BEGIN {
      cmd["xkeen"]="/opt/sbin/xkeen -ug"
      cmd["zapret2"]="/opt/zapret2/ipset/get_config.sh"
      for (id in cmd)
        tracked[id]="read km_start km_idle < /proc/uptime; " cmd[id] "; km_rc=$?; /opt/share/keenetic-monitor/availability.sh --cron-result " id " \"$km_start\" \"$km_rc\"; exit \"$km_rc\""
    }
    {
      line=$0; matched=""; isTracked=0
      if (match(line,/^[[:space:]]*[^#[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+/)) {
        prefix=substr(line,1,RLENGTH); command=substr(line,RLENGTH+1)
        for (id in cmd) if (command==cmd[id] || command==tracked[id]) {
          matched=id; isTracked=(command==tracked[id]); break
        }
      }
      if (mode=="list") {
        if (length(line)) print matched "|" isTracked "|" (matched!="" ? prefix cmd[matched] : line)
      } else {
        if (matched==job) {
          count++
          line=prefix (enabled=="true" ? tracked[job] : cmd[job])
        }
        print line
      }
    }
    END {if (mode=="edit" && count!=1) exit 1}'
}

post_body() {
  length=${CONTENT_LENGTH:-0}
  case "$length" in ''|*[!0-9]*) fail 'Неверная длина запроса.' ;; esac
  case "&${QUERY_STRING:-}&" in *'&file-write=1&'*) post_limit=3000000 ;; *'&restore=1&'*) post_limit=20000 ;; *'&registry=1&'*) post_limit=32768 ;; *'&sites=1&'*) post_limit=8192 ;; *) post_limit=4096 ;; esac
  [ "$length" -le "$post_limit" ] || fail 'Слишком большой запрос.' '413 Payload Too Large'
  body=$(cat)
  action=$(printf '%s' "$body" | /opt/bin/jq -ser 'select(length==1) | .[0] | objects | .action | strings') || fail 'Некорректный JSON.'
  case "$action" in
    files-write|files-upload-chunk)
      file_body=$body
      body=$(printf '%s' "$file_body" | /opt/bin/jq -c 'del(.data)') || fail 'Некорректный JSON.' ;;
  esac
}

decode_file_data() {
  # Avoid expanding a multi-megabyte string into an array of Unicode code points.
  (set -o pipefail
    printf '%s' "$file_body" | /opt/bin/jq -jer --argjson limit "$1" '
      .data | strings | select(length <= $limit and length % 4 == 0) |
      select(index("\u0000") == null and index("\n") == null) |
      select(rtrimstr("=") | rtrimstr("=") | contains("=") | not)
    ' | /opt/bin/awk '/[^A-Za-z0-9+\/=]/ {exit 1} {printf "%s",$0}' | /opt/bin/base64 -d
  )
}

directory_entries() {
  # NUL-delimited input preserves arbitrary names. The common path uses only
  # shell builtins per entry, with base64 reserved for names containing CR/LF.
  if /opt/bin/find "$file_target" -maxdepth 0 -printf '' 2>/dev/null; then
    /opt/bin/find "$file_target" -mindepth 1 -maxdepth 1 -printf '%y\t%s\t%f\0'
  else
    for item in "$file_target"/* "$file_target"/.[!.]* "$file_target"/..?*; do
      [ -e "$item" ] || [ -L "$item" ] || continue
      size=0
      if [ -L "$item" ]; then kind=l
      elif [ -d "$item" ]; then kind=d
      elif [ -f "$item" ]; then kind=f; size=$(stat -t "$item" | /opt/bin/awk 'END {print $(NF-13)}')
      else kind=o; fi
      printf '%s\t%s\t%s\0' "$kind" "${size:-0}" "${item##*/}"
    done
  fi
}

file_resolve() {
  file_volume=$(printf '%s' "$body" | /opt/bin/jq -r '.volume // empty')
  file_relative=$(printf '%s' "$body" | /opt/bin/jq -r '.path // empty')
  case "$file_volume" in ''|*[!A-Za-z0-9._-]*|.|..) fail 'Неверный накопитель.' ;; esac
  file_root="/tmp/mnt/$file_volume"
  [ ! -L "$file_root" ] && [ -d "$file_root" ] || fail 'Накопитель недоступен.' '404 Not Found'
  awk -v p="$file_root" '$1 ~ /^\/dev\// && $2==p {found=1} END {exit !found}' /proc/mounts || fail 'Накопитель не подключён.' '404 Not Found'
  case "$file_relative" in /*|*/|*//*|*\\*|..|../*|*/..|*/../*|.|./*|*/.|*/./*) fail 'Недопустимый путь.' ;; esac
  printf '%s' "$file_relative" | /opt/bin/jq -Rs -e 'explode | all(.[]; .>=32 and .!=127)' >/dev/null 2>&1 || fail 'Недопустимые символы пути.'
  file_target=$file_root
  if [ -n "$file_relative" ]; then
    old_ifs=$IFS; IFS=/; set -f; set -- $file_relative; set +f; IFS=$old_ifs
    for file_component do
      file_target="$file_target/$file_component"
      [ ! -L "$file_target" ] || fail 'Символические ссылки в проводнике не открываются.' '403 Forbidden'
      [ ! "$file_target" -ef /opt/etc/keenetic-control-bot ] && [ ! "$file_target" -ef /opt/etc/keenetic-control-bot/token ] || fail 'Закрытый каталог Telegram.' '403 Forbidden'
      [ ! "$file_target" -ef "$APP_DIR" ] && [ ! "$file_target" -ef "$CATALOG_DIR" ] || fail 'Закрытый каталог панели.' '403 Forbidden'
      [ ! "$file_target" -ef "$dns_private" ] || fail 'Это закрытый каталог панели.' '403 Forbidden'
      [ ! "$file_target" -ef "$dns_token_file" ] || fail 'Это закрытый файл панели.' '403 Forbidden'
      [ ! "$file_target" -ef "$dns_owned" ] || fail 'Это служебный каталог записей DNS.' '403 Forbidden'
    done
  fi
}

restore_map() {
  restore_entry=$1; restore_root=${restore_entry%%/*}
  case "$restore_root" in backup.*) restore_number=${restore_root#backup.}; case "$restore_number" in ''|*[!0-9]*) return 1 ;; esac ;; *) return 1 ;; esac
  case "$restore_entry" in "$restore_root"/config/*) restore_rel=${restore_entry#"$restore_root"/config/} ;; *) return 1 ;; esac
  case "$restore_rel" in
    opkg.conf) restore_target=/opt/etc/opkg.conf ;;
    z2r.conf) restore_target=/opt/z2r.conf ;;
    opkg/*|zapret2/*|xkeen/*|mihomo/*)
      restore_group=${restore_rel%%/*}; restore_name=${restore_rel#*/}
      case "$restore_name" in ''|.*|*[!A-Za-z0-9._-]*) return 1 ;; esac
      case "$restore_group:$restore_name" in opkg:*.conf|zapret2:config|zapret2:*.conf|xkeen:*.conf|mihomo:*.yaml|mihomo:*.yml) ;; *) return 1 ;; esac
      restore_target="/opt/etc/$restore_group/$restore_name" ;;
    *) return 1 ;;
  esac
  return 0
}
restore_archive_check() {
  file_resolve
  [ -f "$file_target" ] && [ -r "$file_target" ] || fail 'Архив недоступен.' '404 Not Found'
  case "$file_target" in *.tar.gz) ;; *) fail 'Выберите архив .tar.gz.' ;; esac
  restore_size=$(stat -t "$file_target" 2>/dev/null | /opt/bin/awk 'END {if (NF>=15) print $(NF-13)}')
  case "$restore_size" in ''|*[!0-9]*) fail 'Не удалось определить размер архива.' ;; esac
  [ "$restore_size" -le 8388608 ] || fail 'Архив для восстановления ограничен 8 МБ.' '413 Payload Too Large'
  restore_list="$STATE_DIR/restore-list.$$"
  tar -tzf "$file_target" > "$restore_list" 2>/dev/null || { rm -f "$restore_list"; fail 'Не удалось прочитать архив.'; }
  [ "$(wc -l < "$restore_list")" -le 3000 ] || { rm -f "$restore_list"; fail 'Слишком много записей в архиве.'; }
  restore_types="$STATE_DIR/restore-types.$$"
  tar -tvzf "$file_target" > "$restore_types" 2>/dev/null || { rm -f "$restore_list" "$restore_types"; fail 'Не удалось проверить архив.'; }
  if /opt/bin/awk 'substr($0,1,1)!="-" && substr($0,1,1)!="d" {bad=1} END {exit !bad}' "$restore_types"; then
    rm -f "$restore_list" "$restore_types"; fail 'Архив содержит ссылки или специальные файлы.'
  fi
  rm -f "$restore_types"
}

request_host=$(printf '%s' "${HTTP_HOST:-}" | tr '[:upper:]' '[:lower:]')
forwarded_host=$(printf '%s' "${HTTP_X_FORWARDED_HOST:-}" | tr '[:upper:]' '[:lower:]')
request_origin=
remote_proxy_peer=no
case "${REMOTE_ADDR:-}" in
  127.0.0.1|::1|"$LAN_IP"|::ffff:127.0.0.1|"::ffff:$LAN_IP") remote_proxy_peer=yes ;;
esac
remote_route_host=no
host_matches_remote() {
  host_candidate=$1
  case "$host_candidate" in
    "$REMOTE_HOST") return 0 ;;
    "$REMOTE_HOST":*)
      host_port=${host_candidate#"$REMOTE_HOST:"}
      case "$host_port" in ''|*[!0-9]*) return 1 ;; esac
      [ "${#host_port}" -le 5 ]
      return ;;
    *) return 1 ;;
  esac
}
if [ -n "$REMOTE_HOST" ]; then
  if host_matches_remote "$request_host"; then remote_route_host=yes; fi
  if [ "$remote_proxy_peer" = yes ]; then
    if host_matches_remote "$forwarded_host"; then remote_route_host=yes; fi
    case "$request_host" in
      127.0.0.1|127.0.0.1:4173|localhost:4173|"$LAN_IP"|"$LAN_IP":4173) remote_route_host=yes ;;
    esac
  fi
fi
if [ "${REMOTE_ADDR:-}" = 127.0.0.1 ] && [ "$request_host" = localhost:4173 ] && [ -z "$forwarded_host" ]; then
  request_origin=http://localhost:4173
elif [ "$remote_proxy_peer" = yes ] && [ "$remote_route_host" = yes ]; then
  request_origin="https://$REMOTE_HOST"
elif [ "$request_host" = "$(printf '%s' "$LAN_IP:4173" | tr '[:upper:]' '[:lower:]')" ]; then
  request_origin="http://$LAN_IP:4173"
elif [ "$remote_route_host" = yes ]; then
  request_origin="https://$REMOTE_HOST"
else
  fail "Откройте панель по адресу $LAN_IP:4173." '403 Forbidden'
fi
limit_runtime_log

action=$(printf '%s' "$QUERY_STRING" | sed -n 's/^action=//p' | cut -d '&' -f 1)
if [ "$REQUEST_METHOD" = POST ]; then
  if [ -n "${HTTP_ORIGIN:-}" ]; then
    [ "$HTTP_ORIGIN" = "$request_origin" ] || fail 'Отклонён запрос из другого источника.' '403 Forbidden'
  else
    [ "$remote_proxy_peer" = yes ] && [ "$request_host" = 127.0.0.1 ] && [ -n "$REMOTE_HOST" ] ||
      fail 'Отклонён запрос без Origin.' '403 Forbidden'
  fi
  post_content_type=$(printf '%s' "${CONTENT_TYPE:-}" | tr '[:upper:]' '[:lower:]')
  case "$post_content_type" in
    application/json|application/json\;*) ;;
    *) fail 'Разрешены только POST-запросы с Content-Type: application/json.' '415 Unsupported Media Type' ;;
  esac
  post_body
  if [ -d "$STATE_DIR/release.lock" ] && [ -d "$STATE_DIR/action.lock" ] && [ "$action" != keenetic-access-probe ]; then
    fail 'Идёт установка панели. Повторите после перезапуска.' '409 Conflict'
  fi
  [ "$length" -le 4096 ] || { [ "$action" = registry-save ] && [ "$length" -le 32768 ]; } || { [ "$action" = site-save ] && [ "$length" -le 8192 ]; } || [ "$action" = 'files-write' ] || [ "$action" = 'files-upload-chunk' ] || [ "$action" = 'backup-restore' ] || fail 'Слишком большой запрос.' '413 Payload Too Large'
fi

if [ "$REQUEST_METHOD" = GET ]; then
  case "$action" in
    dns-settings)
      settings=$(dns_settings) || fail 'Не удалось прочитать конфигурацию DNS KeeneticOS.' '503 Service Unavailable'
      reply '200 OK' "$settings"
      ;;
    dns-benchmark)
      reply '200 OK' "$(benchmark_status)"
      ;;
    health)
      version=$(cat "$APP_DIR/VERSION" 2>/dev/null) || fail 'Не найден файл версии.' '503 Service Unavailable'
      reply '200 OK' "$(/opt/bin/jq -cn --arg version "$version" '{ok:true,version:$version}')"
      ;;
    telegram-status)
      bot_dir=/opt/etc/keenetic-control-bot
      mode=off
      if [ -s "$bot_dir/token" ]; then
        mode=unpaired
        if [ -s "$bot_dir/invite" ] && [ "$(cut -d' ' -f1 "$bot_dir/invite")" -gt "$(date +%s)" ]; then mode=waiting; fi
        [ ! -s "$bot_dir/owner" ] || mode=linked
      fi
      scheduled=false
      crontab -l 2>/dev/null | grep -q 'telegram.sh check ' && pidof crond >/dev/null && scheduled=true
      report=$(cat "$STATE_DIR/bot-result.json" 2>/dev/null) || report='{}'
      queued=$(ls "$bot_dir"/queue/[0-9]* 2>/dev/null | wc -l)
      settings=$(cat "$bot_dir/settings.json" 2>/dev/null) || settings='{"fast":true,"alerts":true,"updates":true,"notes":true,"sites":["youtube","chatgpt","telegram","whatsapp"]}'
      listening=false
      pid=$(cat "$STATE_DIR/listener.pid" 2>/dev/null)
      case "$pid" in ''|*[!0-9]*) ;; *) if [ -r "/proc/$pid/cmdline" ] && tr '\000' ' ' < "/proc/$pid/cmdline" | grep -q 'telegram.sh listen '; then listening=true; fi ;; esac
      problem=false; [ ! -s "$STATE_DIR/bot-poll-error" ] || problem=true
      reply '200 OK' "$(jq -cn --arg mode "$mode" --argjson scheduled "$scheduled" --argjson queued "$queued" --argjson report "$report" --argjson settings "$settings" --argjson listening "$listening" --argjson problem "$problem" '{mode:$mode,scheduled:$scheduled,queued:$queued,report:($report|{at,errors}),settings:$settings,listening:$listening,problem:$problem}')"
      ;;
    release-status)
      result=$("$APP_DIR/install.sh" --status 2>/dev/null) || fail 'Не удалось прочитать состояние обновлений панели.' '503 Service Unavailable'
      reply '200 OK' "$result"
      ;;
    cron-list)
      cron_file=/opt/var/spool/cron/crontabs/root
      [ ! -e "$cron_file" ] || [ -r "$cron_file" ] || fail 'Не удалось прочитать crontab.' '503 Service Unavailable'
      cron_lines=$(if [ -r "$cron_file" ]; then /opt/bin/crontab -l 2>/dev/null; fi) || fail 'Не удалось прочитать задания cron.' '503 Service Unavailable'
      case "&$QUERY_STRING&" in
        *'&details=1&'*)
          rows=$(printf '%s\n' "$cron_lines" | cron_job_lines list | jq -Rn '[inputs | split("|") | {job:.[0],tracked:(.[1]=="1"),line:(.[2:]|join("|"))}]')
          results=$(for job in xkeen zapret2; do
            [ ! -s "$CATALOG_DIR/cron-result-$job.json" ] || jq -c 'objects' "$CATALOG_DIR/cron-result-$job.json" 2>/dev/null
          done | jq -s 'map({key:.job,value:.})|from_entries')
          result=$(jq -cn --argjson rows "$rows" --argjson results "$results" '{rows:$rows,results:$results}')
          ;;
        *) result=$(printf '%s\n' "$cron_lines" | /opt/bin/jq -Rn '[inputs | select(length>0)]') ;;
      esac
      reply '200 OK' "$result"
      ;;
    z2r-status)
      cfg_date() {
        sed -n 's/^# Last modified:[[:space:]]*//p' "$1" 2>/dev/null | head -1 | tr -d '\r' | grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}( UTC)?$'
      }
      live=$(cfg_date /opt/zapret2/config)
      ref=$(cfg_date /opt/zapret2/config.default)
      backup=$(ls /opt/zator_backup/z2r_backup_*.tar 2>/dev/null | tail -1)
      reply '200 OK' "$(jq -cn --arg live "$live" --arg ref "$ref" --arg backup "$backup" '{installed:$live,latest:$ref,backup:$backup,available:(if $live=="" or $ref=="" then null else $ref>$live end)}')"
      ;;
    release-notes)
      component=$(printf '%s' "$QUERY_STRING" | sed -n 's/.*[&]component=\([^&]*\).*/\1/p')
      case "$component" in
        zator) repo=AloofLibra/zator; tag=$(jq -r '.latest' "$ZATOR_CHECK_CACHE") ;;
        xkeen) repo=jameszeroX/xkeen; tag=$(cut -f2 "$STATE_DIR/xkeen-check") ;;
        zapret2|mihomo|xkeen-ui)
          meta=$STATE_DIR/component-$component.json
          tag=$(jq -r '.latest' "$meta")
          channel=$(jq -r '.channel' "$meta")
          case "$component:$channel" in
            zapret2:MarkinAlexander|zapret2:bol-van) repo=$channel/zapret2 ;;
            mihomo:*) repo=MetaCubeX/mihomo; [ "$channel" != alpha ] || tag=Prerelease-Alpha ;;
            xkeen-ui:*) repo=zxc-rv/XKeen-UI ;;
            *) fail 'Неизвестный источник.' ;;
          esac ;;
        *) fail 'Неизвестный выпуск.' ;;
      esac
      case "$tag" in ''|null|.*|*[!0-9A-Za-z._+-]*) fail 'Сначала проверьте версии.' ;; esac
      out=$STATE_DIR/notes-$component.json
      if [ -s "$out" ] && jq -e --arg key "$repo/$tag" --argjson now "$(date +%s)" '.key==$key and .at>$now-21600' "$out" >/dev/null; then
        reply '200 OK' "$(cat "$out")"; exit 0
      fi
      notes=$(curl -qfsSL --max-time 15 --max-filesize 3145728 "https://api.github.com/repos/$repo/releases/tags/$tag" |
        jq -ce --arg key "$repo/$tag" --argjson now "$(date +%s)" 'select(.tag_name) | {key:$key,at:$now,body:((.body // "")[:6000]),tag:.tag_name}') || fail 'Описание выпуска недоступно.'
      printf '%s\n' "$notes" > "$out.$$" && mv -f "$out.$$" "$out"
      reply '200 OK' "$notes"
      ;;
    component-check)
      component=$(printf '%s' "$QUERY_STRING" | sed -n 's/.*[&]component=\([^&]*\).*/\1/p')
      case "$component" in
        keenetic) identity=boot ;;
        zapret2) identity=$(stat_signature /opt/zapret2/nfq2/nfqws2 /opt/zator/extra_strats/cache/zapret2_flavor) ;;
        mihomo) identity=$(mihomo_version) ;;
        xkeen-ui) identity=$(stat_signature /opt/sbin/xkeen-ui) ;;
        *) fail 'Неизвестный компонент.' ;;
      esac
      cache=$STATE_DIR/component-$component.json
      now=$(date +%s)
      case "&$QUERY_STRING&" in
        *'&refresh=1&'*) ;;
        *) if [ -s "$cache" ] && [ -n "$identity" ] && jq -e --arg key "$identity" --argjson now "$now" '.identity==$key and .checkedAt<=$now and .checkedAt>$now-21600' "$cache" >/dev/null 2>&1; then
             reply '200 OK' "$(cat "$cache")"; exit 0
           fi ;;
      esac
      channel=stable; stable=''; current_build=''; latest_build=''
      case "$component" in
        keenetic)
          for delay in 0 1 2 3; do
            [ "$delay" = 0 ] || sleep "$delay"
            pair=$(ndmc -c 'components list' 2>/dev/null | awk '
              $1=="component:" {exit}
              $1=="firmware:" {section="remote";next}
              $1=="local:" {section="local";next}
              $1=="version:" && section {v[section]=$2}
              $1=="title:" && section {sub(/^[ \t]*title:[ \t]*/,"");t[section]=$0}
              END {if(v["remote"] && v["local"]) print v["local"] "|" v["remote"] "|" t["local"] "|" t["remote"]}')
            [ -z "$pair" ] || break
          done
          [ -n "$pair" ] || fail 'KeeneticOS ещё не вернула список версий.' '503 Service Unavailable'
          IFS='|' read -r current_build latest_build installed latest <<EOF
$pair
EOF
          installed=${installed:-$current_build}
          latest=${latest:-$latest_build}
          channel=KeeneticOS ;;
        zapret2)
          installed=$(/opt/zapret2/nfq2/nfqws2 --version 2>&1 | awk '/github version/ {print $3;exit}')
          [ -n "$installed" ] || fail 'Не удалось прочитать версию nfqws2.'
          case "$(head -n1 /opt/zator/extra_strats/cache/zapret2_flavor 2>/dev/null | tr -d ' \r\n')" in
            fork) channel=MarkinAlexander ;;
            *) channel=bol-van ;;
          esac
          latest=$(curl -fsSL --connect-timeout 4 --max-time 12 "https://api.github.com/repos/$channel/zapret2/releases/latest" | jq -r '.tag_name // empty') ;;
        mihomo)
          installed=$identity
          case "$installed" in
            alpha-*)
              channel=alpha
              latest=$(curl -fsSL --connect-timeout 4 --max-time 15 'https://api.github.com/repos/MetaCubeX/mihomo/releases/tags/Prerelease-Alpha' | jq -r '.assets[].name' | awk 'match($0,/alpha-[0-9a-fA-F]+/){print substr($0,RSTART,RLENGTH); exit}')
              [ -n "$latest" ] || latest=$(curl -fsSL --connect-timeout 4 --max-time 12 https://github.com/MetaCubeX/mihomo/releases/download/Prerelease-Alpha/version.txt | tr -d '\r\n')
              printf '%s\n' "$latest" | grep -Eq '^alpha-[0-9a-fA-F]+$' || fail 'Нет версии alpha Mihomo.' ;;
            v[0-9]*|[0-9]*)
              latest=$(curl -fsSL --connect-timeout 4 --max-time 12 'https://api.github.com/repos/MetaCubeX/mihomo/releases/latest' | jq -r '.tag_name // empty') ;;
            *) fail 'Неизвестная версия Mihomo.' ;;
          esac ;;
        xkeen-ui)
          installed=$(/opt/sbin/xkeen-ui --version 2>/dev/null | awk '/XKeen UI v/ {print $3; exit}')
          [ -n "$installed" ] || fail 'Версия XKeen UI не определена.'
          tags=$(curl -fsSL --connect-timeout 4 --max-time 15 'https://api.github.com/repos/zxc-rv/XKeen-UI/releases?per_page=10' |
            jq -r '[.[] | select(.draft!=true)] | [(map(select(.prerelease!=true))[0].tag_name // ""), (.[0].tag_name // "")] | join("|")')
          stable=${tags%%|*}
          latest=$stable
          case "$installed" in *-*) channel=beta; latest=${tags#*|} ;; esac ;;
      esac
      [ -n "$latest" ] || fail 'Источник не вернул версию релиза.' '502 Bad Gateway'
      result=$(jq -cn --arg installed "$installed" --arg latest "$latest" --arg channel "$channel" --arg stable "$stable" --arg key "$identity" --arg build "$current_build" --arg target "$latest_build" --argjson checkedAt "$now" \
        '{installed:$installed,latest:$latest,channel:$channel,stable:$stable,identity:$key,installedBuild:$build,latestBuild:$target,checkedAt:$checkedAt}') || fail 'Не удалось обработать версию.'
      printf '%s\n' "$result" > "$cache.$$" && mv -f "$cache.$$" "$cache"
      reply '200 OK' "$result"
      ;;
    snapshot)
      case "&$QUERY_STRING&" in *'&fresh=1&'*) snapshot_force=1 ;; *) snapshot_force=0 ;; esac
      result=$(snapshot "$snapshot_force") || {
        echo "$(date '+%Y-%m-%d %H:%M:%S') snapshot failed" >&2
        fail 'Не удалось подготовить снимок системы. Повторите запрос.' '503 Service Unavailable'
      }
      reply '200 OK' "$result"
      ;;
    xkeen-check)
      result=$(check_xkeen) && reply '200 OK' "$result" || fail 'Не удалось получить версию XKeen из GitHub. Попробуйте позже.' '502 Bad Gateway'
      ;;
    zator-check)
      case "&$QUERY_STRING&" in *'&refresh=1&'*) result=$(check_zator) && reply '200 OK' "$result" || fail 'Не удалось проверить релиз Zator в GitHub. Проверьте соединение и попробуйте позже.' '502 Bad Gateway' ;; *)
        result=$(read_zator_check)
        checked=$(printf '%s' "$result" | /opt/bin/jq -r '.checkedAt // 0')
        now=$(date +%s)
        if [ "$checked" -gt 0 ] && [ $((now - checked)) -lt 21600 ]; then reply '200 OK' "$result"; else result=$(check_zator) && reply '200 OK' "$result" || fail 'Не удалось проверить релиз Zator в GitHub. Проверьте соединение и попробуйте позже.' '502 Bad Gateway'; fi
      esac
      ;;
    site-config)
      reply '200 OK' "$(site_info)" ;;
    router-domain)
      # Read only the assigned DNS label, not account or tunnel information.
      ndmc -c 'show ndns' 2>/dev/null | awk '
        $1=="name:" && !name {name=tolower($2)}
        $1=="domain:" && !zone {zone=tolower($2)}
        $1=="updated:" && !updated {updated=$2}
        $1=="access:" && !access {access=$2}
        END {
          if(name~/^[a-z0-9][a-z0-9-]*$/ && length(name)<=63 && zone~/^[a-z0-9.-]+$/ && index(zone,".") && length(zone)<180)
            print name "." zone,updated=="yes"?1:0,access=="cloud"?"cloud":access=="direct"?"direct":"auto"
        }' | {
          read -r domain updated access || domain=''
          reply '200 OK' "$(jq -cn --arg d "$domain" --arg s "$updated" --arg a "$access" '{domain:$d,updated:($s=="1"),access:$a}')"
        }
      exit ;;
    owner-info)
      info=$("$APP_DIR/owner.sh" show) || fail 'Недоступны настройки владельца.'
      reply '200 OK' "$info" ;;
    panel-diagnostics)
      report=$(panel_diagnostics) || fail 'Самопроверка недоступна.'
      reply '200 OK' "$report" ;;
    network-alerts)
      conflicts=$(conflict_status) || conflicts=null
      counters=$(dns_inventory) || counters=null
      reply '200 OK' "{\"conflicts\":$conflicts,\"servers\":$counters}" ;;
    dns-summary)
      servers=$(dns_inventory) || fail 'Статистика DNS недоступна.' '503 Service Unavailable'
      reply '200 OK' "$servers" ;;
    network)
      result=$(network_json) && reply '200 OK' "$result" || fail 'Не удалось прочитать ARP-таблицу и маршруты.' '503 Service Unavailable'
      ;;
    storage-health)
      storage_mount=$(/opt/bin/awk '$2=="/opt" {print $1 " " $4; exit}' /proc/mounts)
      storage_device=${storage_mount%% *}; storage_options=${storage_mount#* }
      storage_disk=$(printf '%s' "$storage_device" | sed 's/[0-9][0-9]*$//')
      storage_name=${storage_disk##*/}; storage_model=$(cat "/sys/block/$storage_name/device/model" 2>/dev/null | tr -d '\r\n')
      storage_df=$(df -Pk /opt 2>/dev/null | tail -n 1)
      storage_errors=$(dmesg 2>/dev/null | tail -n 400 | /opt/bin/awk -v dev="$storage_name" 'BEGIN {IGNORECASE=1} index(tolower($0),tolower(dev)) && tolower($0) ~ /error|fail|read.only|reset|disconnect/ {print}' | tail -n 12 | /opt/bin/jq -Rn '[inputs]')
      storage_smart='smartctl не установлен'
      if command -v smartctl >/dev/null 2>&1 && [ ! -b "$storage_disk" ]; then storage_smart='Не найдено блочное устройство для SMART.'; fi
      if command -v smartctl >/dev/null 2>&1 && [ -b "$storage_disk" ]; then
        storage_tmp="$STATE_DIR/smart.$$"
        smartctl -H "$storage_disk" > "$storage_tmp" 2>&1 & smart_pid=$!
        ( sleep 8; kill -TERM "$smart_pid" 2>/dev/null || true ) & smart_timer=$!
        wait "$smart_pid" 2>/dev/null || true
        kill "$smart_timer" 2>/dev/null || true; wait "$smart_timer" 2>/dev/null || true
        storage_smart=$(head -n 15 "$storage_tmp"); rm -f "$storage_tmp"
        [ -n "$storage_smart" ] || storage_smart='Нет ответа SMART от накопителя.'
      fi
      result=$(/opt/bin/jq -cn --arg device "$storage_device" --arg disk "$storage_disk" --arg model "$storage_model" --arg options "$storage_options" --arg df "$storage_df" --arg smart "$storage_smart" --argjson errors "${storage_errors:-[]}" '{device:$device,disk:$disk,model:$model,readOnly:($options|split(",")|index("ro")!=null),df:$df,smart:$smart,errors:$errors}')
      reply '200 OK' "$result"
      ;;
    metrics-history)
      if /opt/bin/crontab -l 2>/dev/null | grep -q '^\*/5 \* \* \* \* /opt/share/keenetic-monitor/collector.sh # keenetic-control-metrics$'; then history_file=$CATALOG_DIR/metrics-history.jsonl; else history_file=$METRICS_HISTORY; fi
      if [ -s "$history_file" ]; then result=$(tail -n 2016 "$history_file" | /opt/bin/jq -cs '.') || result='[]'; else result='[]'; fi
      reply '200 OK' "$result"
      ;;
    history-status)
      history_enabled=false
      if /opt/bin/crontab -l 2>/dev/null | grep -q '^\*/5 \* \* \* \* /opt/share/keenetic-monitor/collector.sh # keenetic-control-metrics$'; then history_enabled=true; fi
      history_cron=false; pidof crond >/dev/null 2>&1 && history_cron=true
      reply '200 OK' "$(/opt/bin/jq -cn --argjson enabled "$history_enabled" --argjson cron "$history_cron" '{enabled:$enabled,cronRunning:$cron}')"
      ;;
    availability-status)
      availability_config='{"services":[],"autoRestart":false,"network":false,"target":"1.1.1.1"}'
      [ ! -s "$CATALOG_DIR/availability.json" ] || availability_config=$(cat "$CATALOG_DIR/availability.json")
      availability_states='[]'; [ ! -s "$STATE_DIR/service-health.json" ] || availability_states=$(cat "$STATE_DIR/service-health.json")
      availability_events='[]'; [ ! -s "$CATALOG_DIR/availability-events.jsonl" ] || availability_events=$(tail -n 150 "$CATALOG_DIR/availability-events.jsonl" | /opt/bin/jq -Rnc '[inputs|fromjson?|objects|select((.time|type)=="number")]|reverse' )
      availability_scheduled=false; /opt/bin/crontab -l 2>/dev/null | grep -q '^\*/5 \* \* \* \* /opt/share/keenetic-monitor/availability.sh # keenetic-control-availability$' && availability_scheduled=true
      availability_cron=false; pidof crond >/dev/null 2>&1 && availability_cron=true
      reply '200 OK' "$(/opt/bin/jq -cn --argjson config "$availability_config" --argjson states "$availability_states" --argjson events "$availability_events" --argjson scheduled "$availability_scheduled" --argjson cron "$availability_cron" '{config:($config|.autoRestart=(.autoRestart==true or .selectiveRestart==true)|del(.selectiveRestart)),states:$states,events:$events,scheduled:$scheduled,cronRunning:$cron}')"
      ;;
    audit-log)
      reply '200 OK' "$(audit_json)"
      ;;
    web-health)
      health_result='[]'
      "$APP_DIR/discover.sh"
      for health in $(awk '$1~/^(xkeen-ui|z2r-ui|entware-httpd)$/ && $3>0 {print $1":"$3}' "$STATE_DIR/integrations"); do
        health_port=${health#*:}
        health_probe=$(curl -q --noproxy '*' -sS -I -o /dev/null -w '%{http_code} %{time_total}' --connect-timeout 1 --max-time 2 "http://127.0.0.1:$health_port/" 2>/dev/null)
        health_rc=$?
        health_code=${health_probe%% *}
        health_seconds=${health_probe#* }
        case "$health_code" in ''|*[!0-9]*) health_code=000 ;; esac
        health_elapsed=$(awk -v seconds="$health_seconds" 'BEGIN { if (seconds ~ /^[0-9.]+$/) printf "%d", seconds*1000; else print 0 }')
        health_up=false
        if [ "$health_rc" -eq 0 ]; then
          case "$health_code" in 2??|3??) health_up=true ;; esac
        fi
        case "${health%:*}" in entware-httpd) health_name='Entware HTTPD' ;; xkeen-ui) health_name='XKeen UI' ;; z2r-ui) health_name='Z2R' ;; esac
        health_result=$(printf '%s' "$health_result" | /opt/bin/jq -c --arg name "$health_name" --argjson port "$health_port" --arg code "$health_code" --argjson up "$health_up" --argjson checkedAt "$(date +%s)" --argjson elapsedMs "$health_elapsed" '. + [{name:$name,port:$port,statusCode:$code,up:$up,checkedAt:$checkedAt,elapsedMs:$elapsedMs}]')
      done
      reply '200 OK' "$health_result"
      ;;
    *) fail 'Неизвестный запрос.' '404 Not Found' ;;
  esac
  exit 0
fi

[ "$REQUEST_METHOD" = POST ] || fail 'Метод не поддерживается.' '405 Method Not Allowed'
case "$action" in
  backup-list|backup-create|backup-check|backup-keep|backup-delete|backup-export-panel|backup-restore-panel)
    id=$(printf '%s' "$body" | jq -r '.id // ""')
    case "$action" in
      backup-list|backup-create) ;;
      *) printf '%s' "$body" | jq -e '.confirmed==true and (.id|type=="string" and length<=48 and (explode|all(.==45 or (.>=48 and .<=57) or (.>=97 and .<=122))))' >/dev/null &&
        printf '%s\n' "$id" | grep -Eq '^(manual|kc)-[0-9]{14}-[0-9]+$' || fail 'Некорректный идентификатор копии.' ;;
    esac
    case "$action" in
      backup-export-panel)
        option=--backup-export
        if printf '%s' "$body" | jq -e '.full==true' >/dev/null; then
          case "$request_origin" in https://*|http://localhost:4173) option=--backup-full ;; *) fail 'Для выгрузки секретов требуется HTTPS.' '403 Forbidden' ;; esac
        fi
        "$APP_DIR/install.sh" "$option" "$id" 2>/dev/null || fail 'Копия занята, повреждена или недоступна.' '409 Conflict'
        exit ;;
      backup-restore-panel)
        [ ! -d "$STATE_DIR/release.lock" ] && [ -f "$CATALOG_DIR/release-backups/$id/app/VERSION" ] || fail 'Копия недоступна или идёт обновление.' '409 Conflict'
        exec 8>"$STATE_DIR/release-submit.lock"
        flock -n 8 || fail 'Восстановление уже запущено.' '409 Conflict'
        (sleep 2; exec "$APP_DIR/install.sh" --backup-restore "$id" 8>&-) </dev/null >/tmp/keenetic-monitor-release.log 2>&1 &
        action_reply '{ok:true}'; exit ;;
      *) result=$("$APP_DIR/install.sh" "--$action" "$id" 2>/dev/null) || fail 'Операция недоступна. Проверьте свободное место и дождитесь завершения обслуживания.' '409 Conflict'
         [ "$action" = backup-list ] || audit_action "$action" panel ok
         reply '200 OK' "$result"; exit ;;
    esac ;;
esac
if [ "$action" = dns-setting ]; then change_dns_setting; exit 0; fi
# Release actions
if [ "$action" = release-versions ]; then
  result=$("$APP_DIR/install.sh" --versions 2>/dev/null) || fail 'Не удалось получить список выпусков. Повторите позже.' '503 Service Unavailable'
  reply '200 OK' "$result"
  exit
fi
if [ "$action" = release-install ] || [ "$action" = release-switch ]; then
  printf '%s' "$body" | "$APP_DIR/owner.sh" "$action" 2>/dev/null ||
    fail 'Обновление уже выполняется или выпуск изменился. Повторите проверку версии.' '409 Conflict'
  action_reply '{ok:true}'
  exit
fi
if [ "$action" = owner-apply ]; then
  [ "$length" -le 4096 ] || fail 'Слишком большой запрос.'
  if printf '%s' "$body" | jq -e '(.token // "")!=""' >/dev/null; then
    case "$request_origin" in https://*|http://localhost:4173) ;; *) fail 'Ввод токена требует HTTPS или SSH-туннеля.' '403 Forbidden' ;; esac
  fi
  printf '%s' "$body" | jq -e '.confirmed == true' >/dev/null || fail 'Обновите страницу и подтвердите изменение в браузере.'
  result=$(printf '%s' "$body" | "$APP_DIR/owner.sh" apply 2>/dev/null) || fail 'Не удалось сохранить настройки. Проверьте значения полей, доступность сервиса и очередь Telegram.' '409 Conflict'
  case "$result" in
    https://t.me/*) action_reply --arg invite "$result" '{ok:true,invite:$invite}' ;;
    OK) action_reply '{ok:true}' ;;
    *) fail 'Неожиданный ответ настроек.' ;;
  esac
  exit
fi
if [ "$action" = 'availability-config' ]; then
  extra_ids=$(awk -F '\t' '$1~/^S[0-9][0-9][a-zA-Z0-9_.-]+$/ {print "entware-" $1}' "$STATE_DIR/candidates.tsv" 2>/dev/null | jq -Rn '[inputs]')
  availability_config=$(printf '%s' "$body" | /opt/bin/jq -ce --argjson extra "$extra_ids" '
    if (.services|type)=="array" and (.services|length)<=64 and all(.services[]; . as $id | (["xkeen","zapret2","xkeen-ui","z2r-ui","cron","ssh","validator","entware-httpd","ttyd","monitor","ndm","dns","dhcp","dhcpc","nginx","smb","vpn","ssh-os","telnet","upnp","mdns","ntce","wifi"]+$extra|index($id))!=null and type=="string") and (.autoRestart|type)=="boolean" and (.network|type)=="boolean" and (.target|type)=="string" and
      ((.observeOnly // [])|type=="array" and length<=5 and all(.[]; IN("xkeen","zapret2","monitor","xkeen-ui","z2r-ui"))) then
      {services:(.services|unique),forceOptional:(.forceOptional==true),observeOnly:((.observeOnly//[])|unique),autoRestart:(.autoRestart and ((.observeOnly//[])|length)==0),selectiveRestart:(.autoRestart and ((.observeOnly//[])|length)>0),network:.network,target:.target} else error("invalid") end' 2>/dev/null) || fail 'Неверные настройки мониторинга.'
  availability_target=$(printf '%s' "$availability_config" | /opt/bin/jq -r '.target')
  case "$availability_target" in ''|*[!0-9.]*) fail 'Укажите IPv4-адрес для проверки.' ;; esac
  printf '%s\n' "$availability_target" | /opt/bin/awk -F. 'NF!=4 {exit 1} {for(i=1;i<=4;i++) if ($i=="" || $i+0>255 || (length($i)>1 && substr($i,1,1)=="0")) exit 1}' || fail 'Укажите корректный IPv4-адрес.'
  mkdir "$STATE_DIR/cron.lock" 2>/dev/null || fail 'Другая операция cron выполняется.' '409 Conflict'
  cron_tmp="$STATE_DIR/availability-cron.$$"; cron_before_file="$STATE_DIR/availability-before.$$"; config_tmp="$CATALOG_DIR/availability.tmp.$$"
  trap 'rm -f "$cron_tmp" "$cron_before_file" "$config_tmp"; rmdir "$STATE_DIR/cron.lock" 2>/dev/null' EXIT
  mkdir -p "$CATALOG_DIR" || fail 'Недоступен каталог настроек.' '503 Service Unavailable'
  printf '%s\n' "$availability_config" > "$config_tmp" || fail 'Не удалось сохранить настройки.' '503 Service Unavailable'
  cron_file=/opt/var/spool/cron/crontabs/root
  if [ -e "$cron_file" ]; then cron_before=$(/opt/bin/sha256sum "$cron_file" | awk '{print $1}'); /opt/bin/crontab -l > "$cron_before_file" 2>/dev/null || fail 'Не удалось прочитать crontab.' '503 Service Unavailable'
  else : > "$cron_before_file"; cron_before=missing; fi
  /opt/bin/awk 'index($0,"# keenetic-control-availability")==0 {print}' "$cron_before_file" > "$cron_tmp"
  if printf '%s' "$availability_config" | /opt/bin/jq -e '.network==true or (.services|length)>0' >/dev/null; then
    printf '%s\n' '*/5 * * * * /opt/share/keenetic-monitor/availability.sh # keenetic-control-availability' >> "$cron_tmp"
  fi
  if [ "$cron_before" = missing ]; then [ ! -e "$cron_file" ] || fail 'Crontab изменился.' '409 Conflict';
  else [ "$cron_before" = "$(/opt/bin/sha256sum "$cron_file" | awk '{print $1}')" ] || fail 'Crontab изменился.' '409 Conflict'; fi
  /opt/bin/crontab "$cron_tmp" 2>/dev/null || fail 'Не удалось сохранить расписание.' '503 Service Unavailable'
  mv -f "$config_tmp" "$CATALOG_DIR/availability.json" || { /opt/bin/crontab "$cron_before_file" 2>/dev/null || true; fail 'Не удалось сохранить настройки.' '503 Service Unavailable'; }
  audit_action availability-config monitor ok
  reply '200 OK' '{"ok":true}'
  exit 0
fi
if [ "$action" = 'availability-run' ]; then
  /opt/share/keenetic-monitor/availability.sh --manual || fail 'Не удалось выполнить проверку.' '503 Service Unavailable'
  reply '200 OK' '{"ok":true}'
  exit 0
fi
if [ "$action" = 'history-config' ]; then
  history_enabled=$(printf '%s' "$body" | /opt/bin/jq -r '.enabled | if type=="boolean" then tostring else "invalid" end' 2>/dev/null)
  case "$history_enabled" in true|false) ;; *) fail 'Укажите режим сбора истории.' ;; esac
  mkdir "$STATE_DIR/cron.lock" 2>/dev/null || fail 'Другая операция cron выполняется.' '409 Conflict'
  cron_tmp="$STATE_DIR/history-cron.$$"; cron_before_file="$STATE_DIR/history-before.$$"
  trap 'rm -f "$cron_tmp" "$cron_before_file"; rmdir "$STATE_DIR/cron.lock" 2>/dev/null' EXIT
  cron_file=/opt/var/spool/cron/crontabs/root
  if [ -e "$cron_file" ]; then
    cron_before=$(/opt/bin/sha256sum "$cron_file" | awk '{print $1}')
    /opt/bin/crontab -l > "$cron_before_file" 2>/dev/null || fail 'Не удалось прочитать crontab.' '503 Service Unavailable'
  else : > "$cron_before_file"; cron_before=missing; fi
  /opt/bin/awk 'index($0,"# keenetic-control-metrics")==0 {print}' "$cron_before_file" > "$cron_tmp"
  [ "$history_enabled" != true ] || printf '%s\n' '*/5 * * * * /opt/share/keenetic-monitor/collector.sh # keenetic-control-metrics' >> "$cron_tmp"
  if [ "$cron_before" = missing ]; then [ ! -e "$cron_file" ] || fail 'Crontab изменился.' '409 Conflict';
  else [ "$cron_before" = "$(/opt/bin/sha256sum "$cron_file" | awk '{print $1}')" ] || fail 'Crontab изменился.' '409 Conflict'; fi
  /opt/bin/crontab "$cron_tmp" 2>/dev/null || fail 'Не удалось сохранить расписание.' '503 Service Unavailable'
  audit_action history-config "$history_enabled" ok
  reply '200 OK' '{"ok":true}'
  exit 0
fi
# Only known regular files. Check the opened inode before truncating it.
log_stamp() {
  stat -Lt "$1" 2>/dev/null | /opt/bin/awk 'NF>=15 && $5==0 && $9==1 {print $7 ":" $8 ":" $2 ":" $13 ":" $14; found=1} END{exit !found}'
}
managed_log() {
  case "$1" in
    xkeen) path=/opt/var/log/xkeen-ui.log ;;
    xray) path=/opt/var/log/xray/error.log ;;
    mihomo) path=/opt/var/log/mihomo/error.log ;;
    monitor) path=/tmp/keenetic-monitor/uhttpd.log ;;
    validator) path=/tmp/z2r-strategy-validator.log ;;
    nginx) path=/tmp/nginx/error.log ;;
    *) return 1 ;;
  esac
  [ -f "$path" ] && [ "$(readlink -f "$path")" = "$path" ] || return 1
  fingerprint=$(log_stamp "$path") || return 1
}
if [ "$action" = logs-list ]; then
  result=$(for key in xkeen xray mihomo monitor validator nginx; do
    managed_log "$key" && printf '%s\t%s\t%s\n' "$key" "$path" "$fingerprint"
  done | /opt/bin/jq -Rn '[inputs | split("\t") | {id:.[0],path:.[1],stamp:.[2],bytes:(.[2]|split(":")|.[2]|tonumber)}]') || fail 'Ошибка списка журналов.'
  reply '200 OK' "$result"
  exit 0
fi
if [ "$action" = logs-clear ]; then
  key=$(printf '%s' "$body" | /opt/bin/jq -er '.id | strings') || fail 'Выберите журнал.'
  stamp=$(printf '%s' "$body" | /opt/bin/jq -er '.stamp | strings') || fail 'Нет версии файла.'
  managed_log "$key" || fail 'Журнал недоступен.'
  [ "$stamp" = "$fingerprint" ] || fail 'Журнал изменился. Обновите список.' '409 Conflict'
  (
    exec 8<"$path" || exit 1
    [ "$(log_stamp /proc/self/fd/8)" = "$stamp" ] &&
      : > /proc/self/fd/8
  ) || fail 'Не удалось очистить журнал.' '409 Conflict'
  rm -f "$LOGS_CACHE"
  audit_action logs-clear "$key" ok
  action_reply '{ok:true}'
  exit 0
fi
if [ "$action" = 'files-volumes' ]; then
  volumes=$(/opt/bin/awk '$1 ~ /^\/dev\// && $2 ~ /^\/tmp\/mnt\// {p=$2; sub(/^\/tmp\/mnt\//,"",p); if (p!="" && index(p,"/")==0) print p}' /proc/mounts | /opt/bin/jq -Rn '[inputs | select(length>0)] | unique')
  reply '200 OK' "$volumes"
  exit 0
fi
if [ "$action" = 'backup-inspect' ]; then
  restore_archive_check
  restore_candidates=$(
    while IFS= read -r entry; do
      if restore_map "$entry"; then printf '%s\t%s\n' "$entry" "$restore_target"; fi
    done < "$restore_list" | sort -u | /opt/bin/jq -Rn '[inputs | split("\t") | {entry:.[0],target:.[1]}]'
  )
  restore_hash=$(/opt/bin/sha256sum "$file_target" | awk '{print $1}')
  rm -f "$restore_list"
  reply '200 OK' "$(/opt/bin/jq -cn --arg hash "$restore_hash" --argjson files "$restore_candidates" '{hash:$hash,files:$files}')"
  exit 0
fi
if [ "$action" = 'files-list' ]; then
  file_resolve
  [ -d "$file_target" ] && [ -r "$file_target" ] || fail 'Папка недоступна.' '404 Not Found'
  files_query=$(printf '%s' "$body" | /opt/bin/jq -r 'if (.query|type)=="string" then .query[:100] else "" end')
  files_sort=$(printf '%s' "$body" | /opt/bin/jq -r '.sort // "name"')
  case "$files_sort" in name|size|kind) ;; *) files_sort=name ;; esac
  files_page=$(printf '%s' "$body" | /opt/bin/jq -r 'if (.page|type)=="number" then [100000, ([1, (.page|floor)]|max)]|min else 1 end')
  files_result=$(
    set -o pipefail
    cr=$(printf '\r')
    directory_entries | while IFS= read -r -d '' record; do
      case "$record" in
        *"$cr"*|*'
'*) printf 'b'; printf '%s' "$record" | /opt/bin/base64 | tr -d '\n'; printf '\n' ;;
        *) printf 'p%s\n' "$record" ;;
      esac
    done | /opt/bin/jq -Rn --arg query "$files_query" --arg sort "$files_sort" --argjson page "$files_page" '
      ($query|ascii_downcase) as $needle |
      [inputs | (if startswith("b") then (.[1:]|@base64d) else .[1:] end) | split("\t") |
        (.[2:]|join("\t")) as $name | select(($name|ascii_downcase)|contains($needle)) |
        {name:$name,kind:({"d":"directory","l":"link","f":"file"}[.[0]] // "other"),size:(if .[0]=="f" then (.[1]|tonumber) else 0 end)}] |
      (if $sort=="size" then sort_by(.size,.name) elif $sort=="kind" then sort_by(.kind,.name) else sort_by((.name|ascii_downcase),.name) end) |
      ([1,(length/50|ceil)] | max) as $last | ([$page,$last]|min) as $current |
      {total:length,page:$current,entries:.[(($current-1)*50):($current*50)]}'
  ) || fail 'Не удалось прочитать папку.' '503 Service Unavailable'
  reply '200 OK' "$files_result"
  exit 0
fi
if [ "$action" = registry-save ]; then
  exec 8>"$STATE_DIR/owner.lock"
  flock -n 8 || fail 'Настройки заняты.' '409 Conflict'
  umask 077
  mkdir -p "$CATALOG_DIR" || fail 'Недоступно хранилище настроек.'
  rev=0
  if [ -f "$registry_file" ]; then
    rev=$(jq -er '.revision|select(type=="number")' "$registry_file") || fail 'Повреждён файл настроек приложений.'
  fi
  trap 'rm -f "$registry_file.$$"' EXIT
  printf '%s' "$body" | registry_validate "$rev" > "$registry_file.$$" || fail 'Настройки устарели или содержат ошибку. Обновите страницу и проверьте поля.' '409 Conflict'
  mv -f "$registry_file.$$" "$registry_file" || fail 'Ошибка сохранения настроек приложений.'
  rm -f "$SNAPSHOT_CACHE"
  audit_action registry-save panel ok
  reply '200 OK' "$(cat "$registry_file")"
  exit
fi
if [ "$action" = site-save ]; then
  exec 8>"$STATE_DIR/owner.lock"
  flock -n 8 || fail 'Настройки заняты.'
  mkdir -p "$CATALOG_DIR"
  umask 077
  trap 'rm -f "$site_file.$$"' EXIT
  printf '%s' "$body" | site_validate "$site_file.$$" || fail 'Укажите уникальные публичные домены без порта и пути. Максимум 32 сайта.'
  mv -f "$site_file.$$" "$site_file" || fail 'Не удалось записать список сайтов.'
  rm -f "$STATE_DIR"/access-pair-*.json
  reply '200 OK' "$(site_info)"
  exit
fi
if [ "$action" = 'service-probe' ]; then
  service=$(printf '%s' "$body" | jq -r '.service // empty')
  path_mode=$(site_config | jq -er --arg id "$service" '.[]|select(.id==$id)|.route') || fail 'Сайт отключён или отсутствует.'
  site_host
  route=$(printf '%s' "$body" | jq -r '.route // "auto"')
  case "$route" in auto|router|pair) ;; *) fail 'Неизвестный маршрут проверки.' ;; esac
  if [ "$path_mode" != both ] || [ "${service#web-}" != "$service" ]; then route=pair; fi
  probe_cache=$STATE_DIR/access-$route-$service.json
  if [ -s "$probe_cache" ] && printf '%s' "$body" | jq -e '.cached==true' >/dev/null &&
    jq -e --argjson now "$(date +%s)" '.checkedAt<=$now and .checkedAt>$now-21600' "$probe_cache" >/dev/null; then
    reply '200 OK' "$(cat "$probe_cache")"; exit 0
  fi
  case "$route:$service" in
    pair:*)
      direct=; via=
      if [ "$path_mode" = proxy ]; then direct='{"status":"skipped"}'; fi
      if [ "$path_mode" = direct ]; then via='{"status":"skipped"}'
      elif ! pidof mihomo >/dev/null 2>&1; then via='{"status":"absent","route":"xkeen"}'; fi
      if [ -s "$probe_cache" ] && printf '%s' "$body" | jq -e '.retry==true' >/dev/null; then
        stamp=$(date +%s)
        [ -n "$direct" ] || direct=$(jq -c --argjson now "$stamp" 'select(.checkedAt<=$now and .checkedAt>$now-60)|.direct|select(.status=="ok")' "$probe_cache")
        [ -n "$via" ] || via=$(jq -c --argjson now "$stamp" 'select(.checkedAt<=$now and .checkedAt>$now-60)|.mihomo|select(.status=="ok")' "$probe_cache")
      fi
      [ -n "$direct" ] || direct=$(service_probe "$host") || direct='{"status":"error"}'
      [ -n "$via" ] || via=$(xkeen_service_probe "$host" comparison) || via='{"status":"controller"}'
      if [ "$path_mode" = proxy ] && ! pidof mihomo >/dev/null 2>&1; then via='{"status":"missing"}'; fi
      result=$(jq -cn --arg id "$service" --argjson direct "$direct" --argjson via "$via" --argjson now "$(date +%s)" '{service:$id,checkedAt:$now,direct:$direct,mihomo:$via}') ;;
    auto:chatgpt|auto:youtube)
      provider=youtube; [ "$service" != chatgpt ] || provider=category-ai
      result=$(xkeen_service_probe "$host" "$provider")
      if ! printf '%s' "$result" | jq -e '.status=="ok" or .status=="probe-failed"' >/dev/null; then result=$(service_probe "$host"); fi ;;
    auto:telegram) result=$(xkeen_service_probe "$host" telegram) ;;
    auto:whatsapp) result=$(xkeen_service_probe "$host" meta) ;;
    *) result=$(service_probe "$host") ;;
  esac || fail 'Не удалось измерить время доступа.' '503 Service Unavailable'
  printf '%s\n' "$result" > "$probe_cache.$$" && mv -f "$probe_cache.$$" "$probe_cache"
  reply '200 OK' "$result"; exit 0
fi
if [ "$action" = 'dns-benchmark-start' ]; then
  missing=$(benchmark_missing)
  [ -z "$missing" ] || fail "Не хватает компонентов: $missing" '503 Service Unavailable'
  exec 9>"$bench_lock"
  if flock -w 0.2 9; then
    total=$(benchmark_providers | awk 'END{print NR*4}')
    jq -cn --argjson at "$(date +%s)" --argjson total "$total" '{state:"running",startedAt:$at,total:$total,rows:[]}' > "$bench_live.new" && mv -f "$bench_live.new" "$bench_live" || fail 'Не удалось подготовить замер.' '503 Service Unavailable'
    (run_dns_benchmark) </dev/null >/dev/null 2>&1 &
  fi
  exec 9>&-
  reply '200 OK' "$(benchmark_status)"; exit 0
fi
if [ "$action" = 'dns-probe' ]; then
  command -v drill >/dev/null 2>&1 || fail 'Для прямой проверки DNS нужен пакет Entware drill.' '503 Service Unavailable'
  servers=$(dns_inventory) || fail 'Не удалось получить список DNS.' '503 Service Unavailable'
  config=/dev/null
  [ ! -f "$site_file" ] || config=$site_file
  endpoint=$(printf '%s' "$body" | jq -er --slurpfile config "$config" --argjson servers "$servers" '
    . as $request | (.service // "github") as $id |
    select(($id|type)=="string" and ($id|test("^[a-z0-9.-]+$"))) |
    select(if ($config|length)==0 then ($id|startswith("web-")|not)
      else any($config[0][]; .id==$id and (.route=="direct" or .route=="both")) end) |
    $servers[] | select(.address==$request.address and .port==$request.port) | [.address,.port,$id] | @tsv') || fail 'Проверьте DNS и доступность прямого маршрута для сайта.'
  read -r address port service <<EOF
$endpoint
EOF
  site_host
  udp=$(dns_query "$host" "@$address" -p "$port" -u) || fail 'Не удалось выполнить запрос UDP.' '503 Service Unavailable'
  tcp=$(dns_query "$host" "@$address" -p "$port" -t) || fail 'Не удалось выполнить запрос TCP.' '503 Service Unavailable'
  reply '200 OK' "$(jq -cn --argjson udp "$udp" --argjson tcp "$tcp" --argjson at "$(date +%s)" '{udp:$udp,tcp:$tcp,checkedAt:$at}')"; exit 0
fi
if [ "$action" = 'network-probe' ]; then
  target=$(printf '%s' "$body" | /opt/bin/jq -r '.target // empty')
  case "$target" in ''|*[!0-9.]*) fail 'Укажите IPv4-адрес.' ;; esac
  printf '%s\n' "$target" | /opt/bin/awk -F. 'NF!=4 {exit 1} {for(i=1;i<=4;i++) if ($i=="" || $i+0>255 || (length($i)>1 && substr($i,1,1)=="0")) exit 1}' || fail 'Укажите корректный IPv4-адрес.'
  # Only a local kernel lookup. No traceroute, rule changes or extra probes.
  path_info=$(ip -4 route get "$target" 2>/dev/null | /opt/bin/awk '
    NR==1 && $1!~/^(unreachable|blackhole|prohibit|throw)$/ {
      for(i=1;i<NF;i++) {
        if($i=="via") gw=$(i+1)
        if($i=="dev") dev=$(i+1)
        if($i=="src") src=$(i+1)
        if($i=="table") tbl=$(i+1)
      }
      print dev "|" gw "|" src "|" tbl; exit
    }')
  IFS='|' read -r device gateway source_ip route_table <<EOF
$path_info
EOF
  case "$gateway" in *[!0-9.]*) gateway='' ;; esac
  next_hop=$gateway
  [ "$next_hop" != "$target" ] || next_hop=''
  probe_json='[]'
  for probe in "$next_hop" "$target"; do
    [ -n "$probe" ] || continue
    probe_out=$(ping -c 1 -W 2 "$probe" 2>&1); probe_rc=$?
    probe_ms=$(printf '%s\n' "$probe_out" | /opt/bin/awk 'match($0,/time[=<][0-9.]+/) {v=substr($0,RSTART+5,RLENGTH-5); print v; exit}')
    case "$probe_ms" in ''|*[!0-9.]*) probe_ms='' ;; esac
    probe_json=$(printf '%s' "$probe_json" | /opt/bin/jq -c --arg address "$probe" --arg ms "$probe_ms" --argjson ok "$([ "$probe_rc" -eq 0 ] && echo true || echo false)" '.+[{address:$address,ok:$ok,ms:(if $ms=="" then null else ($ms|tonumber) end)}]')
  done
  reply '200 OK' "$(/opt/bin/jq -cn --arg gateway "$gateway" --arg dev "$device" --arg src "$source_ip" --arg tbl "$route_table" --argjson probes "$probe_json" --argjson checkedAt "$(date +%s)" '{gateway:$gateway,device:$dev,source:$src,table:$tbl,probes:$probes,checkedAt:$checkedAt}')"
  exit 0
fi
if [ "$action" = 'files-read' ] || [ "$action" = 'files-download' ]; then
  file_resolve
  [ -f "$file_target" ] && [ -r "$file_target" ] || fail 'Файл недоступен.' '404 Not Found'
  if [ "$action" = 'files-download' ]; then
    printf 'Status: 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Disposition: attachment\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n\r\n'
    cat "$file_target"
    exit 0
  fi
  file_size=$(stat -t "$file_target" 2>/dev/null | /opt/bin/awk 'END {if (NF>=15) print $(NF-13)}')
  case "$file_size" in ''|*[!0-9]*) fail 'Не удалось определить размер файла.' ;; esac
  [ "$file_size" -le 524288 ] || fail 'Редактор поддерживает файлы до 512 КБ.' '413 Payload Too Large'
  file_hash=$(/opt/bin/sha256sum "$file_target" | awk '{print $1}')
  result=$(/opt/bin/base64 "$file_target" | tr -d '\n' | /opt/bin/jq -Rs --arg hash "$file_hash" '{data:.,hash:$hash}') || fail 'Не удалось прочитать файл.' '503 Service Unavailable'
  reply '200 OK' "$result"
  exit 0
fi
case "$action" in
  files-upload-start|files-upload-chunk|files-upload-finish|files-upload-abort)
    file_resolve
    [ -n "$file_relative" ] || fail 'Укажите имя файла.'
    upload_id=$(printf '%s' "$body" | /opt/bin/jq -r '.uploadId // empty')
    case "$upload_id" in ''|*[!0-9a-f]* ) fail 'Неверный идентификатор загрузки.' ;; esac
    [ "${#upload_id}" -eq 32 ] || fail 'Неверный идентификатор загрузки.'
    file_parent=${file_target%/*}; upload_dir="$file_parent/.keenetic-upload-$upload_id"
    [ -d "$file_parent" ] && [ -w "$file_parent" ] || fail 'Нет доступа к папке.' '403 Forbidden'
    upload_target_hash=$(printf '%s' "$file_relative" | /opt/bin/sha256sum | awk '{print $1}')
    if [ "$action" = files-upload-start ]; then
      [ ! -e "$file_target" ] && [ ! -L "$file_target" ] || fail 'Файл уже существует.' '409 Conflict'
      upload_total=$(printf '%s' "$body" | /opt/bin/jq -r 'if (.size|type)=="number" and .size>=0 and .size<=134217728 and .size==(.size|floor) then .size else "invalid" end')
      [ "$upload_total" != invalid ] || fail 'Размер загрузки превышает 128 МБ или некорректен.'
      mkdir "$upload_dir" 2>/dev/null || fail 'Не удалось создать временную загрузку.' '409 Conflict'
      printf '%s\n%s\n' "$upload_target_hash" "$upload_total" > "$upload_dir/meta"
      : > "$upload_dir/data"
      reply '200 OK' '{"ok":true}'; exit 0
    fi
    [ ! -L "$upload_dir" ] && [ -d "$upload_dir" ] && [ ! -L "$upload_dir/meta" ] && [ ! -L "$upload_dir/data" ] || fail 'Загрузка не найдена.' '404 Not Found'
    IFS= read -r stored_hash < "$upload_dir/meta"; [ "$stored_hash" = "$upload_target_hash" ] || fail 'Загрузка относится к другому файлу.' '409 Conflict'
    mkdir "$upload_dir/lock" 2>/dev/null || fail 'Другая часть этой загрузки ещё обрабатывается.' '409 Conflict'
    chunk="$upload_dir/chunk.$$"; trap 'rm -f "$chunk"; rmdir "$upload_dir/lock" 2>/dev/null || true' EXIT
    upload_total=$(sed -n '2p' "$upload_dir/meta")
    case "$upload_total" in ''|*[!0-9]*) fail 'Повреждена информация о загрузке.' ;; esac
    if [ "$action" = files-upload-abort ]; then rm -f "$upload_dir/data" "$upload_dir/meta"; rmdir "$upload_dir/lock"; rmdir "$upload_dir" 2>/dev/null; reply '200 OK' '{"ok":true}'; exit 0; fi
    upload_offset=$(stat -t "$upload_dir/data" 2>/dev/null | /opt/bin/awk 'END {if (NF>=15) print $(NF-13)}')
    case "$upload_offset" in ''|*[!0-9]*) fail 'Не удалось определить размер загрузки.' ;; esac
    if [ "$action" = files-upload-finish ]; then
      [ "$upload_offset" -eq "$upload_total" ] || fail 'Переданы не все данные файла.' '409 Conflict'
      [ ! -e "$file_target" ] && [ ! -L "$file_target" ] || fail 'Файл уже существует.' '409 Conflict'
      mv "$upload_dir/data" "$file_target" || fail 'Не удалось завершить загрузку.' '503 Service Unavailable'
      rm -f "$upload_dir/meta"; rmdir "$upload_dir/lock"; rmdir "$upload_dir" 2>/dev/null || true
      audit_action files-upload "$file_volume" ok
      reply '200 OK' '{"ok":true}'; exit 0
    fi
    expected_offset=$(printf '%s' "$body" | /opt/bin/jq -r 'if (.offset|type)=="number" and .offset>=0 and .offset==(.offset|floor) then .offset else "invalid" end')
    [ "$expected_offset" = "$upload_offset" ] || fail 'Смещение загрузки не совпадает. Повторите загрузку.' '409 Conflict'
    decode_file_data 699052 > "$chunk" || fail 'Некорректные данные файла.'
    chunk_size=$(stat -t "$chunk" | /opt/bin/awk 'END {if (NF>=15) print $(NF-13)}')
    [ -n "$chunk_size" ] && [ "$chunk_size" -gt 0 ] && [ "$chunk_size" -le 524288 ] && [ $((upload_offset+chunk_size)) -le "$upload_total" ] || fail 'Неверный размер части файла.'
    cat "$chunk" >> "$upload_dir/data" || fail 'Не удалось записать часть файла.' '503 Service Unavailable'
    reply '200 OK' "$(/opt/bin/jq -cn --argjson offset "$((upload_offset+chunk_size))" '{ok:true,offset:$offset}')"
    exit 0 ;;
esac
if [ "$action" = 'files-write' ] || [ "$action" = 'files-mkdir' ]; then
  file_resolve
  [ -n "$file_relative" ] || fail 'Укажите имя.'
  file_parent=${file_target%/*}
  [ -d "$file_parent" ] && [ -w "$file_parent" ] || fail 'Нет доступа к папке.' '403 Forbidden'
  if [ "$action" = 'files-mkdir' ]; then
    [ ! -e "$file_target" ] && [ ! -L "$file_target" ] || fail 'Имя уже занято.' '409 Conflict'
    mkdir "$file_target" || fail 'Не удалось создать папку.' '503 Service Unavailable'
    audit_action files-mkdir "$file_volume" ok
    reply '200 OK' '{"ok":true}'; exit 0
  fi
  case "&${QUERY_STRING:-}&" in *'&file-write=1&'*) ;; *) fail 'Неверный запрос загрузки.' ;; esac
  expected=$(printf '%s' "$body" | /opt/bin/jq -r '.hash // empty')
  if [ -e "$file_target" ]; then
    [ -f "$file_target" ] && [ -n "$expected" ] || fail 'Файл уже существует. Откройте его перед сохранением.' '409 Conflict'
    actual=$(/opt/bin/sha256sum "$file_target" | awk '{print $1}')
    [ "$expected" = "$actual" ] || fail 'Файл изменился после открытия. Обновите его перед сохранением.' '409 Conflict'
  else [ -z "$expected" ] || fail 'Файл был удалён после открытия.' '409 Conflict'; fi
  file_tmp=$(mktemp "$file_parent/.keenetic-upload.XXXXXX") || fail 'Не удалось подготовить запись.' '503 Service Unavailable'
  trap 'rm -f "$file_tmp"' EXIT
  if [ -n "$expected" ]; then cp -p "$file_target" "$file_tmp" || fail 'Не удалось сохранить права файла.' '503 Service Unavailable'; fi
  decode_file_data 2796208 > "$file_tmp" || fail 'Некорректные данные файла.'
  file_size=$(wc -c < "$file_tmp" | tr -d '[:space:]')
  [ "$file_size" -le 2097152 ] || fail 'Загрузка ограничена 2 МБ.' '413 Payload Too Large'
  [ ! -L "$file_target" ] || fail 'Символическая ссылка недопустима.' '403 Forbidden'
  if [ -n "$expected" ]; then
    [ -f "$file_target" ] && [ "$(/opt/bin/sha256sum "$file_target" | awk '{print $1}')" = "$expected" ] || fail 'Файл изменился во время сохранения.' '409 Conflict'
  else [ ! -e "$file_target" ] || fail 'Файл уже появился в папке.' '409 Conflict'; fi
  file_hash=$(/opt/bin/sha256sum "$file_tmp" | awk '{print $1}')
  [ -n "$file_hash" ] || fail 'Не удалось проверить сохранённые данные.' '503 Service Unavailable'
  mv -f "$file_tmp" "$file_target" || fail 'Не удалось сохранить файл.' '503 Service Unavailable'
  audit_action files-write "$file_volume" ok
  reply '200 OK' "$(/opt/bin/jq -cn --arg hash "$file_hash" '{ok:true,hash:$hash}')"
  exit 0
fi
if [ "$action" = 'cron-track' ]; then
  job=$(printf '%s' "$body" | jq -er '.job | select(.=="xkeen" or .=="zapret2")') || fail 'Неизвестное задание cron.'
  enabled=$(printf '%s' "$body" | jq -er '.enabled | booleans | tostring') || fail 'Неверный режим учёта.'
  mkdir "$STATE_DIR/cron.lock" 2>/dev/null || fail 'Другая операция cron выполняется.' '409 Conflict'
  before="$STATE_DIR/cron-before.$$"; after="$STATE_DIR/cron-after.$$"
  trap 'rm -f "$before" "$after"; rmdir "$STATE_DIR/cron.lock" 2>/dev/null' EXIT
  cron_file=/opt/var/spool/cron/crontabs/root
  cp "$cron_file" "$before" || fail 'Не удалось прочитать расписание.' '503 Service Unavailable'
  cron_job_lines edit "$job" "$enabled" < "$before" > "$after" || fail 'Нужна одна запись с исходной командой. Обновите список cron.' '409 Conflict'
  cmp -s "$before" "$cron_file" || fail 'Расписание изменилось. Обновите список.' '409 Conflict'
  /opt/bin/crontab "$after" || fail 'Не удалось сохранить расписание.' '503 Service Unavailable'
  audit_action cron-track "$job $enabled" ok
  reply '200 OK' '{"ok":true}'; exit 0
fi
if [ "$action" = 'cron-add' ]; then
  schedule=$(printf '%s' "$body" | /opt/bin/jq -er '.schedule | select(type=="string" and length>0 and length<=100 and (explode | all(.[]; (.>=48 and .<=57) or .==32 or .==42 or .==47 or .==44 or .==45)))' 2>/dev/null) || fail 'Неверное расписание.'
  command=$(printf '%s' "$body" | /opt/bin/jq -er '.command | select(type=="string" and length>0 and length<=512 and (explode | all(.[]; .>=32 and .!=127)))' 2>/dev/null) || fail 'Неверная команда.'
  printf '%s\n' "$schedule" | /opt/bin/awk '
    NF!=5 {exit 1}
    { for (i=1;i<=5;i++) { max=(i==1?59:i==2?23:i==3?31:i==4?12:7); min=(i==3||i==4?1:0); n=split($i,parts,",");
      for (j=1;j<=n;j++) { p=parts[j]; count=split(p,step,"/"); if(count>2 || (count==2 && (step[2]!~/^[0-9]+$/ || step[2]+0<1 || step[2]+0>max+1))) exit 1;
        base=step[1]; if(base=="*") continue; count2=split(base,range,"-"); if(count2>2 || range[1]!~/^[0-9]+$/ || range[1]+0<min || range[1]+0>max) exit 1;
        if(count2==2 && (range[2]!~/^[0-9]+$/ || range[2]+0<range[1]+0 || range[2]+0>max)) exit 1;
      }
    }}' || fail 'Проверьте пять полей cron и допустимые значения.'
  mkdir "$STATE_DIR/cron.lock" 2>/dev/null || fail 'Другая операция cron выполняется.' '409 Conflict'
  cron_tmp="$STATE_DIR/crontab.$$"
  trap 'rm -f "$cron_tmp"; rmdir "$STATE_DIR/cron.lock" 2>/dev/null' EXIT
  cron_file=/opt/var/spool/cron/crontabs/root
  if [ -e "$cron_file" ]; then
    [ -r "$cron_file" ] || fail 'Не удалось прочитать crontab.' '503 Service Unavailable'
    cron_before=$(/opt/bin/sha256sum "$cron_file" | awk '{print $1}')
    /opt/bin/crontab -l > "$cron_tmp" 2>/dev/null || fail 'Не удалось прочитать задания cron.' '503 Service Unavailable'
    [ "$cron_before" = "$(/opt/bin/sha256sum "$cron_file" | awk '{print $1}')" ] || fail 'Crontab изменился. Обновите список и повторите.' '409 Conflict'
  else : > "$cron_tmp"; cron_before=missing; fi
  printf '%s %s\n' "$schedule" "$command" >> "$cron_tmp"
  if [ "$cron_before" = missing ]; then [ ! -e "$cron_file" ] || fail 'Crontab изменился. Повторите.' '409 Conflict';
  else [ "$cron_before" = "$(/opt/bin/sha256sum "$cron_file" | awk '{print $1}')" ] || fail 'Crontab изменился. Повторите.' '409 Conflict'; fi
  /opt/bin/crontab "$cron_tmp" 2>/dev/null || fail 'Не удалось сохранить задание cron.' '503 Service Unavailable'
  audit_action 'cron-add' 'root' 'ok'
  reply '200 OK' '{"ok":true}'
  exit 0
fi
if [ "$action" = 'release-check' ]; then
  result=$("$APP_DIR/install.sh" --check 2>/dev/null) || fail 'Проверка обновлений панели недоступна. Проверьте настройки репозитория или повторите позже.' '503 Service Unavailable'
  reply '200 OK' "$result"
  exit 0
fi
if [ "$action" = "package-catalog" ]; then
  [ ! -d "$STATE_DIR/action.lock" ] || fail 'Сейчас выполняется обслуживание Entware. Повторите поиск позже.' '409 Conflict'
  query=$(printf '%s' "$body" | /opt/bin/jq -r '
    .query | if type=="string" then
      explode | map(select(.>=32 and .!=127)) | implode |
      split(" ") | map(select(length>0)) | join(" ") | .[:80]
    else "" end')
  category=$(printf '%s' "$body" | /opt/bin/jq -r '.category // "popular"')
  case "$category" in popular|all|net|utils|admin|base|libs|lang|multimedia|web|kernel) ;; *) category=popular ;; esac
  page=$(printf '%s' "$body" | /opt/bin/jq -r '(.page // 1) | if type=="number" then floor | [1,.] | max | [10000,.] | min else 1 end')
  catalog_ensure || fail 'Не удалось подготовить каталог из локальных индексов Entware. Обновите списки opkg и попробуйте снова.' '503 Service Unavailable'
  result=$(catalog_search_json "$query" "$category" "$page") || fail 'Не удалось прочитать каталог Entware. Повторите запрос.' '503 Service Unavailable'
  reply '200 OK' "$result"
  exit 0
fi
if [ "$action" = 'package-dependents' ]; then
  package=$(printf '%s' "$body" | /opt/bin/jq -r '.package // empty')
  case "$package" in ''|[!A-Za-z0-9]*|*[!A-Za-z0-9+_.-]*) fail 'Недопустимое имя пакета.' ;; esac
  installed=$(opkg list-installed 2>/dev/null | awk -v name="$package" '$1==name {print $1; exit}')
  [ -n "$installed" ] || fail 'Пакет не установлен.' '404 Not Found'
  depend_output=$(opkg whatdepends "$package" 2>&1); depend_rc=$?
  [ "$depend_rc" -eq 0 ] || fail 'Не удалось проверить зависимости пакета.' '503 Service Unavailable'
  dependent_names=$(installed_dependents "$package") || fail 'Не удалось прочитать базу зависимостей. Удаление невозможно.' '503 Service Unavailable'
  dependents=$(printf '%s\n' "$dependent_names" | /opt/bin/jq -Rn '[inputs | select(length>0)]')
  result=$(/opt/bin/jq -cn --arg package "$package" --arg output "$depend_output" --argjson dependents "$dependents" '{ok:true,package:$package,output:$output,dependents:$dependents}')
  reply '200 OK' "$result"
  exit 0
fi
if [ "$action" = 'metrics-sample' ]; then
  sample=$(printf '%s' "$body" | /opt/bin/jq -ce '
    def within($min;$max): type=="number" and .>=$min and .<=$max;
    select((.cpu|within(0;100)) and (.memory|within(0;100)) and
      (.rx|within(0;1000000000)) and (.tx|within(0;1000000000)) and
      (.temperature|.==null or within(-20;150)) and
      ([.availableMb,.swapUsedMb]|all(.[]; .==null or within(0;1073741824)))) |
    {cpu,memory,temperature,rx,tx,availableMb,swapUsedMb} | with_entries(.value |= if .==null then null else floor end)
  ' 2>/dev/null) || fail 'Неверные данные для истории метрик.'
  now=$(date +%s)
  if mkdir "$STATE_DIR/history.lock" 2>/dev/null; then
    printf '%s\n' "$$" > "$STATE_DIR/history.lock/pid"
    last_time=$(tail -n 1 "$METRICS_HISTORY" 2>/dev/null | /opt/bin/jq -r '.time // 0' 2>/dev/null)
    case "$last_time" in ''|*[!0-9]*) last_time=0 ;; esac
    if [ $((now - last_time)) -ge 60 ]; then
      entry=$(printf '%s' "$sample" | /opt/bin/jq -c --argjson time "$now" '. + {time:$time}')
      printf '%s\n' "$entry" >> "$METRICS_HISTORY"
      sample_count=$(wc -l < "$METRICS_HISTORY" 2>/dev/null | tr -d '[:space:]')
      case "$sample_count" in ''|*[!0-9]*) sample_count=0 ;; esac
      if [ "$sample_count" -gt 1440 ]; then tail -n 1440 "$METRICS_HISTORY" > "$METRICS_HISTORY.tmp.$$" && mv -f "$METRICS_HISTORY.tmp.$$" "$METRICS_HISTORY"; fi
    fi
    rm -f "$STATE_DIR/history.lock/pid"
    rmdir "$STATE_DIR/history.lock" 2>/dev/null
  else
    history_pid=$(cat "$STATE_DIR/history.lock/pid" 2>/dev/null)
    case "$history_pid" in ''|*[!0-9]*) history_pid= ;; esac
    if [ -z "$history_pid" ] || ! kill -0 "$history_pid" 2>/dev/null; then rm -f "$STATE_DIR/history.lock/pid"; rmdir "$STATE_DIR/history.lock" 2>/dev/null; fi
  fi
  reply '200 OK' '{"ok":true}'
  exit 0
fi
if [ "$action" = 'keenetic-access-probe' ]; then
  [ "${REMOTE_ADDR:-}" = 127.0.0.1 ] && [ -n "$REMOTE_HOST" ] || fail 'Проверка KeenDNS доступна только через локальный прокси.' '403 Forbidden'
  reply '200 OK' '{"ok":true,"action":"keenetic-access-probe"}'
  exit 0
fi
mkdir "$STATE_DIR/action.lock" 2>/dev/null || fail 'Другое действие уже выполняется.' '409 Conflict'
trap 'rmdir "$STATE_DIR/action.lock" 2>/dev/null' EXIT
if [ "$action" = telegram-settings ]; then
  bot_dir=/opt/etc/keenetic-control-bot
  [ -s "$bot_dir/token" ] && [ ! -L "$bot_dir" ] || fail 'Бот не настроен.'
  allowed=$(site_config | jq -c 'map(.id)')
  settings=$(printf '%s' "$body" | jq -ce --argjson allowed "$allowed" '
    select(([.fast,.alerts,.updates,.notes]|all(type=="boolean")) and
      (.sites|type=="array" and length<=32 and all(. as $s|type=="string" and ($allowed|index($s))!=null))) |
      select(.dnsReport==null or .dnsReport=="off" or .dnsReport=="daily" or .dnsReport=="hourly") |
      select((.alertScope//"all")|IN("all","sites","services")) |
      select([(.quietFrom//0),(.quietTo//0),(.dnsHour//9),(.digestHour//0|if . == -1 then 0 else . end)]|all(type=="number" and floor==. and .>=0 and .<=23)) |
      {fast,alerts,updates,notes,alertScope:(.alertScope//"all"),quietFrom:(.quietFrom//0),quietTo:(.quietTo//0),dnsHour:(.dnsHour//9),digestHour:(.digestHour//-1),dnsReport:(.dnsReport // "daily"),sites:(.sites|unique)}') || fail 'Проверьте параметры бота и список сайтов.'
  printf '%s\n' "$settings" > "$bot_dir/settings.$$" && mv -f "$bot_dir/settings.$$" "$bot_dir/settings.json" || fail 'Не удалось сохранить параметры.'
  if printf '%s' "$settings" | jq -e .fast >/dev/null; then mode=start; else mode=stop; fi
  "$APP_DIR/telegram.sh" "$mode" </dev/null >/dev/null 2>&1 || fail 'Ошибка переключения режима.'
  audit_action telegram-settings "$mode" ok
  action_reply '{ok:true}'
  exit 0
fi
if [ "$action" = z2r-maintenance ]; then
  op=$(printf '%s' "$body" | jq -er '.operation|strings') || fail 'Выберите действие.'
  expected=$(printf '%s' "$body" | jq -r '.expected // ""')
  case "$op" in
    core|webui)
      verified=$(check_zator) || fail 'Не удалось сверить версию Zator.'
      printf '%s' "$verified" | jq -e --arg op "$op" --arg v "$expected" '.latest==$v and (if $op=="core" then .available else .webAvailable end)' >/dev/null || fail 'Версия изменилась. Повторите проверку.' ;;
    backup|config|preview) ;;
    *) fail 'Неизвестная операция.' ;;
  esac
  output=$(/opt/bin/bash "$APP_DIR/z2r-maintenance.sh" "$op" "$expected" </dev/null)
  rc=$?
  audit_action z2r-maintenance "$op" "$([ "$rc" = 0 ] && echo ok || echo error)"
  rm -f "$SNAPSHOT_CACHE"
  [ "$rc" = 0 ] || fail "Z2R: ${output:-операция прервана}" '409 Conflict'
  action_reply --arg output "$output" '{ok:true,output:$output}'
  exit 0
fi

trap 'exit 1' HUP INT TERM

if [ "$action" = 'backup-restore' ]; then
  restore_archive_check
  restore_expected=$(printf '%s' "$body" | /opt/bin/jq -r '.hash // empty')
  [ "$restore_expected" = "$(/opt/bin/sha256sum "$file_target" | awk '{print $1}')" ] || { rm -f "$restore_list"; fail 'Архив изменился после просмотра.' '409 Conflict'; }
  restore_work="$STATE_DIR/restore.$$"; mkdir "$restore_work" || fail 'Не удалось подготовить восстановление.' '503 Service Unavailable'
  trap 'rm -rf "$restore_work"; rm -f "$restore_list"; rmdir "$STATE_DIR/action.lock" 2>/dev/null' EXIT
  printf '%s' "$body" | /opt/bin/jq -er '.files | select(type=="array" and length>0 and length<=40 and all(.[]; type=="string" and length<=250)) | unique | .[]' > "$restore_work/selected" || fail 'Выберите файлы для восстановления.'
  restore_backup="$CATALOG_DIR/restore-backups/$(date +%Y%m%d-%H%M%S)-$$"
  mkdir -p "$restore_backup" || fail 'Не удалось создать резервную копию текущих файлов.' '503 Service Unavailable'
  : > "$restore_work/records"; restore_count=0; restore_total=0
  while IFS= read -r entry; do
    restore_map "$entry" || fail 'Недопустимый файл в списке восстановления.'
    [ "$(grep -F -x -c "$entry" "$restore_list")" -eq 1 ] || fail 'Файл отсутствует в архиве или встречается более одного раза.'
    restore_parent=${restore_target%/*}
    [ -d "$restore_parent" ] && [ ! -L "$restore_parent" ] && [ ! -L "$restore_target" ] || fail 'Каталог назначения недоступен или является ссылкой.'
    restore_count=$((restore_count+1)); restore_existed=no; restore_hash=none
    if [ -e "$restore_target" ]; then
      [ -f "$restore_target" ] || fail 'Назначение не является обычным файлом.'
      cp -p "$restore_target" "$restore_backup/$restore_count" || fail 'Не удалось сохранить текущую конфигурацию.'
      restore_hash=$(/opt/bin/sha256sum "$restore_target" | awk '{print $1}'); restore_existed=yes
    fi
    (set -o pipefail; tar -xOzf "$file_target" "$entry" 2>/dev/null | head -c 1048577 > "$restore_work/$restore_count") || fail 'Не удалось извлечь файл или он превышает 1 МБ.'
    restore_size=$(wc -c < "$restore_work/$restore_count" | tr -d '[:space:]')
    [ "$restore_size" -le 1048576 ] || fail 'Файл конфигурации больше 1 МБ.'
    restore_total=$((restore_total+restore_size)); [ "$restore_total" -le 5242880 ] || fail 'Суммарный размер конфигураций больше 5 МБ.'
    printf '%s\t%s\t%s\t%s\n' "$restore_count" "$restore_target" "$restore_existed" "$restore_hash" >> "$restore_work/records"
  done < "$restore_work/selected"
  cp "$restore_work/records" "$restore_backup/manifest.tsv" || fail 'Не удалось сохранить описание резервной копии.'
  : > "$restore_work/applied"; restore_failed=no
  while IFS="$(printf '\t')" read -r number target existed original_hash; do
    [ ! -L "$target" ] || { restore_failed=yes; break; }
    if [ "$existed" = yes ]; then
      [ -f "$target" ] && [ "$(/opt/bin/sha256sum "$target" | awk '{print $1}')" = "$original_hash" ] || { restore_failed=yes; break; }
    else [ ! -e "$target" ] || { restore_failed=yes; break; }; fi
    temp=$(mktemp "${target%/*}/.keenetic-restore.XXXXXX") || { restore_failed=yes; break; }
    if [ "$existed" = yes ]; then cp -p "$target" "$temp" || { rm -f "$temp"; restore_failed=yes; break; }; fi
    cat "$restore_work/$number" > "$temp" && mv -f "$temp" "$target" || { rm -f "$temp"; restore_failed=yes; break; }
    printf '%s\t%s\t%s\n' "$number" "$target" "$existed" >> "$restore_work/applied"
  done < "$restore_work/records"
  if [ "$restore_failed" = yes ]; then
    while IFS="$(printf '\t')" read -r number target existed; do
      if [ "$existed" = yes ]; then cp -p "$restore_backup/$number" "$target" 2>/dev/null || true; else rm -f "$target"; fi
    done < "$restore_work/applied"
    audit_action backup-restore "$file_volume" error
    fail 'Восстановление прервано. Проверьте конфигурации и резервную копию на USB.' '409 Conflict'
  fi
  audit_action backup-restore "$file_volume" ok
  reply '200 OK' "$(/opt/bin/jq -cn --arg backup "$restore_backup" --argjson count "$restore_count" '{ok:true,count:$count,backup:$backup}')"
  exit 0
fi

if [ "$action" = 'backup-export' ]; then
  include_configs=$(printf '%s' "$body" | /opt/bin/jq -r '.includeConfigs == true')
  backup_root="$STATE_DIR/backup.$$"; mkdir -p "$backup_root/meta" || fail 'Не удалось создать временную папку экспорта.' '500 Internal Server Error'
  trap 'rm -rf "$backup_root"; rmdir "$STATE_DIR/action.lock" 2>/dev/null' EXIT
  opkg list-installed > "$backup_root/meta/entware-packages.txt" 2>&1
  ndmc -c 'show version' > "$backup_root/meta/keenetic-version.txt" 2>&1
  cat "$APP_DIR/VERSION" > "$backup_root/meta/panel-version.txt" 2>/dev/null
  printf 'Exported at %s\n' "$(date '+%Y-%m-%d %H:%M:%S %z')" > "$backup_root/meta/created.txt"
  if [ "$include_configs" = true ]; then
    mkdir -p "$backup_root/config"
    for candidate in /opt/etc/opkg.conf /opt/etc/opkg/*.conf /opt/z2r.conf /opt/etc/zapret2/config /opt/etc/zapret2/*.conf /opt/etc/xkeen/*.conf /opt/etc/mihomo/*.yaml /opt/etc/mihomo/*.yml; do
      [ -f "$candidate" ] || continue
      case "$candidate" in /opt/etc/opkg.conf) relative=opkg.conf ;; /opt/etc/opkg/*) relative=opkg/${candidate##*/} ;; /opt/z2r.conf) relative=z2r.conf ;; /opt/etc/zapret2/*) relative=zapret2/${candidate##*/} ;; /opt/etc/xkeen/*) relative=xkeen/${candidate##*/} ;; /opt/etc/mihomo/*) relative=mihomo/${candidate##*/} ;; *) continue ;; esac
      case "$relative" in */*) mkdir -p "$backup_root/config/${relative%/*}" ;; *) mkdir -p "$backup_root/config" ;; esac
      cp -p "$candidate" "$backup_root/config/$relative" 2>/dev/null
    done
  fi
  archive="$STATE_DIR/backup-$$.tar.gz"
  if ! tar -czf "$archive" -C "$STATE_DIR" "backup.$$" 2>/dev/null; then rm -rf "$backup_root" "$archive"; fail 'Не удалось собрать архив экспорта.' '500 Internal Server Error'; fi
  audit_action backup-export "$([ "$include_configs" = true ] && echo configs || echo inventory)" ok
  rm -rf "$backup_root"
  printf 'Status: 200 OK\r\nContent-Type: application/gzip\r\nContent-Disposition: attachment; filename="keenetic-monitor-backup-%s.tar.gz"\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n\r\n' "$(date '+%Y%m%d-%H%M%S')"
  cat "$archive"
  rm -f "$archive"
  exit 0
fi

case "$action" in
  opkg-update)
    output=$(opkg update 2>&1); rc=$?
    previous=
    if [ -s "$CATALOG_DIR/opkg-refresh.json" ]; then IFS= read -r previous < "$CATALOG_DIR/opkg-refresh.json"; fi
    refresh=$(printf '%s\n' "$output" | jq -Rnc --argjson rc "$rc" --argjson at "$(date +%s)" \
      --arg previous "$previous" --argjson feeds "$(feed_json)" '
      [inputs | select(ascii_downcase | contains("failed to download"))] as $errors |
      ($rc==0 and ($errors|length)==0) as $ok |
      {at:$at,ok:$ok,lastSuccess:(if $ok then $at else (try ($previous|fromjson|.lastSuccess) catch null) end),
       failedFeeds:[$feeds[] | . as $feed | select(any($errors[]; contains(($feed.url|rtrimstr("/"))+"/"))) | .name]}')
    if [ -n "$refresh" ]; then
      if mkdir -p "$CATALOG_DIR" && printf '%s\n' "$refresh" > "$CATALOG_DIR/opkg-refresh.$$"; then
        mv -f "$CATALOG_DIR/opkg-refresh.$$" "$CATALOG_DIR/opkg-refresh.json"
      fi
      printf '%s\n' "$refresh" | jq -e '.ok' >/dev/null || rc=1
    fi
    catalog_ok=false
    if catalog_ensure; then catalog_ok=true; fi
    audit_action opkg-update opkg "$([ "$rc" -eq 0 ] && echo ok || echo error)"
    action_reply --arg output "$output" --argjson ok "$([ "$rc" -eq 0 ] && echo true || echo false)" --argjson catalogOk "$catalog_ok" '{ok:$ok,output:$output,catalogOk:$catalogOk,action:"opkg-update"}'
    ;;
  package-upgrade)
    package=$(printf '%s' "$body" | /opt/bin/jq -r '.package // empty')
    case "$package" in ''|[!A-Za-z0-9]*|*[!A-Za-z0-9+_.-]*) fail 'Недопустимое имя пакета.' ;; esac
    available=$(opkg list-upgradable 2>/dev/null | awk -v name="$package" '$1==name {print $NF; exit}')
    [ -n "$available" ] || fail "Для пакета $package нет доступного обновления." '409 Conflict'
    output=$(opkg upgrade "$package" 2>&1); rc=$?
    audit_action package-upgrade "$package" "$([ "$rc" -eq 0 ] && echo ok || echo error)"
    action_reply --arg package "$package" --arg output "$output" --argjson ok "$([ "$rc" -eq 0 ] && echo true || echo false)" '{ok:$ok,package:$package,output:$output,action:"package-upgrade"}'
    ;;
  package-install)
    package=$(printf '%s' "$body" | /opt/bin/jq -r '.package // empty')
    case "$package" in ''|[!A-Za-z0-9]*|*[!A-Za-z0-9+_.-]*) fail 'Недопустимое имя пакета.' ;; esac
    installed=$(opkg list-installed 2>/dev/null | awk -v name="$package" '$1==name {print $1; exit}')
    [ -z "$installed" ] || fail "Пакет $package уже установлен." '409 Conflict'
    available=$(catalog_version "$package") || fail "Пакет $package не найден в локальных индексах Entware. Сначала обновите списки opkg." '404 Not Found'
    output=$(opkg install "$package" 2>&1); rc=$?
    audit_action package-install "$package" "$([ "$rc" -eq 0 ] && echo ok || echo error)"
    action_reply --arg package "$package" --arg version "$available" --arg output "$output" --argjson ok "$([ "$rc" -eq 0 ] && echo true || echo false)" '{ok:$ok,package:$package,version:$version,output:$output,action:"package-install"}'
    ;;
  package-remove)
    package=$(printf '%s' "$body" | /opt/bin/jq -r '.package // empty')
    case "$package" in ''|[!A-Za-z0-9]*|*[!A-Za-z0-9+_.-]*) fail 'Недопустимое имя пакета.' ;; esac
    case "$package" in opkg|busybox|entware-opt|entware-release|base-files|libc|libgcc|libpthread|libstdcpp|uhttpd_kn|dropbear|jq|curl|tar|iptables|ip6tables|ipset|kmod-*|kernel|keenetic-monitor) fail 'Удаление системного или критически важного пакета через панель запрещено.' '403 Forbidden' ;; esac
    installed=$(opkg list-installed 2>/dev/null | awk -v name="$package" '$1==name {print $1; exit}')
    [ -n "$installed" ] || fail 'Пакет не установлен.' '404 Not Found'
    depend_output=$(opkg whatdepends "$package" 2>&1); depend_rc=$?
    [ "$depend_rc" -eq 0 ] || fail 'Не удалось проверить зависимости. Удаление отменено.' '503 Service Unavailable'
    dependents=$(installed_dependents "$package") || fail 'Не удалось прочитать базу зависимостей. Удаление отменено.' '503 Service Unavailable'
    [ -z "$dependents" ] || fail "Нельзя удалить $package: от него зависят пакеты: $(printf '%s' "$dependents" | tr '\n' ' ')" '409 Conflict'
    output=$(opkg remove "$package" 2>&1); rc=$?
    audit_action package-remove "$package" "$([ "$rc" -eq 0 ] && echo ok || echo error)"
    action_reply --arg package "$package" --arg output "$output" --argjson ok "$([ "$rc" -eq 0 ] && echo true || echo false)" '{ok:$ok,package:$package,output:$output,action:"package-remove"}'
    ;;
  xkeen-update)
    checked=$(check_xkeen) || fail 'Не удалось проверить версию XKeen; обновление не запускалось.' '502 Bad Gateway'
    available=$(printf '%s' "$checked" | /opt/bin/jq -r '.available')
    [ "$available" = true ] || fail 'Установленная версия XKeen уже актуальна; обновление не запускалось.' '409 Conflict'
    output=$(/opt/sbin/xkeen -uk auto 2>&1); rc=$?
    final=$(check_xkeen 2>/dev/null || read_xkeen_check "$(version_data)")
    [ -n "$final" ] || final='{"installed":"unknown","latest":"","available":false,"checkedAt":0,"source":"GitHub Releases"}'
    audit_action xkeen-update xkeen "$([ "$rc" -eq 0 ] && echo ok || echo error)"
    action_reply --arg output "$output" --argjson ok "$([ "$rc" -eq 0 ] && echo true || echo false)" --argjson update "$final" '{ok:$ok,output:$output,update:$update,action:"xkeen-update"}'
    ;;
  service)
    service=$(printf '%s' "$body" | /opt/bin/jq -r '.service // empty')
    operation=$(printf '%s' "$body" | /opt/bin/jq -r '.operation // empty')
    case "$operation" in start|stop|restart|enable|disable) ;; *) fail 'Недопустимое действие службы.' ;; esac
    case "$service" in
      xkeen|zapret2|xkeen-ui|z2r-ui|cron|ssh|validator)
        "$APP_DIR/discover.sh" --force
        name=$(awk -v id="$service" '$1==id {print $2;exit}' "$STATE_DIR/integrations")
        case "$name" in S[0-9][0-9]*) script=/opt/etc/init.d/$name ;; *) fail 'Служба не установлена.' ;; esac ;;
      entware-S[1-9][0-9]*)
        init_name=${service#entware-}
        case "$init_name" in *[!A-Za-z0-9._-]*) fail 'Недопустимое имя Entware-службы.' ;; esac
        case "$init_name" in S05xkeen|S90-zapret2|S99xkeen-ui|S92z2r-webui|S05crond|S51dropbear|S93z2r-strategy-validator|S80uhttpd|S99ttyd|S82keenetic-monitor*) fail 'Эта служба управляется отдельным безопасным обработчиком.' '403 Forbidden' ;; esac
        script="/opt/etc/init.d/$init_name"
        [ ! -L "$script" ] && [ ! -e "/opt/etc/init.d/K${init_name#S}" ] && ! awk -v n="$init_name" '$2==n{ok=1} END{exit !ok}' "$STATE_DIR/integrations" || fail 'Проверьте сценарий запуска службы.' '409 Conflict'
        [ -x "$script" ] || fail 'Скрипт Entware-службы не найден.' '404 Not Found'
        owner_file=$(grep -l -F -x "$script" /opt/lib/opkg/info/*.list 2>/dev/null | head -n 1)
        [ -n "$owner_file" ] || fail 'Служба не принадлежит установленному Entware-пакету.' '403 Forbidden'
        ;;
      *) fail 'Эту службу нельзя управлять из панели.' '403 Forbidden' ;;
    esac
    case "$service" in entware-*) [ "$operation" != enable ] && [ "$operation" != disable ] || fail 'У этой службы управление автозапуском пока не поддерживается.' ;; esac
    service_init_name=${script##*/}; disabled_script="${script%/*}/K${service_init_name#S}"
    if [ "$operation" = disable ]; then
      [ -e "$script" ] || [ -L "$script" ] || fail 'Скрипт автозапуска не найден.' '404 Not Found'
      [ ! -e "$disabled_script" ] && [ ! -L "$disabled_script" ] || fail 'Найдены оба варианта скрипта. Проверьте конфигурацию вручную.' '409 Conflict'
      mv "$script" "$disabled_script" || fail 'Не удалось отключить автозапуск.' '503 Service Unavailable'
      audit_action service "$service:disable" ok
      action_reply --arg service "$service" '{ok:true,service:$service,operation:"disable"}'
      exit 0
    fi
    if [ "$operation" = enable ]; then
      [ ! -e "$script" ] && [ ! -L "$script" ] || fail 'Скрипт автозапуска уже существует; проверьте его права и настройки.' '409 Conflict'
      [ -e "$disabled_script" ] || [ -L "$disabled_script" ] || fail 'Отключённый скрипт не найден.' '404 Not Found'
      mv "$disabled_script" "$script" || fail 'Не удалось включить автозапуск.' '503 Service Unavailable'
      audit_action service "$service:enable" ok
      action_reply --arg service "$service" '{ok:true,service:$service,operation:"enable"}'
      exit 0
    fi
    if [ ! -x "$script" ] && [ -x "$disabled_script" ]; then script=$disabled_script; fi
    [ -x "$script" ] || fail 'Скрипт службы не найден.' '404 Not Found'
    if [ "$service" = validator ] && [ "$(validator_state)" = unknown ]; then
      fail 'PID-файл валидатора не соответствует рабочему процессу. Проверьте его перед управлением службой.' '409 Conflict'
    fi
    if [ "$operation" = stop ]; then : > "$STATE_DIR/watchdog-suspend-$service"; fi
    output=$("$script" "$operation" 2>&1); rc=$?
    if [ "$rc" -eq 0 ] && { [ "$operation" = start ] || [ "$operation" = restart ]; }; then rm -f "$STATE_DIR/watchdog-suspend-$service"; fi
    if [ "$rc" -ne 0 ] && [ "$operation" = stop ]; then rm -f "$STATE_DIR/watchdog-suspend-$service"; fi
    audit_action service "$service:$operation" "$([ "$rc" -eq 0 ] && echo ok || echo error)"
    action_reply --arg service "$service" --arg operation "$operation" --arg output "$output" --argjson ok "$([ "$rc" -eq 0 ] && echo true || echo false)" '{ok:$ok,service:$service,operation:$operation,output:$output,action:"service"}'
    ;;
  *) fail 'Недопустимое действие.' '400 Bad Request' ;;
esac
