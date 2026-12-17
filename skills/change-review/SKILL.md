---
name: change-review
description: Use for a read-only review of a diff, branch or PR, a scoped codebase audit, or a request to identify technical debt.
---

# Review a change or audit a subsystem

Report findings in the conversation. A review request alone does not
authorize edits, publishing comments, resolving threads or merging.

## Choose one scope

- **Diff or PR:** identify the requested behavior and actual base and head.
  Use `git diff --stat BASE...HEAD` to check scope before reading the patch.
  For local work include staged, unstaged and relevant untracked files.
  Distinguish introduced regressions from pre-existing problems.
- **Audit:** map entry points, scheduled jobs and persistent state in the
  requested area. Start with the costliest failure. Name paths sampled
  and omitted rather than implying exhaustive coverage.
- **Debt:** check a suspected workaround against current callers, tests,
  manifests and decisions. Report its limit and the event that warrants
  replacing it. Check generated units and dynamic dispatch before calling
  anything unused. A TODO count alone is not a prioritization.

## Verify the finding

1. Trace a real input through the caller, shared helper and observable
   result. Check both the wizard and direct CLI when they share an engine.
   Compare what the owner was promised with what the writer actually does.
2. Test a counterexample in a sandbox or show the reachable code path.
   Check relevant boundaries: an empty selection, a second run, a failed
   dependency, a timer overlapping a manual operation. For writes or
   exposure use the relevant [safety checks](../safety-review/SKILL.md).
3. Look for a guard or test that disproves the concern. Label unconfirmed
   questions separately. Recommend reuse only when you can name the
   existing implementation and explain which behavior it preserves.

## Report

Lead with numbered blockers, then nonblocking improvements. For each give
`path:line`, trigger, observed or traced result, owner impact and the
smallest correction with a regression check. Group duplicate symptoms.

Past regression: **Blocker — repair preview writes settings.** The CLI parses
`--dry-run` but the handoff drops it. A stopped service reaches the real
installer. Forward the flag and compare state before and after the preview.

End with checks run and remaining gaps. If nothing is confirmed, say so.
