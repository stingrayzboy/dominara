# console: Cockpit administration

## Scope

`scripts/setup-console.sh` installs Cockpit. `scripts/console.sh` controls
`cockpit.socket`; the service starts on demand. The listener comes from
`host/system/cockpit.socket.d/listen.conf`.

## Safety

Install the override before the package can open its default listener.
Keep HTTPS port 9091 private: server accounts can administer the host.
Stopping the socket does not terminate existing sessions.

## Verification

Run `bash tests/local-ci.sh console system`. On a disposable VM check the
effective listening port and Cockpit ping, then sign in with a test account.
Verify closing the socket blocks new connections.
