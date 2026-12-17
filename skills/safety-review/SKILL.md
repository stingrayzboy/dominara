---
name: safety-review
description: Use for changes that can delete or expose data, alter privileges, contact hosts, change services, or handle credentials.
---

# Review a safety boundary

For a review, report findings without changing the checkout. For a fix,
put the regression test at the boundary that can actually refuse the write.
Use the matching checks below; a UI prompt alone cannot secure a direct call.

1. Identify the actor, target host, selected modules, resources and last
   reversible step. Trace the CLI down to the actual writer. Check direct
   calls as well as the wizard. Confirm the dry and real plans agree.
2. Look for writes before consent: inferred receipts, directories, settings,
   service calls, package operations and remote copies. Snapshot state
   before and after dry-run, refusal, bad confirmation and partial failure.
3. Check `lib/lifecycle.sh` against manifests and existing receipts. Test
   links in every parent, nested mounts, borrowed roots, another owner's
   files, interrupted removal and copy verification failure. Use synthetic
   data in a disposable environment. Keep recovery records on failure.
4. Trace credentials through arguments, stdin, generated files, journals,
   errors, diagnostics and diffs. Use synthetic canaries; fail on disclosure
   without echoing the match. Never inspect real keys or paste raw diffs
   containing credentials. Use `scripts/db.sh` for database password changes
   so all consumers are updated together.
5. Force the command to report success while leaving the resource unchanged,
   then force the verifier to fail. Both must prevent a success report.
   Preserve pipeline failures: `grep -q` can close a pipe early under
   `pipefail`; capture the producer's result first.
6. Run `bash tests/local-ci.sh` with the areas named in the
   [safety contract](../../docs/contracts/safety.md). The full suite checks
   the evidence map; a targeted run only checks the named suites.

## What counts as evidence

- **Refusal or preview:** compare state with `lc_snapshot` from
  `tests/lib_lifecycle.sh` in lifecycle fixtures. Also assert no mutating
  calls: a stop followed by a restart can leave the same final state.
- **Interrupted operation:** name the allowed partial changes, verify the
  recovery marker and retry in the fixture. Check the original data after
  retry, not just the exit code.
- **Review result:** rank by owner impact. Give `path:line`, the triggering
  input, expected and actual state, and a regression check. Separate
  simulated evidence from unverified host behavior.
