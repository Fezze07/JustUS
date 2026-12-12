# JustUS — Fixing Phase · Master Todo List

> **Purpose**: the live worklist for verified defects. Previously archived closed work is recorded in [`docs/fixing-phase-log.md`](docs/fixing-phase-log.md) (§ Outcome by phase, § Item index, § Decisions of record).
> **This file is tracked and committed with each fix.** Rules for working an item: `.agents/skills/fix-workflow/SKILL.md`.
> **How to use**: tick `[ ]` → `[x]` as you complete an item. Each item lists the source doc(s), target `file:line`, the exact defect, the concrete fix and acceptance criteria.
>
> **Priority tags**:
> - 🔴 `CRITICAL` — breaks core flows or leaks data for real users
> - 🟠 `HIGH` — significant functional defect / security gap
> - 🟡 `MEDIUM` — degraded UX / correctness under specific conditions
> - 🟢 `LOW` — cleanup, dead code, docs, test coverage

**Latest audit baseline (2026-11-24, branch `dev`)**: Flutter analysis clean and **439 tests passed**; `Backend/npm test` **305 passed / 27 suites**, lint 0 errors / 4 warnings; backend syntax and circular-dependency checks passed; duplication scan exited 0 (with reported clones). `npm run validate` could not start in this Windows PowerShell environment because `bash` is unavailable. SQL scripts were not run locally (no `bash` or `psql`); read-only checks against the linked Supabase project are documented in the audit. The Android debug build did not complete with the installed JDK 26; a build on the CI's JDK 21 and a signed release build remain unverified.

---

## Phase 0 — Ground truth & safety net

- [ ] **0.1 Re-run the baseline before touching anything**
  - Commands: `cd Flutter && flutter analyze && flutter test`; `cd Backend && npm test && npm run check && npm run madge:circular`; root `npm run scan:duplicates`.
  - `npm run validate` currently stops before checks on this Windows host because it invokes `bash`; SQL tests were not run locally.
  - Acceptance: the baseline is reproducible in the chosen CI environment, including SQL tests, and any runner limitations are resolved or documented.

- [ ] **0.2 Confirm the migration/apply path before any SQL item**
  - `supabase/schemas/**` is the source of truth; there are no tracked migrations. Applying a schema change means `npx supabase@3.5.0 db query --remote --yes --file <script>.sql` (fix-workflow §1.9).
  - Acceptance: the linked project is reachable, or every Phase 21 item is explicitly left `Unverified` with the query that still needs to run.

# Phase 41 - Implement a soft delele mechanism for media

### 41.1 Add a nullable soft-delete timestamp to `drive_items` (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-11, on `dev`)** — Added `deleted_at timestamp with time zone` (nullable, no default) to `supabase/schemas/public/tables/drive_items.sql`, between `updated_at` and `partnership_id`. No new trigger: the existing `set_public_drive_items_updated_at` still owns `updated_at`. Extended `supabase/test/updated_at_triggers.test.sql`: section A now pins the column type/nullability/no-default and an enabled `set_public_drive_items_updated_at`; new section F proves existing and newly inserted rows keep `deleted_at = NULL` and that setting it through `service_role` advances `updated_at`. Updated `docs/supabase/schema/doc.md` and `docs/features/shared-drive/doc.md`. · **Verification**: remote defect confirmed before the change (`information_schema` had no `deleted_at`); applied `ALTER TABLE public.drive_items ADD COLUMN deleted_at timestamp with time zone` to the linked project with `npx supabase@3.4.0 db query --remote --yes --file …`; `updated_at_triggers.test.sql` passed on the remote (sections pre-flight, A, A2, B–F); live `information_schema` reports `timestamp with time zone` / `YES` / no default and `pg_trigger` reports `set_public_drive_items_updated_at` enabled (`O`); `node scripts/generate_pgdelta_manifest.js --check` up to date. · **Residual**: this item only persists the timestamp — existing delete routes still hard-delete, and `v_drive_dashboard`/`drive_change_probe` still return soft-deleted rows until 41.2/41.3; no Flutter or backend behavior changed, and no local `psql` run was possible (remote only).
- **Sources**:
  - `supabase/schemas/public/tables/drive_items.sql`
  - `docs/supabase/schema/doc.md` — `drive_items` schema.
  - `docs/features/shared-drive/doc.md` — Database Layer.
- **Files**:
  - `supabase/schemas/public/tables/drive_items.sql`
  - `supabase/test/updated_at_triggers.test.sql`
  - `docs/supabase/schema/doc.md`
  - `docs/features/shared-drive/doc.md`
- **Defect**:
  - `public.drive_items` currently has no `deleted_at` column.
  - The database cannot persist a deletion timestamp while retaining the original row.
  - The table already has an existing `BEFORE UPDATE` trigger (`set_public_drive_items_updated_at`) that automatically updates `updated_at` through `util_set_updated_at()`.
- **Fix**:
  1. Add a nullable `deleted_at TIMESTAMPTZ` column to `public.drive_items`, following the existing schema formatting conventions.
  2. Do not assign a non-NULL default. Existing rows and newly inserted rows must have `deleted_at = NULL` unless explicitly updated.
  3. Preserve the existing `set_public_drive_items_updated_at` trigger without introducing another trigger or manually managing `updated_at`.
  4. Extend `supabase/test/updated_at_triggers.test.sql` to verify:
     - `deleted_at` exists with type `timestamp with time zone`.
     - The column is nullable and has no default value.
     - Existing and newly inserted records have `deleted_at = NULL` when no value is supplied.
     - Updating `deleted_at` automatically advances `updated_at` through the existing trigger.
     - The existing trigger remains enabled.
  5. Update the Supabase schema documentation and Shared Drive documentation to include the new nullable column and its purpose.
  6. Apply the schema change to the linked Supabase database and verify that the remote schema matches the repository definition.
  7. Do not modify existing deletion routes, RLS policies, views or client-side filtering in this item; those changes belong to separate phases.
- **Acceptance**:
  - `public.drive_items.deleted_at` exists as a nullable `TIMESTAMPTZ` column without a non-NULL default.
  - Existing records remain unchanged and have `deleted_at = NULL`.
  - New records default to `deleted_at = NULL`.
  - Updating `deleted_at` automatically updates `updated_at` through `set_public_drive_items_updated_at`.
  - No additional timestamp trigger or duplicated timestamp-management logic is introduced.
  - `supabase/test/updated_at_triggers.test.sql` passes, with all test fixtures rolled back.
  - The linked Supabase database and repository schema are consistent.
  - Both affected documentation files accurately describe the new column.

  ### 41.2 Create separate active and deleted Drive views (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-11, on `dev`)** — Added `supabase/schemas/public/views/v_drive_active_items.sql` (the `v_drive_dashboard` query plus `d.deleted_at IS NULL`, same 11 columns, favorite and reaction aggregation preserved) and `v_drive_deleted_items.sql` (`d.deleted_at IS NOT NULL`, only `id`, `partnership_id`, `name`, `metadata`, `updated_at`, `deleted_at`). Both are `security_invoker=true`, filter with `partnership_is_member`, revoke `PUBLIC`/`anon`/`authenticated` and grant `SELECT` to `authenticated` only; `service_role` keeps its default table grants. `v_drive_dashboard` is untouched. Regenerated `supabase/schemas/.pgdelta-export.json`. Extended `rls_accepted_partnership_only.test.sql` (deleted/favorite/reaction fixtures; E keeps the legacy view check, E2/E3 assert filters, exact column sets, `is_favorite` and `reactions`, E4 pins `security_invoker`; anon gets 42501 on both), `rls_anon_blocked.test.sql` (both views rejected for anon) and `rls_policy_matrix.test.sql` (new 13b: authenticated-only `SELECT`, no client writes, `security_invoker`). Updated `docs/supabase/schema/doc.md`, `docs/supabase/database-logic/doc.md` and the view grants note in `docs/supabase/rls/doc.md`. · **Verification**: created both views on the linked project with `npx supabase@3.4.0 db query --remote --yes --file …`; `rls_accepted_partnership_only.test.sql`, `rls_anon_blocked.test.sql` and `rls_policy_matrix.test.sql` all passed on the remote; a live catalog query reports `reloptions = {security_invoker=true}`, `anon SELECT = false`, `authenticated SELECT = true` / `INSERT = false` for both, and the columns match the expected lists; `node scripts/generate_pgdelta_manifest.js --check` is up to date. · **Residual**: `v_drive_dashboard` still returns tombstones and remains the Flutter consumer until 41.3 migrates it; no Flutter or backend code changed, so soft-deleted items still appear in the app until 41.3.
- **Sources**:
  - `supabase/schemas/public/views/v_drive_dashboard.sql`
  - `supabase/schemas/public/tables/drive_items.sql` (41.1)
- **Files**:
  - `supabase/schemas/public/views/v_drive_active_items.sql`
  - `supabase/schemas/public/views/v_drive_deleted_items.sql`
  - `supabase/test/rls_accepted_partnership_only.test.sql`
  - `supabase/test/rls_anon_blocked.test.sql`
  - `docs/supabase/schema/doc.md`
  - `docs/supabase/database-logic/doc.md`
