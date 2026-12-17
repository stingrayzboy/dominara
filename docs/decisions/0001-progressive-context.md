# 0001 — Load project guidance by task

**Accepted.** Loading every operational lesson for every edit obscures the
few rules that matter to a given change. Keep [the root](../../AGENTS.md)
short enough to read on every task. `CLAUDE.md` imports that same entry.

| When adding knowledge | Put it here |
| --- | --- |
| A rule that applies to every change | Root constraints |
| A module-specific failure mode | The owning module's `AGENTS.md` |
| A guarantee shared by several modules | `docs/contracts/` with executable evidence |
| Why a design was chosen, and its tradeoffs | A numbered file in `docs/decisions/` |
| A repeatable procedure | `skills/<task>/SKILL.md` with a trigger and verification steps |

Nested instructions are not automatically loaded for sibling directories.
Every manifest has a guide beside it. Link each guide from the root by
task or service, grouping related links to keep the index short. Read
only the relevant link in a group. A change to the Jellyfin
health command needs the media guide and image validation steps, not the
model catalog or restore procedures. Do not import all guides globally.

For an incident, first add a failing regression test and enforce the
boundary where the action happens. Record the remaining operator decision
or hardware limitation in the closest guide. A documented expectation is
not evidence that the system enforces it.
