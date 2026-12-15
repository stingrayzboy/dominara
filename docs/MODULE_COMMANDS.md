# Managing installed modules

Run `<command> exec` for the available handlers, then `exec MODULE --help`
for the syntax. `exec MODULE VERB --help` gives an example without contacting
the server. The examples below omit the installed command prefix. Exit codes:
0 success, 1 operational failure, 2 usage error.
`status` and `logs` use the module's systemd units. Logs accept `--follow`,
`--since TIME`, `--errors` and `--lines N`. Where offered, `start`, `stop`
and `restart` accept `--dry-run` and require confirmation. These act on the
listed services. The plan distinguishes direct targets from dependencies that
systemd may start and leaves running dependencies alone on stop.

## AI server

Use `exec ai-server catalog` for offline choices, `list` for live listings,
`install MODEL` to import and activate, and `use MODEL` to switch. `show MODEL`
reports the installed tag, downloaded file, loaded state and active selection.
`verify MODEL` checks a recorded GGUF. `storage` measures local files. `ps`,
`load MODEL`, `unload MODEL`, `run MODEL`, `benchmark MODEL`, `check [MODEL]`
and `gpu stats` distinguish memory residency, interactive use, a timed sample,
an inference check and NVIDIA usage. GPU access remains opt-in.

Preview `exec ai-server remove MODEL --dry-run` before removing a model.
Check the installed, downloaded, active and loaded states. Offline cleanup
reports runtime state as unknown. A mounted model store or a linked source
blocks deletion. Use an exact local ID (`:latest` is implicit). Unload first. Switch active
models first or specify `--clear-active` to leave no selected model. Confirm
with the displayed ID. Ollama manages its shared layers. The command also
removes the matching verified catalog or newly recorded live GGUF unless
`--keep-download` is set. `--download-only` works with the runtime offline.
Older live files without records are preserved; no conversations are removed.

## Chat client

`exec ai-client check` tests Open WebUI readiness (including its database)
and then the container's configured
Ollama endpoint from inside the container. `backend` shows its environment
setting, `models` lists that backend's models and `storage` measures chat
data. These probe the configured server, not per-user permissions or any
extra connections added in the web UI.

## Media

Use `exec media check` for the public health endpoint. For authenticated
operations create a Jellyfin API key in the administration dashboard and
save it with a private editor in `~/.config/homeserver/media.key` (one
line, owned by your account, permissions 600). Revoke it in Jellyfin when
no longer needed. Queries use the configured local address and port.

`libraries`, `sessions`, `activity` and `transcodes` help explain a missing
film or high CPU use. `scan` requests a library refresh. `storage` includes
shared media. `hwaccel status` and `hwaccel check` preview the hardware
helper's decision; `hwaccel enable` can restart playback services. Check a
real stream with `transcodes` after changing acceleration.