- **Defect**: The existing `v_drive_dashboard` returns all partnership items without distinguishing active and soft-deleted records. The application needs separate, purpose-specific views so normal Drive queries never retrieve tombstones and synchronization can retrieve only deleted item IDs and the metadata needed for cache invalidation.
- **Fix**:
  1. Create `v_drive_active_items` by reusing the existing `v_drive_dashboard` query and preserving its current output structure, including `is_favorite`, aggregated `reactions` and `metadata`. Add `d.deleted_at IS NULL` to its filters.
  2. Create `v_drive_deleted_items` with `d.deleted_at IS NOT NULL`. Keep this view lightweight: expose only the columns required for tombstone synchronization and media-cache invalidation:
     - `id`
     - `partnership_id`
     - `name`
     - `metadata` (to obtain the thumbnail key)
     - `updated_at` (for incremental checkpoint filtering and deterministic ordering)
     - `deleted_at` (the deletion timestamp).
     Do not include favorite calculations, reaction aggregation or other gallery-only fields.
  3. Set `security_invoker = true` on both views and preserve the existing partnership membership condition (`public.partnership_is_member(d.partnership_id)`). The underlying `drive_items` RLS policies must continue enforcing partnership isolation.
  4. Revoke unnecessary access from `PUBLIC` and `anon`. Grant `SELECT` to `authenticated` only, following the existing authenticated-client and RLS access model. Do not introduce additional client write permissions.
  5. Extend the existing SQL RLS tests to verify:
     - `v_drive_active_items` returns only rows with `deleted_at IS NULL`.
     - `v_drive_deleted_items` returns only rows with `deleted_at IS NOT NULL`.
     - The active view preserves its existing columns, favorite status and reaction aggregation.
     - The deleted view exposes the required tombstone and media-key fields without unnecessary aggregations.
     - Both views enforce accepted-partnership isolation.
     - Both views use `security_invoker = true`.
     - Anonymous users cannot access either view.
  6. Update Supabase schema and database-logic documentation to describe both views, their distinct purposes, exposed columns and access restrictions.
  7. Keep `v_drive_dashboard` temporarily, unchanged, so existing Flutter consumers continue working until Phase 41.3 migrates them. Remove the legacy view in 41.3, after all active consumers have moved to the replacement views.
  8. Do not modify `drive_change_probe()` or `favorites_change_probe()` in this item. Their soft-delete semantics are handled separately in Phase 41.7.

- **Acceptance**:
  - `v_drive_active_items` returns exclusively active Drive items and preserves the existing gallery output structure, including favorites and reactions.
  - `v_drive_deleted_items` returns exclusively soft-deleted items and exposes only the fields required for incremental tombstone reconciliation and media-cache invalidation.
  - Both views use `security_invoker = true` and enforce the existing partnership RLS restrictions.
  - Only authenticated clients receive the required read access; anonymous access is denied.
  - No client write permissions, additional RPCs or unnecessary view aggregations are introduced.
  - `v_drive_dashboard` remains available temporarily until Phase 41.3.
  - Relevant SQL RLS tests pass and documentation accurately describes both views.
  - `drive_change_probe()` and `favorites_change_probe()` remain unchanged in this phase.

### 41.3 Migrate Drive consumers and remove `v_drive_dashboard` (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-11, on `dev`)** — `DriveRepository` now reads `v_drive_active_items` for gallery, incremental and favorites queries (filters, ordering, pagination and `DriveItem` mapping unchanged) and no longer touches the legacy view. Both `fetchChangeProbe()` and `fetchFavoriteChangeProbe()` call their RPC directly; the `PGRST202` view/direct fallbacks and the now-unused `_isMissingProbeFunction` helper are gone, so a missing RPC surfaces as a `GenericError` through `tryCall`/`ResultWrapper`. Removed `supabase/schemas/public/views/v_drive_dashboard.sql` and regenerated `supabase/schemas/.pgdelta-export.json` (84 files; both replacement views remain, legacy entry removed). SQL tests now target only the two views: `rls_accepted_partnership_only.test.sql` drops the legacy E check and renumbers the view assertions, `rls_anon_blocked.test.sql` drops the legacy check, `rls_policy_matrix.test.sql` removes `v_drive_dashboard` from §13 (13b already pins the new views). Updated the model comments plus `docs/features/shared-drive`, `docs/supabase/{schema,database-logic,rls}`, `docs/app/{realtime,architecture,storage-and-caching}` and `docs/backend/api-architecture`; the probe comments in `drive_change_probe.sql` / `drive_reaction_touch.test.sql` no longer name the dropped view. · **Verification**: `flutter analyze` clean; `flutter test test/drive_incremental_cursor_test.dart` 6 passed (including two new tests asserting both probes return `GenericError` and never call `from()`); the 11 Drive test files pass (57 tests); removed the view on the linked project with `DROP VIEW public.v_drive_dashboard` and re-applied `drive_change_probe.sql` (comment-only change); the remote now lists only `v_active_partnership`, `v_drive_active_items` and `v_drive_deleted_items`, and neither probe mentions the legacy view; `rls_accepted_partnership_only.test.sql`, `rls_anon_blocked.test.sql` and `rls_policy_matrix.test.sql` passed on the remote; `node scripts/generate_pgdelta_manifest.js --check` is up to date. · **Residual**: tombstones are still not consumed anywhere (41.5) and the backend delete route still hard-deletes until 41.4, so the deleted view is exercised only by tests; probe timestamp/count semantics remain unchanged (41.6).
- **Dependencies**:
  - 41.1 — Add `deleted_at` to `drive_items`.
  - 41.2 — Create `v_drive_active_items` and `v_drive_deleted_items`.
- **Sources**:
  - `Flutter/lib/features/drive/drive_repository.dart`
  - `supabase/schemas/public/views/v_drive_dashboard.sql`
  - `supabase/schemas/.pgdelta-export.json`
- **Files**:
  - `Flutter/lib/features/drive/drive_repository.dart`
  - `Flutter/lib/features/drive/drive_models.dart` — only if view-related model comments or mappings need updating.
  - `Flutter/test/drive_incremental_cursor_test.dart`
  - `supabase/test/drive_reaction_touch.test.sql`
  - `supabase/test/rls_accepted_partnership_only.test.sql`
  - `supabase/test/rls_anon_blocked.test.sql`
  - `supabase/schemas/public/views/v_drive_dashboard.sql` (remove)
  - `supabase/schemas/.pgdelta-export.json`
  - `docs/features/shared-drive/doc.md`
  - `docs/supabase/rls/doc.md`
  - `docs/app/realtime/doc.md`
  - `docs/app/architecture/doc.md`
  - `docs/backend/api-architecture/doc.md`
- **Defect**:
  - Existing Drive repository queries still depend on `v_drive_dashboard`, preventing the new views from becoming the canonical Drive data interface.
  - `DriveRepository.fetchChangeProbe()` contains a fallback that queries the legacy view when `drive_change_probe()` is unavailable.
  - `fetchFavoriteChangeProbe()` also contains a legacy direct-query fallback that does not reproduce the required active-item semantics.
  - The schema manifest and current documentation still identify `v_drive_dashboard` as the canonical Drive view.
- **Fix**:
  1. Migrate all normal Drive gallery, active incremental and favorites queries in `DriveRepository` to `v_drive_active_items`. Preserve the existing query filters, ordering, pagination and `DriveItem` mapping. Favorites must continue filtering with `is_favorite = true`.
  2. Keep tombstone reads separate from the active repository methods. Their implementation through `v_drive_deleted_items` belongs to 41.5; do not expose deleted records through gallery, favorites or normal active-item queries.
  3. Remove the fallback from `fetchChangeProbe()` that queries `v_drive_dashboard` when `drive_change_probe()` is missing. Require the existing RPC and propagate a structured repository error if it is unavailable; do not silently substitute a view query or advance the synchronization checkpoint after a failed probe.
  4. Remove the direct-query fallback from `fetchFavoriteChangeProbe()` as well. Require `favorites_change_probe()` so the repository cannot silently use a count that includes favorites associated with soft-deleted items. Preserve RPC error handling through the existing `ResultWrapper` mechanism.
  5. Do not modify the SQL semantics of `drive_change_probe()` or `favorites_change_probe()` in this phase. Their soft-delete timestamp and count behavior is handled separately in 41.6.
  6. Keep the existing `DriveItem` model and JSON mapping wherever the replacement active view preserves the same output structure. Update model comments only when they explicitly reference the legacy view. Do not introduce model changes or conversions that are not required by the new view contract.
  7. Update SQL tests and current documentation to reference `v_drive_active_items` and `v_drive_deleted_items` according to their respective responsibilities. Preserve coverage for reaction aggregation, favorite status, partnership isolation and anonymous access restrictions.
  8. Search the repository for database dependencies and active consumers of `v_drive_dashboard`. Migrate or remove every current application, test, SQL and documentation reference before dropping the view. Preserve intentional historical references in `docs/fixing-phase-log.md`.
  9. Remove `supabase/schemas/public/views/v_drive_dashboard.sql` and remove its entry from both `loadOrder` and `files` in `supabase/schemas/.pgdelta-export.json`. Ensure both replacement views are included in the manifest in the correct dependency order. Regenerate and validate the manifest using the existing `scripts/generate_pgdelta_manifest.js` workflow instead of editing generated metadata independently.
  10. Apply the schema changes to the linked Supabase database only after all known consumers and dependent database objects have been migrated. Drop the legacy view without using `CASCADE`; resolve any remaining dependencies explicitly. Verify that both replacement views exist, expose the expected columns and security settings, and that `v_drive_dashboard` is no longer present.
  11. Run the relevant Flutter tests, SQL RLS tests and manifest validation. Update the Shared Drive, Supabase RLS, Realtime, application architecture and backend API documentation to describe the replacement views and the removal of the legacy interface.
