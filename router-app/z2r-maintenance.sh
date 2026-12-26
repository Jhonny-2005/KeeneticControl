#!/opt/bin/bash
# Called only by the origin-checked POST handler, under its action lock.
umask 077
export PATH=/opt/bin:/opt/sbin:/usr/sbin:/usr/bin:/sbin:/bin
op=$1
expected=$2
root=/opt/zapret2
app=/opt/zator
init=/opt/etc/init.d/S90-zapret2
store=/opt/var/keenetic-monitor/z2r
exec 3>&1
exec >/dev/null 2>&1
die() { printf '%s\n' "$1" >&3; exit 1; }
[[ -f $app/webui/cgi-bin/_lib.sh && -f $root/config && -f $root/config.default ]] || die 'Не найдены компоненты Z2R.'
[[ ! -L $root && ! -L $app && ! -L $root/config && ! -L $root/config.default && ! -L /opt/zator_backup && ! -L $store ]] || die 'Недопустимый путь Z2R.'
work=$(mktemp -d /tmp/kc-z2r.XXXXXX) || die 'Нет временной папки.'
rollback=0
replace_file() {
  local tmp
  tmp=$(mktemp "$2.kc.XXXXXX") || return 1
  cp -p "$1" "$tmp" && mv -f "$tmp" "$2" || { rm -f "$tmp"; return 1; }
}
healthy() {
  sleep 3
  pidof nfqws2 >/dev/null && sleep 2 && pidof nfqws2 >/dev/null
}
cleanup() {
  if [[ $rollback == 1 ]]; then
    replace_file "$work/old" "$root/config" && replace_file "$work/lua" "$app/lua/client-scope-config.lua" &&
      "$init" restart </dev/null 3>&- && healthy && printf 'Прежний конфиг восстановлен.\n' >&3 ||
      printf 'Проверьте службу вручную, автоматический откат не подтверждён.\n' >&3
  fi
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP TERM INT
load_libs() {
  ZATOR_ROOT=$app
  ZAPRET2_ROOT=$root
  ORCH_DIR=$app/extra_strats/cache/orchestra
  hardware=keenetic
  ZAPRET2_INIT=$init
  Z2R_BACKUP_DIR=/opt/zator_backup
  local lib
  for lib in config orchestra_state strategies actions custom_strategies custom_blobs; do
    . "$app/z2r_lib/$lib.sh" || return 1
  done
}
change_user() {
  local user
  user=$(sed -n 's/^WS_USER=//p' "$work/old" | head -1)
  [[ $user =~ ^[a-zA-Z0-9_-]+$ ]] || return 1
  sed -i "s/^#\?WS_USER=.*/WS_USER=$user/" "$ZAPRET2_ROOT/config.default"
}
stage_config() (
  mkdir "$work/zapret2" || exit 1
  cp -a "$app" "$work/zator" || exit 1
  cp -p "$work/old" "$work/zapret2/config" && cp -p "$work/reference" "$work/zapret2/config.default" || exit 1
  app=$work/zator
  root=$work/zapret2
  load_libs || exit 1
  config_update_pending && [[ $(config_default_last_modified) == "$target" ]] || exit 1
  change_user || exit 1
  config_apply_from_default preserve_wssize || exit 1
  menu_action_backup_restore_smart "$work/old" "$root/config" || exit 1
  client_scope_lua_config_sync "$root/config" || exit 1
  bash -n "$root/config" && sh -n "$root/config" || exit 1
  [[ $(config_last_modified "$root/config") == "$target" ]] || exit 1
  for key in WS_USER NFQWS2_PORTS_TCP NFQWS2_PORTS_UDP; do
    [[ $(config_get_var "$work/old" "$key") == "$(config_get_var "$root/config" "$key")" ]] || exit 1
  done
  if grep -Fq "$work/" "$root/config" "$app/lua/client-scope-config.lua"; then exit 1; fi
  [[ -s $app/lua/client-scope-config.lua ]]
)
cp -p "$root/config" "$work/old" || die 'Ошибка подготовки копии.'
case "$op" in
  config|preview)
    target=$expected
    (load_libs && config_update_pending && [[ $(config_default_last_modified) == "$expected" ]]) || die 'Дата шаблона изменилась или обновление больше не требуется.'
    cp -p "$root/config.default" "$work/reference" || die 'Не удалось скопировать шаблон.'
    cp -p "$app/lua/client-scope-config.lua" "$work/lua" || die 'Не удалось сохранить параметры клиентов.'
    stage_config || die 'Проверка переноса настроек не пройдена. Рабочий конфиг не изменён.'
    if [[ $op == preview ]]; then echo 'Перенос проверен на копии.' >&3; exit 0; fi ;;
  backup) ;;
  core|webui)
    [[ $expected =~ ^[0-9A-Za-z._+-]+$ && $expected != *..* ]] || die 'Некорректная версия.'
    grep -qx 'TRACKING="latest"' "$app/extra_strats/cache/deploy/version.env" || die 'Версия Zator закреплена.'
    variant=$op
    [[ $op == core && -e $app/webui/run-webui.sh ]] && variant=full
    base="https://github.com/AloofLibra/zator/releases/download/$expected"
    curl -qfsSL --proto '=https' --max-time 25 -o "$work/meta" "$base/latest.json" || die 'Нет манифеста указанного выпуска.'
    digest=$(jq -er --arg v "$variant" --arg t "$expected" 'select(.release==$t)|.assets[$v].sha256' "$work/meta")
    [[ $digest =~ ^[a-fA-F0-9]{64}$ ]] || die 'Нет контрольной суммы.'
    curl -qfsSL --proto '=https' --max-time 60 --max-filesize 12582912 -o "$work/release.tar.gz" "$base/zator-$variant.tar.gz" || die 'Не удалось загрузить архив.'
    printf '%s  %s\n' "$digest" "$work/release.tar.gz" | sha256sum -c - || die 'Контрольная сумма не совпала.' ;;
  *) die 'Неизвестная операция.' ;;
