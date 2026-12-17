---
name: pr-evidence
description: Use when creating or updating a pull request to show reviewers the actual change in the PR description.
---

# Show the change in the PR description

Put **Evidence** directly below the summary. A reviewer should be able to
see what changed without checking out the branch or opening CI logs.

Check the base, head and existing PR before drafting. Reuse the matching
open PR. Preparing a description does not authorize a push or publication.
For a requested review use [change review](../change-review/SKILL.md).

1. Exercise the changed path on the PR branch with synthetic data in a
   disposable environment. For a comparison, repeat the same steps on the
   base revision with the same inputs and screen size.
2. Choose the clearest evidence for the change:
   - **Graphical UI:** embed screenshots with descriptive alt text. Show
     before and after for a redesign, or the key states of a new flow.
   - **Terminal or wizard:** include a screenshot or a short fenced `text`
     excerpt of actual output. Give the command and keys pressed. Show
     what happens after the choice, including Back or refusal when relevant.
   - **Nonvisual change:** show a failing then passing case, a redacted
     response, a small state diff or a measured result with units.
   - **Documentation:** show the rendered change or an excerpt and verify
     the affected links or instructions.
3. Caption each capture with the action and observed outcome. Remove
   secrets, personal data, private addresses and identifying details before
   uploading. Never substitute a mockup for observed behavior. If capture
   is unavailable, explain why and include the strongest verified result.
4. Include the environment, reproduction steps, test results and untested
   cases using the [PR outline](../../CONTRIBUTING.md#what-a-good-pull-request-looks-like).
    Test counts alone do not demonstrate the change.
5. Check the published description for readable formatting and accessible
   images. Refresh stale evidence after behavior changes, preserving other
    contributors' edits.

## Keep comparisons reproducible

Record the tested revision and fixture. For speed or resource claims give
both measurements, units, workload and run count. Without a comparable
baseline, report the observed value alone. Distinguish a local run from
hosted CI and verify the check belongs to the current head.

For a follow-up, state which reported case the new commit fixes and show
the same case passing. Keep unresolved questions visible.
