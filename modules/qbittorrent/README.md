# Receive downloads with qBittorrent (Preview)

Run `dominara add qbittorrent` if you want a download client. It uses your ordinary network connection, without a VPN. The web interface starts on loopback; use the address and SSH tunnel shown by `dominara next`. Sign in as `admin` with the password from setup.

Review `/downloads/incomplete` and `/downloads/complete`, and use separate `movies` and `tv` categories if connecting library managers. Leave automatic forwarding off. `dominara exec qbittorrent check --login` verifies authentication without starting a transfer. See [download client setup](../../docs/MEDIA_AUTOMATION_SETUP.md#2-set-up-the-download-client).