esac
load_libs || die 'Не удалось загрузить библиотеки Z2R.'
mkdir -p "$store" || die 'Нет каталога для копий.'
cmp -s "$root/config" "$work/old" || die 'Конфиг изменился во время проверки.'
archive=$(backup_create_core) || die 'Ошибка резервного копирования.'
[[ "$archive" =~ ^/opt/zator_backup/z2r_backup_[0-9]{8}_[0-9]{6}\.tar$ ]] &&
  tar -xOf "$archive" ./config > "$work/verify" && cmp -s "$work/verify" "$work/old" || die 'Архив не прошёл проверку.'
printf 'Копия Z2R: %s. ' "$archive" >&3
case "$op" in
  config)
    pidof nfqws2 >/dev/null && [[ -x $init ]] || die 'Служба остановлена. Изменения отменены.'
    cmp -s "$root/config" "$work/old" && cmp -s "$root/config.default" "$work/reference" && cmp -s "$app/lua/client-scope-config.lua" "$work/lua" || die 'Данные изменились.'
    rollback=1
    replace_file "$work/zator/lua/client-scope-config.lua" "$app/lua/client-scope-config.lua" &&
      replace_file "$work/zapret2/config" "$root/config" && "$init" restart </dev/null 3>&- && healthy ||
      die 'Не удалось запустить Zapret2 с новым конфигом.'
    rollback=0
    echo 'Конфиг применён, nfqws2 запущен.' >&3 ;;
  core|webui)
    tar -cf "$work/program.tar" -C /opt zator z2r.sh zapret2/config.default zapret2/config &&
      tar -tf "$work/program.tar" >/dev/null && mv -f "$work/program.tar" "$store/previous.tar" ||
      die 'Не удалось сохранить файлы приложения.'
    sh "$app/z2r_lib/deploy.sh" from-tar "$work/release.tar.gz" "$variant" latest </dev/null 3>&- ||
      die 'Ошибка штатной установки. Предыдущие файлы в /opt/var/keenetic-monitor/z2r/previous.tar.'
    key=ZATOR_SHA; field=zatorSha
    if [[ $op == webui ]]; then key=WEBUI_SHA; field=webuiSha; fi
    sha=$(jq -er --arg k "$field" '.[$k]' "$work/meta")
    [[ -n $sha ]] && grep -Fxq "$key=\"$sha\"" "$app/extra_strats/cache/deploy/version.env" &&
      cmp -s "$root/config" "$work/old" || die 'Проверьте результат установки и сохранённую копию.'
    echo 'Выпуск установлен. Применение нового конфига выполняется отдельно.' >&3 ;;
esac
