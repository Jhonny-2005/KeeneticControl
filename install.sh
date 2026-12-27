#!/bin/sh

set -eu
PATH=/opt/sbin:/opt/bin:/opt/usr/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH LC_ALL=C
umask 077

APP=/opt/share/keenetic-monitor
INIT=/opt/etc/init.d/S82keenetic-monitor
STATE=/opt/var/keenetic-monitor
RUN=/tmp/keenetic-monitor
LOCK=$RUN/release.lock
CONFIG=$STATE/release.conf
BACKUPS=$STATE/release-backups
CATALOG=$RUN/releases.json
OUTCOME=$RUN/upgrade-result.json
STATUS=$STATE/release-status.json
MARKER='# keenetic-control-release-check'
BUNDLE=keenetic-control.tar.gz
FILES='VERSION install.sh owner.sh discover.sh collector.sh availability.sh telegram.sh z2r-maintenance.sh init.d/S82keenetic-monitor www/index.html www/app.js www/styles.css www/cgi-bin/api.sh'

usage() {
  cat <<'EOF'
Keenetic Control / Entware
  sh install.sh [--auto]   Install the latest stable release
  sh install.sh --archive FILE [--lan-ip IPv4] [--remote-host HOST]
  sh install.sh --repo OWNER/REPO [--version X.Y.Z] [--lan-ip IPv4] [--remote-host HOST]
  sh install.sh --configure OWNER/REPO {off|check|apply}
  sh install.sh --uninstall
  sh install.sh --detect | --telegram
  sh install.sh --status
  sh install.sh --check
  sh install.sh --update
EOF
}

die() { printf '%s\n' "$*" >&2; exit 1; }
jq() { /opt/bin/jq "$@"; }

valid_version() {
  printf '%s\n' "$1" | awk -F. '
    NF==3 && length($0)<=17 && $1~/^(0|[1-9][0-9]*)$/ &&
    $2~/^(0|[1-9][0-9]*)$/ && $3~/^(0|[1-9][0-9]*)$/ {ok=1}
    END {exit !(NR==1 && ok)}'
}

valid_repo() {
  printf '%s\n' "$1" | awk -F/ '
    NF==2 && length($0)<=140 && $1~/^[A-Za-z0-9][A-Za-z0-9-]*$/ &&
    $2~/^[A-Za-z0-9_.-]+$/ && $2!="." && $2!=".." {ok=1}
    END {exit !(NR==1 && ok)}'
}

valid_ip() {
  printf '%s\n' "$1" | awk -F. '
    NF==4 {ok=1; for(i=1;i<=4;i++) if($i !~ /^(0|[1-9][0-9]?[0-9]?)$/ || $i>255) ok=0}
    END {exit !(NR==1 && ok)}'
}

valid_remote_host() {
  printf '%s\n' "$1" | awk -F. '
    length($0)<=253 && NF>=2 {
      ok=1
      for(i=1;i<=NF;i++) {
        label=$i
        if(length(label)<1 || length(label)>63 ||
           !(label ~ /^[A-Za-z0-9]$/ || label ~ /^[A-Za-z0-9][A-Za-z0-9-]*[A-Za-z0-9]$/)) ok=0
      }
    }
    END {exit !(NR==1 && ok)}'
}

read_config() {
  repo=; mode=off
  if [ -r "$CONFIG" ]; then
    read -r repo mode < "$CONFIG" || true
    valid_repo "$repo" || die 'Invalid update repository in release.conf'
    case "$mode" in off|check|apply) ;; *) die 'Invalid update mode in release.conf' ;; esac
  fi
}

installed_version() {
  local_version=$(cat "$APP/VERSION" 2>/dev/null || true)
  if valid_version "$local_version"; then printf '%s\n' "$local_version"; else printf '%s\n' '0.0.0'; fi
}

