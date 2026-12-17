# files: Nextcloud sync and sharing

## Scope

Start with `quadlet/nextcloud.container` and `scripts/files.sh`. Nextcloud
uses PostgreSQL and a cache. Its web root lives under `appdata/nextcloud`;
the nested data mount comes from `~/homeserver/data/nextcloud`.

## Safety

Keep both mounts and the database consistent through backup and rollback.
Use `scripts/db.sh` for password changes. Upgrade one major version at a
time. Maintenance mode blocks sync; check the initial mode before changing it.

## Verification

Run `bash tests/local-ci.sh files bootstrap restore`. Check application
status, maintenance mode and the last cron run. Upload a test file and
compare the bytes retrieved by a second client after a restart.