- **Acceptance**:
  - All normal active Drive gallery, incremental and favorites queries use `v_drive_active_items`.
  - Tombstone reads remain separate and use `v_drive_deleted_items` through the repository method introduced in 41.5.
  - The existing `DriveItem` model remains compatible with the active view without unnecessary structural changes.
  - Neither probe uses a legacy view or direct-query fallback; missing RPCs produce repository errors rather than silently returning incomplete results.
  - The SQL probe definitions and their soft-delete semantics remain owned by Phase 41.6.
  - No active application code, SQL, tests or current documentation references `v_drive_dashboard`; intentional historical references in `docs/fixing-phase-log.md` may remain.
  - Both replacement views are present in `supabase/schemas/.pgdelta-export.json` and the generated manifest is up to date.
  - The remote database contains both replacement views and no longer contains `v_drive_dashboard`.
  - Existing Drive gallery, favorites, reaction, synchronization and RLS behavior remains covered by passing relevant tests.
  - Current documentation accurately describes the new database architecture and view responsibilities.

  ### 41.4 Replace physical Drive deletion with backend soft deletion (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-11, on `dev`)** — `deleteMediaController` now selects `id, partnership_id, deleted_at` and soft-deletes with `UPDATE drive_items SET deleted_at = <now>`, re-asserting `id` and `partnership_id` and adding `.is("deleted_at", null)` so an existing timestamp is never overwritten. Missing and already soft-deleted rows keep the 200 no-op, non-members keep `AUTH-FAIL-004`, and a failed update keeps `DB-WRITE-001`. Deleted `purgeR2Object`/`storageKeysToPurge` and the imports they alone used (`isConfigured`, `deleteObject`, `logError`), so the R2 object/thumbnail and the favorites/reactions rows survive the delete. `Backend/test/media.routes.test.js` replaces the five physical-delete/R2-cleanup cases with soft-delete, already-deleted idempotency, update-failure, partnership isolation and R2-absence assertions; `Backend/test/support/mockSupabase.js` gains `is()`. Updated `docs/features/shared-drive/doc.md` and `docs/backend/api-architecture/doc.md`. · **Verification**: `npx jest test/media.routes.test.js` 38 passed; full suite `npx jest` 35 suites / 409 tests passed. · **Residual**: the soft-deleted row still references its R2 keys, so the 24 h orphan sweep will not reclaim them; permanent cleanup (41.9) and tombstone consumption (41.5/41.7) remain open, and `docs/audits/media-delete-audit.md` / `docs/audits/data-retention.md` are rewritten in 41.10.
- **Sources**:
  - `Backend/features/media/media.controller.js` — `deleteMediaController()`.
  - `Backend/features/media/media.routes.js` — existing DELETE endpoint middleware chain.
  - `docs/audits/media-delete-audit.md`.
- **Files**:
  - `Backend/features/media/media.controller.js`
  - `Backend/test/media.routes.test.js`
  - `docs/features/shared-drive/doc.md`
  - `docs/backend/api-architecture/doc.md`
- **Defect**:
  - `deleteMediaController()` currently executes a physical `DELETE` on `drive_items`, triggering cascades on related records.
  - It subsequently calls `purgeR2Object()`, permanently deleting the original media file and its thumbnail.
  - This behavior is incompatible with the new soft-delete model introduced by `deleted_at` (41.1), which must preserve deleted records and their media until permanent cleanup.
- **Fix**:
  1. Include `deleted_at` in the initial `drive_items` lookup.
  2. Preserve the existing idempotent behavior: a missing or already soft-deleted item must return HTTP 200 without repeating deletion operations.
  3. Preserve the existing partnership membership validation (`isPartnershipMember`) and `AUTH-FAIL-004` error handling.
  4. Replace the database `DELETE` with an `UPDATE` setting `deleted_at` to a non-NULL timestamp. Reassert both the item ID and partnership ID in the update predicate, and avoid overwriting an existing deletion timestamp.
  5. Preserve the existing `DB-WRITE-001` error handling for failed database updates.
  6. Remove the immediate `purgeR2Object()` call from the soft-delete operation. Preserve the original R2 object and thumbnail for the deleted-items lifecycle and subsequent permanent cleanup.
  7. Keep the existing endpoint, request payload, response contract and middleware chain unchanged: authentication, capability, rate limiting, HMAC signature and request validation.
  8. Extend `Backend/test/media.routes.test.js` to verify successful soft deletion, idempotency, partnership isolation, database errors and the absence of R2 deletion.
  9. Update the Shared Drive and backend API documentation to describe the new behavior.
- **Acceptance**:
  - `POST /api/v1/media/delete` continues using the same endpoint and security middleware.
  - Authorized requests update `deleted_at` instead of physically deleting the database row.
  - The partnership ID is reasserted in the UPDATE predicate.
  - Missing and already deleted records return HTTP 200 without additional mutations.
  - Unauthorized requests return `AUTH-FAIL-004` without modifying database records or R2 objects.
  - The original R2 object and thumbnail remain available after soft deletion.
  - Existing favorites and reactions are not removed through foreign-key cascades.
  - Database failures preserve the existing structured error response.
  - Backend regression tests pass and affected documentation reflects the new lifecycle.

  ### 41.5 Add paginated incremental tombstone reads to DriveRepository (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-11, on `dev`)** — Added `DriveItemTombstone` (id, `content` = `name`, `contentThumb` from `metadata.thumbnail`, `updatedAt`, `deletedAt`) and `DriveRepository.fetchDeletedDriveItemsIncremental({limit = drivePageSize, offset = 0})`, which reads only `v_drive_deleted_items` and selects `id, name, metadata, updated_at, deleted_at`. It reuses `CacheService.kDriveItems`: a valid checkpoint applies the inclusive `gte('updated_at', checkpoint)` bound with `updated_at`/`id` ascending and a bounded `.range()`; `null`/empty/`kCheckpointEmpty` returns an empty list without a query; an unparseable checkpoint returns a `GenericError` (from an `AppError`) without a query. The method never writes the checkpoint, and gallery/favorites still read only `v_drive_active_items`. Extended `Flutter/test/drive_incremental_cursor_test.dart` with 5 tests (view/columns/order/range mapping and checkpoint preserved, custom limit/offset, null, `EMPTY`, malformed) and updated `docs/features/shared-drive/doc.md` plus the `kDriveItems` row in `docs/app/storage-and-caching/doc.md`. · **Verification**: `flutter analyze` clean; `flutter test test/drive_incremental_cursor_test.dart` 11 passed (6 existing + 5 new); all 12 Drive test files 68 passed. · **Residual**: no caller yet — tombstone reconciliation is 41.7 — and `drive_change_probe().item_count` still counts tombstones until 41.6.
- **Dependencies**:
  - 41.2 — `v_drive_active_items` and `v_drive_deleted_items`.
  - 41.3 — Migration of active Drive consumers.
- **Sources**:
  - `Flutter/lib/features/drive/drive_repository.dart` — `fetchDriveItems()`, `fetchDriveItemsIncremental()`, `fetchFavoriteDriveItems()`.
  - `Flutter/lib/features/drive/drive_models.dart` — existing `DriveItem` model.
  - `Flutter/lib/core/local_storage/cache_service.dart` — `CacheService.kDriveItems`.
  - `supabase/schemas/public/views/v_drive_active_items.sql` and `v_drive_deleted_items.sql` — views introduced in 41.2.
- **Files**:
  - `Flutter/lib/features/drive/drive_repository.dart`
  - `Flutter/lib/features/drive/drive_models.dart` — add a lightweight typed tombstone model if needed.
  - `Flutter/test/drive_incremental_cursor_test.dart`
  - `docs/features/shared-drive/doc.md`
  - `docs/app/storage-and-caching/doc.md`
- **Defect**:
  - The current repository has no dedicated query for deleted Drive records.
  - Once normal Drive queries use `v_drive_active_items`, soft-deleted records are no longer returned by the active incremental query and cannot notify the synchronization layer.
  - The existing `CacheService.kDriveItems` checkpoint and 30-item pagination already provide the required synchronization infrastructure; separate checkpoint storage or pagination abstractions would duplicate existing code.
  - Querying `v_drive_deleted_items` without a valid checkpoint would retrieve the entire retained tombstone history unnecessarily, including records that a newly initialized client does not need to reconcile.
- **Fix**:
  1. Keep regular gallery, full-refresh and favorites queries restricted to `v_drive_active_items`, as migrated in 41.3. Do not expose tombstones through those methods.
  2. Add `fetchDeletedDriveItemsIncremental({limit = drivePageSize, offset = 0})` to `DriveRepository`. Query exclusively `v_drive_deleted_items` and explicitly select only the fields required for reconciliation and cache invalidation: `id`, `name`, `metadata`, `updated_at` and `deleted_at`.
  3. Return tombstones separately from `DriveItem` results. Reuse `drive_models.dart` for a small typed `DriveItemTombstone` model if needed, containing the item ID, original storage key (`name`), thumbnail key derived from `metadata`, `updated_at` and `deleted_at`. Do not construct a regular `DriveItem` from the reduced tombstone projection or include tombstones in gallery and favorites lists.
  4. Reuse `CacheService.kDriveItems` as the sole incremental cursor. Read the existing checkpoint using the same validation and filtering semantics as `fetchDriveItemsIncremental()` and apply the inclusive `gte('updated_at', checkpoint)` filter when it contains a valid timestamp.
  5. When the checkpoint is `null` or `CacheService.kCheckpointEmpty`, return a successful empty tombstone result immediately without issuing a Supabase query. Do not retrieve the unfiltered tombstone history during initial synchronization; the existing initial active-Drive loading flow establishes the checkpoint.
  6. If a stored checkpoint is present but cannot be parsed as a valid timestamp, return a repository error instead of silently issuing an unfiltered query. Do not modify or advance the checkpoint in this method.
  7. Reuse `DriveRepository.drivePageSize` (30 by default), the supplied offset and bounded `.range(offset, offset + limit - 1)` pagination. Use deterministic ordering by `updated_at` ascending and then `id` ascending, ensuring records sharing the same timestamp are traversed consistently.
  8. Keep this repository method read-only: it must not advance, clear or otherwise modify the checkpoint. Checkpoint advancement remains owned by the existing Drive synchronization layer in 41.7, which must account for both active changes and tombstones before saving it.
  9. Do not introduce a second checkpoint key, tombstone-specific cursor, pagination helper or cache mechanism. The existing active and deleted incremental reads must share the same checkpoint and page-size configuration.
  10. Extend `Flutter/test/drive_incremental_cursor_test.dart` to verify:
      - The tombstone method queries exclusively `v_drive_deleted_items`.
      - Only the required tombstone and media-key fields are selected.
      - A valid checkpoint applies the inclusive `gte('updated_at', checkpoint)` filter.
      - `null` and `CacheService.kCheckpointEmpty` return an empty result without issuing a Supabase query.
      - A malformed checkpoint returns an error without issuing an unfiltered query.
      - The default page size is 30 and custom limits and offsets are respected.
      - Ordering uses `updated_at` followed by `id`.
      - The returned tombstone model preserves the original storage key and thumbnail key needed for media-cache invalidation.
      - Active gallery and favorites queries continue using only `v_drive_active_items` and never return tombstones.
      - The repository method does not modify the shared checkpoint.
  11. Update the Shared Drive and caching documentation to describe the two repository read paths, the lightweight tombstone result, the empty-initial-checkpoint behavior and the single shared incremental checkpoint.
