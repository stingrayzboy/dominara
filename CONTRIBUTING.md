# Contributing

Thank you for wanting to help. This is a **community-run, open-source** project that sets up and manages a home server for people who may never have used a terminal. **You do not need to be an expert, and you do not need to write code.** This page explains how a contribution works here, step by step, with two real examples (Samba and Immich) so you can see what a change looks like before you make one.

> **In one minute:** pick something small from "[Where do I start?](#where-do-i-start)", change it on a branch, run the tests **on a throwaway Linux machine (not your own computer)**, open a pull request that says what you did and what you did *not* check, and we take it from there. Nobody is expected to get it right the first time: review is a conversation, not an exam.

## Contents

1. [Where do I start?](#where-do-i-start)
2. [A one-minute map of the repo](#a-one-minute-map-of-the-repo)
3. [How a change travels](#how-a-change-travels-from-idea-to-released)
4. [Getting a place to test](#getting-a-place-to-test)
   - [Enable pre-commit hooks](#enable-pre-commit-hooks)
5. [Worked example 1: how Samba was added (a system module)](#worked-example-1-how-samba-was-added)
6. [Worked example 2: how Immich was added (a container module)](#worked-example-2-how-immich-was-added)
7. [What a good pull request looks like](#what-a-good-pull-request-looks-like)
8. [Where a change goes](#where-a-change-goes)
9. [The rules that never bend](#the-rules-that-never-bend)
10. [Stuck?](#stuck)

## Where do I start?

Pick the row that feels comfortable. Each is a real contribution, and the first ones need no code.

| You want to... | Effort | What to do |
| --- | --- | --- |
| **Tell us it worked (or did not) on your hardware** | 5 minutes, no code | [Open an issue](https://github.com/stingrayzboy/dominara/issues): your machine, what you ran, what happened. An AMD or NVIDIA machine, a Raspberry Pi, an old PC or a Wi-Fi-only laptop is especially valuable. Never paste a password. |
| **Fix a confusing sentence** | 10 minutes | Start with the [README's guide index](README.md#find-the-right-guide), `modules/<name>/next-steps.txt` (the "Your turn" lists), or the screens in `lib/wizard.sh`. Write for someone who has never used a terminal: short sentences, what happened, what is safe, what to do next. |
| **Add a machine to the hardware tests** | 30 minutes | Copy the files from your machine into a new folder in `tests/fixtures/machines/` (see [the table below](#where-a-change-goes)). It teaches the hardware step about a kind of computer nobody has tried. |
| **Fix a bug** | an hour or two | Write a test that fails, then the fix. |
| **Add a module** (a service the server can run) | a day | The two worked examples below show exactly what that involves. |

If you are unsure which row you are in, open an issue and describe what you would like to do. A short "I would like to try X, is that welcome?" is a good first message.

## A one-minute map of the repo

You do not need to read all of it. These are the places you will actually touch:

| Where | What lives there |
| --- | --- |
| `modules/<name>/module.conf` | **What a module is**: its title, which services it owns, which folders hold your data, which port it uses. See the adjacent `AGENTS.md` for local constraints and checks, and the module or shared guide linked from the [README](README.md#what-can-it-run) for owner instructions. |
| `modules/<name>/next-steps.txt` | What only a person can do afterwards, in plain words (the "Your turn" list). |
| `quadlet/*.container` | One file per container service (the way Podman and systemd run it). |
| `env/*.env.example` | The *names* of the secrets a service needs, with `CHANGE_ME` placeholders. **Real secrets never go in the repo.** |
| `config/*.example.conf` | Every setting, with its default (ports, limits, retention). |
| `scripts/` | The commands: `dominara` (what people type), `module.sh` (the engine: install, remove, repair), `setup-*.sh` (installers for the things that are not containers), `probe.sh` (the hardware check). |
| `lib/` | The shared code: `lifecycle.sh` (removal), `wizard.sh` (the screens), `tui.sh` (boxes and lists), `probe.sh` (hardware rules). |
| `tests/` | Everything that checks the above. `tests/README.md` says what each file covers. |
| `docs/` | The long explanations. `docs/PROJECT_CONTEXT.md` is *why things are the way they are*; `docs/WIZARD_PLAN.md` is the design, phase by phase. |

`dominara` is the one command; `dominara module ...` is the engine underneath, `dominara exec <module> <command>` runs a module's own commands (today the AI server's), and `dominara apply` applies your settings with `bootstrap.sh`.

## How a change travels (from idea to released)

```text
 idea or issue  ->  a branch of your own  ->  change it  ->  run the tests on a VM
                                                                    |
   released  <-  merged by a maintainer  <-  review (a conversation)  <-  pull request
```

1. **Idea.** For anything bigger than a sentence, open an issue first so nobody works on the same thing twice.
2. **Branch.** Fork the repository on GitHub (the "Fork" button), `git clone` your fork, [enable the pre-commit hook](#enable-pre-commit-hooks), and make a branch: `git checkout -b fix/clearer-nas-wording`.
3. **Change it.** Keep it small and about one thing.
4. **Test it on a throwaway Linux machine** ([how](#getting-a-place-to-test)). Then, if it touches something real, **run it for real** on that machine too (more on this below: it matters more than it sounds).
5. **Pull request.** Push your branch and open a pull request against `main`. [Say what you did, what you ran, and what you did not check.](#what-a-good-pull-request-looks-like)
6. **Review.** A maintainer reads it, asks questions and may suggest changes. This is normal, not a rejection. Push more commits to the same branch to answer.
7. **Merged, then released.** A maintainer merges it. The project owner publishes a release on the Releases page when there is something worth shipping; the one-line installer then picks up the latest release **by itself**: nothing else has to be uploaded.

## Getting a place to test

Tests change things on the machine they run on (they *pretend* to, with stand-ins, but you should not take the chance), so run them on a machine you can throw away. **Never on your own computer.**

- **Easiest:** a virtual machine running **Ubuntu Server 26.04 LTS** (Multipass, VirtualBox, Hyper-V, UTM, or a small cloud server). 2 CPUs, 4 GB of RAM and 25 GB of disk are enough.
- **If you don't have a throwaway VM**, use [local Podman CI](tests/README.md#local-ci-on-macos-podman)
  for all unit tests. `bash tests/local-ci.sh` runs the suite in Ubuntu 26.04;
  pass the same arguments as below for individual tests or coverage. Real service
  checks still need a booted throwaway VM.
- If using the VM, copy your branch there (`git clone` your fork on the VM), then:

```bash
tests/run.sh                    # everything (a few minutes)
tests/run.sh wizard             # one area (tests/wizard.test.sh)
tests/run.sh -j 4               # four test files at the same time
tests/run.sh --coverage-lines   # an approximate coverage report
```

- `bash -n script.sh` (a syntax check) is safe anywhere.
- **Why "run it for real" too?** The tests use a pretend machine. Almost every phase of this project had a bug the pretend machine could not see: an image Podman keeps under two names, a service that stays "active" after its network is gone, a database password that the app also keeps in its own config file. Those were found by *running* the thing on a real (virtual) machine. If your change installs or removes something, please run it on your VM and tell us what you saw.

### Enable pre-commit hooks

Set up the [local Podman CI runner](tests/README.md#local-ci-on-macos-podman), then run this once per clone from the repository root:

```bash
git config --local core.hooksPath .githooks
```

If you already use custom Git hooks, integrate [`.githooks/pre-commit`](.githooks/pre-commit) into them instead of replacing your hooks path. The hook checks CI build inputs and runs the full Ubuntu 26.04 suite against **staged changes**, including documentation-only commits. Git blocks the commit on a failure or an unavailable runner. If the `local-ci` machine is stopped, run `podman machine start local-ci` and retry. You can also run `bash .githooks/pre-commit` to reproduce the checks; [the test guide](tests/README.md#pre-commit-hook) explains what they cover.

## Worked example 1: how Samba was added

Samba is the "shared folders" module (`nas`): it makes the server look like a drive on Windows and Mac computers. It is a **system module**, because it installs Ubuntu packages instead of running containers. Here is what adding it involved, in order. (If you add a similar thing, this is your checklist.)

**1. Describe it: `modules/nas/module.conf`.** A small file of `KEY="value"` lines, read by the engine (never run as code). The important lines:

```text
TITLE="Share folders on my network"
SUMMARY="Samba: Windows and Mac see the server as a drive, with Movies, TV, Music, Shared and Home Videos folders. ..."
KIND=system                              # packages and system files, not containers
INSTALLER="setup-nas.sh"                 # the script that installs it
SYS_PACKAGES="samba smbclient smartmontools"   # the apt packages it adds
SYS_CONFIG="/etc/samba/smb.conf"         # root-owned settings: kept unless you delete the data too
SYSTEM_UNITS="smbd.service nmbd.service smartmontools.service"   # services to stop when it is removed
DETECT_MARKER="/etc/samba/smb.conf|[Movies]"   # how to recognise a server that was set up by hand
```

Everything the *removal* needs is in those lines. You do not write removal code: the engine reads the manifest and does it safely (stops the services, removes only the packages this project installed, keeps your settings unless you ask).

**2. Install it: `scripts/setup-nas.sh`.** A script that is safe to run twice. It installs the packages, writes the share definitions (from the template `host/smb.conf.example`, filling in the user name), keeps the file Ubuntu made as `smb.conf.before-homeserver` so removal can put it back, starts the service and asks for a Samba password (a person types it, it is never stored by us).

**3. Tell the person what is left: `modules/nas/next-steps.txt`.** Plain words, numbered: set the Samba password, then "on a Mac: Finder, Go, Connect to Server, `smb://{ADDRESS}`". `{ADDRESS}` is filled in with the server's address.

**4. Test it.** The installer is replaced by a harmless stand-in in tests, so a test can never install real packages. The tests for system modules live in `tests/system.test.sh`: they check that only the packages the project installed are removed, that a package that was already there is kept, that your settings stay unless you delete the data, and that nothing is touched when Samba was never set up by this project. Static tests (`tests/static.test.sh`) also check the manifest itself: every root-owned path must be a specific file under `/etc` or `/usr/local`.

**5. Run it for real.** On a VM: `dominara add nas`, then `smbclient -L localhost -N` to see the shares, then `dominara remove nas` and check the packages and files are gone. Doing exactly this found two bugs that the tests had not: a stray `smb.conf` left behind after the package was purged, and a plan that said different words from the real run. Both were fixed, each with a new test.

**6. Document and open the pull request.** Update `tests/README.md`. Follow the [module guide format](skills/module-development/SKILL.md) and link the guide from the root `AGENTS.md`. List what you ran for real and what you could not test.

## Worked example 2: how Immich was added

Immich is the photo module (`photos`): your own Google Photos. It is a **container module**: it runs as four containers (the server, the machine-learning service, a database and a cache) that systemd supervises through Podman.

**1. The container files: `quadlet/immich-*.container` and `immich.network`.** One file per container. A few habits to copy from the existing ones: a **pinned** image tag (never `:latest` for anything with a database), a `ContainerName=`, the right `Network=`, folders mounted with `:Z`, a health check, and `EnvironmentFile=` for secrets. The cache (Valkey) is pinned by its digest, so the project always gets the exact image that Immich was tested with. Images come from `quay.io`, then the project's own `ghcr.io`, and `docker.io` only if nothing else publishes them.

**2. The secrets: `env/immich-server.env.example` and `env/immich-postgres.env.example`.** These hold only the *names* and `CHANGE_ME`. When someone installs, `scripts/setup-secrets.sh` creates the real files on their server (mode 600) and **generates the database password itself**: nobody types it, and it never appears in a log or a command line.

**3. Describe it: `modules/photos/module.conf`.**

```text
KIND=container
UNITS="immich-server immich-machine-learning"   # the database and cache come along because the server needs them
PORTS="PORT_IMMICH"                             # the setting that holds its web port (config/network.example.conf)
FOLDERS="data/photos appdata/immich"            # what must exist before it starts
DATA_PATHS="homeserver/data/photos homeserver/appdata/immich"   # YOUR data: kept when you remove it, unless you ask
SECRETS="immich"
OPTIONAL_UNITS="immich-machine-learning"        # a small machine may leave this one out and the module is still whole
```

A static test then checks that **every folder a container mounts is listed in the manifest**, so removal can never forget one, and that every path it may delete is inside the project's own folders.

**4. The "Your turn" steps, with a live tick: `modules/photos/next-steps.txt` and `lib/nextsteps.sh`.** The steps say "create the administrator, install the phone app". The tick turns green when Immich reports it has an administrator (`isInitialized`), so the person can *see* they are done.

**5. Test it.** Install, remove and repair for every container module go through the same engine, tested in `tests/lifecycle.test.sh` with a Podman that keeps state in files. You usually add a case there if your module is different in some way (for example, a database shared with another module).

**6. Run it for real.** `dominara add photos`, open the address, create the administrator, check `dominara next` ticks it, then `dominara remove photos` and check no container, image, network or unit is left (and that your photos are still there). This is where two real bugs appeared that no test had: Podman keeps the same image under two names, so one of them was left behind; and the network's own service stayed "active" after the network was removed, so a later reinstall could not start.

## What a good pull request looks like

Show the change in the description itself. See [PR evidence](skills/pr-evidence/SKILL.md)
for capture and redaction tips. You can copy this:

```markdown
## What and why
One or two sentences: what changes, and what problem it solves.

## Evidence
Show screenshots, a short terminal capture or an observable before/after result.
Caption it with what you did and what the reviewer should notice.

## What I ran
- tests/run.sh: 805 passed, 0 failed, 2 skipped (on an Ubuntu 26.04 VM)
- For real: what I did on the VM, and what I saw (for example: installed it, opened the address, removed it, nothing was left)

## What I did NOT check
Anything you could not test: hardware you do not have, a step that needs a phone, and so on.
```

The last section is the one reviewers value most. "I did not check X" is a gift: it tells us where to look. Hiding a gap is the only thing here that counts as a mistake.

## Where a change goes

| You want to... | Do this |
| --- | --- |
| **Add or change a module** | A folder `modules/<name>/` with `module.conf`, `README.md`, `AGENTS.md` and `next-steps.txt`. A container needs `quadlet/<name>.container` and an `env/*.env.example` if it has secrets; a system module needs an installer in `scripts/setup-<name>.sh`. See the two examples above. |
| **Teach the hardware step about a machine** | A folder in `tests/fixtures/machines/<name>/` holding a `root/` folder with copies of `proc/cpuinfo`, `proc/meminfo`, an empty `dev/dri/renderD128` (if the machine has one) and `sys/class/thermal/thermal_zone0/temp`, plus the output of `lspci -nn`, `ss -ltnH`, `ip -o link`, `df -Pk /`, `uname -m` and `systemd-detect-virt` as `lspci.txt`, `ss.txt`, `ip-link.txt`, `df.txt`, `uname-m.txt`, `virt.txt`; then a test in `tests/probe.test.sh`. **A new rule always needs a new fixture.** |
| **Change what a screen says** | `lib/wizard.sh` or the module's `next-steps.txt`. |
| **Change how removal works** | `lib/lifecycle.sh`, with great care: this is the code that deletes things. Read the rules below first. |
| **Fix a bug** | A test that fails first, then the fix. Say how you found it. |
| **Add a module command** | `scripts/<module>.sh`; `dominara exec <module> ...` runs it. |

## The rules that never bend

These exist because getting them wrong would hurt someone's data or privacy. They are not bureaucracy. The full version is in `AGENTS.md` and `docs/PROJECT_CONTEXT.md`.

0. **Do only what the person chose.** The modules a person selects are the whole of what dominara may do: it installs, enables, starts, changes or leaves running nothing that a selected module does not need, and it never makes a change to the machine (a package, a service, a timer, an account, a permission, a setting) that the person has not asked for. A behaviour that is only a convenience (a QR-code tool, Jellyfin updating itself every week, diagnostic tools) is **offered**, with the safe answer as the default, and never done silently. What will be added is shown on the review screen before the person says yes. Before adding a package to an installer, ask: "does the module the person ticked need this to do its job?" If not, it does not go in; a static test fails when an installer installs a package its manifest does not list.

1. **Tests run on a Linux machine you can throw away, never on your own computer.**
2. **No secret is ever printed, logged, committed or put on a command line.** Passwords go in files with mode 600, through standard input or the environment. A test must check this for anything that handles one.
3. **Removal keeps data by default.** Deleting needs a typed name. Nothing is removed that a manifest or receipt does not name, and a link or a mounted drive is never followed.
4. **Be honest about what is tested.** "Not covered" is a section of the pull request, not a failure.
5. **The product's name is in `brand.conf`.** Do not write it into new code or text: read `HS_BRAND_NAME` and `HS_BRAND_COMMAND`.
6. **Images come from `quay.io`, then the project's own `ghcr.io`, and `docker.io` only when nothing else publishes them,** and only when it is the same image (the same `linux/amd64` digest).
7. **Commits:** a short imperative subject, a body that explains *why*, and you as the author. Do not bypass the hooks.

## Licence of your contribution

Dominara is under the [Apache License 2.0](LICENSE). When you open a pull request, you offer your contribution under that same licence (section 5 of the licence says so; no extra form to sign), and you keep the copyright in what you wrote. Only submit work that is yours to share: do not copy in code from a project whose licence does not allow it, and say where anything adapted came from.

## Stuck?

- **"I do not know where to put this."** Open an issue and describe what you want. A maintainer will point you at the right folder.
- **"A test fails and I do not understand it."** Open the pull request anyway (or a draft) and paste the failure: the tests print exactly what they expected and what they got.
- **"I am not sure my idea is welcome."** It is. Ask.
- **Using an AI assistant is fine,** and the repo is written to be read by one (`AGENTS.md`). You are still the author and responsible for what you submit: read every line and run it on a VM.

Please be kind. People here are at every level, and everyone began by not knowing.