preview_build() {
  [ -f "$APP/www/index.html" ] && grep -q 'name="kc-preview"' "$APP/www/index.html"
}
is_upgrade() {
  opkg compare-versions "$1" '<<' "$2" || { [ "$1" = "$2" ] && preview_build; }
}
release_status() {
  preview=false
  if preview_build; then preview=true; fi
  current=$(installed_version)
  latest=$(jq -r --arg repo "$repo" 'select(.repo==$repo) | .latest // ""' "$1")
  available=false
  if valid_version "$latest" && is_upgrade "$current" "$latest"; then available=true; fi
  running=false
  if [ -d "$LOCK" ] && [ "${command:-}" = --status ]; then running=true; fi
  outcome=/dev/null
  if [ -s "$OUTCOME" ]; then outcome=$OUTCOME; fi
  jq -cn --slurpfile outcome "$outcome" --argjson running "$running" --arg v "$current" --arg repo "$repo" --arg mode "$mode" \
    --argjson preview "$preview" --argjson available "$available" --slurpfile saved "$1" '
    ($saved[0] // {} | if .repo==$repo then . else {} end) as $s |
    {version:$v, preview:$preview, repo:$repo, mode:$mode, available:$available, latest:($s.latest // ""),
     result:($outcome[0] // null), notes:($s.notes // ""), busy:$running, checkedAt:($s.checkedAt // 0), error:($s.error // "")}'
}

status_json() {
  if [ -s "$STATUS" ]; then release_status "$STATUS"; else release_status /dev/null; fi
}

save_status() {
  : > "$work/notes"
  if [ -n "$1" ] && [ -s "$work/release.json" ]; then
    # Entware jq may be built without regex support.
    jq -r '(.body // "")[:16000]' "$work/release.json" | awk '
      {sub(/\r$/, "")}
      NR==1 && /^# Изменения[[:space:]]*$/ {history=1; next}
      history && /^## [0-9]+\.[0-9]+\.[0-9]+/ {if (found++) exit; next}
      !started && !NF {next}
      {started=1; print}
    ' | jq -Rsjr '.[:5000]' > "$work/notes"
  fi
  jq -cn --rawfile notes "$work/notes" --arg repo "$repo" --arg latest "$1" --arg error "$2" --argjson now "$(date +%s)" \
    '{repo:$repo,latest:$latest,notes:$notes,error:$error,checkedAt:$now}' > "$work/status.json"
  cp "$work/status.json" "$STATE/status.$$"
  mv -f "$STATE/status.$$" "$STATUS"
}

https() {
  curl -q -fSsL --proto '=https' --proto-redir '=https' --connect-timeout 6 --max-time 45 "$@"
}

latest_release() {
  https --max-filesize 262144 "https://api.github.com/repos/$repo/releases/latest" -o "$work/release.json" || return 1
  tag=$(jq -er --arg name "$BUNDLE" '
    select(.draft==false and .prerelease==false) |
    select(any(.assets[]?; .name==$name) and any(.assets[]?; .name=="SHA256SUMS")) | .tag_name
  ' "$work/release.json") || return 1
  case "$tag" in v*) ;; *) return 1 ;; esac
  candidate=${tag#v}
  valid_version "$candidate" || return 1
  printf '%s\n' "$candidate"
}

download_bundle() {
  assets="https://github.com/$repo/releases/download/v$1"
  https --max-filesize 16384 "$assets/SHA256SUMS" -o "$work/SHA256SUMS" || return 1
  expected=$(awk -v file="$BUNDLE" '$2==file {print $1; count++} END{if(count!=1) exit 1}' "$work/SHA256SUMS") || return 1
  case "$expected" in *[!0-9a-fA-F]*) return 1 ;; esac
  [ "${#expected}" -eq 64 ] || return 1
  https --max-filesize 4194304 "$assets/$BUNDLE" -o "$work/$BUNDLE" || return 1
  actual=$(sha256sum "$work/$BUNDLE" | awk '{print $1}')
  [ "$actual" = "$(printf '%s' "$expected" | tr 'A-F' 'a-f')" ]
}

# Only fetch the release list when the version picker is opened.
release_list() {
  if [ -s "$CATALOG" ] && jq -e --arg r "$repo" --argjson now "$(date +%s)" \
    '.repo==$r and .at<=$now and .at+600>$now' "$CATALOG" >/dev/null; then
    cat "$CATALOG"; return
  fi
  https --max-filesize 2097152 "https://api.github.com/repos/$repo/releases?per_page=50" -o "$work/list"
  jq -ce --arg repo "$repo" --arg name "$BUNDLE" --argjson now "$(date +%s)" '
    {repo:$repo, at:$now, versions:[.[] |
      select(.draft==false and .prerelease==false and (.tag_name|startswith("v"))) |
      select(any(.assets[]?; .name==$name) and any(.assets[]?; .name=="SHA256SUMS")) |
      .tag_name[1:] as $v | ($v|split(".")) as $p |
      select(($v|length)<=17 and ($p|length)==3 and all($p[]; length>0 and
        (length==1 or (startswith("0")|not)) and (explode|all(.>=48 and .<=57)))) |
      {version:$v,date:.published_at[:10]}]}' "$work/list" > "$work/versions"
  cp "$work/versions" "$CATALOG.$$"
  mv -f "$CATALOG.$$" "$CATALOG"
  cat "$CATALOG"
}

record_result() {
  jq -cn --arg state "$1" --arg stage "$stage" --arg copy "${backup##*/}" --arg from "$prior" --arg to "${requested:-}" --argjson at "$(date +%s)" \
    '{state:$state,stage:$stage,backup:$copy,from:$from,to:$to,at:$at}' > "$OUTCOME.$$" && mv -f "$OUTCOME.$$" "$OUTCOME"
}

# Paths relative to /opt. Logs, package lists and bot delivery queues are live data.
settings_paths='var/keenetic-monitor/registry.json var/keenetic-monitor/sites.json var/keenetic-monitor/release.conf var/keenetic-monitor/availability.json
var/keenetic-monitor/mihomo-group var/keenetic-monitor/telegram-port var/keenetic-monitor/start-crond
var/keenetic-monitor/managed-dns etc/keenetic-monitor-private
etc/keenetic-control-bot/token etc/keenetic-control-bot/owner etc/keenetic-control-bot/invite
etc/keenetic-control-bot/settings.json etc/keenetic-control-bot/disabled'

check_reserve() {
  # Keep a reserve after staging the bundle and its rollback copy.
  stage=space
  available_kb=$(df -Pk "$work" | awk 'NR==2 {print $4}')
  case "$available_kb" in ''|*[!0-9]*) die 'Cannot determine free space' ;; esac
  reserve_kb=1024
  if [ "$command" = --backup-restore ]; then
    restore_kb=$(du -sk "$selected" | awk 'NR==1 {print $1}')
    case "$restore_kb" in ''|*[!0-9]*) die 'Unknown restore size' ;; esac
    reserve_kb=$((reserve_kb+restore_kb))
  fi
  [ "$available_kb" -ge "$reserve_kb" ] || die 'Insufficient free space for recovery'
}

snapshot() {
  [ ! -L "$BACKUPS" ] || die 'Invalid backup directory'
  mkdir -p "$BACKUPS"
  chmod 700 "$BACKUPS"
  snapshot_dir=$(mktemp -d "$BACKUPS/.pending.XXXXXX")
  if ! crontab -l > "$snapshot_dir/cron" 2>"$work/cron-error"; then
    grep -Eqi 'no crontab|no such file' "$work/cron-error" || die 'Cannot back up cron'
    : > "$snapshot_dir/cron"
  fi
  if [ -d "$APP" ]; then
    [ ! -L "$APP" ] && [ -f "$APP/VERSION" ] && [ -f "$APP/install.sh" ] || die 'Invalid existing installation'
    cp -a "$APP" "$snapshot_dir/app"
  fi
  if [ -f "$INIT" ]; then cp -p "$INIT" "$snapshot_dir/init"; fi
  for path in $settings_paths; do
    if [ -e "/opt/$path" ]; then
      [ ! -L "/opt/$path" ] || die 'Settings must not be symlinks'
      mkdir -p "$snapshot_dir/${path%/*}"
      cp -a "/opt/$path" "$snapshot_dir/$path"
    fi
  done
  # Every snapshot must also be restorable. Reject unsupported entries before switching.
  (cd "$snapshot_dir"; find . ! -type d ! -type f > "$work/unsupported"
  [ ! -s "$work/unsupported" ] || die 'Unsupported link or special file in backup'
  find . -type f > "$work/files"
  while IFS= read -r item; do
    case "$item" in *[[:space:]]*|*\\*) die 'Unsupported file name in backup' ;; esac
    case "$item" in
      ./app/*) source="$APP/${item#./app/}" ;;
      ./init) source=$INIT ;;
      ./cron) source=$item ;;
      *) source="/opt/${item#./}" ;;
    esac
    cmp -s "$source" "$item" || exit 1
    sha256sum "$item"
  done < "$work/files" > SHA256SUMS; sha256sum -c SHA256SUMS >/dev/null)
  if [ "$command" != --backup-create ]; then check_reserve; fi
  kind=kc
  if [ "${command:-}" = --backup-create ]; then kind=manual; fi
  destination="$BACKUPS/$kind-$(date +%Y%m%d%H%M%S)-$$"
  stage=backup
  [ ! -e "$destination" ] && [ ! -L "$destination" ] || die 'Backup already exists'
  mv "$snapshot_dir" "$destination"
  backup=$destination
  snapshot_dir=
  printf 'Verified backup: %s\n' "$backup"
}

backup_id() {
  case "$1" in ''|*[!0-9a-z-]*) return 1 ;; esac
  printf '%s\n' "$1" | grep -Eq '^(kc|manual)-[0-9]{14}-[0-9]+$'
}

select_backup() {
  backup_id "$1" || die 'Invalid backup id'
  selected="$BACKUPS/$1"
  [ ! -L "$BACKUPS" ] && [ ! -L "$selected" ] && [ -f "$selected/SHA256SUMS" ] && [ ! -L "$selected/SHA256SUMS" ] || die 'Unknown backup'
}

verify_backup() {
  (cd "$selected" || exit 1
   find . ! -type d ! -type f > "$work/links" || exit 1
   [ ! -s "$work/links" ] && [ -s SHA256SUMS ] || exit 1
   awk 'length($1)!=64 || $1~/[^0-9a-f]/ || $2!~/^[.]\// || $2~/\/\.\.\// || NF!=2 {exit 1}' SHA256SUMS || exit 1
   find . -type f ! -path ./SHA256SUMS > "$work/unsorted" || exit 1
   sort "$work/unsorted" > "$work/actual-files" || exit 1
   awk '{print $2}' SHA256SUMS | sort > "$work/saved-files" || exit 1
   cmp -s "$work/actual-files" "$work/saved-files" || exit 1
   sha256sum -c SHA256SUMS >/dev/null)
}

check_restore() {
  requested=$(cat "$selected/app/VERSION") || return 1
  valid_version "$requested" || return 1
  [ -f "$selected/cron" ] || return 1
  for member in $FILES; do [ -s "$selected/app/$member" ] || return 1; done
  lan_ip=$(cat "$selected/app/LAN_IP") || return 1
  valid_ip "$lan_ip" || return 1
  ip -4 addr show br0 | awk -v ip="$lan_ip" '$1=="inet" {sub(/\/.*/,"",$2); if($2==ip) ok=1} END{exit !ok}' || return 1
  if [ -s "$selected/app/REMOTE_HOST" ]; then valid_remote_host "$(cat "$selected/app/REMOTE_HOST")" || return 1; fi
}

