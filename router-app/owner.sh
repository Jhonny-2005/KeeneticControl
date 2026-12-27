#!/bin/sh
set -eu
umask 077
PATH=/opt/bin:/opt/sbin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
app=/opt/share/keenetic-monitor
run=/tmp/keenetic-monitor
state=/opt/var/keenetic-monitor
bot=/opt/etc/keenetic-control-bot
private=/opt/etc/keenetic-monitor-private
mkdir -p "$run" "$state"
[ "$(id -u)" = 0 ] || exit 1
die() { echo "$1" >&2; exit 1; }
case "$1" in
  show)
    "$app/discover.sh" --force
    group=$(head -n 1 "$state/mihomo-group" 2>/dev/null || :)
    port=$(head -n 1 "$state/telegram-port" 2>/dev/null || :)
    remote=$(head -n 1 "$app/REMOTE_HOST" 2>/dev/null || :)
    read -r lan < "$app/LAN_IP"
    enabled=false; configured=false
    if [ -s "$bot/token" ]; then configured=true; [ -f "$bot/disabled" ] || enabled=true; fi
    rci=false; [ ! -s "$private/rci-token" ] || rci=true
    jq -cn --argjson rci "$rci" --arg group "$group" --arg port "$port" --arg lan "$lan" --arg remote "$remote" --argjson configured "$configured" --argjson enabled "$enabled" --rawfile list "$run/integrations" \
      '{rci:$rci,group:$group,port:$port,lan:$lan,remote:$remote,configured:$configured,enabled:$enabled,found:[$list|split("\n")[]|select(.!="" and (startswith("epoch ")|not))]}'; exit ;;
