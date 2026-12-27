#!/bin/sh
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed -n '/^splice_manager() {/,/^prepare_bundle() {/p' install.sh | sed '$d' > "$tmp/helpers"
. "$tmp/helpers"
die(){ echo "$*" >&2; exit 1; }
APP=$tmp/app
mkdir -p "$APP/www/cgi-bin"
cp install.sh router-app/owner.sh "$APP"
cp router-app/www/*.* "$APP/www"
cp router-app/cgi-bin/api.sh "$APP/www/cgi-bin"
for next_version in 2.0.0 2.0.1 2.0.2 2.0.4 2.0.5 2.0.6; do
  git rev-parse --verify "refs/tags/v$next_version" >/dev/null 2>&1 || continue
  work=$tmp/$next_version
  mkdir -p "$work/new/www/cgi-bin"
  for f in owner.sh www/index.html www/app.js www/styles.css; do
    git show "v$next_version:router-app/$f" > "$work/new/$f"
  done
  git show "v$next_version:router-app/cgi-bin/api.sh" > "$work/new/www/cgi-bin/api.sh"
  legacy_manager
  sh -n "$work/new/owner.sh"
  sh -n "$work/new/www/cgi-bin/api.sh"
  node --check "$work/new/www/app.js"
  test "$(grep -c 'id="panelVersion"' "$work/new/www/index.html")" = 1
  grep -q release-switch "$work/new/owner.sh"
  grep -q release-versions "$work/new/www/cgi-bin/api.sh"
  grep -q 'function loadPanelVersions' "$work/new/www/app.js"
  echo "PASS previous version $next_version"
done