- **Acceptance**:
  - Active gallery, full-refresh and favorites queries read exclusively from `v_drive_active_items`.
  - The dedicated tombstone method reads exclusively from `v_drive_deleted_items`.
  - Tombstone results contain the ID, update/deletion timestamps and storage keys required for local reconciliation and original/thumbnail cache invalidation.
  - Tombstones are returned separately and are never parsed as regular gallery or favorite `DriveItem` objects.
  - Both active and deleted incremental read paths reuse `CacheService.kDriveItems` and the inclusive `updated_at` checkpoint semantics.
  - Missing and empty checkpoints return an empty tombstone result without issuing an unfiltered Supabase query.
  - Invalid checkpoints return an error rather than triggering an unfiltered tombstone query.
  - Tombstone pagination defaults to 30 records, respects custom limits and offsets, and uses deterministic ordering by `updated_at` and `id`.
  - The repository does not advance the checkpoint; synchronization remains responsible for advancing it only after both active and tombstone reads complete successfully in 41.7.
  - No additional checkpoint key, pagination abstraction, synchronization service or duplicated cache mechanism is introduced.
  - Relevant Flutter tests pass and documentation reflects the repository behavior.

### 41.6 Align Drive and favorites probes with soft-deletion semantics (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-11, on `dev`)** — `drive_change_probe()` now returns `max(d.updated_at)` over every row of the caller's accepted partnership (tombstones included, so an offline soft delete moves the cursor) and `count(*) FILTER (WHERE d.deleted_at IS NULL)` as `item_count`, matching `v_drive_active_items`. `favorites_change_probe()` now joins `favorites` to `drive_items` (instead of `EXISTS`) and filters both aggregates with `deleted_at IS NULL`: `max(f.created_at)` and `item_count` describe only favorites whose item is still active, so a favorite on a tombstone contributes neither a phantom timestamp nor a total; caller and partnership filters are unchanged. Both keep the same signature, `STABLE SECURITY INVOKER`, `search_path`, `PUBLIC`/`anon` revoke and `authenticated`/`postgres`/`service_role` grants. Added `supabase/test/drive_change_probes.test.sql` (A signature/security/grants and one-row shape, B tombstone timestamp + active-only drive count, C active-only favorites timestamp and count, D caller favorite isolation, E zero-count partnerships and a caller with no active favorites). Because a tombstone-only favorites list now yields a null probe timestamp, `DriveFavoritesCoordinator._hasChanges()` compares the saved `max|count` string (treating a null timestamp as empty) instead of bailing out, so dropping to zero favorites still refetches; covered by a new test in `Flutter/test/drive_favorites_coordinator_test.dart`. Updated `docs/supabase/schema/doc.md`, `docs/supabase/database-logic/doc.md`, `docs/features/shared-drive/doc.md` and `docs/app/storage-and-caching/doc.md`. · **Verification**: applied both function files to the linked project with `npx supabase@3.4.0 db query --remote --yes --file …` (favorites re-applied after filtering its timestamp on active items); `drive_change_probes.test.sql` passed on the remote; a live catalog query reports `prosecdef=false`, `provolatile=s`, `search_path=public`, the same `TABLE(max_updated_at timestamptz, item_count bigint)` result, `anon EXECUTE=false`, `authenticated`/`service_role EXECUTE=true`; `drive_reaction_touch.test.sql` still passes; `flutter analyze` clean; `flutter test test/drive_favorites_coordinator_test.dart` 4 passed and all 12 Drive test files 69 passed; `node scripts/generate_pgdelta_manifest.js --check` is up to date. · **Residual**: synchronization still ignores tombstones until 41.7; the 90-day purge is 41.9.
- **Sources**:
  - `supabase/schemas/public/functions/drive_change_probe.sql` — `drive_change_probe()`.
  - `supabase/schemas/public/functions/favorites_change_probe.sql` — `favorites_change_probe()`.
  - `Flutter/lib/features/drive/drive_repository.dart` — both RPC consumers.
  - `Flutter/lib/features/drive/drive_favorites_coordinator.dart` — favorites revalidation using `max_updated_at` and `item_count`.
- **Files**:
  - `supabase/schemas/public/functions/drive_change_probe.sql`
  - `supabase/schemas/public/functions/favorites_change_probe.sql`
  - `supabase/test/drive_change_probes.test.sql`
  - `docs/supabase/schema/doc.md`
  - `docs/supabase/database-logic/doc.md`
  - `docs/features/shared-drive/doc.md`
  - `docs/app/storage-and-caching/doc.md`
- **Defect**:
  - `drive_change_probe()` currently calculates both `max_updated_at` and `item_count` over all partnership items. After soft deletion, the count no longer represents the active gallery, while excluding tombstones from the timestamp would make offline deletions invisible to the incremental checkpoint.
  - `favorites_change_probe()` currently counts favorites whose items belong to the caller's partnership without checking whether those items are still active. Its count can therefore exceed the number of favorites returned by the active-items view.
- **Fix**:
  1. Update `drive_change_probe()` so `max_updated_at` considers every item belonging to the caller's accepted partnership, including tombstones.
  2. Calculate `item_count` using only rows where `deleted_at IS NULL`. Prefer a filtered aggregate so both values are obtained in the same query without introducing another round trip.
  3. Update `favorites_change_probe()` so `item_count` includes only the caller's favorites whose associated `drive_items` row has `deleted_at IS NULL`.
  4. Preserve the existing `max(created_at)` behavior and the caller-specific and partnership-membership restrictions in `favorites_change_probe()`.
  5. Preserve both functions' return signatures, `STABLE SECURITY INVOKER` behavior, `search_path`, and existing execution grants. Do not introduce new RPCs or additional client requests.
  6. Add `supabase/test/drive_change_probes.test.sql` with transactional fixtures covering:
     - Drive timestamp detection when the newest update belongs to a tombstone.
     - Drive `item_count` excluding tombstones while including all active partnership items.
     - Favorites `item_count` excluding favorites associated with tombstones.
     - Preservation of caller and partnership isolation.
     - Correct zero counts when no active Drive items or favorites remain.
  7. Update the Supabase schema, database logic, Shared Drive and caching documentation to describe the distinct timestamp and count semantics.
  8. Apply the updated function definitions to the linked Supabase database and verify that their signatures, security settings and grants remain unchanged.
- **Acceptance**:
  - `drive_change_probe().max_updated_at` includes updates to both active items and tombstones.
  - `drive_change_probe().item_count` counts only active Drive items in the caller's accepted partnership.
  - `favorites_change_probe().item_count` counts only the caller's favorites associated with active Drive items.
  - `favorites_change_probe().max_updated_at` retains its existing `created_at` semantics.
  - Both probes preserve caller isolation, partnership restrictions and existing RPC security.
  - Both functions continue returning exactly one row with the existing column names and types.
  - The new transactional SQL tests pass and roll back their fixtures.
  - The linked database definitions and documentation match the repository.

  ### 41.7 Reconcile Drive tombstones through incremental synchronization (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-11, on `dev`)** — `DriveSyncCoordinator.sync()`/`refreshFromRealtime()` now read every active page (`fetchDriveItemsIncremental`) and every tombstone page (`fetchDeletedDriveItemsIncremental`) with the existing 30-item size and shared `CacheService.kDriveItems` checkpoint; there is no page cap, and an absent/`EMPTY` checkpoint reloads only the first active page without querying the retained tombstone history. Active changes and tombstones stay separate (tombstones are never merged into `DriveItem` results); both reconcile through one `_reconcileTombstones` path, exposed to realtime batches as `DriveState.applyTombstones`. That path deduplicates by id, removes the ids from the loaded drive and favorites lists (loading the persisted favorites cache through `removeTombstonedItems` even when the favorites screen was never opened), rewinds each page offset by the rows actually removed and clamps at zero, and invalidates `content`/`contentThumb` through `MediaCacheService` using the loaded `DriveItem` or the tombstone's `name`/`metadata.thumbnail` fallback; duplicate/unknown ids are no-ops, the selected detail item stops resolving, and only local lists change — the `favorites` DB rows survive the 90-day recovery period. Tombstones received while a sync is in flight are buffered by id in `_pendingTombstones` and drained by that sync instead of being discarded; `clear()` empties the buffer. The checkpoint advances from `drive_change_probe().max_updated_at` only after both reads, reconciliation and cache persistence succeed; a failed/incomplete page reports the error and preserves the previous checkpoint so the next sync retries. The active-only `item_count` no longer triggers a full refresh or infers deletions, and `_evictDeletedMedia()`/`_fetchAllDriveItemIds()` plus the ten-page incremental cap and `_pendingFullRefresh` are removed. Added/updated tests in `drive_sync_test.dart`, `drive_sync_coordinator_test.dart`, `drive_favorites_coordinator_test.dart`, `drive_mutation_coordinator_test.dart` and `drive_cache_serialization_test.dart`; updated `docs/features/shared-drive/doc.md` and `docs/app/storage-and-caching/doc.md`. · **Verification**: `flutter analyze` clean; the 13 Drive/logout test files pass (80 tests); full `flutter test` 685 passed. · **Residual**: permanent tombstone/R2 cleanup is 41.9 and tombstone-only realtime batching is 41.8 (which now consumes `DriveState.applyTombstones`); `refreshFromRealtime` intentionally still reloads the newest bounded page.