preview_backup() {
  if ! verify_backup; then echo '{"ok":false,"reason":"integrity"}'; return; fi
  if ! check_restore; then echo '{"ok":false,"reason":"incompatible"}'; return; fi
  # Return only category codes. Never send settings, cron lines or file hashes.
  for path in $settings_paths; do
    live_path="/opt/$path"; saved_path="$selected/$path"
    if [ ! -e "$saved_path" ]; then
      [ -e "$live_path" ] || continue
      change=remove
    elif [ ! -e "$live_path" ]; then change=add
    elif [ -d "$saved_path" ]; then change=replace
    elif cmp -s "$live_path" "$saved_path"; then continue
    else change=replace; fi
    case "$path" in
      */keenetic-control-bot/*) group=telegram ;;
      */keenetic-monitor-private) group=private ;;
      *) group=${path##*/} ;;
    esac
    printf '%s\t%s\n' "$change" "$group"
  done | jq -Rsc --arg version "$requested" --arg current "$prior" '
    {ok:true,version:$version,current:$current,changes:([split("\n")[]|select(length>0)|split("\t")|{action:.[0],group:.[1]}]|unique)}'
}

backup_list() {
  [ ! -L "$BACKUPS" ] || die "Invalid backup directory"
  for dir in "$BACKUPS"/kc-* "$BACKUPS"/manual-*; do
    [ ! -L "$dir" ] && [ -d "$dir/app" ] && [ ! -L "$dir/app" ] && [ -f "$dir/SHA256SUMS" ] || continue
    id=${dir##*/}
    backup_id "$id" || continue
    ver=''
    if [ ! -L "$dir/app/VERSION" ] && [ -f "$dir/app/VERSION" ]; then
      IFS= read -r ver < "$dir/app/VERSION" || :
      valid_version "$ver" || ver=''
    fi
    size=$(du -sk "$dir" | awk 'NR==1 {printf "%.0f", $1*1024}')
    printf '%s\t%s\t%s\n' "$id" "$ver" "$size"
  done | jq -Rsc '[split("\n")[]|select(length>0)|split("\t")|{id:.[0],version:.[1],bytes:(.[2]|tonumber),stamp:(.[0]|split("-")[1])}]|sort_by(.stamp)|reverse'
}

manage_backup() {
  command=$1
  begin
  case "$1" in
    --backup-list) backup_list ;;
    --backup-create)
      [ -d "$APP" ] || die 'No installed application'
      mkdir "$RUN/action.lock" || die busy
      action_lock=yes
      exec 7>"$RUN/owner.lock"
      flock -n 7 || die busy
      snapshot >/dev/null
      backup_list ;;
    --backup-check)
      select_backup "$2"
      preview_backup ;;
    --backup-keep)
      select_backup "$2"
      case "$2" in kc-*) ;; *) die 'Expected automatic snapshot' ;; esac
      verify_backup
      pinned="$BACKUPS/manual-${2#kc-}"
      [ ! -e "$pinned" ] && [ ! -L "$pinned" ] || die 'Copy already exists'
      mv "$selected" "$pinned"
      backup_list ;;
    --backup-delete)
      select_backup "$2"
      mv "$selected" "$work/removed"
      backup_list ;;
    --backup-export|--backup-full)
      select_backup "$2"
      verify_backup
      if [ "$1" = --backup-full ]; then
        tar -czf "$work/export" -C "$selected" .
      else
        [ -d "$selected/app" ] || die 'No application in backup'
        tar -czf "$work/export" -C "$selected" app
      fi
      printf 'Status: 200 OK\r\nContent-Type: application/gzip\r\nContent-Disposition: attachment; filename="%s.tar.gz"\r\nCache-Control: no-store\r\n\r\n' "$2"
      cat "$work/export" ;;
  esac
}

