# Safety invariants and evidence

Each row names a boundary and at least one sandbox test that must **pass**
in the full suite. `tests/run.sh` checks these IDs against successful test
results. Renaming, skipping or dropping a listed test breaks the full run.
For a focused run, use `bash tests/local-ci.sh` followed by the area before
the colon. Add a regression case at the boundary when changing a guarantee.

| Invariant | Enforcement and scope | Required evidence |
| --- | --- | --- |
| Credentials | Index scan reports paths only. Drift masks credential values before printing diffs. | `safety:scanner_rejects_staged_secrets_without_echoing_them` `safety:index_passes_secret_and_image_policy` `drift:mask_hides_values_after_secret_looking_names` |
| Ownership | Private data and configuration use literal manifest roots. Refuse links, mounts and overlaps; verify copy contents before deletion. | `lifecycle:removal_preserves_unowned_empty_directories_and_retained_roots` `lifecycle:configuration_cannot_claim_retained_data` `lifecycle:a_mounted_drive_in_a_data_folder_is_never_crossed` `lifecycle:a_symlinked_parent_of_module_data_is_never_followed` `lifecycle:same_size_copy_corruption_prevents_deletion` `lifecycle:copy_cannot_land_inside_a_later_deletion_target` |
| Shared media storage | Borrowed libraries and download staging cannot be mistaken for service-owned deletion roots; storage preflight refuses unsafe mount, owner, permission and link states. | `shared-storage:missing_shared_mount_is_refused` `shared-storage:wrong_owner_is_refused` `shared-storage:read_only_library_storage_is_refused` `shared-storage:symlinked_shared_path_is_refused` `shared-storage:missing_completed_category_is_refused` `radarr:media_owner_cannot_delete_movies_while_radarr_borrows_the_library` `radarr:removing_radarr_first_leaves_the_media_library_for_media_owner` |
| Authorization | Require consent for the whole removal and each destructive target before writing receipts. | `lifecycle:no_mutation_before_whole_batch_authorization` |
| Lifecycle serialization | A machine-wide kernel lock serializes module changes; a durable operation record survives interruption and only the matching safe retry clears it. | `module:concurrent_lifecycle_request_is_refused_without_mutating_while_lock_is_held` `module:sigterm_leaves_recovery_record_and_matching_retry_clears_it` `module:sigint_and_simulated_crash_release_lock_but_preserve_recovery_record` `module:interrupted_operation_refuses_different_mutation_and_reports_safe_retry` |
| MCP authorization | Every MCP handler passes the server-side identity gate; EXECUTE is disabled by default and any approval is exact-operation, principal, session, short-expiry and one-use bound. | `mcp-observe:mcp_authorization_boundary_fails_closed` |
| MCP resource bounds | The optional stdio process has explicit memory, CPU, task, request, response, timeout and concurrency bounds; missing launch prerequisites fail closed. | `mcp-observe:mcp_launcher_applies_transient_resource_limits` `mcp-observe:mcp_launcher_refuses_missing_environment` `mcp-observe:mcp_launcher_refuses_missing_user_runtime` `mcp-observe:mcp_launcher_refuses_missing_user_bus_socket` `mcp-observe:mcp_launcher_refuses_when_systemd_run_is_missing` `mcp-observe:mcp_requests_reject_oversize_and_enforce_four_call_limit` `mcp-observe:tool_deadline_prevents_late_child_and_stops_running_child` `mcp-observe:concurrent_tool_calls_keep_audit_chain_intact` |
| MCP audit | Audit records stay private and tamper-evident; required audit and verification failures prevent mutation or a success report. | `mcp-observe:mcp_audit_records_are_private_and_tamper_evident` `mcp-observe:mcp_execution_refuses_when_audit_or_verification_is_unavailable` |
| Preview | Compare tree content, modes, names, links, empty directories and simulated service/container state; also check attempted calls. | `lifecycle:the_plan_comes_first_and_a_dry_run_changes_nothing` `deploy:dry_run_changes_nothing_and_says_so` |
| Images | Require version tags or complete SHA-256 digests in tracked Quadlets, image overrides and CI Containerfiles. Check the staged Docker build file and context before running Podman. | `safety:image_policy_rejects_floating_duplicate_and_malformed_pins` `safety:index_passes_secret_and_image_policy` `safety:hook_checks_staged_docker_build_before_running_podman` |
| Postconditions | Verify container absence and deleted paths before recording removal. Check each restarted service and reject a failed deployment preview. | `lifecycle:verified_removal_requires_absent_data_and_a_readable_inventory` `deploy:every_restarted_service_must_be_active` `deploy:failed_preview_never_proceeds_to_apply` |
| Backup disk formatting | Resolve a stable by-id path; require readable model, serial and capacity; revalidate mapping, attributes and mount state before each format command. | `setup-backup:disk_identity_guard_refuses_device_remapping_before_writer` `setup-backup:disk_identity_guard_refuses_changed_device_attributes_before_writer` `setup-backup:disk_identity_capture_refuses_missing_serial_or_stable_id` `setup-backup:disk_identity_guard_refuses_mounted_descendants_before_writer` `setup-backup:each_destructive_formatter_call_is_inside_the_identity_guard` |
| Isolation | CI checks effective capabilities, user, network and privilege restrictions at entry. Remote provisioning and deployment writes need the exact target. | `deploy:remote_writes_require_exact_target_before_connecting` `safety:ci_rejects_inherited_target` |
| Upgrade | A declined or previewed app upgrade changes nothing; eligible pins are pulled before unit writes, only selected units restart, and failed health verification is reported with the saved units retained. | `upgrade:decline_changes_nothing` `upgrade:patch_update_backs_up_and_restarts_only_the_candidate` `upgrade:a_failed_pull_leaves_units_and_services_unchanged` `upgrade:failed_health_check_reports_failure_and_keeps_the_unit_backup` `upgrade:major_or_minor_changes_are_reported_for_manual_review` |

## Limits

The index scanner detects known patterns, not arbitrary secrets or past
commits. Version tags can move; use a digest when immutability is required.
The target confirmation is a wrong-host guard, not authentication. SSH
access control and owner approval remain necessary. Read-only remote
previews still contact the selected target. The filesystem checks assume
no concurrent changes by another writer. The test harness models services;
real host and restore checks require a disposable VM. An active unit does
not establish application readiness.
