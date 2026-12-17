# One bookmark for your apps

Choose **One homepage for my apps** during setup, or run `add homepage` with the installed command from [brand.conf](../../brand.conf). Open `http://<server-ip>/` from your home network. Use `next` to see the correct address.

![Service homepage showing six app shortcuts](../../docs/images/homepage.webp)

The page checks which apps are available at the address you used. For example, a running Immich appears as Photos, and a Tailscale-only app appears on the Tailscale address. Each app still has its own login. If port 80 is already in use, the installer stops and the individual app links still work.

Use `exec homepage check` to verify the page itself. If an app is missing, check that module's status and network exposure. See the [homepage command reference](../../docs/MODULE_COMMANDS.md#service-homepage) for the supported apps and visibility rules.
