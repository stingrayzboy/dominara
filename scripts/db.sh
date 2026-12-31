#!/usr/bin/env bash
# The way into the databases. Their passwords are generated and nobody ever types them, so this is the supported door if you ever need in.
#   db.sh immich|nextcloud shell                   a database prompt (psql) inside the database container
#   db.sh immich|nextcloud dump [FILE]             a plain-SQL copy of the database (default: ~/homeserver/db-dumps/<name>-<time>.sql, readable only by you)
#   db.sh immich|nextcloud reset-password [--yes]  a new generated password, set in the database and credential files, then restart and health-check the app
#   options: --dry-run (show the plan only)
# It runs inside the container with podman exec, as the user that owns Podman: the same person who can already read the password files, so it opens nothing new.
# The password is never printed and never put on a command line. Never change a password by editing a file: that breaks the service (use reset-password).
set -uo pipefail
original_args=("$@")
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/event-log.sh"
case "${1:-}" in -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/,""); print; next} NR>1 {exit}' "$0"; exit 0 ;; esac
app="${1:-}"; act="${2:-}"; [ $# -lt 2 ] || shift 2 || true
yes=0; dry=0; out=""
for a in "$@"; do case "$a" in --yes) yes=1 ;; --dry-run) dry=1 ;; -*) echo "unknown option: $a (try --help)" >&2; exit 2 ;; *) out="$a" ;; esac; done
[ -n "$app" ] || { echo "db: which database? immich or nextcloud (db.sh --help)" >&2; exit 2; }
: "${HS_APPDATA:=$HOME/homeserver/appdata}"
case "$app" in
  immich)    ctr=immich-database;    dbuser=immich;    dbname=immich;    pgenv="$HS_APPDATA/immich/postgres.env";    appenv="$HS_APPDATA/immich/server.env";    appkey=DB_PASSWORD;       restart=immich-server ;;
  nextcloud) ctr=nextcloud-database; dbuser=nextcloud; dbname=nextcloud; pgenv="$HS_APPDATA/nextcloud/postgres.env"; appenv="$HS_APPDATA/nextcloud/server.env"; appkey=POSTGRES_PASSWORD; restart=nextcloud ;;
  *) echo "db: which database? immich or nextcloud (db.sh --help)" >&2; exit 2 ;;
esac
if [ "$act" = reset-password ] && [ "$dry" = 0 ] && [ "${HS_OP_LOCKED:-0}" != 1 ]; then
  . "$here/../lib/operation-lock.sh"
  if hs_op_lock_reexec "$0" "${original_args[@]}"; then exit 0; else exit $?; fi
fi
running() { podman ps --format '{{.Names}}' 2>/dev/null | grep -qx "$1"; }
running "$ctr" || { echo "The $app database is not running ($ctr). Start it first:  systemctl --user start $ctr" >&2; exit 1; }
# envval FILE KEY: a value from a flat env file, never echoed unless the caller prints it
envval() { sed -n "s/^$2=//p" "$1" 2>/dev/null | head -1; }

# Replace one flat env value using a credential supplied only on stdin. The
# temporary is private and atomically renamed over its destination.
write_env_value() {
  local file="$1" key="$2" password="$3"
  printf '%s\n' "$password" | python3 -c 'import os,sys,tempfile
path,key=sys.argv[1:]
value=sys.stdin.readline().rstrip("\n")
with open(path, "r", encoding="utf-8") as f: lines=f.readlines()
matches=[i for i,line in enumerate(lines) if line.startswith(key+"=")]
if len(matches) != 1: sys.exit(1)
lines[matches[0]]=key+"="+value+"\n"
fd,tmp=tempfile.mkstemp(prefix=".dominara-db-", dir=os.path.dirname(path))
try:
  os.fchmod(fd, 0o600)
  with os.fdopen(fd, "w", encoding="utf-8") as f: f.writelines(lines)
  os.replace(tmp,path)
finally:
  if os.path.exists(tmp): os.unlink(tmp)' "$file" "$key"
}

