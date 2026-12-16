# Reminder R10 validation

Release: WBB Life v139 / Reminder R10. The database SQL in `supabase/reminder-cloud.sql` is a one-time upgrade from R9, not an idempotent installer. Its final API is service-role-only, security invoker; the Edge function verifies the caller with Supabase Auth and supplies the owner ID itself. Public table reads use owner RLS; direct client writes are denied.

Run `node --test tests/reminder-cloud.test.cjs` for the durable outbox tests. Run `tests/reminder-backend.sql` in the project database for transactional fixture tests; all fixtures are rolled back. Verified on the live database: account isolation, import deduplication, optimistic version conflicts, idempotent retries, single schedule with two-device fanout, invalidation of claimed alerts, Pause/Resume/Done/Cancel, and tombstone protection.

An authenticated HTTP integration test used a temporary account and two simulated device IDs against the deployed Edge function. It verified shared reads, recurrence and repeated-alert fields, all terminal state transitions, deletion, and stale import protection. The temporary account and its cloud records were deleted after validation. The complete inline Reminder script was also exercised in two simulated DOM instances, including push-disabled synchronization and account switching. These are backend and DOM tests, not real browser, iPhone or APNs delivery tests.

Migration imports records by stable reminder ID, retaining the original R9 localStorage key as a backup. Each old device must open Reminder once while signed into its original account. Existing server tasks seed the cloud on first adoption; late imports cannot overwrite newer edits or tombstones. Conflicting edits are retained in that account's local `conflicts` recovery array. Independently created reminders with different IDs remain separate records.

Physical-device acceptance is pending: open each old device, verify R10, compare records on two iPhones and a Mac, create/edit/delete a future reminder, test Pause/Resume/Done/Cancel, repeating reminders and repeated alerts, then test offline edits followed by reconnection. Confirm notification permission separately on each device and check lock-screen delivery. Server acknowledgments stop future dispatch; a push already handed to the OS cannot be recalled. Offline changes take effect on other devices after reconnection and sync.

Security advisors after the schema change reported only the two pre-existing warnings: leaked-password protection disabled and pg_net in public. No unrelated configuration was changed.