- **Dependencies**:
  - 41.2 — `v_drive_active_items` and `v_drive_deleted_items`.
  - 41.3 — Migration of active Drive consumers.
  - 41.5 — Paginated incremental tombstone repository query.
  - 41.6 — Drive and favorites probe semantics, including tombstones in `max_updated_at`.
- **Sources**:
  - `Flutter/lib/features/drive/drive_sync_coordinator.dart`
  - `Flutter/lib/features/drive/drive_favorites_coordinator.dart`
  - `Flutter/lib/features/drive/drive_state.dart`
  - `Flutter/lib/features/drive/drive_repository.dart`
  - `Flutter/lib/core/local_storage/cache_service.dart`
  - `Flutter/lib/core/media/media_cache_service.dart`
- **Files**:
  - `Flutter/lib/features/drive/drive_state.dart`
  - `Flutter/lib/features/drive/drive_sync_coordinator.dart`
  - `Flutter/lib/features/drive/drive_favorites_coordinator.dart`
  - `Flutter/test/drive_sync_test.dart`
  - `Flutter/test/drive_sync_coordinator_test.dart`
  - `Flutter/test/drive_favorites_coordinator_test.dart`
  - `Flutter/test/drive_incremental_cursor_test.dart`
  - `docs/features/shared-drive/doc.md`
  - `docs/app/storage-and-caching/doc.md`
- **Defect**:
  - The active incremental query cannot retrieve items excluded by `v_drive_active_items` after soft deletion.
  - The local Drive and favorites caches can therefore retain deleted records.
  - The current full-refresh cleanup scans every active page through `_fetchAllDriveItemIds()` to infer deletions.
  - Tombstone IDs received while synchronization is already running must not be discarded.
  - The existing Drive checkpoint must account for both active changes and tombstones.
- **Fix**:
  1. Add one shared tombstone reconciliation path through `DriveState`, reusing the existing `DriveSyncCoordinator` and `DriveFavoritesCoordinator`. Accept tombstone records from `fetchDeletedDriveItemsIncremental()` and deduplicate them by item ID.
  2. Remove matching IDs from the loaded Drive and favorites lists. Load the existing persisted favorites cache through its current loading method when necessary, even if the favorites screen has not been opened during the session.
  3. Preserve the existing favorites database rows during soft deletion. Remove favorites only from local active lists and caches; do not physically delete their database relationships during the 90-day recovery period.
  4. Before removing locally loaded items, retain their `DriveItem` data where available. Invalidate the original (`content`) and thumbnail (`contentThumb`) through the existing `MediaCacheService`. Use tombstone `name` and `metadata` as the fallback source when the item is not loaded locally.
  5. Ensure a selected detail item no longer resolves after its ID is tombstoned. Reuse the existing ID-derived selection rather than introducing another selection state.
  6. Adjust Drive and favorites pagination offsets by the number of records actually removed from each loaded list. Prevent negative offsets and ensure duplicate or unknown tombstone IDs do not decrement offsets again. Preserve existing `hasMore` behavior unless current server-count information requires recalculation.
  7. Wire `DriveSyncCoordinator.sync()` to retrieve active incremental changes and deleted incremental tombstones through the existing repository methods. Reuse the same 30-item page size and `CacheService.kDriveItems` checkpoint. Read both result sets through all pages until a short page is returned; do not introduce a fixed page cap that can leave large change sets permanently incomplete.
  8. Apply active changes and tombstone removals separately. Never merge tombstones into regular `DriveItem` gallery or favorites results.
  9. Advance the shared Drive checkpoint only after both active and tombstone pagination, reconciliation and local cache persistence complete successfully. If either query or any page fails, preserve the previous checkpoint and allow the next synchronization to retry.
  10. Reuse the `drive_change_probe().max_updated_at` watermark established in 41.6. Do not introduce a tombstone-specific checkpoint, additional timestamp store or duplicate pagination mechanism.
  11. When the checkpoint is absent or `CacheService.kCheckpointEmpty`, do not issue an unfiltered tombstone query that downloads the entire retained deletion history. Let the existing initial active-Drive load establish the checkpoint; extended-offline cache recovery is handled separately in 41.10.
  12. Remove the server item-count decrease heuristic as a reason to infer individual deletions or trigger a full refresh. Keep `item_count` for active Drive totals and pagination state; use tombstone IDs to identify soft deletions.
  13. Remove `_evictDeletedMedia()` and `_fetchAllDriveItemIds()` after ID-based reconciliation is fully wired. Normal refreshes may continue reloading the first active page, but must not scan all remaining pages to infer deletions.
  14. Do not silently discard tombstones received while synchronization is running. Keep pending IDs in memory through the existing coordinator lifecycle and drain them after the active synchronization completes. Deduplicate pending IDs and do not persist a separate tombstone queue.
  15. Add tests for multi-ID and duplicate tombstone reconciliation, Drive/favorites cache persistence, unloaded favorites cache handling, original/thumbnail invalidation, selected-item disappearance, pagination offsets, shared checkpoint behavior, failed/incomplete reads, empty initial checkpoints and tombstones arriving during an in-flight synchronization.
  16. Update Shared Drive and caching documentation to describe incremental tombstone reconciliation and the shared checkpoint.
- **Acceptance**:
  - Tombstone IDs remove matching items from Drive, favorites and their persisted local caches.
  - Favorite database relationships remain intact during the recovery period.
  - Original media and thumbnails are invalidated through the existing `MediaCacheService`.
  - Selected detail items disappear when their IDs are tombstoned.
  - Duplicate and unknown IDs are idempotent and do not corrupt pagination.
  - Active and deleted incremental reads use the same checkpoint and 30-item pagination.
  - The checkpoint advances only after both reads, reconciliation and persistence succeed.
  - Failed or incomplete reads preserve the previous checkpoint and can be retried.
  - No unfiltered tombstone-history query occurs for an absent or empty initial checkpoint.
  - Tombstones received during an in-flight synchronization are eventually applied.
  - Server item-count changes are not used to infer individual deletions or trigger unnecessary full scans.
  - `_fetchAllDriveItemIds()` and `_evictDeletedMedia()` are removed.
  - No additional checkpoint, persistent tombstone cache, pagination abstraction or synchronization service is introduced.
  - Relevant Flutter tests pass and documentation reflects the implemented behavior.

  ### 41.8 Handle Drive tombstones through realtime batching (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-11, on `dev`)** — Replaced the Drive `RefetchRealtimeHandler` wiring in `RealtimeSyncService` (`Flutter/lib/core/realtime/realtime_sync_service.dart:69-72,166,225,296`) with `DriveRealtimeHandler` (`Flutter/lib/core/realtime/handlers/drive_realtime_handler.dart:12-108`) backed by `DriveTombstoneBatch` (`Flutter/lib/core/realtime/drive_tombstone_batch.dart:20-110`), reusing the shared 150 ms `TrailingEdgeDebounce` mixin (no second timer or separate subscription). Soft-delete `UPDATE`s (`deleted_at` non-null) and permanent `DELETE`s (with old-record metadata when present or `id`-only fallback so `DriveState` supplies local media keys) are buffered and deduplicated by item id; `INSERT`s, active `UPDATE`s and `drive_item_reactions` events set the burst's refresh flag. At the trailing edge, tombstones flush through `DriveState.applyTombstones` (which buffers IDs in `DriveSyncCoordinator` while a sync is in flight), and `DriveState.refreshFromRealtime()` runs at most once and only when an active change or reaction was in the same burst (tombstone-only bursts trigger no full refresh). `DriveTombstoneBatch` and `DriveRealtimeHandler` drop pending work on `clear()`, `dispose()`, `suppress()` and `configure()` identity changes, and guard both steps of an in-flight flush against `RealtimeSyncSession.configGeneration`. Exported in `Flutter/lib/all_imports.dart:45,50`; updated `Flutter/lib/core/realtime/refetch_realtime_handler.dart:9-11`, `docs/app/realtime/doc.md`, `docs/features/shared-drive/doc.md` and `docs/app/architecture/doc.md`; added unit and pipeline tests in `Flutter/test/drive_realtime_handler_test.dart` and `Flutter/test/realtime_sync_service_test.dart:442-517`. · **Verification**: `flutter analyze` clean (0 issues); full `flutter test` passed (700/700); `node scripts/generate_pgdelta_manifest.js --check` up to date. · **Residual**: permanent retention purge of 90-day tombstones and R2 objects is 41.9; cross-cutting audit/suite verification across SQL, backend and Flutter is 41.10; 90-day offline stale-cache recovery is 41.11.
- **Dependencies**:
  - 41.7 — Incremental tombstone reconciliation through `DriveState`.
- **Sources**:
  - `Flutter/lib/core/realtime/realtime_sync_service.dart` — `_driveHandler`.
  - `Flutter/lib/core/realtime/refetch_realtime_handler.dart` — existing trailing-edge debounce.
  - `Flutter/lib/core/realtime/realtime_sync_session.dart` — event relevance and identity lifecycle.
  - `Flutter/lib/features/drive/drive_state.dart` — tombstone reconciliation entry point.
- **Files**:
  - `Flutter/lib/core/realtime/realtime_sync_service.dart`
  - `Flutter/lib/core/realtime/refetch_realtime_handler.dart`
  - `Flutter/test/realtime_sync_service_test.dart`
  - `Flutter/test/drive_sync_test.dart`
  - `docs/app/realtime/doc.md`
  - `docs/features/shared-drive/doc.md`
