# Open server folders with Samba

Choose **Share folders on my network**, or run `dominara add nas`. Sign in with your server username and the separate Samba password you set during installation.

- **Mac:** In Finder, choose **Go → Connect to Server** and enter `smb://<server-ip>`.
- **Windows:** In File Explorer, enter `\\<server-ip>` in the address bar.

Movies, TV, music and home videos can also be used by [Jellyfin](../media/README.md). Use the [Samba command reference](../../docs/MODULE_COMMANDS.md#network-shares) to check available shares and permissions or change the Samba password interactively.