esac
exec 9>"$run/owner.lock"
flock -n 9 || die busy
work=$(mktemp -d "$run/owner.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' INT TERM HUP
# Release actions
if [ "$1" = release-install ] || [ "$1" = release-switch ]; then
  [ -s "$state/release.conf" ] || die repo
  exec 8>"$run/release-submit.lock"
  flock -n 8 || die busy
  cat > "$work/request"
  "$app/install.sh" --status > "$work/status"
  list=/dev/null
  if [ "$1" = release-switch ]; then list="$run/releases.json"; fi
  expected=$(jq -er --arg action "$1" --slurpfile list "$list" --slurpfile req "$work/request" '
    select(.busy|not) |
    select(($req|length)==1 and ($req[0]|keys)==["action","repo","version"]) |
    select($req[0].action==$action and .repo==$req[0].repo) |
    $req[0].version as $v | select(($v|type)=="string" and ($v!=.version or ($action=="release-install" and .preview==true))) |
    select(if $action=="release-switch" then
      $list[0].repo==.repo and any($list[0].versions[]?; .version==$v)
      else .available==true and .error=="" and .latest==$v end) |
    .repo+"@"+$v' "$work/status") || die release
  [ -n "$expected" ] || die release
  if [ "$1" = release-switch ]; then set -- --switch "${expected##*@}"; else set -- --update; fi
  (sleep 2; export KC_EXPECTED_RELEASE="$expected"; exec "$app/install.sh" "$@" 8>&-) 9>&- </dev/null >/tmp/keenetic-monitor-release.log 2>&1 &
  exit 0
fi
[ ! -L "$bot" ] || die symlink
mkdir -p "$bot"
chmod 700 "$bot"
save() { printf '%s\n' "$2" > "$1.$$"; mv -f "$1.$$" "$1"; }
cron_bot() {
  exec 6>"$run/setup-cron.lock"
  flock -n 6 || die busy
  : > "$work/before"
  if [ -f /opt/var/spool/cron/crontabs/root ]; then crontab -l > "$work/before"; fi
  awk '!/\/keenetic-monitor\/telegram.sh .*# kc-telegram-(hourly|delivery)$/' "$work/before" > "$work/after"
  if [ "$1" = on ]; then
    echo '11 * * * * /opt/share/keenetic-monitor/telegram.sh check >/dev/null 2>&1 # kc-telegram-hourly' >> "$work/after"
    echo '*/2 * * * * /opt/share/keenetic-monitor/telegram.sh tick >/dev/null 2>&1 # kc-telegram-delivery' >> "$work/after"
  fi
  cmp -s "$work/before" "$work/after" || crontab "$work/after"
}
if [ "$1" = telegram ]; then
  [ -t 0 ] || die 'Use an interactive SSH terminal'
  printf 'BotFather token: ' >&2
  trap 'stty echo; exit 1' INT TERM HUP
  stty -echo
  IFS= read -r token || token=
  stty echo; echo >&2
  trap 'exit 1' INT TERM HUP
  [ -n "$token" ] || die 'Empty token'
  op=bot
else
  [ "$1" = apply ] || exit 1
  cat > "$work/input"
  get() { jq -er --arg key "$1" '.[$key] // "" | strings | select(explode|all(.>=32 and .!=127))' "$work/input"; }
  jq -e '.confirmed == true and .action == "owner-apply"' "$work/input" >/dev/null || die confirmation
  op=$(get op)
  token=$(get token)
fi
case "$op" in
  settings)
    repo=$(get repo); mode=$(get mode); remote=$(get remote); group=$(get group); port=$(get port); lan=$(get lan)
    case "$port" in ''|0) ;; *[!0-9]*) die port ;; *) [ "$port" -le 65535 ] || die port ;; esac
    [ "${#group}" -le 180 ] || die group
    [ -z "$remote" ] || printf '%s\n' "$remote" | awk -F. 'NF<2||length>253{exit 1} {for(i=1;i<=NF;i++)if(length($i)>63||$i!~/^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?$/)exit 1}' || die host
    ip -4 addr show br0 | awk -v ip="$lan" '$1=="inet"{sub(/\/.*/,"",$2);if($2==ip)ok=1} END{exit !ok}' || die lan
    "$app/discover.sh" --force
    settings_files="$state/mihomo-group $state/telegram-port $app/REMOTE_HOST $app/LAN_IP"
    for item in $settings_files; do
      if [ -f "$item" ]; then cp -p "$item" "$work/${item##*/}"; fi
    done
    restore_settings() {
      trap - EXIT
      for item in $settings_files; do
        if [ -f "$work/${item##*/}" ]; then cp -p "$work/${item##*/}" "$item"; else rm -f "$item"; fi
      done
      rm -rf "$work"
    }
    trap restore_settings EXIT
    save "$state/mihomo-group" "$group"
    save "$state/telegram-port" "$port"
    save "$app/REMOTE_HOST" "$remote"
    old=$(cat "$app/LAN_IP")
    save "$app/LAN_IP" "$lan"
    "$app/install.sh" --configure "$repo" "$mode" > /dev/null
    trap 'rm -rf "$work"' EXIT
    rm -f "$run"/access-pair-*.json "$run/snapshot-v2.json"
    if [ "$old" != "$lan" ]; then
      (sleep 3; /opt/etc/init.d/S82keenetic-monitor restart || { save "$app/LAN_IP" "$old"; /opt/etc/init.d/S82keenetic-monitor restart; }) </dev/null >/dev/null 2>&1 9>&- &
    fi
    ;;
  rci|ndmc)
    [ ! -L "$private" ] && [ ! -L "$private/rci-token" ] || die symlink
    mkdir -p "$private"
    chmod 700 "$private"
    if [ "$op" = ndmc ]; then rm -f "$private/rci-token"
    else
      case "$token" in ''|*[!A-Za-z0-9_+=/.-]*) die token ;; esac
      [ "${#token}" -le 512 ] || die length
      printf 'X-NDMA-TKN: %s\n' "$token" | curl -qfs --noproxy '*' --max-time 7 -H @- \
        -H 'Content-Type: application/json' --data-binary '{"parse":"show version"}' http://127.0.0.1:79/rci/ |
        jq -e '.parse.prompt and (any(..|objects;.status?=="error" or .level?=="error")|not)' >/dev/null || die rci
      save "$private/rci-token" "$token"
    fi ;;
  disable)
    : > "$bot/disabled"
    "$app/telegram.sh" stop || :
    cron_bot off ;;
  bot|pair)
    if [ -n "$token" ]; then
      printf '%s\n' "$token" | grep -Eq '^[0-9]+:[a-zA-Z0-9_-]{20,}$' || die token
      printf '%s\n' "$token" | "$app/telegram.sh" validate || die validation
    else
      [ -s "$bot/token" ] || die missing
    fi
    exec 8>"$run/telegram.lock"; flock -w 5 8 || die busy
    if [ "$op" = pair ] || [ -n "$token" ]; then
      [ -z "$(ls "$bot/queue" 2>/dev/null)" ] || die queue
      "$app/telegram.sh" stop || :
      if [ -n "$token" ]; then save "$bot/token" "$token"; fi
      rm -f "$bot/owner" "$bot/invite" "$bot/offset" "$bot/pending-test" "$bot/pending-status"
    fi
    rm -f "$bot/disabled"
    cron_bot on
    exec 8>&-
    if [ ! -s "$bot/owner" ]; then
      "$app/telegram.sh" invite
      exit
    fi
    "$app/telegram.sh" start 9>&- ;;
  *) die operation ;;
esac
echo OK