- **Defect**:
  - `RefetchRealtimeHandler` currently schedules its refetch for every relevant event, regardless of whether the event is a soft-delete update.
  - A tombstone-only event burst therefore causes an unnecessary full Drive refresh.
  - Permanent retention DELETE events must also remove their IDs from local Drive and favorites caches.
  - Buffered tombstones must not survive identity changes or be applied to a different partnership.
- **Fix**:
  1. Reuse the existing 150 ms trailing-edge debounce. Extend its behavior for Drive events without introducing a second timer or duplicating the debounce implementation.
  2. Collect and deduplicate relevant `drive_items` UPDATE events whose new record has a non-NULL `deleted_at`. Buffer their item IDs and available media-key metadata as tombstones.
  3. Collect relevant `drive_items` DELETE events as permanent-removal IDs. Use old-record metadata when available; otherwise let the existing Drive state provide locally known media keys.
  4. Treat active `drive_items` INSERT/UPDATE events and `drive_item_reactions` events as normal changes that require the existing full Drive refresh.
  5. At debounce flush, apply the buffered soft-delete and permanent-removal IDs through the shared reconciliation path introduced in 41.7.
  6. A tombstone-only or permanent-delete-only burst must not invoke `DriveState.refreshFromRealtime()`. If the burst also contains active Drive changes or reaction events, apply the tombstone batch and perform exactly one normal refresh for the remaining changes.
  7. Clear buffered events after successful processing. Preserve pending IDs when the reconciliation cannot run because a Drive synchronization is already active; let the existing state/coordinator lifecycle drain them rather than discarding them.
  8. Clear all buffered IDs and pending event classifications when the handler is cleared, the service is disposed, processing is suppressed, or the user/partnership identity changes. Ensure an in-flight flush cannot apply events belonging to a previous identity or partnership.
  9. Keep the existing session relevance checks and event deduplication behavior. Do not add a separate Realtime subscription, synchronization service, persistent queue or tombstone checkpoint.
  10. Add tests covering:
      - Tombstone-only UPDATE bursts with multiple and duplicate IDs.
      - Permanent DELETE events from the 90-day retention job.
      - Tombstones containing metadata and sparse DELETE payloads containing only IDs.
      - Tombstone-only bursts performing no full Drive refresh.
      - Mixed tombstone and active/reaction bursts applying tombstones and performing exactly one normal refresh.
      - Existing 150 ms trailing-edge debounce behavior.
      - Events arriving while reconciliation or synchronization is in progress.
      - Buffer clearing on handler clear, disposal, processing suppression and identity/partnership changes.
  11. Update Realtime and Shared Drive documentation to describe the distinction between soft-delete UPDATE events and permanent DELETE events, batch reconciliation and conditional full refresh behavior.
- **Acceptance**:
  - Relevant soft-delete UPDATE events are collected and deduplicated during the existing 150 ms debounce window.
  - Permanent DELETE events are reconciled locally as well.
  - Tombstone-only bursts do not trigger a full Drive refresh.
  - Mixed bursts apply tombstones and trigger at most one full refresh for active Drive or reaction changes.
  - Tombstones received during an in-flight synchronization are not lost.
  - Buffered events cannot leak across identity or partnership changes.
  - The existing session relevance and deduplication checks remain effective.
  - No additional timer, Realtime subscription, persistent queue or synchronization service is introduced.
  - Relevant Realtime and Drive tests pass and documentation matches the implemented behavior.

### 41.9 Permanently purge Drive tombstones after 90 days (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-12, on `dev`)** — Added `DRIVE_TOMBSTONE_RETENTION_DAYS = 90` and a daily `DRIVE_TOMBSTONE_SWEEP_INTERVAL_MS` to `Backend/core/jobs/retentionJob.js`. `sweepExpiredDriveTombstones()` reads expired tombstones through the existing `readAllPages()` helper (`select id, partnership_id, name, metadata, deleted_at`, `deleted_at IS NOT NULL` + `deleted_at < cutoff`, ordered by `id`), then per row builds a deduplicated key list from `name` and `metadata.thumbnail` restricted to `uploads/{partnership_id}/` (a missing/foreign original key retains the row), requires `deleteObjects()` to resolve to exactly `keys.length`, and only then deletes the row re-asserting `id` and the selected `deleted_at`. The sweep returns before reading anything when `isConfigured()` is false, so a missing R2 config can never purge rows; each tombstone has its own `try`, so a partial/rejected R2 delete or failed row delete logs `retention.drive_tombstones.failed` with the item ID and leaves the row for an idempotent retry without blocking the other rows. It runs once on startup and every 24 h, and `retention.started` now reports `driveTombstoneRetentionDays` / `driveTombstoneSweepIntervalH`. `sweepStaleOrphanObjects()` is unchanged. `Backend/test/retentionJob.test.js` gains filtered select/paginated tombstone mocks and 9 cases (90-day cutoff, pagination, original + thumbnail, duplicate key, prefix rejection with isolation, missing R2 config, partial delete, rejected R2 delete, row-delete failure + retry). Updated `docs/backend/infrastructure/doc.md` (§9), `docs/audits/data-retention.md` (matrix + §3e) and `docs/features/shared-drive/doc.md` (lifecycle + status matrix). · **Verification**: `npx jest test/retentionJob.test.js` 21 passed; full `npx jest` 35 suites / 417 tests passed (lint 0 errors, 4 pre-existing warnings). · **Residual**: a tombstone whose `name` is not under its own `uploads/{partnership_id}/` prefix (including a null `partnership_id`) is retained forever and logs a failure each day — deliberate, per the item's cleanup-failure rule, with no remediation path; purged tombstones are exactly the stale-cache case tracked by 41.11, and `docs/audits/media-delete-audit.md` stays a legacy description until 41.10.
- **Sources**:
  - `Backend/core/jobs/retentionJob.js` — `startRetentionJobs()`, `readAllPages()`, `sweepStaleOrphanObjects()`.
  - `Backend/features/media/r2.service.js` — existing `deleteObjects()` and `isConfigured()`.
  - `supabase/schemas/public/tables/drive_items.sql` — `deleted_at` introduced in 41.1.
- **Files**:
  - `Backend/core/jobs/retentionJob.js`
  - `Backend/test/retentionJob.test.js`
  - `docs/audits/data-retention.md`
  - `docs/backend/infrastructure/doc.md`
  - `docs/features/shared-drive/doc.md`
- **Defect**:
  - Soft-deleted Drive rows and their original media remain permanently stored because the existing retention jobs do not purge old tombstones.
  - `sweepStaleOrphanObjects()` deliberately considers every `drive_items` row a reference, including tombstones, so their original files and thumbnails cannot become eligible for orphan cleanup while the database row remains.
  - The existing `deleteObjects()` silently returns `0` when R2 is not configured, so its return value alone cannot guarantee successful file deletion.
- **Fix**:
  1. Add `DRIVE_TOMBSTONE_RETENTION_DAYS = 90` and a daily `DRIVE_TOMBSTONE_SWEEP_INTERVAL_MS`.
  2. Implement `sweepExpiredDriveTombstones()` in `retentionJob.js`, using the existing `adminSupabase`, `readAllPages()` and `assertDbSuccess()` infrastructure.
  3. Retrieve rows from `drive_items` where `deleted_at IS NOT NULL AND deleted_at < cutoff`, selecting `id`, `partnership_id`, `name`, `metadata` and `deleted_at`. Order by `id` and reuse the existing paginated read helper.
  4. Check `isConfigured()` before processing tombstones. If R2 is unavailable, skip the purge and preserve every database row; never interpret `deleteObjects()` returning `0` because of missing configuration as successful cleanup.
  5. Process each tombstone independently. Build a deduplicated list containing the original object (`name`) and optional thumbnail (`metadata.thumbnail`), accepting only keys belonging to the item's `uploads/{partnership_id}/` prefix. Treat a missing or invalid original key as a cleanup failure and retain the row.
  6. Call the existing `deleteObjects(keys)` for each item. Consider the operation successful only when it resolves without errors and returns exactly the number of requested keys. A partial result or thrown error must prevent database deletion.
  7. Only after successful R2 cleanup, physically delete the corresponding `drive_items` row, reasserting both its `id` and the selected `deleted_at` timestamp in the DELETE predicate.
  8. If the database deletion fails, retain the tombstone and log the failure. A subsequent run must safely retry the R2 deletion, including keys already removed by a previous attempt.
  9. Isolate failures per tombstone so an R2 or database error for one item does not prevent processing the remaining eligible rows. Log successful purges and failures with the item ID and useful error context.
  10. Run the new sweep immediately during `startRetentionJobs()` and schedule it every 24 hours using the existing interval lifecycle. Include the retention period and interval in `retention.started` logging.
  11. Leave `sweepStaleOrphanObjects()` unchanged: tombstone objects remain referenced until their row is successfully removed, after which the existing orphan sweep remains a safety net.
  12. Extend `Backend/test/retentionJob.test.js` to cover the 90-day `deleted_at` cutoff, pagination, original and thumbnail deletion, duplicate keys, partnership-prefix validation, missing R2 configuration, partial/failed R2 deletion, database deletion failure, retry safety and isolation between tombstones.
  13. Update the retention, backend infrastructure and Shared Drive documentation to describe the 90-day permanent cleanup lifecycle.
- **Acceptance**:
  - Only tombstones whose `deleted_at` is older than 90 days are eligible.
  - The job runs once at startup and subsequently every 24 hours.
  - Original media and valid thumbnails are deleted through the existing `deleteObjects()` implementation.
  - No database row is physically deleted before all its requested R2 objects are successfully removed.
  - Missing R2 configuration, partial deletion, R2 errors and database errors leave the tombstone available for retry.
  - A failed item does not prevent other eligible tombstones from being processed.
  - Database deletion reasserts the item's ID and original `deleted_at` timestamp.
  - Retries safely handle R2 objects already removed by an earlier attempt.
  - Existing orphan cleanup continues working without prematurely removing tombstone media.
  - Backend regression tests pass and retention documentation reflects the actual schedule and behavior.