restore_panel_settings() {
  for path in $settings_paths; do
    if [ -e "/opt/$path" ]; then
      mkdir -p "$work/pre-restore/${path%/*}"
      mv "/opt/$path" "$work/pre-restore/$path"
    fi
    if [ -e "$selected/$path" ]; then
      mkdir -p "/opt/${path%/*}"
      cp -a "$selected/$path" "/opt/$path"
    fi
  done
  # Preserve unrelated jobs, including any added after the snapshot.
  marker='/\/opt\/share\/keenetic-monitor\/(collector[.]sh|availability[.]sh|telegram[.]sh|install[.]sh) .*# (keenetic-control-(metrics|availability|release-check)|kc-telegram-(hourly|delivery))$/'
  awk "!$marker" "$backup/cron" > "$work/merged-cron"
  awk "$marker" "$selected/cron" >> "$work/merged-cron"
  crontab "$work/merged-cron"
  crontab -l > "$work/restored"
  cmp -s "$work/restored" "$work/merged-cron"
  read_config
  saved_mode=$mode; saved_repo=$repo
  rm -f "$RUN"/access-pair-*.json "$RUN/integrations" "$CATALOG"
}

rollback() {
  if [ "$new_active" = yes ] || [ -d "$work/old" ]; then
    "$INIT" stop >/dev/null 2>&1 || :
    if [ -d "$APP" ]; then mv "$APP" "$work/failed" || return 1; fi
  fi
  if [ -d "$work/old" ]; then mv "$work/old" "$APP" || return 1; fi
  if [ ! -d "$APP" ] && [ -d "$backup/app" ]; then cp -a "$backup/app" "$APP" || return 1; fi
  if [ -f "$backup/init" ]; then cp -p "$backup/init" "$INIT" || return 1
  else rm -f "$INIT" || return 1; fi
  for path in $settings_paths; do
    if [ -d "/opt/$path" ]; then
      mkdir -p "$work/displaced/${path%/*}" || return 1
      mv "/opt/$path" "$work/displaced/$path" || return 1
    fi
    if [ -d "$backup/$path" ]; then
      mkdir -p "/opt/${path%/*}" && cp -a "$backup/$path" "/opt/$path" || return 1
    elif [ -f "$backup/$path" ]; then
      mkdir -p "/opt/${path%/*}" && cp -p "$backup/$path" "/opt/$path" || return 1
    elif [ -f "/opt/$path" ]; then rm -f "/opt/$path" || return 1; fi
  done
  if ! crontab -l > "$work/actual" 2>/dev/null || ! cmp -s "$work/actual" "$backup/cron"; then
    crontab "$backup/cron" || return 1
  fi
  if [ -s "$backup/cron" ]; then
    crontab -l > "$work/restored-cron" && cmp -s "$work/restored-cron" "$backup/cron" || return 1
  fi
  rm -f "$RUN/snapshot-v2.json"
  if [ "$was_running" = yes ]; then
    "$INIT" start >&2 && "$INIT" status >&2 || return 1
    restored=$(curl -qfsS --noproxy '*' --max-time 8 'http://127.0.0.1:4173/cgi-bin/api.sh?action=health' | jq -er .version) || return 1
    [ "$restored" = "$prior" ] || return 1
  fi
  return 0
}

cleanup() {
  result=$?
  trap - EXIT HUP INT TERM
  set +e
  if [ "$transaction" = yes ]; then
    result=1
    if rollback; then
      record_result rolledBack
    else
      record_result recoveryFailed
      printf 'Recovery required. Backup %s, working files %s\n' "$backup" "$work" >&2
      work=
    fi
  elif [ "$result" != 0 ] && [ "$upgrading" = yes ]; then record_result failed
  fi
  if [ -n "$snapshot_dir" ]; then rm -rf "$snapshot_dir"; fi
  if [ -n "$work" ]; then rm -rf "$work"; fi
  if [ "$action_lock" = yes ]; then rmdir "$RUN/action.lock" 2>/dev/null || true; fi
  rmdir "$LOCK" 2>/dev/null || true
  exit "$result"
}

begin() {
  [ "$(id -u)" = 0 ] || die 'Run as root on the Entware router.'
  mkdir -p "$STATE" "$RUN" /opt/share
  mkdir "$LOCK" 2>/dev/null || die 'Another release operation is running.'
  prior=; upgrading=no; snapshot_dir=; backup=; stage=release
  work=; transaction=no; new_active=no; was_running=no; action_lock=no
  trap cleanup EXIT
  trap 'exit 1' HUP INT TERM
  prior=$(installed_version)
  work=$(mktemp -d /opt/share/keenetic-monitor.work.XXXXXX)
}

# Older 2.0 panels predate version selection. Retain the updater, not the
# application itself. Abort before stopping the service if a boundary is missing.
splice_manager() {
  awk -v start="$2" -v end="$3" -v old="$4" '
    NR==FNR {
      if(index($0,start)==1) take=1
      if(take && index($0,end)==1) {take=0; ready=1}
      if(take) fragment=fragment $0 "\n"
      next
    }
    !done && !skip && index($0,old)==1 {skip=1}
    skip && index($0,end)==1 {printf "%s",fragment; skip=0; done=1}
    !skip {print}
    END {if(!ready || !done || skip || !length(fragment))exit 1}
  ' "$APP/$1" "$work/new/$1" > "$work/merged" || die "Unsupported legacy file: $1"
  mv "$work/merged" "$work/new/$1"
}