# Build a complete credential file beside its final staging path, then expose
# it atomically. A crash during cp or rewrite cannot leave a stale copy at the
# path that recovery treats as the intended credential.
stage_env_file() {
  local source="$1" staged="$2" key="$3" password="$4" copying="$2.copying"
  [ ! -L "$copying" ] || return 1
  rm -f "$copying" || return 1
  (umask 077; cp "$source" "$copying") || { rm -f "$copying"; return 1; }
  if ! write_env_value "$copying" "$key" "$password" || ! chmod 600 "$copying" || ! mv -f "$copying" "$staged"; then
    rm -f "$copying"; return 1
  fi
}

# Promote by an atomic same-directory rename while retaining the staged copy
# until the application passes health verification. That copy anchors retries
# if power is lost between the two credential files or during restart.
promote_env_file() {
  local staged="$1" destination="$2" copying="$2.rotation-promote"
  [ ! -L "$copying" ] || return 1
  rm -f "$copying" || return 1
  (umask 077; cp "$staged" "$copying") || { rm -f "$copying"; return 1; }
  if ! chmod 600 "$copying" || ! mv -f "$copying" "$destination"; then rm -f "$copying"; return 1; fi
}

db_password_works() {
  local role="$1" password="$2"
  PGPASSWORD="$password" podman exec -i -e PGPASSWORD "$ctr" sh -c "psql -h \"\$(hostname -i)\" -U '$role' -d '$dbname' -tAc 'select 1'" 2>/dev/null | grep -qx 1
}

write_rotation_state() {
  local phase="$1" tmp
  tmp="$(mktemp "$rotation_state.tmp.XXXXXX")" || return 1
  (umask 077; printf 'STATE=pending\nPHASE=%s\n' "$phase" > "$tmp") || { rm -f "$tmp"; return 1; }
  chmod 600 "$tmp" && mv -f "$tmp" "$rotation_state"
}

