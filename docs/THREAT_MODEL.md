# Home-server threat model

This document describes the security boundaries Dominara currently relies on, the threats those boundaries reduce, and the gaps that remain. It is a working design note, not a security audit or guarantee. Controls below are based on the repository implementation and documentation; runtime state, router policy, host patch level and user configuration can differ.

## Scope and assumptions

Dominara installs a single-user home server on Ubuntu using rootless Podman and systemd user services. The owner is an administrator of that host. Services may be reachable from the home LAN; remote access is optional and uses Tailscale without router port forwarding. The optional backup module writes encrypted restic snapshots to a USB drive.

Assumptions:

- The Ubuntu host, its kernel, package sources and the owner's account are not already compromised.
- The owner installs releases through the signed installer or deliberately reviews a source checkout; the network and GitHub/TLS trust used to obtain the initial installer are not compromised.
- The owner protects the Tailscale account and enrolled devices, app administrator accounts, backup password, and any recovery material.
- The router and LAN are managed by the owner. LAN membership is not treated as proof that every device is safe.
- External applications and registries may change or be compromised. A signed Dominara release does not certify third-party application images.

## Assets

| Asset | Why it matters |
| --- | --- |
| Personal files, photos, media, databases and service configuration | Confidentiality and integrity; data loss can be permanent. |
| Application passwords, API tokens, database credentials, Tailscale identity and backup password | An attacker can impersonate users, access services or decrypt backups. |
| Host account, kernel, system configuration and Dominara installation | Control of the host can bypass container and application boundaries. |
| Backup snapshots and restore capability | Needed after deletion, failure or compromise; snapshots also contain sensitive data. |
| Service availability and storage capacity | Ransomware, resource exhaustion, broken updates or thermal/storage failure can interrupt service. |
| Software provenance and update path | A compromised release or image can execute code with the access granted to its service. |
| Privacy metadata | Service names, user activity, device addresses and monitoring data can reveal household activity. |

## Trust boundaries