### 41.10 Finalize soft-delete regression coverage and documentation (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-12-12, on `dev`)** — Re-verified the 41.1–41.9 test surface instead of adding parallel coverage: SQL (`drive_items_client_read_only.test.sql`, `rls_policy_matrix.test.sql` §9/§13b, `rls_accepted_partnership_only.test.sql` E–E3, `rls_anon_blocked.test.sql`, `drive_change_probes.test.sql`) already pins the active/deleted view filters and columns, `security_invoker`, partnership isolation, anon denial, client read-only grants and both probe semantics; backend (`Backend/test/media.routes.test.js`, `retentionJob.test.js`) already pins soft delete, idempotency, partnership isolation, R2 preservation and the 90-day purge with failure/retry; Flutter (`drive_incremental_cursor_test.dart`, `drive_sync_coordinator_test.dart`, `drive_sync_test.dart`, `drive_favorites_coordinator_test.dart`, `drive_cache_serialization_test.dart`, `cache_write_queue_test.dart`, `media_cache_service_test.dart`, `drive_realtime_handler_test.dart`, `realtime_sync_service_test.dart`) already pins separate active/tombstone reads, shared checkpoint/30-item paging, id-based drive/favorites/cache removal, original+thumbnail invalidation and tombstone-only realtime bursts without a refresh. No test was changed. Rewrote `docs/audits/media-delete-audit.md` from the legacy physical-delete/immediate-R2 flow to the current soft-delete → tombstone sync → 90-day purge → orphan-safety-net lifecycle, and corrected the stale "R2 cleanup in the delete route" claims in `docs/supabase/schema/doc.md`, `docs/supabase/rls/doc.md`, `docs/backend/infrastructure/doc.md` and `docs/audits/data-retention.md` to the soft-delete/retention contract. A repo-wide grep now finds no `v_drive_dashboard`, `purgeR2Object` or immediate-R2-cleanup references outside the intentional history in `docs/fixing-phase-log.md` and the closed `todo.md` records. · **Verification**: `cd Backend && npm test` 35 suites / 417 tests passed (lint 0 errors, 4 pre-existing warnings); `flutter analyze` clean; `flutter test` 700 passed; the five listed SQL files passed on the linked project via `npx supabase@3.4.0 db query --remote=lkzkeczogxttloflskex --yes --file …` (client read-only, RLS matrix, accepted-partnership views, anon block, change probes); `rg` for the obsolete terms returned 0. The root `npm run validate` runner could not be used on this Windows host: it needs `bash` (unavailable on PATH), runs every Flutter test file sequentially for several minutes, and its duplication phase fails because root `node_modules`/`jscpd` is not installed; the SQL phase self-skips without `DATABASE_URL`/`psql`. Each layer was therefore run individually, as the item allows. · **Residual**: the single-command `npm run validate` remains unverified on this host (environment limitation, not a code defect — `jscpd` and a `bash`/CI environment are still needed); SQL ran against the remote project only, not through `scripts/run-sql-tests.sh`; the legacy `docs/audits/media-delete-audit.md` F-5 rate-limit observation and the un-removable tombstone rows for foreign-prefix keys (41.9) remain as documented.
- **Sources**:
  - `supabase/test/rls_policy_matrix.test.sql` — client permissions and table access.
  - `Backend/test/media.routes.test.js` — media deletion endpoint.
  - `Backend/test/retentionJob.test.js` — R2 and database retention jobs.
  - `Flutter/test/drive_sync_coordinator_test.dart` — incremental Drive synchronization.
  - `Flutter/test/media_cache_service_test.dart` — local media cache invalidation.
  - `docs/features/shared-drive/doc.md` — current Drive architecture and lifecycle.
  - `docs/audits/media-delete-audit.md` — legacy physical-deletion and immediate R2 cleanup description.
- **Files**:
  - `supabase/test/drive_items_client_read_only.test.sql`
  - `supabase/test/rls_policy_matrix.test.sql`
  - `supabase/test/rls_accepted_partnership_only.test.sql`
  - `supabase/test/rls_anon_blocked.test.sql`
  - `supabase/test/drive_change_probes.test.sql`
  - `Backend/test/media.routes.test.js`
  - `Backend/test/retentionJob.test.js`
  - `Flutter/test/drive_incremental_cursor_test.dart`
  - `Flutter/test/drive_sync_coordinator_test.dart`
  - `Flutter/test/drive_sync_test.dart`
  - `Flutter/test/drive_favorites_coordinator_test.dart`
  - `Flutter/test/drive_cache_serialization_test.dart`
  - `Flutter/test/cache_write_queue_test.dart`
  - `Flutter/test/media_cache_service_test.dart`
  - `Flutter/test/realtime_sync_service_test.dart`
  - `docs/features/shared-drive/doc.md`
  - `docs/supabase/schema/doc.md`
  - `docs/supabase/rls/doc.md`
  - `docs/supabase/database-logic/doc.md`
  - `docs/app/architecture/doc.md`
  - `docs/app/realtime/doc.md`
  - `docs/app/storage-and-caching/doc.md`
  - `docs/backend/api-architecture/doc.md`
  - `docs/backend/infrastructure/doc.md`
  - `docs/audits/media-delete-audit.md`
  - `docs/audits/data-retention.md`
- **Defect**:
  - Several current documents still describe `v_drive_dashboard` as the canonical Drive view, despite its replacement with separate active-items and deleted-items views.
  - The Shared Drive, backend API and media-delete audit documentation still describe physical row deletion followed by immediate best-effort R2 cleanup.
  - The complete lifecycle spans Supabase permissions, backend soft deletion, Flutter tombstone reconciliation and delayed R2 cleanup. These contracts must remain consistent across their regression tests and documentation.
- **Fix**:
  1. Review the tests introduced or modified by 41.1–41.8. Add only missing coverage; do not duplicate existing assertions or introduce parallel test infrastructure.
  2. Verify SQL coverage for:
     - `v_drive_active_items` and `v_drive_deleted_items` filtering.
     - `security_invoker`, partnership isolation and anonymous access denial.
     - Client read-only permissions on `drive_items`.
     - Drive and favorites probe timestamp/count semantics.
  3. Verify backend coverage for:
     - Soft deletion through the unchanged media endpoint.
     - Idempotency and partnership isolation.
     - Preservation of original and thumbnail objects after soft deletion.
     - Permanent retention cleanup after 90 days, including failure handling and retry behavior.
  4. Verify Flutter coverage for:
     - Separate active-item and tombstone repository queries.
     - Shared checkpoint and 30-item pagination behavior.
     - ID-based removal from Drive, favorites and persisted caches.
     - Original and thumbnail invalidation in `MediaCacheService`.
     - Realtime debounce batching, including tombstone-only events without a full Drive refetch.
  5. Update all current documentation to describe the canonical views, `deleted_at`, the shared incremental checkpoint, tombstone reconciliation and the 90-day permanent cleanup lifecycle.
  6. Rewrite `docs/audits/media-delete-audit.md` so it describes the current implementation rather than the old immediate-delete flow. Align `docs/audits/data-retention.md` and `docs/backend/infrastructure/doc.md` with the new tombstone retention job and existing orphan sweep.
  7. Search the repository for active references to `v_drive_dashboard`, immediate `drive_items` deletion and immediate R2 cleanup. Remove or correct obsolete references in current code, tests, manifests and documentation. Preserve intentional historical references in `docs/fixing-phase-log.md`.
  8. Run the repository-level `npm test` validation script and verify the backend, Flutter and SQL results individually. If SQL tests are skipped because no test database is configured, explicitly record them as unverified rather than passed.
- **Acceptance**:
  - SQL tests verify the new views, RLS restrictions, read-only client permissions and probe semantics.
  - Backend tests verify soft deletion and the 90-day R2/database cleanup lifecycle.
  - Flutter tests verify incremental tombstone reconciliation, favorites/cache removal and realtime batching.
  - No current application code, tests or documentation depend on `v_drive_dashboard`; only intentional historical references remain.
  - No current documentation describes immediate physical deletion or immediate R2 cleanup as the normal Drive deletion behavior.
  - Shared Drive, Supabase, backend, realtime, caching and retention documents describe a consistent lifecycle.
  - `npm test` passes, and any SQL tests not executed against a configured database are explicitly reported as unverified.
  - No duplicate synchronization, checkpoint, retention or caching implementation is introduced.

  ### 41.11 Recover stale Drive caches after extended offline periods (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-12, on `dev`)** — Added partnership-scoped `CacheService.kDriveLastSuccessfulSync` (`chk_drive_last_successful_sync`, in `_allKeys`, so `clearAll`/`purge` remove it) and `DriveRepository.fetchActiveDriveItemIds({limit = drivePageSize, offset = 0})` (id-only, `id` ascending, bounded `.range()`). `DriveSyncCoordinator.hasChanges()` treats a missing, malformed or at-least-90-day-old timestamp as stale when persisted Drive/favorites data exists and forces the sync; a fresh install with empty caches keeps the normal initial load. On the stale path `sync()` invalidates the probe, reads every 30-ID page, requires an identical second `(max_updated_at, item_count)` probe (otherwise it aborts without advancing anything), removes union-cached IDs absent from the active set from the in-memory list, persisted Drive cache and favorites through the existing callbacks/`CacheWriteQueue`, evicts their original + thumbnail via `MediaCacheService`, then runs the unchanged incremental reads. Both `kDriveItems` and the new timestamp advance only after every read, reconciliation and cache write succeeds; `refreshFromRealtime()` still never scans IDs. · **Verification**: `flutter analyze` clean; `flutter test` 713 passed (13 new tests across the coordinator, cursor and partnership-scope suites, covering missing/invalid/valid timestamps, the exact 90-day boundary and just-under, scoping/clearing, fresh install, ID-only query shape and 30-item paging, drive+favorites removal, media invalidation, probe-change abort, page/persistence failure preservation and retry); the `settleMicrotasks` default was raised from 50 to 100 event turns so the extra sync awaits cannot exhaust the old pump budget under parallel full-suite load. · **Residual**: a stale device pays one ID-only scan per launch until it completes (cost proportional to the active Drive size, 30 IDs at a time); a probe change during the scan simply retries on the next sync; no new sync service, cache or schema change was introduced.