case "$act" in
  shell) exec podman exec -it "$ctr" psql -U "$dbuser" -d "$dbname" ;;
  dump)
    if [ -z "$out" ]; then d="$HOME/homeserver/db-dumps"; mkdir -p "$d"; chmod 700 "$d"; out="$d/$app-$(date +%Y%m%d-%H%M%S).sql"; fi
    ( umask 077; podman exec "$ctr" pg_dump -U "$dbuser" -d "$dbname" > "$out" ) || { rm -f "$out"; echo "The dump failed: nothing was kept." >&2; exit 1; }
    [ -s "$out" ] || { rm -f "$out"; echo "The dump was empty: nothing was kept." >&2; exit 1; }
    echo "Wrote $out ($(du -h "$out" | cut -f1)). It is readable on…1717 tokens truncated…redential. Recovery record kept; retry reset-password." >&2; exit 1; fi
    fi
    if [ ! -f "$astage" ]; then
      if ! stage_env_file "$appenv" "$astage" "$appkey" "$newpw"; then unset newpw; echo "Could not stage the application credential. Recovery record kept; retry reset-password." >&2; exit 1; fi
    fi
    chmod 600 "$pstage" "$astage" || { unset newpw; echo "Could not secure staged credentials. Recovery record kept; retry reset-password." >&2; exit 1; }
    write_rotation_state staged || { unset newpw; echo "Credentials are staged, but the recovery phase could not be recorded. Retry reset-password." >&2; exit 1; }

    # Check first in case the previous process committed the database change
    # but stopped before recording that boundary. ALTER ROLE is transactional.
    roles_ok=0
    if db_password_works "$dbuser" "$newpw"; then
      if [ "$app" != nextcloud ] || db_password_works oc_admin "$newpw"; then roles_ok=1; fi
    fi
    if [ "$roles_ok" = 0 ]; then
      # psql's \password hashes client-side. Sending ALTER ROLE ... PASSWORD
      # directly can expose the cleartext in PostgreSQL statement logs.
      if ! {
        printf 'BEGIN;\n\\password %s\n%s\n%s\n' "$dbuser" "$newpw" "$newpw"
        if [ "$app" = nextcloud ]; then printf '\\password oc_admin\n%s\n%s\n' "$newpw" "$newpw"; fi
        printf 'COMMIT;\n'
      } | podman exec -i "$ctr" psql -X -v ON_ERROR_STOP=1 -q -U "$dbuser" -d "$dbname" >/dev/null 2>&1; then
        unset newpw; echo "The database refused the change; pending recovery state was kept. Retry reset-password to verify or complete the same rotation." >&2; exit 1
      fi
    fi
    unset roles_ok
    if ! db_password_works "$dbuser" "$newpw" || { [ "$app" = nextcloud ] && ! db_password_works oc_admin "$newpw"; }; then
      unset newpw; echo "Database credential verification failed; pending recovery state was kept. Retry reset-password after checking database availability." >&2; exit 1
    fi
    write_rotation_state database-updated || { unset newpw; echo "The database credential is updated, but its recovery phase could not be recorded. Retry reset-password." >&2; exit 1; }
    echo "Database credential verified; continuing the pending rotation."

    if [ "$app" = nextcloud ]; then
      # Keep the password on stdin. PHP writes a same-directory private temp
      # then renames atomically so a failed write cannot truncate config.php.
      php_edit='$p = trim(fgets(STDIN)); $f = "/var/www/html/config/config.php"; $c = file_get_contents($f); if ($c === false) exit(1); $n = preg_replace_callback("/(\x27dbpassword\x27\s*=>\s*)\x27[^\x27]*\x27/", function($m) use ($p) { return $m[1] . "\x27" . $p . "\x27"; }, $c, 1, $cnt); if ($cnt !== 1) exit(1); $t = tempnam(dirname($f), ".dominara-db-"); if ($t === false) exit(1); if (file_put_contents($t, $n) === false) { unlink($t); exit(1); } chmod($t, fileperms($f) & 0777); if (!rename($t, $f)) { unlink($t); exit(1); } echo "ok";'
      if [ "$(printf '%s\n' "$newpw" | podman exec -i -u www-data nextcloud php -r "$php_edit" 2>/dev/null)" != ok ]; then
        unset newpw; echo "Database credentials are updated, but Nextcloud config.php could not be updated. Recovery state was kept; start/check Nextcloud and retry reset-password." >&2; exit 1
      fi
      echo "Updated the copy in Nextcloud's config.php."
    fi

    if [ -f "$pstage" ] && ! promote_env_file "$pstage" "$pgenv"; then unset newpw; echo "Database credentials are updated; the first env file could not be promoted. Recovery state was kept; retry reset-password." >&2; exit 1; fi
    if [ -f "$astage" ] && ! promote_env_file "$astage" "$appenv"; then unset newpw; echo "Database credentials are updated; one env file remains staged. Recovery state was kept; retry reset-password." >&2; exit 1; fi
    chmod 600 "$pgenv" "$appenv" || { unset newpw; echo "Credential files could not be secured. Recovery state was kept; retry reset-password." >&2; exit 1; }
    if ! db_password_works "$dbuser" "$newpw" || { [ "$app" = nextcloud ] && ! db_password_works oc_admin "$newpw"; }; then unset newpw; echo "Final database verification failed; recovery state was kept. Retry reset-password." >&2; exit 1; fi
    if ! systemctl --user restart "$restart.service"; then unset newpw; echo "Could not restart $restart. Recovery state was kept; run systemctl --user restart $restart, then retry reset-password." >&2; exit 1; fi
    health=""; health_tries=0
    while [ "$health_tries" -lt 36 ]; do
      systemctl --user is-active --quiet "$restart.service" || { health=inactive; break; }
      health="$(podman inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$restart" 2>/dev/null || true)"
      [ "$health" = healthy ] && break
      [ "$health" = unhealthy ] || [ "$health" = none ] || [ -z "$health" ] || { health_tries=$((health_tries+1)); sleep 5; continue; }
      break
    done
    if [ "$health" != healthy ]; then unset newpw; echo "Restarted $restart, but its application health is ${health:-unknown}. Recovery state was kept; check the service and retry reset-password." >&2; exit 1; fi
    write_rotation_state verified || { unset newpw; echo "The application is healthy, but the verified recovery phase could not be recorded. Retry reset-password to finish." >&2; exit 1; }
    rm -f "$pstage" "$astage" "$rotation_state" || { unset newpw; echo "The service is healthy, but the recovery record could not be cleared. Retry reset-password to finish cleanup." >&2; exit 1; }
    unset newpw
    echo "Restarted $restart. Done. The new password is in $pgenv and $appenv (mode 600) and was never shown." ;;
  *) echo "db: what do you want to do? shell, dump or reset-password (db.sh --help)" >&2; exit 2 ;;
esac
