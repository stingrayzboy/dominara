# sonarr: series and episode management

## Scope

`quadlet/sonarr.container` grants write access to `/media/tv`. Only
`SONARR_IMPORT=yes` adds the read-only `/downloads/complete/tv` mount
through `lib/render.sh`. Match the client's `tv` category.

## Safety

Keep movie and incomplete downloads inaccessible. Review season monitoring
before adding a series to avoid unintended searches. Neither episodes nor
staged downloads belong to Sonarr when deleting its private configuration.

## Verification

Run `bash tests/local-ci.sh sonarr render lifecycle`. `scripts/sonarr.sh`
must not trigger a scan. Copy one synthetic episode through Sonarr, check
the season and episode mapping and verify the source remains unchanged.
