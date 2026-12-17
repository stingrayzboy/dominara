# remote: Tailscale access

## Scope

`scripts/setup-tailscale.sh` installs the host daemon. `scripts/remote.sh`
checks the connection and manages reconnects. A running `tailscaled.service`
does not mean the machine is signed in.

## Safety

Disconnecting can cut off the operator. Preserve the local-console guard,
the removal disconnect check and saved identity. Never include login links,
device lists or authentication state files in shared diagnostics.

## Verification

Run `bash tests/local-ci.sh remote tailscale system`. Check that disconnect
is refused over SSH and that previews leave state intact. For an authorized
test connection verify `BackendState` is `Running` and reach a private app.
