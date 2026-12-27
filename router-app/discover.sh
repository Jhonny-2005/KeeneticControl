#!/bin/sh
# Read local metadata only. Never source third party scripts or probe the LAN.
PATH=/opt/bin:/opt/sbin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH LC_ALL=C
umask 077
run=/tmp/keenetic-monitor
init=/opt/etc/init.d
mkdir -p "$run" || exit 1
db=$run/integrations
if [ "${1:-}" != --force ] && [ -f "$run/candidates.tsv" ] && [ -s "$db" ] && [ ! "$init" -nt "$db" ]; then
  read -r up rest < /proc/uptime
  read -r key tick rest < "$db"
  case "$tick" in ''|*[!0-9]*) tick=0; key=invalid ;; esac
  if [ "$key" = epoch ] && [ "${up%%.*}" -ge "$tick" ] && [ $((${up%%.*}-tick)) -lt 300 ]; then exit 0; fi
fi
read -r up rest < /proc/uptime
tmp=$run/find.$$
trap 'rm -f "$tmp" "$tmp.ports" "$tmp.extra"' EXIT
: > "$tmp.extra" || exit 1
netstat -lntp 2>/dev/null | awk '$6=="LISTEN" && $7~/^[0-9]+\// {split($7,a,"/");sub(/^.*:/,"",$4);if(!seen[a[1],$4]++)print a[1],a[2],$4}' |
while read -r pid proc port; do
  case "$port" in ''|*[!0-9]*) continue;; esac
  case "$proc" in
    xkeen-ui) id=xkeen-ui ;;
    ttyd) id=ttyd ;;
    dropbear) case "$(readlink /proc/$pid/exe)" in /opt/*) id=ssh;; *) continue;; esac ;;
    uhttpd)
      case "$(tr '\000' ' ' < /proc/$pid/cmdline 2>/dev/null)" in
        *'/keenetic-monitor/www'*) id=monitor ;;
        *'/zator/'*|*'/z2r/'*) id=z2r-ui ;;
        *'/opt/share/www'*) id=entware-httpd ;;
        *) continue ;;
      esac ;;
    *) continue ;;
  esac
  echo "$id $port"
done > "$tmp.ports"
{
  echo "epoch ${up%%.*} 0"
  for f in "$init"/[SK][0-9][0-9]*; do
    [ -f "$f" ] || continue
    base=${f##*/}
    case "${base#???}" in
      xkeen) id=xkeen ;; -zapret2|zapret2) id=zapret2 ;;
      xkeen-ui) id=xkeen-ui ;; z2r-webui) id=z2r-ui ;;
      crond|cron) id=cron ;; dropbear) id=ssh ;;
      z2r-strategy-validator) id=validator ;; uhttpd) id=entware-httpd ;;
      ttyd) id=ttyd ;; keenetic-monitor) id=monitor ;;
      *)
        # No shell evaluation of third-party init files. Ignore boot hooks and backup files.
        case "$base" in ?00*|*~|*.old|*.bak|*.disabled|*.orig|*.opkg*|*.save|*.new|*[!A-Za-z0-9._-]*) continue ;; esac
        [ -x "$f" ] && [ ! -L "$f" ] || continue
        daemon=$(awk 'NR>100 {exit}
          /^[[:space:]]*PROCS=/ {
            sub(/^[[:space:]]*PROCS=/,"");gsub(/["\047]/,"");split($0,n,/[[:space:]]+/)
            sub(/^.*\//,"",n[1]);if(n[1]~/^[a-zA-Z0-9._+-]+$/)print n[1];exit
          }' "$f")
        printf '%s\t%s\t%s\n' "S${base#?}" "${base%${base#?}}" "${daemon:--}" >> "$tmp.extra"
        continue ;;
    esac
    port=$(awk -v k="$id" '$1==k {print $2;exit}' "$tmp.ports")
    case "$id" in
      xkeen-ui|ttyd|entware-httpd|ssh|z2r-ui)
        if [ -z "$port" ]; then
          port=$(awk '/^[[:space:]]*#/ {next}
            {gsub(/["\047]/,"");for(i=1;i<=NF;i++){
              if($i=="-p" || $i~/=-p$/){p=$(i+1); sub(/^.*:/,"",p)}
              else if($i~/^(PORT|WEBUI_PORT)=[0-9]+$/){p=$i;sub(/.*=/,"",p)}
              if(p~/^[0-9]+$/ && p+0>0 && p+0<65536){print p+0;exit}
            }}' "$f")
        fi
        if [ -z "$port" ] && [ -r "$db" ]; then port=$(awk -v k="$id" '$1==k{print $3;exit}' "$db"); fi ;;
      monitor) port=4173 ;;
    esac
    printf '%s %s %s\n' "$id" "S${base#?}" "${port:-0}"
  done
  [ ! -x /opt/sbin/mihomo ] && [ ! -x /opt/bin/mihomo ] && ! pidof mihomo >/dev/null || echo 'mihomo - 0'
  [ ! -d /opt/zator ] || echo 'zator - 0'
} | awk '!seen[$1]++' > "$tmp"
[ -s "$tmp" ] && mv -f "$tmp.extra" "$run/candidates.tsv" && mv -f "$tmp" "$db"