legacy_manager() {
  case "$next_version" in 2.0.[012456]) ;; *) return 0 ;; esac
  [ -f "$APP/install.sh" ] && grep -q '^legacy_manager()' "$APP/install.sh" || return 0
  cp "$APP/install.sh" "$work/new/install.sh"
  api_start='if [ "$action" = owner-apply'
  owner_start='[ ! -L "$bot" ]'
  if grep -q '^if .* = release-install ' "$work/new/www/cgi-bin/api.sh"; then
    api_start='if [ "$action" = release-install'
    owner_start='if [ "$1" = release-install'
  fi
  splice_manager www/cgi-bin/api.sh '# Release actions' 'if [ "$action" = owner-apply' "$api_start"
  splice_manager owner.sh '# Release actions' '[ ! -L "$bot" ]' "$owner_start"
  js=www/app.js
  if grep -q '^let panelInstalling' "$work/new/$js"; then
    splice_manager "$js" 'let panelInstalling' 'let nextQuick' 'let panelInstalling'
    splice_manager "$js" '// Release listeners' "\$('#routerAddress')" "\$('#panelVersion')"
  else
    splice_manager "$js" 'let panelInstalling' 'let nextQuick' 'function panelReleaseMarkup'
    splice_manager "$js" '// Release listeners' "\$('#routerAddress')" "\$('#routerAddress')"
    sed '/<section id="panelRelease">/d; /value="update">Установить обновление панели/d' "$work/new/$js" > "$work/merged"
    mv "$work/merged" "$work/new/$js"
    splice_manager www/index.html '        <div><button id="panelVersion"' '        <div class="heading-meta"' '        <div><div class="eyebrow"'
    splice_manager www/index.html '  <dialog id="releaseDialog"' '  <div id="toast"' '  <div id="toast"'
  fi
  sed -i '/^#panelVersion {/,$d' "$work/new/www/styles.css"
  sed -n '/^#panelVersion {/,$p' "$APP/www/styles.css" >> "$work/new/www/styles.css"
  sed "s/?v=$next_version/?v=$next_version-manager/g" "$work/new/www/index.html" > "$work/merged"
  mv "$work/merged" "$work/new/www/index.html"
}
prepare_bundle() {
  mkdir -p "$work/new/www/cgi-bin" "$work/new/init.d"
  tar -tzf "$1" > "$work/members" || die 'Invalid release archive.'
  printf '%s\n' $FILES | sort > "$work/expected"
  sort "$work/members" > "$work/sorted"
  cmp -s "$work/sorted" "$work/expected" || die 'Unexpected contents of release archive.'
  # Extract each known file to a new regular file. Archive metadata never sets paths or permissions.
  for member in $FILES; do
    tar -xOzf "$1" "$member" > "$work/new/$member" || die "Cannot extract $member"
    [ -s "$work/new/$member" ] || die "Empty release file: $member"
  done
  next_version=$(cat "$work/new/VERSION")
  case "$command" in
    --scheduled|--update|--switch|--repo)
      if grep -q 'name="kc-preview"' "$work/new/www/index.html"; then
        die 'Preview builds cannot be installed from the stable channel.'
      fi ;;
  esac
  valid_version "$next_version" || die 'Invalid VERSION in archive.'
  [ -z "$requested" ] || [ "$requested" = "$next_version" ] || die 'Version and release tag disagree.'
  if ! grep -q "^legacy_manager()" "$work/new/install.sh"; then legacy_manager; fi
  if [ -x /opt/bin/bash ]; then /opt/bin/bash -n "$work/new/z2r-maintenance.sh" || die "Z2R script syntax error"; fi
  for file in install.sh owner.sh discover.sh collector.sh availability.sh telegram.sh init.d/S82keenetic-monitor www/cgi-bin/api.sh; do
    sh -n "$work/new/$file" || die "Syntax check failed: $file"
    chmod 755 "$work/new/$file"
  done
  chmod 755 "$work/new" "$work/new/www" "$work/new/www/cgi-bin" "$work/new/init.d"
  chmod 644 "$work/new/www/index.html" "$work/new/www/app.js" "$work/new/www/styles.css"
  printf '%s\n' "$lan_ip" > "$work/new/LAN_IP"
  if [ "$remote_host_arg_set" = yes ]; then
    remote_host=$remote_host_arg
  elif [ -r "$APP/REMOTE_HOST" ]; then
    IFS= read -r remote_host < "$APP/REMOTE_HOST"
  else
    remote_host=
  fi
  remote_host=$(printf '%s' "$remote_host" | tr '[:upper:]' '[:lower:]')
  if [ -n "$remote_host" ]; then
    valid_remote_host "$remote_host" || die 'Invalid remote host; use a DNS name without scheme or port.'
    printf '%s\n' "$remote_host" > "$work/new/REMOTE_HOST"
    chmod 600 "$work/new/REMOTE_HOST"
  fi
}

