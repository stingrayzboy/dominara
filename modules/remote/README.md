# Reach your server away from home

Tailscale connects your own devices over a private network. Choose **Reach my server when I am away** in setup, or use `add remote` with the installed command from [brand.conf](../../brand.conf). The plan defaults to no. No router port forwarding is needed; Funnel, exit nodes and subnet routing stay off.

1. Follow the sign-in link or QR code shown on your server. Finish signing in from your phone or computer.
2. Install Tailscale on each device you want to use and sign in to the same account. Use `next` for the server's Tailscale addresses, then open an app from one of those devices.
3. Use `exec remote check` to check connection state. If Tailscale reports that the server's key has expired, use the [remote access commands](../../docs/MODULE_COMMANDS.md#remote-access) to reconnect.

## Remove remote access

Use the physical server console so a disconnect won't cut off your session. Preview with `remove remote --dry-run`, then run `remove remote` when ready. This signs the machine out and returns services to the home network. Afterwards, remove that machine from the [Tailscale admin page](https://login.tailscale.com/admin/machines).

Sign-in was verified end to end on a VM with a real phone and account. Signing out against a real account and removing the machine from the admin page have not been verified.