- **Dependencies**:
  - 41.5 — Paginated active and deleted Drive repository queries.
  - 41.6 — Drive change probe semantics.
  - 41.7 — Incremental Drive synchronization and shared checkpoint handling.
  - 41.9 — Permanent tombstone cleanup after 90 days.
- **Sources**:
  - `Flutter/lib/core/local_storage/cache_service.dart` — `kDriveItems`, `_allKeys`, `_scoped()`, checkpoint clearing and partnership scoping.
  - `Flutter/lib/features/drive/drive_sync_coordinator.dart` — `hasChanges()`, `sync()` and full-refresh handling.
  - `Flutter/lib/features/drive/drive_repository.dart` — active-item queries and existing 30-item pagination.
  - `Flutter/lib/features/drive/drive_favorites_coordinator.dart` — persisted favorites cache and reconciliation.
  - `Flutter/lib/core/media/media_cache_service.dart` — existing media-key invalidation.
  - `Backend/core/jobs/retentionJob.js` — 90-day permanent tombstone cleanup.
- **Files**:
  - `Flutter/lib/core/local_storage/cache_service.dart`
  - `Flutter/lib/features/drive/drive_repository.dart`
  - `Flutter/lib/features/drive/drive_sync_coordinator.dart`
  - `Flutter/lib/features/drive/drive_state.dart`
  - `Flutter/lib/features/drive/drive_favorites_coordinator.dart`
  - `Flutter/test/drive_sync_coordinator_test.dart`
  - `Flutter/test/drive_sync_test.dart`
  - `Flutter/test/drive_favorites_coordinator_test.dart`
  - `Flutter/test/media_cache_service_test.dart`
  - `Flutter/test/drive_incremental_cursor_test.dart`
  - `docs/features/shared-drive/doc.md`
  - `docs/app/storage-and-caching/doc.md`
- **Defect**:
  - `CacheService.kDriveItems` stores the maximum observed `updated_at`, not when synchronization last completed successfully.
  - After 90 days, a tombstone may have been permanently removed from Supabase. An incremental query can no longer retrieve its ID.
  - A device returning after an extended offline period may therefore retain deleted records in its persisted Drive and favorites caches, including media references to objects that no longer exist in R2.
  - The existing normal refresh retrieves only the first active page and cannot authoritatively identify all locally cached items that are no longer active.
  - Downloading every active `DriveItem` merely to compare IDs would unnecessarily transfer and retain full records in memory.
- **Fix**:
  1. Add `CacheService.kDriveLastSuccessfulSync`, a timestamp recording the last successfully completed Drive synchronization or successful no-change validation. Store it separately from `kDriveItems`, use the existing `_scoped()` mechanism and include it in `_allKeys` so existing checkpoint clearing and partnership-transition operations also remove it.
  2. Update the existing Drive synchronization flow to record the current UTC timestamp only after:
     - All required active and tombstone reads have completed successfully.
     - Local Drive and favorites reconciliation has completed.
     - Both existing local caches have been persisted successfully.
     Also update the timestamp after a successful change probe confirms that no synchronization is necessary, provided the previous successful-sync timestamp is still within the 90-day window. Do not advance it after failed requests, incomplete pagination or failed persistence.
  3. Before allowing the normal incremental change-detection path to return without synchronization, check `kDriveLastSuccessfulSync`. If it is missing, invalid or at least 90 days old, trigger the exceptional cache-reconciliation path before relying on the existing incremental checkpoint. If no persisted Drive or favorites cache exists, use the normal initial-load flow instead of performing an unnecessary full reconciliation.
  4. Add a lightweight `fetchActiveDriveItemIds({limit = drivePageSize, offset = 0})` method to `DriveRepository`. It must query only `id` from `v_drive_active_items`, use deterministic ordering by `id` and the existing bounded pagination with `drivePageSize` (30). Return IDs only; do not construct `DriveItem` objects or download media metadata for this scan.
  5. On the exceptional reconciliation path, obtain a fresh `drive_change_probe()` result before scanning. Bypass or invalidate the existing short-lived probe memoization so the consistency check does not reuse an old result.
  6. Retrieve all active IDs through `fetchActiveDriveItemIds()`, requesting successive pages until a short page is returned. Accumulate only the ID set needed for comparison. Reuse the repository's existing page-size and query conventions; do not introduce a separate pagination abstraction or restore the old `_fetchAllDriveItemIds()` implementation.
  7. After the ID scan, obtain another fresh `drive_change_probe()` result. Compare both `max_updated_at` and `item_count` with the initial probe. If either value changed during the scan, treat the result as potentially inconsistent: do not advance the checkpoint or successful-sync timestamp, and allow the reconciliation to be retried. Do not declare a potentially incomplete scan authoritative.
  8. Load the previously persisted Drive and favorites caches through their existing coordinator/storage methods. Compare the union of their locally cached item IDs against the authoritative active ID set. Identify locally cached items absent from the active set without replacing the local Drive cache with a full server-side snapshot.
  9. Remove absent IDs from the existing Drive and favorites lists and persist the reconciled caches through their current `CacheWriteQueue` paths. Reuse the existing `MediaCacheService` to invalidate original and thumbnail keys from the locally cached `DriveItem` data. Do not introduce a separate cache invalidation or tombstone-storage mechanism.
  10. Run the existing active incremental synchronization from `kDriveItems` to retrieve changes to still-active records. When a valid checkpoint exists, reuse the normal active and tombstone incremental reads introduced in 41.5 and 41.7. If the checkpoint is absent or empty, preserve 41.5's behavior of skipping the unfiltered tombstone query and let the existing initial active-Drive loading flow establish the checkpoint.
  11. Keep the existing Drive UI pagination model: refresh the normal active first page and preserve valid locally cached items that remain active. Do not replace the Drive cache with every active server record or download all `DriveItem` objects solely to identify deletions. The exceptional full scan is limited to IDs; changed active records continue to use the existing incremental repository path.
  12. Advance `CacheService.kDriveItems` using the verified probe watermark and update `kDriveLastSuccessfulSync` only after the ID scan, required incremental reads, reconciliation and persistence have all completed successfully. If an operation fails, leave both timestamps unchanged so the next attempt retries safely. Since Drive and favorites use separate existing persistence operations rather than a database transaction, reconciliation must be idempotent and tolerate a partially completed local cache write.
  13. Keep ordinary incremental synchronization unchanged for devices whose last successful synchronization is less than 90 days old. Do not perform the active-ID scan on normal app launches or ordinary Realtime refreshes.
  14. Do not introduce `last_app_open_at`, a general cache reset, a new synchronization service, a persistent tombstone cache or changes to unrelated feature caches. Reuse the existing `CacheService`, `DriveRepository`, Drive coordinators, probe and media-cache invalidation.
  15. Add tests covering:
      - Missing, invalid and valid `kDriveLastSuccessfulSync` timestamps.
      - The exact 90-day boundary and timestamps immediately before it.
      - Partnership-scoped timestamp storage and removal through existing `clearAll()` and `purge()` operations.
      - A fresh installation with empty local caches skipping the exceptional full scan.
      - Active-ID queries selecting only `id` from `v_drive_active_items`.
      - Multi-page ID reconciliation using the existing 30-item page size and deterministic ordering.
      - Locally cached Drive and favorites items absent from the active ID set being removed.
      - Original and thumbnail invalidation for removed local items.
      - Active cached items being preserved and normal incremental changes still being applied.
      - Probe changes during the scan preventing completion and timestamp advancement.
      - Page, network and persistence failures preserving both timestamps.
      - Successful recovery after tombstones have already been permanently purged.
      - Retry behavior after a partially completed local cache persistence operation.
  16. Update Shared Drive and caching documentation to describe the last-successful-sync timestamp, the exceptional ID-only reconciliation path, its 90-day threshold and its relationship with the existing incremental checkpoint.
- **Acceptance**:
  - `kDriveItems` remains the incremental `updated_at` checkpoint, while `kDriveLastSuccessfulSync` independently records the last successfully completed synchronization.
  - The new timestamp is partnership-scoped and is cleared through existing checkpoint and partnership-transition operations.
  - Devices at or beyond the 90-day boundary, or with a missing/invalid timestamp and existing cached data, perform an authoritative reconciliation against `v_drive_active_items`.
  - The exceptional scan retrieves only IDs, using the existing 30-item pagination; it does not download all active `DriveItem` records or replace the local cache with a complete server snapshot.
  - Items absent from the authoritative active ID set are removed from Drive, favorites and persisted local caches.
  - Original media and thumbnails for removed local items are invalidated through the existing `MediaCacheService`.
  - Existing active cached items remain available and normal incremental synchronization still retrieves their changes.
  - A change in the Drive probe during the ID scan prevents the operation from being declared complete.
  - Failed or incomplete reads and failed persistence never advance either timestamp.
  - Partially completed local cache writes can be safely reconciled again on retry.
  - Devices within the 90-day window continue using normal incremental synchronization without full ID scans.
  - No `last_app_open_at`, general cache reset, persistent tombstone cache, duplicate checkpoint or additional synchronization service is introduced.
  - Relevant Flutter tests pass and documentation reflects the offline-recovery behavior.