activate() {
  mkdir "$RUN/action.lock" 2>/dev/null || die 'Wait for the current maintenance action to finish.'
  action_lock=yes
  mkdir -p /opt/etc/init.d
  exec 7>"$RUN/owner.lock"
  flock -n 7 || die 'Owner settings are being changed.'
  stage=backup
  snapshot
  stage=activate
  exec 7>&-
  if [ -x "$INIT" ] && "$INIT" status >/dev/null 2>&1; then was_running=yes; fi
  transaction=yes
  if [ "$was_running" = yes ]; then "$INIT" stop; fi
  if [ "$command" = --backup-restore ]; then restore_panel_settings; fi
  if [ -d "$APP" ]; then mv "$APP" "$work/old"; fi
  new_active=yes
  mv "$work/new" "$APP"
  cp -p "$APP/init.d/S82keenetic-monitor" "$INIT"
  rm -f "$RUN/snapshot-v2.json"
  "$INIT" start
  stage=health
  base_url="http://$lan_ip:4173"
  live=$(curl -fsS --noproxy '*' --max-time 6 "$base_url/cgi-bin/api.sh?action=health" |
    jq -er '.version') || die 'Health check failed. Restoring previous files.'
  [ "$live" = "$next_version" ] || die 'The live version differs. Restoring previous files.'
  curl -fsS --noproxy '*' --max-time 6 "$base_url/" -o "$work/health.html" &&
    grep -q 'id="viewContent"' "$work/health.html" ||
    die 'Dashboard HTML check failed. Restoring previous files.'
  curl -fsS --noproxy '*' --max-time 6 'http://127.0.0.1:4173/' -o "$work/loopback.html" &&
    grep -q 'id="viewContent"' "$work/loopback.html" ||
    die 'Loopback listener check failed. Restoring previous files.'
  if [ -n "$remote_host" ]; then
    remote_health=$(curl -fsS --noproxy '*' --max-time 6 -H "Host: $remote_host" \
      'http://127.0.0.1:4173/cgi-bin/api.sh?action=health' | jq -er '.version') ||
      die 'KeenDNS host check failed. Restoring previous files.'
    [ "$remote_health" = "$next_version" ] || die 'KeenDNS host returned a different version. Restoring previous files.'
    remote_post_status=$(curl -sS --noproxy '*' --max-time 6 -o "$work/remote-origin.json" -w '%{http_code}' \
      -X POST -H "Host: $remote_host" -H "Origin: https://$remote_host" \
      -H 'Content-Type: application/json' --data '{"action":"keenetic-access-probe"}' \
      'http://127.0.0.1:4173/cgi-bin/api.sh') || die 'KeenDNS Origin check request failed. Restoring previous files.'
    [ "$remote_post_status" = 200 ] && jq -e '.ok == true and .action == "keenetic-access-probe"' "$work/remote-origin.json" >/dev/null ||
      die "KeenDNS HTTPS Origin check failed (HTTP $remote_post_status). Restoring previous files."
    proxy_post_status=$(curl -sS --noproxy '*' --max-time 6 -o "$work/proxy-origin.json" -w '%{http_code}' \
      -X POST -H 'Host: 127.0.0.1' -H 'Content-Type: application/json' \
      --data '{"action":"keenetic-access-probe"}' 'http://127.0.0.1:4173/cgi-bin/api.sh') ||
      die 'KeenDNS rewritten Host check request failed. Restoring previous files.'
    [ "$proxy_post_status" = 200 ] && jq -e '.ok == true and .action == "keenetic-access-probe"' "$work/proxy-origin.json" >/dev/null ||
      die "KeenDNS rewritten Host check failed (HTTP $proxy_post_status). Restoring previous files."
    proxy_bad_type_status=$(curl -sS --noproxy '*' --max-time 6 -o "$work/proxy-bad-type.json" -w '%{http_code}' \
      -X POST -H 'Host: 127.0.0.1' -H 'Content-Type: text/plain' \
      --data '{"action":"keenetic-access-probe"}' 'http://127.0.0.1:4173/cgi-bin/api.sh') ||
      die 'KeenDNS content-type rejection check failed. Restoring previous files.'
    [ "$proxy_bad_type_status" = 415 ] || die 'KeenDNS accepted a non-JSON POST. Restoring previous files.'
    remote_bad_origin_status=$(curl -sS --noproxy '*' --max-time 6 -o "$work/remote-bad-origin.json" -w '%{http_code}' \
      -X POST -H "Host: $remote_host" -H 'Origin: https://invalid.example' \
      -H 'Content-Type: application/json' --data '{"action":"keenetic-access-probe"}' \
      'http://127.0.0.1:4173/cgi-bin/api.sh') || die 'KeenDNS rejection check request failed. Restoring previous files.'
    [ "$remote_bad_origin_status" = 403 ] || die 'KeenDNS accepted an untrusted Origin. Restoring previous files.'
  fi
  for asset in app.js styles.css; do
    curl -fsS --noproxy '*' --max-time 6 --head "$base_url/$asset" >/dev/null ||
      die "Static asset check failed: $asset. Restoring previous files."
  done
  stage=snapshot
  curl -fsS --noproxy '*' --max-time 12 "$base_url/cgi-bin/api.sh?action=snapshot&fresh=1" |
    jq -e --arg version "$next_version" '
      .connected == true and
      (if ($version|split(".")[0]|tonumber)>=3 then
        (.schema|type)=="number" and .schema>=3 and (.now|type)=="number" and (.model|type)=="string" and
        ([.logs,.packages,.services,.upgrades,.processes,.listeners,.indices,.feeds]|all(type=="array"))
      else true end) and (.services | type=="array" and any(.[]; .id=="monitor" and .status=="up"))' >/dev/null ||
    die 'Snapshot check failed. Restoring previous files.'
  "$INIT" status || die 'Service check failed.'
  if [ "$auto" = yes ]; then pidof crond >/dev/null || die 'crond stopped.'; fi
  stage=schedule
  if [ "$saved_mode" = apply ] && opkg compare-versions "$next_version" '<<' "$prior"; then
    configure "$saved_repo" check
  elif [ "$auto" = yes ] || [ ! -s "$CONFIG" ]; then
    configure "${saved_repo:-${repo:-Jhonny-2005/KeeneticControl}}" "${saved_mode:-check}"
  fi
  requested=$next_version
  stage=complete
  record_result installed
  transaction=no
  # Reserve a slot for this transaction even if the router clock moved backwards.
  count=1
  # Never split directory names on whitespace or expand them a second time.
  for dir in "$BACKUPS"/kc-[0-9]*; do
    [ -d "$dir" ] && [ ! -L "$dir" ] || continue
    case "${dir##*/}" in *[!0-9kc-]*) continue ;; esac
    printf '%s\n' "$dir"
  done | sort -r | while IFS= read -r dir; do
    [ -f "$dir/SHA256SUMS" ] && [ ! -L "$dir" ] || continue
    [ "$dir" != "$backup" ] || continue
    backup_id "${dir##*/}" || continue
    count=$((count+1))
    if [ "$count" -gt 3 ]; then rm -rf "$dir" || :; fi
  done
  printf 'Keenetic Control %s: http://%s:4173/\n' "$next_version" "$lan_ip"
}

configure() {
  valid_repo "$1" || die 'Expected OWNER/REPO.'
  case "$2" in off|check|apply) ;; *) die 'Expected off, check or apply.' ;; esac
  [ -x "$APP/install.sh" ] || die 'Install Keenetic Control first.'
  command -v crontab >/dev/null 2>&1 || die 'Entware crontab is required.'
  if ! crontab -l > "$work/crontab" 2> "$work/cron-error"; then
    grep -Eqi 'no crontab|no such file' "$work/cron-error" || die 'Could not read root crontab.'
  fi
  awk -v marker="$MARKER" '!(length($0)>=length(marker) && substr($0,length($0)-length(marker)+1)==marker)' "$work/crontab" > "$work/cron"
  if [ "$2" != off ]; then
    printf '24 4 * * * /opt/share/keenetic-monitor/install.sh --scheduled > /tmp/keenetic-monitor-release.log 2>&1 %s\n' "$MARKER" >> "$work/cron"
  fi
  if [ "$fresh" = yes ] && ! grep -q ' # keenetic-control-availability$' "$work/cron"; then
    echo '*/5 * * * * /opt/share/keenetic-monitor/availability.sh # keenetic-control-availability' >> "$work/cron"
  fi
  printf '%s %s\n' "$1" "$2" > "$work/new-config"
  if ! cmp -s "$work/crontab" "$work/cron"; then
    if ! crontab "$work/cron" || ! crontab -l > "$work/verified" || ! cmp -s "$work/verified" "$work/cron"; then
      crontab "$work/crontab" || echo 'Cannot restore original schedule.' >&2
      die 'Schedule verification failed.'
    fi
  fi
  if ! cmp -s "$work/new-config" "$CONFIG" && ! mv -f "$work/new-config" "$CONFIG"; then
    crontab "$work/crontab" || echo 'Cannot restore original schedule.' >&2
    die 'Saving release configuration failed.'
  fi
  printf 'Repository: %s. Automatic updates mode: %s.\n' "$1" "$2"
}

