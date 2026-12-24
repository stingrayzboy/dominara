# Immich v4 migration

This release pins new Immich installs to v4.0.1 and teaches `dominara upgrade` to migrate an eligible existing v3 install. `dominara update` previews the transition without changing state.

## Before changing the server

1. Update Immich on every phone to v3 or v4. Immich v4 does not support v2 mobile apps. Check the app store release for each device and confirm it can still sign in to the current v3 server before proceeding.
2. Confirm the regular photo backup is recent and restorable. The upgrade creates and verifies an additional private PostgreSQL dump immediately before migration at `~/homeserver/db-dumps/immich-pre-v4-*.sql.gz`; it does not copy or modify photo originals. This dump is a database recovery point, not a replacement for the paired photo backup.
3. Read the [Immich v4.0.1 release notes](https://github.com/immich-app/immich/releases/tag/v4.0.1), the [v4.0.0 release notes](https://immich.app/blog/v4.0.0-release) and [migration guide](https://immich.app/blog/v4-migration), then schedule a maintenance window. Immich performs database migrations at startup; a failed migration or app rollback requires restoring the matching database and photo backup.
4. Review custom clients, scripts and reverse proxy integrations. v4 removes the `me` user ID shortcut, changes asset search pagination from `page` to a cursor, removes the `resized` search filter and `AssetMediaSize.original`, and validates birthdates as `YYYY-MM-DD`. Shared link uploads default to disabled. Helmets are enabled by default, which can affect custom map styles or cross-origin embedding. OpenAPI moves to 3.1.

## Dominara app step

The managed server and machine-learning images are pinned together to v4.0.1. This patch fixes several image processing issues, plugin version upgrades and Android backup delay handling. It also raises the minimum supported VectorChord extension version to v0.4. Dominara already pins `ghcr.io/immich-app/postgres:14-vectorchord0.4.3-pgvectors0.2.0`, so this release does not require a database image migration. The server gains a dedicated `/cache` mount at `~/homeserver/appdata/immich/cache`; Immich recommends local SSD storage for this rebuildable cache, which is excluded from backups. The machine-learning model revision remains explicitly set to `v2`.

Dominara keeps the current PostgreSQL 14 image for this app transition. This matches Immich's supported starting database image and keeps the app upgrade separate from the PostgreSQL major migration. Once phone apps and integrations are ready, run `dominara upgrade` from a terminal and accept the explicit migration prompt. `--dry-run` only previews. The command requires the installed Immich server to match its unit and, when an ML unit is installed, requires the matching v4 ML unit to be eligible too. It pulls pinned images, saves unit files, creates and verifies the SQL dump, applies the v4 server unit including the cache mount, restarts the selected app services and checks health. It never changes the photo originals. Keep the generated SQL dump until the migrated server and photo library are confirmed.

## PostgreSQL follow-up

PostgreSQL 14 is end-of-life. Immich v4 can run on it, but plan a separate PostgreSQL 19 migration soon; Immich says PostgreSQL 19 is recommended for v4, and PostgreSQL versions below 18 are planned for deprecation in Immich v5. The DB image change requires PostgreSQL's `pg_upgrade` path and downtime. Follow Immich's current database upgrade instructions, use the matching upgrade image and preserve a verified recovery point. Do not treat a new database image tag as a regular app image update, and do not combine it with this v3→v4 app change.

## Recovery boundary

Immich does not support downgrading the app after its database has migrated. If v4 fails, stop the Immich app services and restore the database and original photos from the same known-good backup before returning to v3. Do not restore only the database or only the photo library.

This guide describes the change in Dominara's tracked configuration. It does not verify the state or backups of a particular server.