| Boundary | Intended separation | What crosses it / limitation |
| --- | --- | --- |
| Internet to home network | No router port forwarding is configured by Dominara. Optional Tailscale provides private remote connectivity. | Router configuration is outside Dominara's control. Tailscale account members and enrolled devices are trusted to reach whatever the server publishes on that path. |
| LAN clients to services | Services publish declared ports; some bind to loopback. Service authentication remains the application's responsibility. | A compromised or guest LAN device can attempt to use every service reachable from its network. A LAN is not an authentication boundary. Exposure inventory and regression checks are tracked by [#46](https://github.com/stingrayzboy/dominara/issues/46). |
| Service container to host | Containers run under rootless Podman with service-specific mounts and networks. Some units add restrictions such as dropped capabilities and no-new-privileges. | Rootless is a reduction in host privilege, not a complete sandbox. A container exploit can access its mounted data and may attack the user, kernel or other reachable services. Host networking, hardware devices and monitoring mounts intentionally cross this boundary for selected services. |
| Service to service | Quadlet networks and explicit dependencies limit some communication paths. | Services sharing a network can communicate; application credentials and API permissions still matter. A compromised service can attack peers it can reach. |
| Owner account to secrets and data | Generated environment files use restrictive permissions (0600); the setup script uses a private umask. | The same account, root, malware running as that account, and processes authorized to read those files can access them. Permissions do not protect a logged-in owner session. |
| Host to USB backup | Restic encrypts snapshots; backup and restore scripts check the intended mounted destination. | The USB device is physically accessible and is normally stored near the server. A stolen drive can be decrypted if the backup password is also obtained. Local-only media does not survive site-wide theft or fire. |
| Source repository and release artifacts | The installer verifies a pinned Ed25519 signature on the release manifest and archive, then checks the archive digest before extraction. | The pinned trust key, release-signing workflow, maintainer account and initial installer download are trusted. Signature verification proves signing-key authorization and integrity, not that signed code is benign. |
| Third-party registry and image | Tracked Quadlets and build files are checked for version tags or complete SHA-256 digests. | Version tags can move, and this check does not establish publisher identity or build provenance. Digest policy and registry verification remain under [#47](https://github.com/stingrayzboy/dominara/issues/47). |

## Actors, entry points and impacts

Likely actors include an opportunistic internet attacker, a malicious or compromised LAN device, a person with access to an enrolled Tailscale device/account, a malicious or compromised application/image publisher, an attacker who compromises a maintainer or release-signing account, a person who steals hardware or backup media, and malware or another user with access to the owner's account.

Entry points include published web/API ports and discovery protocols; SSH, Cockpit and other host management interfaces; application login and integration APIs; container images and their update paths; the Dominara installer, Git checkout and release workflow; owner-account processes and environment files; removable backup media; and direct physical access to the server.

Impacts are assessed as:

- **Confidentiality:** reading personal data, credentials, service activity or backup contents.
- **Integrity:** changing or deleting files, databases, service configuration, backups or installed software.
- **Availability:** stopping services, exhausting CPU/storage, locking out the owner or destroying recovery copies.

## Threats and current treatment

| Threat | Current controls and evidence | Assumptions and remaining gap |
| --- | --- | --- |
| Host or owner-account compromise | Rootless Podman limits container privilege; user units and declared mounts scope normal service access. Secrets are created outside Git in private environment files. Lifecycle operations use a system-wide lock, durable recovery records and explicit confirmations for destructive operations. See [safety invariants](contracts/safety.md). | Host root, kernel compromise or malware as the owner can read or alter service data and secrets, replace binaries, or disable controls. Host disk encryption, secure boot, host firewall policy and a supported host-hardening baseline are not guaranteed by Dominara. **Proposed follow-up:** document an optional Ubuntu host-hardening baseline and recovery trade-offs before making host-level changes. |
| Malicious or compromised container image | Image references are statically checked for version tags or complete digests; selected services use rootless execution, scoped mounts, private networks or additional Quadlet restrictions. | A version tag can move, and a legitimate publisher can ship malicious code. Image policy, registry identity and immutable digest enforcement are tracked by [#47](https://github.com/stingrayzboy/dominara/issues/47). |
| LAN access or compromised LAN device | Service ports are declared in Quadlets; selected admin and auxiliary endpoints bind to loopback. The remote module uses Tailscale and does not configure router forwarding. | LAN clients can reach LAN-bound ports. Dominara does not make all application authentication uniform, nor can it secure the router or every LAN device. Automated exposure inventory and drift detection are tracked by [#46](https://github.com/stingrayzboy/dominara/issues/46). Configure each app's authentication and keep guest devices off the trusted network. |
| Stolen backup media | Restic encrypts backup data. The backup password is stored separately in a private host file; restore requires that password. The backup procedure refuses to proceed when the configured USB mount is absent. | If the media and password are stolen together, confidentiality is lost. A same-room USB copy is vulnerable to theft, fire and other site-wide events. Independent offsite backup is tracked by [#38](https://github.com/stingrayzboy/dominara/issues/38). |
| Leaked credentials | Secret values are not tracked in Git; setup creates environment files with mode 0600. Database password rotation has staged recovery and verification for Immich and Nextcloud. Diagnostic output is designed to mask secret-like values. | The owner account and host root can still read secrets. Not every third-party app token has a shared rotation workflow. **Proposed follow-up:** inventory supported credential types and document rotation/revocation and incident recovery, including what each upstream application supports. |
| Compromised release artifact or signing path | The installer uses a pinned public key, checks signed metadata and archive signature, verifies expiry and checksum, and fails closed before extraction. The release signing workflow requires an environment secret and maintainer approval. See [release signing](RELEASE_SIGNING.md). | A compromised pinned signing key, maintainer account or authorized workflow can sign malicious content. Signatures do not establish that code is safe, and the initial installer source remains a trust dependency. **Proposed follow-up:** define release-account/key incident response and add independent artifact provenance or reproducible-build evidence where feasible. |
| Physical access to host | Account authentication and ordinary filesystem permissions provide the protections configured by Ubuntu. | Physical access may allow booting alternate media, copying unencrypted host storage, changing hardware or destroying the machine. Dominara does not provision full-disk encryption or protect a powered-off host from physical attack. The owner must choose host encryption and physical controls appropriate to the data and keep recovery keys separately. |

## Implemented controls, plans and assumptions

**Implemented in the repository:** explicit module plans and confirmations; rootless Podman + Quadlet deployment; declared image references and static image checks; private environment-file creation; signed release verification in the installer; no router port forwarding for the Tailscale module; encrypted restic backups; lifecycle recovery records; and a safety evidence map with test coverage. These controls reduce specific risks and do not imply complete isolation or a secure host.

**Tracked plans:** service exposure inventory and regression checks ([#46](https://github.com/stingrayzboy/dominara/issues/46)); a consistent image digest and registry identity policy ([#47](https://github.com/stingrayzboy/dominara/issues/47)); and an independent offsite backup destination ([#38](https://github.com/stingrayzboy/dominara/issues/38)). These are not yet implemented in full.

**Proposed follow-ups:** optional host hardening and physical-security guidance; a credential inventory with rotation and compromise recovery; and release signing-account incident response plus provenance/reproducibility improvements. The project should create or link issues when work is prioritized. Until then these are documented gaps, not planned or implemented controls.

## Non-goals

Dominara does not claim formal certification, a completed penetration test, anonymity, guaranteed availability, protection against a compromised host/kernel/owner account, protection from malicious upstream application code, or safety against an attacker who controls an authorized device or the physical machine. Rootless containers, encrypted backups and signed releases are risk-reduction measures, not guarantees.

## Review trigger

When a change adds or alters network listeners, ports, host networking, remote access, firewall behavior, privileges, capabilities, host/device mounts, secret creation/storage/logging/rotation, backup encryption or destination, container image sources/pinning, release signing, or artifact distribution:

1. Name the affected asset, attacker and trust boundary in the PR.
2. State the control and evidence that apply, the assumptions, and any new or changed gap.
3. Update this document when the boundary, threat treatment or follow-up status changes.
4. Link the related issue or add a clearly scoped follow-up proposal. Do not describe a planned control as implemented.

Review this document during those changes and when any linked issue changes the stated posture.
