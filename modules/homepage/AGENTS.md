# homepage: private app launcher

## Scope

`scripts/setup-homepage.sh` installs `services/homepage/`. The system
socket binds port 80 and passes it to the server. Links describe other
modules; the launcher does not install or start those apps.

## Safety

Preserve the owner UID check before replacing files or units. Refuse a
busy port rather than stopping another web server. Keep private credentials
out of generated links, page source and responses.

## Verification

Run `bash tests/local-ci.sh homepage system`. Use `scripts/homepage.sh check`
on a VM, then follow a link with an overridden app port. Check that the
page still loads after a fresh socket activation.