uninstall() {
  [ -f "$APP/VERSION" ] && [ -f "$APP/www/cgi-bin/api.sh" ] && [ ! -L "$APP" ] || die 'Unknown installation directory.'
  begin
  mkdir "$RUN/action.lock" || die 'Panel maintenance is running.'
  action_lock=yes
  if [ -f /opt/var/spool/cron/crontabs/root ]; then
    crontab -l > "$work/cron.old" || die 'Cannot read crontab'
    awk '
      /\/opt\/share\/keenetic-monitor\/(collector[.]sh|availability[.]sh|telegram[.]sh|install[.]sh) .*# (keenetic-control-(metrics|availability|release-check)|kc-telegram-(hourly|delivery))$/ {next}
      /; \/opt\/share\/keenetic-monitor\/availability.sh --cron-result (xkeen|zapret2) / {
         sub(/read km_start km_idle < \/proc\/uptime; /,"");sub(/; km_rc=[$][?]; \/opt\/share\/keenetic-monitor\/availability.sh --cron-result .*/,"")
      }
      {print}' "$work/cron.old" > "$work/cron.new"
    if ! cmp -s "$work/cron.old" "$work/cron.new"; then crontab "$work/cron.new"; fi
  fi
  "$INIT" stop || die 'Could not stop the panel'
  rm -f "$INIT"
  mv "$APP" "$work/removed"
  rm -f "$RUN/owner-code" "$RUN/integrations" "$RUN/snapshot-v2.json"
  echo 'Removed Keenetic Control. Kept private settings, data, backups and Entware dependencies.'
}

install_dependencies() {
  for cmd in opkg ndmc ip pidof; do
    command -v "$cmd" >/dev/null || die "Required router command missing: $cmd"
  done
  [ -x /opt/etc/init.d/rc.unslung ] || die 'Entware rc.unslung is missing.'
  [ -x /opt/bin/busybox ] || die 'Entware BusyBox is missing.'
  for applet in bin/crontab sbin/crond bin/awk bin/sha256sum bin/base64; do
    if [ ! -x "/opt/$applet" ]; then
      /opt/bin/busybox --list | grep -qx "${applet##*/}" || die "BusyBox lacks $applet"
      ln -s /opt/bin/busybox "/opt/$applet" || die "Cannot provide /opt/$applet"
    fi
  done
  required=; extra=
  for pkg in curl jq flock tar ca-bundle findutils drill knot-dig coreutils-nohup bash; do
    case "$pkg" in
      ca-bundle) [ ! -s /opt/etc/ssl/certs/ca-certificates.crt ] || continue ;;
      findutils) [ ! -x /opt/libexec/find-gnu ] || continue ;;
      knot-dig) [ ! -x /opt/bin/kdig ] || continue ;;
      coreutils-nohup) [ ! -x /opt/bin/nohup ] || continue ;;
      *) [ ! -x "/opt/bin/$pkg" ] || continue ;;
    esac
    case "$pkg" in
      drill|knot-dig|coreutils-nohup|bash|findutils) extra="$extra $pkg" ;;
      *) required="$required $pkg" ;;
    esac
  done
  if [ ! -x /opt/sbin/uhttpd ]; then
    [ ! -e /opt/etc/init.d/S80uhttpd ] || die 'Existing S80uhttpd without executable. Repair Entware first.'
    required="$required uhttpd_kn"
  fi
  if [ -n "$required$extra" ]; then
    echo 'Refreshing Entware package lists...'
    (umask 022; opkg update) || echo 'Warning: some feeds unavailable. Trying local package indexes.' >&2
    if [ -n "$required" ]; then
      echo "Installing required packages:$required"
      result=0
      (umask 022; opkg install $required) || result=$?
      case " $required " in
        *' uhttpd_kn '*) if [ -f /opt/etc/init.d/S80uhttpd ]; then chmod a-x /opt/etc/init.d/S80uhttpd; fi ;;
      esac
      [ "$result" = 0 ] || die "Cannot install:$required. Check Entware feeds, including keendev for uhttpd_kn."
    fi
    for pkg in $extra; do
      (umask 022; opkg install "$pkg") || echo "Optional package unavailable: $pkg" >&2
    done
  fi
  for required_tool in sbin/uhttpd bin/jq bin/curl bin/flock bin/tar; do
    [ -x "/opt/$required_tool" ] || die "Missing /opt/$required_tool after dependency installation."
  done
  [ -s /opt/etc/ssl/certs/ca-certificates.crt ] || die 'Missing Entware CA bundle after dependency installation.'
  (umask 022; mkdir -p /opt/var/spool/cron/crontabs)
  cron_init=
  for script in /opt/etc/init.d/S[0-9][0-9]cron /opt/etc/init.d/S[0-9][0-9]crond; do
    if [ -x "$script" ]; then cron_init=$script; break; fi
  done
  if ! pidof crond >/dev/null; then
    if [ -n "$cron_init" ]; then (umask 022; "$cron_init" start)
    else (umask 022; /opt/sbin/crond -L /dev/null); fi
    sleep 1
  fi
  pidof crond >/dev/null || die 'Entware crond failed to start.'
  if [ -z "$cron_init" ]; then touch "$STATE/start-crond"; else rm -f "$STATE/start-crond"; fi
  echo 'Entware dependencies and crond checked.'
}

