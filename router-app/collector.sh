#!/bin/sh
PATH=/opt/bin:/opt/sbin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH LC_ALL=C
umask 077
STATE=/opt/var/keenetic-monitor
RUN=/tmp/keenetic-monitor
mkdir -p "$STATE" "$RUN"
if ! mkdir "$RUN/collector.lock" 2>/dev/null; then
  old_pid=$(cat "$RUN/collector.lock/pid" 2>/dev/null)
  case "$old_pid" in ''|*[!0-9]*) exit 0 ;; esac
  kill -0 "$old_pid" 2>/dev/null && exit 0
  rm -f "$RUN/collector.lock/pid"; rmdir "$RUN/collector.lock" 2>/dev/null || exit 0
  mkdir "$RUN/collector.lock" 2>/dev/null || exit 0
fi
printf '%s\n' "$$" > "$RUN/collector.lock/pid"
trap 'rm -f "$RUN/collector.lock/pid"; rmdir "$RUN/collector.lock" 2>/dev/null' EXIT
now=$(date +%s)
cpu=$(awk '/^cpu / {total=0; for(i=2;i<=9;i++) total+=$i; printf "%.0f %.0f\n",total,$5+$6; exit}' /proc/stat)
net=$(awk '$1=="br0:" {print $2,$10; found=1} END {if(!found) print 0,0}' /proc/net/dev)
memory=$(awk '
  /^MemTotal:/ {total=$2}
  /^MemAvailable:/ {available=$2; seen=1}
  /^(MemFree|Buffers|Cached):/ {fallback+=$2}
  /^SwapTotal:/ {swapTotal=$2; haveSwap=1}
  /^SwapFree:/ {swapFree=$2}
  END {
    if(!seen) available=fallback
    percent=total>0 ? int(100*(total-available)/total+0.5) : "null"
    availMb=total>0 ? int(available/1024+0.5) : "null"
    swapMb=haveSwap ? int((swapTotal-swapFree)/1024+0.5) : "null"
    printf "{\"memory\":%s,\"availableMb\":%s,\"swapUsedMb\":%s}",percent,availMb,swapMb
  }' /proc/meminfo) || exit 1
temperature=null
for zone in /sys/class/thermal/thermal_zone*; do
  [ -r "$zone/temp" ] || continue
  value=$(cat "$zone/temp" 2>/dev/null)
  case "$value" in ''|*[!0-9]*) continue ;; esac
  [ "$value" -gt 1000 ] && value=$((value / 1000))
  if [ "$value" -le 150 ]; then temperature=$value; break; fi
done
set -- $cpu $net
total=$1; idle=$2; rx=$3; tx=$4
cpu_percent=null; rx_rate=null; tx_rate=null
if [ -r "$RUN/collector.previous" ]; then
  read -r old_time old_total old_idle old_rx old_tx < "$RUN/collector.previous"
  case "$old_time:$old_total:$old_idle:$old_rx:$old_tx" in *[!0-9:]*) ;; *)
    dt=$((total-old_total)); di=$((idle-old_idle)); seconds=$((now-old_time))
    [ "$dt" -gt 0 ] && [ "$di" -ge 0 ] && [ "$di" -le "$dt" ] && cpu_percent=$((100*(dt-di)/dt))
    if [ "$seconds" -gt 0 ] && [ "$rx" -ge "$old_rx" ] && [ "$tx" -ge "$old_tx" ]; then rx_rate=$(((rx-old_rx)/seconds)); tx_rate=$(((tx-old_tx)/seconds)); fi ;;
  esac
fi
printf '%s %s %s %s %s\n' "$now" "$total" "$idle" "$rx" "$tx" > "$RUN/collector.previous"
sample=$(jq -cn --argjson time "$now" --argjson cpu "$cpu_percent" --argjson memory "$memory" --argjson temperature "$temperature" --argjson rx "$rx_rate" --argjson tx "$tx_rate" '{time:$time,cpu:$cpu,temperature:$temperature,rx:$rx,tx:$tx} + $memory') || exit 1
printf '%s\n' "$sample" >> "$STATE/metrics-history.jsonl"
count=$(wc -l < "$STATE/metrics-history.jsonl" | tr -d '[:space:]')
if [ "$count" -gt 2016 ]; then tail -n 2016 "$STATE/metrics-history.jsonl" > "$STATE/metrics-history.tmp.$$" && mv -f "$STATE/metrics-history.tmp.$$" "$STATE/metrics-history.jsonl"; fi
