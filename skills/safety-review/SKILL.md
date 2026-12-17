---
name: safety-review
description: Use for changes that can delete or expose data, alter privileges, contact hosts, change services, or handle credentials.
---

# Review a safety boundary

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
6. Run the relevant [safety checks](../../docs/contracts/safety.md).
   Report location, failing condition, impact and the missing evidence.
   List unverified host behavior separately from sandbox results.