# Parse the complete entry point before modifying the router when streamed via curl.
main() {
  if [ "$#" -eq 0 ]; then set -- --auto; fi
  auto=no
  fresh=no
  if [ "${1:-}" = --auto ]; then
    [ "$#" = 1 ] || die 'Use --auto without additional arguments.'
    auto=yes
    [ -f "$APP/VERSION" ] || fresh=yes
    set -- --repo Jhonny-2005/KeeneticControl
  fi

  case "$1" in
    --backup-list|--backup-create|--backup-keep|--backup-check|--backup-delete|--backup-export|--backup-full) manage_backup "$@"; exit ;;
    --uninstall) uninstall; exit ;;
    --authorize)
      # Older settings forms still call this command after a downgrade.
      case "$(installed_version)" in 2.0.[01245]) exec "$APP/owner.sh" authorize ;; *) die 'Use the web interface.' ;; esac ;;
    --telegram) exec "$APP/owner.sh" telegram ;;
    --detect) "$APP/discover.sh" --force; cat "$RUN/integrations"; exit ;;
    --help|-h) usage; exit 0 ;;
    --status) command=--status; read_config; status_json; exit ;;
  esac
  command=$1
  shift
  archive=; requested=; source_repo=; ip_arg=; remote_host_arg=; remote_host_arg_set=no
  case "$command" in
    --configure)
      [ "$#" -eq 2 ] || die 'Use --configure OWNER/REPO off|check|apply.'
      begin
      configure "$1" "$2"
      exit ;;
    --archive|--repo)
      [ "$#" -gt 0 ] || die 'Expected archive path or OWNER/REPO.'
      if [ "$command" = --archive ]; then archive=$1; else source_repo=$1; fi
      shift
      while [ "$#" -gt 0 ]; do
        [ "$#" -ge 2 ] || die "Missing value: $1"
        case "$1" in
          --version) requested=$2 ;;
          --lan-ip) ip_arg=$2 ;;
          --remote-host) remote_host_arg=$2; remote_host_arg_set=yes ;;
          *) die "Unknown option: $1" ;;
        esac
        shift 2
      done ;;
    --backup-restore) [ "$#" = 1 ] || die 'Expected backup id'; backup_key=$1 ;;
    --switch) [ "$#" = 1 ] || die 'Expected a version'; requested=$1 ;;
    --versions|--check|--update|--scheduled) [ "$#" -eq 0 ] || die 'Unexpected arguments.' ;;
    *) usage; exit 1 ;;
  esac

  read_config
  saved_repo=$repo; saved_mode=
  if [ -s "$CONFIG" ]; then saved_mode=$mode; fi
  if [ "$command" = --scheduled ] && [ "$mode" = off ]; then exit 0; fi
  if [ "$auto" = yes ] && [ -n "$saved_repo" ]; then source_repo=$saved_repo; fi
  if [ "$command" = --repo ]; then
    valid_repo "$source_repo" || die 'Expected OWNER/REPO.'
    repo=$source_repo
  fi
  [ -z "$requested" ] || valid_version "$requested" || die 'Expected version X.Y.Z.'
  if [ "$command" != --archive ] && [ "$command" != --backup-restore ] && [ -z "$repo" ]; then die 'Configure a public GitHub repository first.'; fi

  if [ "$command" = --check ] && [ -s "$STATUS" ]; then
    stamp=$(jq -r --arg repo "$repo" 'select(.repo==$repo and has("notes")) | .checkedAt' "$STATUS" 2>/dev/null || true)
    case "$stamp" in ''|*[!0-9]*) ;; *)
      now=$(date +%s)
      if [ "$now" -ge "$stamp" ] && [ "$((now-stamp))" -lt 300 ]; then status_json; exit 0; fi ;;
    esac
  fi

  begin
  if [ -n "$saved_mode" ]; then
    read -r active_repo active_mode < "$CONFIG"
    [ "$active_repo" = "$saved_repo" ] && [ "$active_mode" = "$saved_mode" ] || die 'Settings changed. Retry.'
  fi
  case "$command" in
    --backup-restore)
      upgrading=yes
      stage=integrity
      select_backup "$backup_key"
      verify_backup
      stage=compatibility
      check_restore || die 'Backup incomplete or incompatible with this router'
      ip_arg=$lan_ip
      remote_host_arg_set=yes
      if [ -s "$selected/app/REMOTE_HOST" ]; then remote_host_arg=$(cat "$selected/app/REMOTE_HOST"); fi
      archive=$work/restore.tar.gz
      tar -czf "$archive" -C "$selected/app" $FILES ;;
    --versions) release_list; exit ;;
    --switch)
      upgrading=yes
      [ "${KC_EXPECTED_RELEASE:-}" = "$repo@$requested" ] && [ "$requested" != "$prior" ] || die 'Invalid selection'
      https --max-filesize 262144 "https://api.github.com/repos/$repo/releases/tags/v$requested" -o "$work/selected"
      jq -e --arg tag "v$requested" --arg name "$BUNDLE" '
        .tag_name==$tag and .draft==false and .prerelease==false and
        any(.assets[]?; .name==$name) and any(.assets[]?; .name=="SHA256SUMS")' "$work/selected" >/dev/null || die 'Unavailable release'
      stage=download
      download_bundle "$requested" || die 'Release checksum or download failed'
      archive=$work/$BUNDLE ;;
    --update|--repo|--archive) upgrading=yes ;;
  esac
  if [ "$auto" = yes ]; then install_dependencies; fi
  case "$command" in
    --check|--update|--scheduled|--repo)
      if [ -z "$requested" ]; then
        if ! requested=$(latest_release); then
          save_status "" 'GitHub did not return a published release with the required assets.'
          if [ "$command" = --check ]; then status_json; exit 0; fi
          die 'Cannot determine the latest published release.'
        fi
        save_status "$requested" ""
      fi
      if [ "$command" = --check ]; then status_json; exit 0; fi
      if [ "$command" = --scheduled ] && [ "$mode" = check ]; then
        printf 'Checked release %s at %s\n' "$requested" "$(date)"
        exit 0
      fi
      if [ "$command" = --scheduled ] || [ "$command" = --update ]; then
        if [ -n "${KC_EXPECTED_RELEASE:-}" ] && [ "$KC_EXPECTED_RELEASE" != "$repo@$requested" ]; then
          die 'Release changed. Review the new release before confirming.'
        fi
        current=$(installed_version)
        if ! is_upgrade "$current" "$requested"; then
          printf 'Installed %s; current release %s.\n' "$current" "$requested"
          exit 0
        fi
      fi
      upgrading=yes
      stage=download
      if ! download_bundle "$requested"; then
        save_status "$requested" 'Release asset download or SHA-256 verification failed.'
        die 'Release download or SHA-256 verification failed.'
      fi
      archive=$work/$BUNDLE ;;
  esac

  for tool in curl tar sha256sum opkg ndmc netstat flock crontab; do
    command -v "$tool" >/dev/null 2>&1 || die "Missing required command: $tool"
  done
  for tool in /opt/sbin/uhttpd /opt/bin/jq /opt/bin/awk; do
    [ -x "$tool" ] || die "Missing required executable: $tool"
  done
  [ -s "$archive" ] && [ -r "$archive" ] || die 'Local release archive not found.'
  lan_ip=$ip_arg
  if [ -z "$lan_ip" ] && [ -r "$APP/LAN_IP" ]; then read -r lan_ip < "$APP/LAN_IP"; fi
  if [ -z "$lan_ip" ]; then lan_ip=$(ip -4 addr show br0 2>/dev/null | awk '$1=="inet" {sub(/\/.*/,"",$2);print $2;exit}'); fi
  [ -n "$lan_ip" ] || die 'LAN IPv4 not detected. Specify --lan-ip IPv4.'
  valid_ip "$lan_ip" || die 'Expected LAN IPv4 address.'
  if [ "$remote_host_arg_set" = yes ] && [ -n "$remote_host_arg" ]; then
    remote_host_arg=$(printf '%s' "$remote_host_arg" | tr '[:upper:]' '[:lower:]')
    valid_remote_host "$remote_host_arg" || die 'Invalid remote host; use a DNS name without scheme or port.'
  fi
  stage=bundle
  prepare_bundle "$archive"
  activate
}

main "$@"
