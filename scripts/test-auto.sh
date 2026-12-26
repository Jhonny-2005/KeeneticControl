#!/bin/sh
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed -e "s|/opt/|$tmp/|g" -e '/^auto=no$/,$d' install.sh > "$tmp/functions"
cd "$tmp"
real_awk=$(command -v awk)
. ./functions
PATH="$tmp/bin:/opt/bin:/usr/bin:/bin"
work=$tmp
auto=yes
fresh=yes
mkdir -p bin sbin etc/init.d etc/ssl/certs libexec "$STATE" "$APP"
touch etc/init.d/rc.unslung bin/busybox bin/awk bin/sha256sum bin/base64 "$APP/install.sh"
chmod +x etc/init.d/rc.unslung bin/* "$APP/install.sh"
ln -sf "$real_awk" bin/awk
printf '#!/bin/sh\ntouch "%s/started"\n' "$tmp" > sbin/crond
printf '#!/bin/sh\ncase "$1" in -l) cat schedule;; *) cp "$1" schedule;; esac\n' > bin/crontab
chmod +x bin/crontab sbin/crond
ndmc() { :; }
ip() { :; }
pidof() { test -f started; }
opkg() {
  echo "$*" >> calls
  [ "$1" = install ] || return 0
  shift
  for p do
    case "$p" in
      ca-bundle) echo ca > etc/ssl/certs/ca-certificates.crt; continue ;;
      uhttpd_kn) touch etc/init.d/S80uhttpd; chmod +x etc/init.d/S80uhttpd; file=sbin/uhttpd ;;
      knot-dig) file=bin/kdig ;;
      coreutils-nohup) file=bin/nohup ;;
      findutils) file=libexec/find-gnu ;;
      *) file=bin/$p ;;
    esac
    touch "$file"; chmod +x "$file"
  done
}
install_dependencies
test -f started && test -f "$STATE/start-crond" || exit 1
test ! -x etc/init.d/S80uhttpd
grep -q uhttpd_kn calls
cp calls before
install_dependencies
cmp before calls
echo '5 8 * * * echo custom' > schedule
configure Example/Control check
fresh=no
configure Example/Control apply
test "$(wc -l < schedule)" -eq 3
grep -q 'echo custom' schedule
grep -q 'keenetic-control-availability' schedule
configure Example/Control off
test "$(wc -l < schedule)" -eq 2
echo 'PASS automatic dependencies, cron startup, repeat installation and schedule preservation'
