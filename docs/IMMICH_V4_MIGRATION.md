# Immich v4 migration

This release prepares the managed Immich units for v4.0.0. Immich v4 is a major upgrade: `dominara upgrade` will not apply it automatically. `dominara update` reports the v3→v4 transition and the owner actions below.

## Before changing the server

1. Update Immich on every phone to v3 or v4. Immich v4 does not support v2 mobile apps. Check the app store release for each device and confirm it can still sign in to the current v3 server before proceeding.
2. Confirm a recent successful backup includes both the Immich PostgreSQL dump and original photos. Run `dominara exec backup status` and confirm restore verification is current; follow the documented recovery procedure if verification is missing or stale. A backup must pair the database with the corresponding photo library.
3. Read the [Immich v4.0.0 release notes](https://immich.app/blog/v4.0.0-release) and [migration guide](https://immich.app/blog/v4-migration), then schedule a maintenance window. Immich performs database migrations at startup; a failed migration or app rollback requires restoring the matching database and photo backup.
4. Review custom clients, scripts and reverse proxy integrations. v4 removes the `me` user ID shortcut, changes asset search pagination from `page` to a cursor, removes the `resized` search filter and `AssetMediaSize.original`, and validates birthdates as `YYYY-MM-DD`. Shared link uploads default to disabled. Helmets are enabled by default, which can affect custom map styles or cross-origin embedding. OpenAPI moves to 3.1.

## Dominara app step

The managed server and machine-learning images are pinned together to v4.0.0. The server gains a dedicated `/cache` mount at `~/homeserver/appdata/immich/cache`; Immich recommends local SSD storage for this rebuildable cache, which is excluded from backups. The machine-learning model revision remains explicitly set to `v2`.

Dominara keeps the current PostgreSQL 14 image for this app transition. This matches Immich's supported starting database image and keeps the app upgrade separate from the PostgreSQL major migration. After this change is released and the phone apps, backups and integrations are ready, use the normal `scripts/deploy.sh` workflow from the Dominara checkout: preview the target and changed units, then apply with the explicit host confirmation described in the [runbook](RUNBOOK.md#updating-an-image). Confirm the preview includes the server and machine-learning units and not the database unit. Deployment restarts the changed app services and triggers Immich's database migration. Do not edit only one of the server and machine-learning pins, and do not use `dominara upgrade` for this major transition. If v4 has already been manually applied but the installed Dominara release still pins v3, `dominara upgrade` reports the mismatch and leaves Immich unchanged until a v4-aware release is installed.

## PostgreSQL follow-up

PostgreSQL 14 is end-of-life. Immich v4 can run on it, but plan a separate PostgreSQL 19 migration soon; Immich says PostgreSQL 19 is recommended for v4, and PostgreSQL versions below 18 are planned for deprecation in Immich v5. The DB image change requires PostgreSQL's `pg_upgrade` path and downtime. Follow Immich's current database upgrade instructions, use the matching upgrade image and preserve a verified recovery point. Do not treat a new database image tag as a regular app image update, and do not combine it with this v3→v4 app change.

## Recovery boundary

Immich does not support downgrading the app after its database has migrated. If v4 fails, stop the Immich app services and restore the database and original photos from the same known-good backup before returning to v3. Do not restore only the database or only the photo library.

This guide describes the change in Dominara's tracked configuration. It does not verify the state or backups of a particular server.
