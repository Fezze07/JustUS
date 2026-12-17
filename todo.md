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
  - `Flutter/lib/features/drive/data/drive_repository.dart`
  - `supabase/schemas/public/views/v_drive_dashboard.sql`
  - `supabase/schemas/.pgdelta-export.json`
- **Files**:
  - `Flutter/lib/features/drive/data/drive_repository.dart`
  - `Flutter/lib/features/drive/data/drive_models.dart` — only if view-related model comments or mappings need updating.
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
  - `Flutter/lib/features/drive/data/drive_repository.dart` — `fetchDriveItems()`, `fetchDriveItemsIncremental()`, `fetchFavoriteDriveItems()`.
  - `Flutter/lib/features/drive/data/drive_models.dart` — existing `DriveItem` model.
  - `Flutter/lib/core/local_storage/cache_service.dart` — `CacheService.kDriveItems`.
  - `supabase/schemas/public/views/v_drive_active_items.sql` and `v_drive_deleted_items.sql` — views introduced in 41.2.
- **Files**:
  - `Flutter/lib/features/drive/data/drive_repository.dart`
  - `Flutter/lib/features/drive/data/drive_models.dart` — add a lightweight typed tombstone model if needed.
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
  - `Flutter/lib/features/drive/data/drive_repository.dart` — both RPC consumers.
  - `Flutter/lib/features/drive/state/drive_favorites_coordinator.dart` — favorites revalidation using `max_updated_at` and `item_count`.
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
  - `Flutter/lib/features/drive/state/drive_sync_coordinator.dart`
  - `Flutter/lib/features/drive/state/drive_favorites_coordinator.dart`
  - `Flutter/lib/features/drive/state/drive_state.dart`
  - `Flutter/lib/features/drive/data/drive_repository.dart`
  - `Flutter/lib/core/local_storage/cache_service.dart`
  - `Flutter/lib/core/media/media_cache_service.dart`
- **Files**:
  - `Flutter/lib/features/drive/state/drive_state.dart`
  - `Flutter/lib/features/drive/state/drive_sync_coordinator.dart`
  - `Flutter/lib/features/drive/state/drive_favorites_coordinator.dart`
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
  - `Flutter/lib/features/drive/state/drive_state.dart` — tombstone reconciliation entry point.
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
  - `Flutter/lib/features/drive/state/drive_sync_coordinator.dart` — `hasChanges()`, `sync()` and full-refresh handling.
  - `Flutter/lib/features/drive/data/drive_repository.dart` — active-item queries and existing 30-item pagination.
  - `Flutter/lib/features/drive/state/drive_favorites_coordinator.dart` — persisted favorites cache and reconciliation.
  - `Flutter/lib/core/media/media_cache_service.dart` — existing media-key invalidation.
  - `Backend/core/jobs/retentionJob.js` — 90-day permanent tombstone cleanup.
- **Files**:
  - `Flutter/lib/core/local_storage/cache_service.dart`
  - `Flutter/lib/features/drive/data/drive_repository.dart`
  - `Flutter/lib/features/drive/state/drive_sync_coordinator.dart`
  - `Flutter/lib/features/drive/state/drive_state.dart`
  - `Flutter/lib/features/drive/state/drive_favorites_coordinator.dart`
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

# Phase 42 — Drive Timeline Grid (🟠 HIGH / 🟡 MEDIUM)

### 42.1 Add the Drive Timeline Date Projection (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-13, on `dev`)** — Added `DriveTimelineProjection.fromItems()` and `DriveTimelineGroup` (`key`, local `periodStart`, immutable `DriveItem` references) in `Flutter/lib/features/drive/timeline/drive_timeline_projection.dart`. A single pass parses `createdAt` with `DateTime.parse(...).toLocal()`, orders items by local `createdAt` descending with the incoming index as the only tie-break (no `id` criterion), and derives both `monthlyGroups` (`yyyy-MM`) and `dailyGroups` (`yyyy-MM-dd`) with zero-padded keys and local period starts; empty input yields empty projections and items are neither filtered nor copied. No repository, provider, storage, network or `DriveItem` model changes. Regenerated the barrel with `dart tool/generate_imports.dart` and documented the component, its contract, local-time rules, keys, ordering and data-layer separation in `docs/features/shared-drive/doc.md` (role list, new section, status matrix). · **Verification**: `flutter analyze` clean (0 issues); `flutter test` 722 passed (including the 9 new projection tests and the 2 import-hygiene tests); `dart tool/generate_imports.dart` exported the new file (130 entries). · **Residual**: no production consumer yet — labels, views and `DriveScreen` wiring arrive in 42.2–42.8; a malformed/empty `createdAt` throws from `DateTime.parse` by design (Supabase timestamps are treated as valid, no `Undated` bucket), and only loaded items are projected since filtering remains the Drive screen's job.
- **Sources**:
  - Approved Drive Timeline specification — temporal grouping and ordering rules.
  - `docs/features/shared-drive/doc.md:49-59` — Current Drive frontend architecture.
- **Files**:
  - `Flutter/lib/features/drive/timeline/drive_timeline_projection.dart` (new).
  - `Flutter/lib/all_imports.dart` (generated export).
  - `Flutter/test/drive_timeline_projection_test.dart` (new).
  - `docs/features/shared-drive/doc.md`.
- **Defect**:
  - The current Drive implementation has no dedicated projection capable of transforming the already-loaded `DriveItem` collection into reusable monthly and daily timeline groups.
  - Date parsing, temporal grouping and chronological ordering must not be duplicated across the future timeline widgets.
  - The existing `compareDriveItems()` also uses `id` as a secondary sorting criterion, which must not become an additional ordering rule in the new timeline projection.
- **Fix**:
  1. Create `drive_timeline_projection.dart` as a dedicated, stateless presentation-layer component. It must consume the existing `DriveItem` collection and produce reusable monthly and daily projections without accessing repositories, providers, storage or network services.
  2. Introduce a reusable temporal group model containing:
     - A stable period key.
     - The corresponding local period-start `DateTime`.
     - The `DriveItem` references belonging to that period.
  3. Introduce `DriveTimelineProjection` with a single construction entry point that produces both:
     - **Monthly groups**: one group per calendar month, identified by `yyyy-MM`.
     - **Daily groups**: one group per calendar day, identified by `yyyy-MM-dd`.
  4. Parse each item's `createdAt` using `DateTime.parse(item.createdAt).toLocal()` before extracting its calendar year, month and day. Supabase generates these timestamps, so treat them as valid and do not introduce invalid-date fallbacks, nullable date groups or an `Undated` category.
  5. Apply temporal grouping exclusively using the locally converted `createdAt` values. Do not use `updatedAt`, item IDs, upload order or other metadata to determine group membership.
  6. Order both monthly and daily groups chronologically from newest to oldest. Order items inside each group by `createdAt` descending. Preserve the incoming relative order when timestamps are identical rather than introducing an additional sorting criterion.
  7. Ensure every input item appears exactly once in the monthly projection and exactly once in the daily projection, preserving its original `DriveItem` data. Do not filter media types inside the projection; filtering will be applied by the Drive screen before grouping.
  8. Do not generate empty groups or create a group when no items belong to its period. An empty input collection must produce empty monthly and daily projections.
  9. Keep the existing `DriveItem`, `DriveRepository`, `DriveState` and `DriveSyncCoordinator` implementations unchanged. Do not introduce additional models for stored media, queries, RPCs, endpoints, caching or synchronization.
  10. Run `dart tool/generate_imports.dart` from `Flutter/` to regenerate the application import barrel instead of editing `all_imports.dart` manually.
  11. Create `Flutter/test/drive_timeline_projection_test.dart` covering:
      - Correct monthly grouping across multiple calendar months.
      - Correct daily grouping across multiple calendar days.
      - Stable `yyyy-MM` and `yyyy-MM-dd` keys, including zero-padded month and day values.
      - Local timezone conversion before determining month and day boundaries.
      - Descending chronological ordering of groups and their items.
      - Preservation of incoming order when multiple items have identical `createdAt` timestamps.
      - Every input item appearing exactly once in each projection.
      - Empty input producing no temporal groups.
      - Preservation of the original `DriveItem` references and their data.
  12. Update `docs/features/shared-drive/doc.md` to document the new projection component, its input/output contract, local-time conversion, stable period keys, ordering rules and separation from the existing data layer.
- **Acceptance**:
  - `DriveTimelineProjection` produces independent monthly and daily projections from the existing `DriveItem` collection.
  - Monthly groups use stable `yyyy-MM` keys and daily groups use stable `yyyy-MM-dd` keys.
  - All temporal grouping and ordering use `createdAt` after local timezone conversion.
  - Both projections are ordered newest first, with equal timestamps preserving their incoming relative order.
  - Every input item appears exactly once in each projection, without duplicated items or empty groups.
  - The projection does not modify, copy into alternative media models or otherwise mutate existing `DriveItem` data.
  - Date-invalid handling and an `Undated` group are not introduced.
  - No repository, state management, synchronization, database, network or caching behavior changes.
  - `dart tool/generate_imports.dart` completes successfully and the generated barrel exports the new projection.
  - `flutter analyze` reports no issues.
  - `flutter test test/drive_timeline_projection_test.dart` passes.
  - `docs/features/shared-drive/doc.md` accurately documents the new projection architecture.

### 42.2 Add Localized Drive Timeline Date Labels (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-13, on `dev`)** — Added `DriveTimelineDateFormatter` with the two static methods `formatMonth(DateTime, String)` (`DateFormat.yMMMM`) and `formatDay(DateTime, String)` (`DateFormat.yMMMMEEEEd`) in `Flutter/lib/features/drive/timeline/drive_timeline_date_formatter.dart`; both format the supplied date directly, with no parsing, timezone conversion or mutation, and take the locale explicitly (callers use `Localizations.localeOf(context).toLanguageTag()`). No ARB keys, catalogs or new dependencies; the class is standalone (`intl` only) and was added to `_standalone` in `test/import_hygiene_test.dart`. Regenerated the barrel with `dart tool/generate_imports.dart` and documented the formatter, skeletons, Italian/English output, locale selection and separation from the projection in `docs/features/shared-drive/doc.md` (role list, projection subsection, status matrix). · **Verification**: `flutter analyze` clean (0 issues); `flutter test test/drive_timeline_date_formatter_test.dart test/import_hygiene_test.dart` 7 passed — 5 formatter tests pin `March 2026` / `marzo 2026`, `Thursday, March 5, 2026` / `giovedì 5 marzo 2026`, year inclusion, locale switching and direct local-date formatting, plus 2 import-hygiene tests; `dart tool/generate_imports.dart` exported the formatter (131 entries). · **Residual**: no widget consumes the formatter yet — 42.5/42.6 pass the active locale when rendering headings; runtime formatting relies on the `flutter_localizations` date symbols already loaded by the app, and the unit test initializes them explicitly with `initializeDateFormatting()`.
- **Dependencies**:
  - 42.1 — Add the Drive Timeline Date Projection.
- **Sources**:
  - `Flutter/l10n.yaml` — Supported locales (`it`, `en`) and localization configuration.
  - `Flutter/pubspec.yaml` — Existing `intl` dependency.
  - `Flutter/lib/features/mood/screens/mood_screen.dart:339-343` — Existing locale-aware `DateFormat` usage.
  - `docs/app/localization/doc.md` — Current Flutter localization architecture.
  - `docs/features/shared-drive/doc.md:49-59` — Current Drive frontend architecture.
- **Files**:
  - `Flutter/lib/features/drive/timeline/drive_timeline_date_formatter.dart` (new).
  - `Flutter/lib/all_imports.dart` (generated export).
  - `Flutter/test/drive_timeline_date_formatter_test.dart` (new).
  - `docs/features/shared-drive/doc.md`.
- **Defect**:
  - The new Drive Timeline projection provides local temporal group dates, but there is no dedicated formatter defining how monthly and daily group headings should be displayed.
  - Formatting these labels independently inside different timeline widgets would duplicate date-formatting logic and risk inconsistent localization.
  - The application already supports Italian and English, but the new timeline headings must respect the currently selected application language.
- **Fix**:
  1. Create `drive_timeline_date_formatter.dart` as a stateless presentation utility dedicated to Drive Timeline date labels.
  2. Implement two formatting methods:
     - `formatMonth(DateTime date, String locale)` — formats month headings using the localized `yMMMM` date skeleton.
     - `formatDay(DateTime date, String locale)` — formats daily headings using the localized `yMMMMEEEEd` date skeleton, including the weekday.
  3. Use `DateFormat` from the existing `intl` dependency. Rely on its locale-specific formatting patterns rather than manually assembling date strings or maintaining separate month and weekday translations.
  4. Accept the active locale explicitly through the formatter API. Timeline widgets must obtain it from `Localizations.localeOf(context).toLanguageTag()` and pass it to the relevant formatting method.
  5. Preserve the locale-specific ordering, punctuation, capitalization and month/weekday names supplied by `intl`. Do not manually capitalize or transform the formatted output.
  6. Format the `DateTime` supplied by the timeline projection directly. The projection already converts `createdAt` into local time, so the formatter must not parse timestamps, perform another timezone conversion or modify the supplied date.
  7. Keep this component independent of `DriveRepository`, `DriveState`, `DriveSyncCoordinator`, storage, networking and UI widgets. It must not store localized labels in the temporal projection or mutate its group dates.
  8. Do not introduce additional localization dependencies, manually maintained month-name lists or new ARB entries. The existing `intl` date symbols already provide the localized labels for the supported locales.
  9. Ensure the generated application import barrel exports the new formatter. Run `dart tool/generate_imports.dart` from `Flutter/`; do not edit `all_imports.dart` manually.
  10. Create `Flutter/test/drive_timeline_date_formatter_test.dart` covering:
      - Correct monthly formatting in Italian and English.
      - Correct daily formatting in Italian and English, including localized weekday names.
      - Inclusion of the year in both monthly and daily labels.
      - Locale changes producing the corresponding localized output.
      - Formatting preserving the supplied local calendar date without additional timezone conversion.
  11. Update `docs/features/shared-drive/doc.md` to document the formatter, its two methods, supported locales, locale-selection mechanism and separation from the date projection.
- **Acceptance**:
  - Monthly labels use the localized `yMMMM` format.
  - Daily labels use the localized `yMMMMEEEEd` format.
  - Italian and English labels are correctly formatted using the existing `intl` localization data.
  - Timeline widgets can format labels using the currently selected application locale.
  - The formatter does not parse timestamps, perform timezone conversions or mutate supplied dates.
  - Formatting logic is centralized and is not duplicated inside timeline widgets.
  - No new ARB entries, localization dependencies, date-name catalogs or localization state mechanisms are introduced.
  - Existing Drive projection and data-layer behavior remains unchanged.
  - `dart tool/generate_imports.dart` completes successfully and the generated barrel exports the formatter.
  - `flutter analyze` reports no issues.
  - `flutter test test/drive_timeline_date_formatter_test.dart` passes.
  - `docs/features/shared-drive/doc.md` accurately documents the localized date-formatting component.

### 42.3 Introduce the Drive Timeline View Controller (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-13, on `dev`)** — Added `DriveTimelineLevel` (`months`, `days`, `photos`) and `DriveTimelineController extends ChangeNotifier` in `Flutter/lib/features/drive/timeline/drive_timeline_controller.dart`. It starts on `days`, exposes a read-only `level` getter and moves exactly one level per `zoomIn()`/`zoomOut()`; a boundary returns `false` without notifying, while a successful transition returns `true` and calls `notifyListeners()` once. The controller references no `DriveState`, repository, storage, projection or formatter and stores no dates, group keys, items or scroll offsets. It is standalone (`flutter/foundation.dart` only, so added to `_standalone` in `test/import_hygiene_test.dart`), `DriveScreen` is untouched, and the barrel was regenerated. Documented the levels, initial state, transitions and separation in `docs/features/shared-drive/doc.md` (role list, new navigation section, status matrix). · **Verification**: `flutter analyze` clean (0 issues); `flutter test test/drive_timeline_controller_test.dart test/import_hygiene_test.dart` 8 passed — 6 controller tests (initial `days`, both one-level sequences, boundaries, boolean results, exactly one notification per success and none on a blocked transition, independent instances) plus 2 import-hygiene tests; `dart tool/generate_imports.dart` exported the controller (132 entries). · **Residual**: the controller is not instantiated anywhere yet — `DriveScreen` lifecycle/wiring arrives in 42.8, pinch navigation in 42.10 and the level slider in 42.11 will reuse this single state, while temporal context and scroll restoration remain 42.16.
- **Dependencies**:
  - None. The controller owns timeline navigation state independently of date projection and date formatting.
- **Sources**:
  - Approved Drive Timeline specification — Three-level navigation, initial Days level and one-level-at-a-time zoom transitions.
  - `Flutter/lib/features/drive/drive_screen.dart` — Current Drive screen state ownership.
  - `Flutter/lib/features/drive/state/drive_state.dart` — Existing separation between UI-facing state and dedicated coordinators.
  - `docs/features/shared-drive/doc.md:49-59` — Current Drive frontend architecture.
- **Files**:
  - `Flutter/lib/features/drive/timeline/drive_timeline_controller.dart` (new).
  - `Flutter/lib/all_imports.dart` (generated export).
  - `Flutter/test/drive_timeline_controller_test.dart` (new).
  - `docs/features/shared-drive/doc.md`.
- **Defect**:
  - The Drive implementation has no dedicated state controller for navigating between the three planned Timeline levels.
  - Implementing zoom transitions directly inside `DriveScreen` would mix navigation state with screen rendering and make the transition rules difficult to test independently.
  - Timeline navigation needs a single source of truth so future pinch gestures and the bottom level slider can operate on the same state.
- **Fix**:
  1. Create `drive_timeline_controller.dart` containing:
     - `DriveTimelineLevel` enum with exactly three values: `months`, `days` and `photos`.
     - `DriveTimelineController`, extending Flutter's `ChangeNotifier`.
  2. Make `days` the controller's initial level.
  3. Expose a read-only `level` getter for the currently selected timeline level. Do not expose a public mutable level field.
  4. Implement `zoomIn()` with exactly one transition per invocation:
     - `months` → `days`.
     - `days` → `photos`.
     - `photos` → remains `photos`.
  5. Implement `zoomOut()` with exactly one transition per invocation:
     - `photos` → `days`.
     - `days` → `months`.
     - `months` → remains `months`.
  6. Make both transition methods return `true` when the level changes and `false` when the controller is already at the corresponding boundary.
  7. Call `notifyListeners()` exactly once after each successful transition. Boundary operations must not notify listeners.
  8. Keep the controller independent of `DriveState`, repositories, providers, storage, network services, temporal projection models and localized date formatting. It owns only the current navigation level.
  9. Do not store selected dates, temporal group keys, selected items or scroll offsets in this controller. Temporal context and scroll-position preservation belong to a separate implementation item.
  10. Do not integrate the controller into `DriveScreen` yet. Screen integration and controller lifecycle ownership belong to the dedicated integration item.
  11. Do not add slider-specific arbitrary-level setters in this item. Slider synchronization will be implemented separately while preserving the same level state.
  12. Ensure the generated application import barrel exports the new controller. Run `dart tool/generate_imports.dart` from `Flutter/`; do not edit `all_imports.dart` manually.
  13. Create `Flutter/test/drive_timeline_controller_test.dart` covering:
      - Initial level being `days`.
      - `months` → `days` → `photos` through consecutive zoom-in calls.
      - `photos` → `days` → `months` through consecutive zoom-out calls.
      - Zooming beyond either boundary leaving the level unchanged.
      - Correct boolean return values for successful and blocked transitions.
      - Exactly one listener notification for each successful transition.
      - No listener notification when a transition is blocked by a boundary.
      - Independent controller instances maintaining independent navigation state.
  14. Update `docs/features/shared-drive/doc.md` to document the controller, its three levels, initial state, transition rules and separation from `DriveState` and temporal context management.
- **Acceptance**:
  - `DriveTimelineController` exposes exactly the three approved timeline levels.
  - Its initial level is `days`.
  - Each zoom operation moves exactly one level and never skips an intermediate level.
  - Boundary operations leave the current level unchanged and return `false`.
  - Successful transitions return `true` and notify listeners exactly once.
  - No date selection, temporal context or scroll-position state is introduced.
  - No repository, synchronization, caching, network or existing `DriveState` behavior changes.
  - `DriveScreen` remains untouched until its dedicated integration item.
  - `dart tool/generate_imports.dart` completes successfully and the generated barrel exports the controller.
  - `flutter analyze` reports no issues.
  - `flutter test test/drive_timeline_controller_test.dart` passes.
  - `docs/features/shared-drive/doc.md` accurately documents the new controller.

### 42.4 Create a Protected Drive Timeline Thumbnail Widget (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-13, on `dev`)** — Added the stateless `DriveTimelineThumbnail(DriveItem)` cell in `Flutter/lib/features/drive/timeline/widgets/drive_timeline_thumbnail.dart`. Image/video items with a `contentThumb` pass that storage key unchanged to `ProtectedNetworkImage` with `BoxFit.cover` (protected URL resolution, auth headers, cache acquisition/release and the shared manager stay inside that component) plus the existing muted loading spinner and `broken_image` error tile; missing thumbnails show `image_not_supported` / `play_circle_outline` and never request `item.content`. Audio keeps the `audiotrack` icon on `infoSurface` and PDFs the `picture_as_pdf` icon on `neutralMuted`, both without network media. The cell has no tap, favorite, video overlay, header or navigation behavior, so `DriveGridItem` and `DriveScreen` are untouched. Regenerated the barrel and documented the widget in `docs/features/shared-drive/doc.md` (role list, new thumbnails section, status matrix) plus the consumer list in `docs/app/storage-and-caching/doc.md`. · **Verification**: `flutter analyze` clean (0 issues); `flutter test test/drive_timeline_thumbnail_test.dart test/import_hygiene_test.dart` 12 passed — 10 widget tests (image/video `ProtectedNetworkImage` source, `BoxFit.cover`, shared manager/cache key, video without a player, image/video placeholders, no original fallback, static audio/PDF, replaced thumbnail dropping the old source) plus 2 import-hygiene tests; `dart tool/generate_imports.dart` exported the widget (133 entries). · **Residual**: no timeline view consumes the cell yet — 42.5/42.6 compose it into monthly/daily slivers; a `contentThumb` key that no longer exists in R2 shows `broken_image` (still no original fallback), and cache pinning/release remain `ProtectedNetworkImage`'s responsibility.
- **Sources**:
  - Approved Drive Timeline specification — Protected thumbnail rendering, lazy loading, cache reuse and original-media loading boundaries.
  - `Flutter/lib/features/drive/widgets/drive_grid_item.dart` — Existing Drive media-type rendering and thumbnail placeholders.
  - `Flutter/lib/shared/widgets/protected_network_image.dart` — Existing authenticated image loading, cache pinning and resource release.
  - `Flutter/lib/core/media/media_cache_service.dart` — Shared media cache acquisition, invalidation and release.
  - `Flutter/lib/core/media/media_cache_manager.dart` — Existing protected-media cache manager.
  - `Flutter/test/drive_grid_item_test.dart` — Existing thumbnail rendering and fallback test conventions.
  - `Flutter/test/protected_network_image_test.dart` — Existing protected image authentication and cache tests.
  - `docs/features/shared-drive/doc.md` — Current Drive frontend architecture.
  - `docs/app/storage-and-caching/doc.md` — Existing shared media-cache architecture.
- **Files**:
  - `Flutter/lib/features/drive/timeline/widgets/drive_timeline_thumbnail.dart` (new).
  - `Flutter/lib/all_imports.dart` (generated export).
  - `Flutter/test/drive_timeline_thumbnail_test.dart` (new).
  - `docs/features/shared-drive/doc.md`.
  - `docs/app/storage-and-caching/doc.md`.
- **Defect**:
  - The current Drive grid has its own thumbnail rendering implementation, while the existing `ProtectedNetworkImage` already provides a reusable component for authenticated media loading and cache lifecycle management.
  - The new Timeline needs a dedicated thumbnail widget that reuses the established protected-media infrastructure without duplicating authentication, caching or download logic.
  - Image and video items must never fall back to their full-size original media when a thumbnail is missing.
- **Fix**:
  1. Create `drive_timeline_thumbnail.dart` containing a dedicated, stateless `DriveTimelineThumbnail` widget.
  2. Accept an existing `DriveItem` as the required input. Do not introduce alternative media models or copy the item's stored metadata into another representation.
  3. Render image and video thumbnails using `item.contentThumb` and the existing `ProtectedNetworkImage` widget.
  4. Pass the original thumbnail storage key directly to `ProtectedNetworkImage`. Let that component handle protected URL resolution, authentication headers, cache acquisition and release.
  5. Use `BoxFit.cover` so thumbnails fill the grid cells without distorting their aspect ratio.
  6. When an image or video has no `contentThumb`, display a type-appropriate placeholder. Never fall back to `item.content` or request the original media as a thumbnail.
  7. Preserve static media representations for non-image types:
     - **Audio**: display the existing audio icon and information-surface styling.
     - **PDF**: display the existing PDF icon and neutral placeholder styling.
  8. Provide consistent loading and error placeholders for protected image requests, reusing the existing Drive visual conventions and theme palette.
  9. Keep the widget responsible exclusively for thumbnail and placeholder rendering. Do not add tap navigation, favorite indicators, video overlays, date headers, selection state or timeline-level navigation; those belong to the parent timeline components.
  10. Do not introduce direct `CachedNetworkImage` usage, custom HTTP requests, new cache managers, prefetching services or additional media-download logic. Reuse `ProtectedNetworkImage`, `MediaCacheService` and `MediaCacheManager`.
  11. Keep thumbnail loading lazy: the widget must request media only when its image component is mounted. Do not proactively download thumbnails for off-screen items.
  12. Do not modify the existing `DriveGridItem` implementation or change the current Drive screen in this item.
  13. Ensure the generated application import barrel exports the new widget. Run `dart tool/generate_imports.dart` from `Flutter/`; do not edit `all_imports.dart` manually.
  14. Create `Flutter/test/drive_timeline_thumbnail_test.dart` covering:
      - Image items rendering their generated thumbnail through `ProtectedNetworkImage`.
      - Video items rendering their generated thumbnail without initializing a video player.
      - Image items without thumbnails displaying their placeholder.
      - Video items without thumbnails displaying their placeholder.
      - Missing thumbnails never falling back to the original media key.
      - Audio items displaying the existing static audio representation without requesting network media.
      - PDF items displaying the existing static PDF representation without requesting network media.
      - Protected thumbnail rendering reusing the existing `MediaCacheService` manager and cache key.
      - Replacing an item's thumbnail updating the protected image source without retaining the previous thumbnail.
  15. Update `docs/features/shared-drive/doc.md` to document the new widget, supported media types, thumbnail-only behavior and relationship with `ProtectedNetworkImage`.
  16. Update `docs/app/storage-and-caching/doc.md` to include `DriveTimelineThumbnail` as a consumer of the existing protected-media cache, without documenting or introducing another cache policy.
- **Acceptance**:
  - `DriveTimelineThumbnail` renders image and video thumbnails exclusively through `ProtectedNetworkImage`.
  - Thumbnail requests use the existing protected-media authentication and shared cache infrastructure.
  - Original media is never downloaded or displayed as a fallback thumbnail.
  - Missing thumbnails display the appropriate existing type placeholder.
  - Audio and PDF items remain static representations and do not trigger media downloads.
  - Thumbnail loading remains lazy and does not introduce proactive prefetching.
  - Cache pinning and release remain owned by `ProtectedNetworkImage`.
  - No new cache manager, network implementation, media model or download service is introduced.
  - Existing `DriveGridItem` and `DriveScreen` behavior remains unchanged.
  - `dart tool/generate_imports.dart` completes successfully and the generated barrel exports the widget.
  - `flutter analyze` reports no issues.
  - `flutter test test/drive_timeline_thumbnail_test.dart` passes.
  - Both documentation files accurately describe the new widget and its use of the existing media-cache architecture.

### 42.5 Implement the Continuous Monthly Timeline Grid (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-13, on `dev`)** — Added the sliver-based `DriveTimelineMonthsView` in `Flutter/lib/features/drive/timeline/widgets/drive_timeline_months_view.dart`. It takes the projection's `monthlyGroups` and an `onOpenItem` callback, then emits one keyed `SliverMainAxisGroup` per non-empty month (`ValueKey('month-yyyy-MM')`) containing the `DriveTimelineDateFormatter.formatMonth()` heading with the active locale, the existing accent gradient divider and a three-column `SliverGrid` (6 px main/cross spacing, 16 px horizontal padding, `16/24/16/12` heading inset) of `DriveTimelineThumbnail` cells. Headings are non-interactive; cells are keyed `ValueKey('item-yyyy-MM-id')`, keep `drive_openTooltip` semantics and call `onOpenItem(item)`. No parsing, grouping, sorting, filtering, state, repository or nested scroll view; empty groups are skipped. Documented the widget, sliver composition, geometry and separation in `docs/features/shared-drive/doc.md` (role list, new monthly grid section, status matrix). · **Verification**: `flutter analyze` clean (0 issues); `flutter test test/drive_timeline_months_view_test.dart test/import_hygiene_test.dart` 8 passed — 6 widget tests (localized EN/IT headings and newest-first order, per-month item order, exactly-once/stable section and item keys, non-interactive headings plus callback identity, image/video protected thumbnails with static audio/PDF, empty and empty-group projections with a single `Scrollable`) plus 2 import-hygiene tests; `dart tool/generate_imports.dart` exported the widget (134 entries). · **Residual**: not integrated into `DriveScreen` yet — 42.8 owns wiring; the daily grid (42.6) and selected-day photos view (42.7) are separate, and a `contentThumb` key missing from R2 still shows `broken_image` with no original fallback.
- **Dependencies**:
  - 42.1 — Add the Drive Timeline Date Projection.
  - 42.2 — Add Localized Drive Timeline Date Labels.
  - 42.4 — Create a Protected Drive Timeline Thumbnail Widget.
- **Sources**:
  - Approved Drive Timeline specification — Continuous grid, monthly grouping and non-interactive temporal headers.
  - `Flutter/lib/features/drive/screens/drive_screen.dart:222-278` — Existing three-column Drive grid.
  - `Flutter/lib/features/drive/widgets/drive_grid_item.dart` — Existing media rendering and interaction conventions.
  - `Flutter/lib/features/drive/data/drive_models.dart` — Existing `DriveItem` model.
  - `docs/features/shared-drive/doc.md:49-59` — Current Drive frontend architecture.
- **Files**:
  - `Flutter/lib/features/drive/timeline/widgets/drive_timeline_months_view.dart` (new).
  - `Flutter/lib/all_imports.dart` (generated export).
  - `Flutter/test/drive_timeline_months_view_test.dart` (new).
  - `docs/features/shared-drive/doc.md`.
- **Defect**:
  - The current Drive screen renders loaded media in a flat grid without temporal sections.
  - The monthly Timeline needs localized month headings and directly associated media grids within one continuous scrolling experience.
  - Month headings must remain informational rather than becoming interactive collections or cards.
- **Fix**:
  1. Create `drive_timeline_months_view.dart` containing a dedicated `DriveTimelineMonthsView` widget.
  2. Accept the monthly groups produced by `DriveTimelineProjection` and a callback for opening the original `DriveItem`.
  3. Render groups in their supplied order, with each month containing a localized heading, a visual divider and its media grid. Do not duplicate date parsing, grouping, sorting or filtering.
  4. Format headings through `DriveTimelineDateFormatter.formatMonth()`, passing the group's local period-start date and the active locale from `Localizations.localeOf(context).toLanguageTag()`.
  5. Preserve the existing three-column grid geometry: 6 px main-axis spacing, 6 px cross-axis spacing and 16 px horizontal padding.
  6. Compose all month sections as slivers within the parent scrollable. Do not introduce nested independent scroll views.
  7. Keep headings non-interactive. Render media cells through `DriveTimelineThumbnail`, preserving original `DriveItem` references. Only media cells respond to taps, invoking the supplied callback with the corresponding item and preserving the existing `drive_openTooltip` accessibility convention.
  8. Use stable keys based on the monthly projection's `yyyy-MM` key and each item's `DriveItem.id`.
  9. Do not render empty monthly sections. Leave empty-state handling to the caller.
  10. Keep the widget independent of `DriveState`, repositories, providers, storage, networking, pagination and synchronization. Do not integrate it into `DriveScreen` yet or implement other Timeline levels, navigation, zoom, slider controls or scroll-position preservation.
  11. Run `dart tool/generate_imports.dart` from `Flutter/` to regenerate the application import barrel. Do not edit `all_imports.dart` manually.
  12. Create `Flutter/test/drive_timeline_months_view_test.dart` covering:
      - Multiple monthly sections, localized headings in Italian and English, and preservation of projection and item order.
      - Every item appearing exactly once under its corresponding month.
      - Non-interactive headings and correct media-cell callback behavior.
      - Image/video thumbnail reuse and static audio/PDF representations.
      - Stable section and item keys.
      - Empty projections producing no sections and no nested independent scroll views.
  13. Update `docs/features/shared-drive/doc.md` to document the widget, sliver composition, grid geometry, localized headings, media rendering and separation from state management and pagination.
- **Acceptance**:
  - Every non-empty monthly projection group renders exactly once, in newest-first order, with its original items and order preserved.
  - Month headings display the localized month and year and remain non-interactive.
  - All sections participate in one continuous vertical scrolling experience using the existing three-column geometry.
  - Media interaction and thumbnail rendering reuse the existing callback and protected-media infrastructure.
  - No empty sections, duplicated grouping logic, nested scroll views or data-layer dependencies are introduced.
  - `DriveScreen` and existing Drive data-layer behavior remain unchanged.
  - `dart tool/generate_imports.dart` completes successfully and exports the new widget.
  - `flutter analyze` reports no issues.
  - `flutter test test/drive_timeline_months_view_test.dart` passes.
  - `docs/features/shared-drive/doc.md` accurately documents the implementation.

### 42.6 Implement the Continuous Daily Timeline Grid (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-14, on `dev`)** — Added the sliver-based `DriveTimelineDaysView` in `Flutter/lib/features/drive/timeline/widgets/drive_timeline_days_view.dart`, mirroring the monthly grid without touching it. It takes the projection's `dailyGroups` and an `onOpenItem` callback, then emits one keyed `SliverMainAxisGroup` per non-empty day (`ValueKey('day-yyyy-MM-dd')`) containing the `DriveTimelineDateFormatter.formatDay()` heading (`yMMMMEEEEd`: weekday, day, month, year) with the active locale, the same accent gradient divider and a three-column `SliverGrid` (6 px main/cross spacing, 16 px horizontal padding, `16/24/16/12` heading inset) of `DriveTimelineThumbnail` cells. Headings are non-interactive; cells are keyed `ValueKey('item-yyyy-MM-dd-id')`, keep `drive_openTooltip` semantics and call `onOpenItem(item)`. No parsing, grouping, sorting, filtering, state, repository or nested scroll view; empty groups are skipped. Documented the widget, sliver composition, geometry and separation in `docs/features/shared-drive/doc.md` (role list, new daily grid section, status matrix). · **Verification**: `flutter analyze` clean (0 issues); `flutter test test/drive_timeline_days_view_test.dart test/import_hygiene_test.dart` 8 passed — 6 widget tests (localized EN/IT weekday headings and newest-first section order, per-day item order and exactly-once/stable section and item keys, non-interactive headings plus callback identity, image/video protected thumbnails with static audio/PDF, empty and empty-group projections with a single `Scrollable`) plus 2 import-hygiene tests; `dart tool/generate_imports.dart` exported the widget (135 entries). · **Residual**: not integrated into `DriveScreen` yet — 42.8 owns wiring, 42.7 the selected-day photos view, and a `contentThumb` key missing from R2 still shows `broken_image` with no original fallback; like the monthly heading, the longer weekday heading sits in an unconstrained `Row` text, so an extreme text scale on a narrow device could overflow (shared limitation of both grids, revisit with 42.8/42.11).
- **Dependencies**:
  - 42.1 — Add the Drive Timeline Date Projection.
  - 42.2 — Add Localized Drive Timeline Date Labels.
  - 42.4 — Create a Protected Drive Timeline Thumbnail Widget.
- **Sources**:
  - Approved Drive Timeline specification — Daily grouping, continuous scrolling and non-interactive temporal headers.
  - `Flutter/lib/features/drive/screens/drive_screen.dart:222-278` — Existing three-column Drive grid.
  - `Flutter/lib/features/drive/widgets/drive_grid_item.dart` — Existing media rendering and interaction conventions.
  - `Flutter/lib/features/drive/data/drive_models.dart` — Existing `DriveItem` model.
  - `docs/features/shared-drive/doc.md:49-59` — Current Drive frontend architecture.
- **Files**:
  - `Flutter/lib/features/drive/timeline/widgets/drive_timeline_days_view.dart` (new).
  - `Flutter/lib/all_imports.dart` (generated export).
  - `Flutter/test/drive_timeline_days_view_test.dart` (new).
  - `docs/features/shared-drive/doc.md`.
- **Defect**:
  - The current Drive implementation has no daily Timeline view capable of displaying media grouped by calendar day.
  - The daily level needs localized weekday and date headings within one continuous scrolling experience.
  - Daily sections must follow the same visual and interaction conventions as the monthly Timeline without duplicating temporal grouping or thumbnail-loading logic.
- **Fix**:
  1. Create `drive_timeline_days_view.dart` containing a dedicated `DriveTimelineDaysView` widget.
  2. Accept the daily groups produced by `DriveTimelineProjection` and a callback for opening the original `DriveItem`. Reuse the temporal group model introduced in 42.1.
  3. Render groups in their supplied order, with each day containing a localized heading, visual divider and media grid. Do not duplicate date parsing, grouping, sorting or filtering.
  4. Format headings through `DriveTimelineDateFormatter.formatDay()`, passing the group's local period-start date and the active locale from `Localizations.localeOf(context).toLanguageTag()`. Display the weekday, month and year.
  5. Preserve the existing three-column grid geometry: 6 px main-axis spacing, 6 px cross-axis spacing and 16 px horizontal padding. Maintain consistent heading typography, spacing and divider styling with the monthly Timeline.
  6. Compose all daily sections as slivers within the parent scrollable. Do not introduce nested independent scroll views.
  7. Keep headings non-interactive. Render media cells through `DriveTimelineThumbnail`, preserving original `DriveItem` references. Only media cells respond to taps, invoking the supplied callback with the corresponding item and preserving the existing `drive_openTooltip` accessibility convention.
  8. Use stable keys based on the daily projection's `yyyy-MM-dd` key and each item's `DriveItem.id`.
  9. Do not render empty daily sections. Leave empty-state handling to the caller.
  10. Keep the widget independent of `DriveState`, repositories, providers, storage, networking, pagination and synchronization. Do not integrate it into `DriveScreen` yet or implement the selected-day Photos view, navigation, zoom, pinch gestures, slider controls or scroll-position preservation.
  11. Run `dart tool/generate_imports.dart` from `Flutter/` to regenerate the application import barrel. Do not edit `all_imports.dart` manually.
  12. Create `Flutter/test/drive_timeline_days_view_test.dart` covering:
      - Multiple daily sections with localized Italian and English headings, including correct weekday, month and year.
      - Preservation of projection and item order, with every item appearing exactly once under its corresponding day.
      - Non-interactive headings and correct media-cell callback behavior.
      - Image/video thumbnail reuse and static audio/PDF representations.
      - Stable section and item keys.
      - Empty projections producing no sections and no nested independent scroll views.
  13. Update `docs/features/shared-drive/doc.md` to document the daily Timeline widget, sliver composition, grid geometry, localized weekday headings, media rendering and separation from state management and pagination.
- **Acceptance**:
  - Every non-empty daily projection group renders exactly once, in newest-first order, with its original items and order preserved.
  - Daily headings display the localized weekday, month and year and remain non-interactive.
  - All sections participate in one continuous vertical scrolling experience using the same three-column geometry as the monthly Timeline.
  - Media interaction and thumbnail rendering reuse the existing callback and protected-media infrastructure.
  - No empty sections, duplicated grouping logic, nested scroll views or data-layer dependencies are introduced.
  - The monthly Timeline implementation and existing Drive data-layer behavior remain unchanged.
  - `dart tool/generate_imports.dart` completes successfully and exports the new widget.
  - `flutter analyze` reports no issues.
  - `flutter test test/drive_timeline_days_view_test.dart` passes.
  - `docs/features/shared-drive/doc.md` accurately documents the implementation.

### 42.7 Implement the Selected-Day Photos Grid (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-14, on `dev`)** — Added the sliver-based `DriveTimelinePhotosView` in `Flutter/lib/features/drive/timeline/widgets/drive_timeline_photos_view.dart`. It takes one already-selected `DriveTimelineGroup` plus `onOpenItem`, renders only that group's items and never reads the projection, so day selection stays with the caller. The section is a keyed `SliverMainAxisGroup` (`ValueKey('day-yyyy-MM-dd')`) with the `DriveTimelineDateFormatter.formatDay()` heading and accent gradient divider, then a two-column `SliverGrid` (6 px main/cross spacing, 16 px horizontal padding, `16/24/16/12` heading inset, square cells) of `DriveTimelineThumbnail` cells keyed `ValueKey('item-yyyy-MM-dd-id')`, so thumbnails are measurably wider than the three-column grids. Headings are non-interactive; cells keep `drive_openTooltip` semantics and call `onOpenItem(item)` with the original item. No regrouping, sorting, filtering, alternative media model, video player, original-media request or nested scroll view; an empty group renders nothing at all and defers empty-state handling to the caller. Documented the widget, input contract, geometry and separation in `docs/features/shared-drive/doc.md` (role list, new photos grid section, status matrix). · **Verification**: `flutter analyze` clean (0 issues); `flutter test test/drive_timeline_photos_view_test.dart test/import_hygiene_test.dart` 9 passed — 7 widget tests (single-day heading and item set, IT/EN weekday heading, supplied order plus exactly-once rendering, two-column delegate and a measured cell wider than the daily grid, non-interactive heading with callback identity, protected image/video thumbnails with static audio/PDF and no `VideoPlayer`/original request, empty group with one `Scrollable`) plus 2 import-hygiene tests; `dart tool/generate_imports.dart` exported the widget (136 entries); `dart format --set-exit-if-changed` 0 changed. · **Residual**: not integrated into `DriveScreen` yet — 42.8 owns level switching and 42.16 the temporal context; the caller must pass a `dailyGroups` entry or the empty state is silent, and the heading keeps the shared unconstrained-`Row` text of the monthly/daily grids, so an extreme text scale on a narrow device could still overflow.
- **Dependencies**:
  - 42.1 — Add the Drive Timeline Date Projection.
  - 42.2 — Add Localized Drive Timeline Date Labels.
  - 42.4 — Create a Protected Drive Timeline Thumbnail Widget.
- **Sources**:
  - Approved Drive Timeline specification — Photos level displays the media belonging to one selected day using larger thumbnails.
  - `Flutter/lib/features/drive/screens/drive_screen.dart:222-278` — Existing Drive grid composition and scrolling conventions.
  - `Flutter/lib/features/drive/widgets/drive_grid_item.dart` — Existing media rendering and interaction conventions.
  - `Flutter/lib/features/drive/data/drive_models.dart` — Existing `DriveItem` model and thumbnail metadata.
  - `Flutter/lib/shared/widgets/protected_network_image.dart` — Existing protected thumbnail rendering and cache lifecycle.
  - `docs/features/shared-drive/doc.md:49-59` — Current Drive frontend architecture.
- **Files**:
  - `Flutter/lib/features/drive/timeline/widgets/drive_timeline_photos_view.dart` (new).
  - `Flutter/lib/all_imports.dart` (generated export).
  - `Flutter/test/drive_timeline_photos_view_test.dart` (new).
  - `docs/features/shared-drive/doc.md`.
- **Defect**:
  - The Drive implementation has no dedicated Photos-level view for displaying all media belonging to one selected calendar day.
  - The closest Timeline level needs larger thumbnails than the monthly and daily grids while preserving the original media order and protected-media infrastructure.
  - The selected-day content must be rendered independently of navigation and selection logic so temporal context management does not become coupled to thumbnail rendering.
- **Fix**:
  1. Create `drive_timeline_photos_view.dart` containing a dedicated `DriveTimelinePhotosView` widget.
  2. Accept the selected daily temporal group produced by `DriveTimelineProjection` and a required callback for opening a `DriveItem`.
  3. Reuse the temporal group model introduced in 42.1. Do not introduce another date-group model or convert existing `DriveItem` instances into alternative media representations.
  4. Render exclusively the items belonging to the supplied daily group. Do not combine items from other days or independently parse dates, regroup items, sort items or apply media filters inside this widget.
  5. Display one localized date heading for the selected day using `DriveTimelineDateFormatter.formatDay()`, passing the group's local period-start date and the active application locale obtained from `Localizations.localeOf(context).toLanguageTag()`.
  6. Display the selected day's media in a two-column grid so each thumbnail is visibly larger than the three-column monthly and daily grids.
  7. Preserve the existing grid spacing conventions:
     - 6 px main-axis spacing.
     - 6 px cross-axis spacing.
     - 16 px horizontal padding.
     - Consistent square media cells using `BoxFit.cover` for image content.
  8. Render every media cell using `DriveTimelineThumbnail`, passing the original `DriveItem` reference without creating an alternative media model.
  9. Preserve the existing media-type behavior:
     - **Images**: display their protected generated thumbnails.
     - **Videos**: display their protected generated thumbnails without initializing a video player.
     - **Audio**: display the existing static audio representation.
     - **PDF**: display the existing static PDF representation.
     Never load full-size original media inside the Photos grid.
  10. Make only media cells interactive. Tapping a cell must invoke the supplied callback with the corresponding original `DriveItem`. Preserve an accessible button semantic for opening the media item, following the existing `drive_openTooltip` convention.
  11. Preserve the input group's item order exactly. Do not introduce additional ordering criteria or reorder items by IDs.
  12. Use stable keys for the selected day based on its `yyyy-MM-dd` projection key and stable item keys based on each `DriveItem.id`.
  13. Keep the widget independent of `DriveState`, repositories, providers, storage, network services, pagination and synchronization. It must render only the selected group supplied by its caller.
  14. Compose the date heading and media grid as slivers compatible with the parent Timeline scrollable. Do not introduce a nested independent scroll view.
  15. Do not implement the logic that determines which day is selected from the current scroll position. The caller must supply the already-selected daily group; selection through the visible `DriveItem` reference belongs to the temporal-context navigation item.
  16. Do not implement zoom transitions, pinch gestures, slider controls, automatic pagination or scroll-position preservation in this item.
  17. Do not integrate the Photos view into `DriveScreen` yet. Switching between Timeline levels and replacing the existing flat grid belong to the dedicated screen-integration item.
  18. Ensure the generated application import barrel exports the new widget. Run `dart tool/generate_imports.dart` from `Flutter/`; do not edit `all_imports.dart` manually.
  19. Create `Flutter/test/drive_timeline_photos_view_test.dart` covering:
      - Rendering only the items belonging to the supplied selected-day group.
      - Correct localized date headings in Italian and English.
      - Correct weekday, month and year in the selected-day heading.
      - Preservation of the supplied item order.
      - Every selected-day item appearing exactly once.
      - Two-column grid geometry and larger thumbnail dimensions compared with the three-column daily grid.
      - Stable selected-day and item keys.
      - Tapping a media cell invoking the callback with the correct original `DriveItem`.
      - Image and video cells using `DriveTimelineThumbnail`.
      - Audio and PDF cells retaining their static thumbnail representations.
      - No video player or full-size original-media request being introduced.
      - The Photos view not introducing a nested independent scroll view.
      - An empty selected-day group producing no media cells.
  20. Update `docs/features/shared-drive/doc.md` to document the Photos-level widget, selected-day input contract, localized date heading, two-column grid geometry, supported media types and separation from navigation and data management.
- **Acceptance**:
  - `DriveTimelinePhotosView` displays exclusively the media belonging to the supplied selected day.
  - The selected-day heading uses the existing localized date formatter.
  - The Photos grid uses two columns and visibly larger thumbnails than the monthly and daily grids.
  - All media items retain their original order and `DriveItem` data.
  - Images and videos use `DriveTimelineThumbnail` and the existing protected-media cache.
  - Audio and PDF items retain their static representations.
  - No full-size original media is loaded by the Photos grid.
  - Only media cells respond to taps and invoke the supplied callback.
  - The widget integrates with the parent scrollable without creating a nested independent scroll view.
  - Day selection, temporal context preservation, zoom navigation and pagination remain outside this item.
  - No repository, synchronization, caching or existing DriveState behavior changes.
  - `dart tool/generate_imports.dart` completes successfully and the generated barrel exports the widget.
  - `flutter analyze` reports no issues.
  - `flutter test test/drive_timeline_photos_view_test.dart` passes.
  - `docs/features/shared-drive/doc.md` accurately documents the Photos-level implementation.

### 42.8 Integrate the Drive Timeline into DriveScreen (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-14, on `dev`)** — `DriveScreen` now renders the Timeline. `_DriveScreenState` became the public `DriveScreenState` (same pattern as `MainShellState`) and owns exactly one `DriveTimelineController` as the public `timelineController` field: listened in `initState`, listener removed and controller disposed in `dispose`; the level change only calls `setState`. The flat `SliverGrid`, its `CachedNetworkImage` cell (`_buildGridItem`/`_buildGridContent`/`_gridPlaceholder`) and the `drive_latestVibes` header were deleted. The existing `Selector<DriveState, (bool, List<DriveItem>)>` still reads `driveItems`, `_matchesFilter` narrows them, and `DriveTimelineProjection.fromItems` groups the filtered list; the level maps to `DriveTimelineMonthsView` (`months`), `DriveTimelineDaysView` (`days`, default) and nothing for `photos` (reserved for 42.9 — no arbitrary day, no fallback). Filter chips keep their six semantics and never reset the level; loading/empty/no-results states, `_openItem` (`loadSingleItem` + `AppRoutes.driveItem`), pull-to-refresh, upload FAB/banner and manual Show more are unchanged. Per the user's call the header was removed **and** `drive_latestVibes` was dropped from both ARB files with `flutter gen-l10n`. Documented the integration (role list, new screen-integration section, monthly/daily/photos wiring notes, navigation section, status matrix) and corrected the moved `drive_screen.dart` line references in `docs/app/utilities/doc.md` and the storage-cache consumer list. · **Verification**: `flutter analyze` clean (0 issues); `flutter gen-l10n` regenerated the three locale files; `flutter test test/drive_timeline_integration_test.dart` 11 passed (Days default and months↔days↔photos through the controller, six filters applied before grouping, level kept across filter changes, loading/empty/filtered-empty states, cell tap loading the item and pushing the detail route, forced refresh refetching, upload FAB/banner, Show more after a 30-item cached page, controller disposed with the screen, one `CustomScrollView` + only the chip strip scrollable with no extra probe/page calls); combined `flutter test test/drive_filter_test.dart test/drive_grid_item_test.dart test/drive_timeline_integration_test.dart test/import_hygiene_test.dart` 26 passed. · **Residual**: the `photos` level rendered no content at 42.8 (superseded by 42.9, which resolves the anchor's day); pinch/slider controls (42.10/42.11) and temporal context (42.9/42.16) remain separate; the refresh test invokes `RefreshIndicator.onRefresh` instead of a physical drag, and the sync probe is memoized for 10s so only the page refetch proves the forced path. Item 42.8's Acceptance list is truncated in this file after "All existing"; the fix follows the complete Fix steps 1-14.
- **Dependencies**:
  - 42.1 — Add the Drive Timeline Date Projection.
  - 42.2 — Add Localized Drive Timeline Date Labels.
  - 42.3 — Introduce the Drive Timeline View Controller.
  - 42.4 — Create a Protected Drive Timeline Thumbnail Widget.
  - 42.5 — Implement the Continuous Monthly Timeline Grid.
  - 42.6 — Implement the Continuous Daily Timeline Grid.
- **Sources**:
  - `Flutter/lib/features/drive/screens/drive_screen.dart:1-390` — Existing Drive screen, filters, flat grid, pagination, navigation and upload functionality.
  - `Flutter/lib/features/drive/state/drive_state.dart` — Existing UI-facing state and loaded Drive items.
  - `Flutter/lib/features/drive/state/drive_sync_coordinator.dart` — Existing pagination, caching and synchronization.
  - `Flutter/lib/features/drive/widgets/drive_grid_item.dart` — Existing media interaction conventions.
  - `docs/features/shared-drive/doc.md:49-59` — Current Drive frontend and data-layer architecture.
  - Approved Drive Timeline specification — Three-level navigation, initial Days level, filter preservation and existing data-layer reuse.
- **Files**:
  - `Flutter/lib/features/drive/screens/drive_screen.dart`.
  - `Flutter/test/drive_timeline_integration_test.dart` (new).
  - `docs/features/shared-drive/doc.md`.
- **Defect**:
  - `DriveScreen` still renders loaded media through a flat `SliverGrid` without temporal grouping or Timeline navigation.
  - The new Timeline views must replace the existing gallery while preserving all current Drive functionality and data ownership.
  - Filtering, media navigation and Timeline level state must remain centralized rather than being duplicated inside individual widgets.
- **Fix**:
  1. Integrate `DriveTimelineController` into `_DriveScreenState`, creating and disposing exactly one instance with the screen lifecycle. Subscribe to its changes and rebuild the Timeline when the selected level changes, removing the listener during disposal.
  2. Use `days` as the initial level and replace the existing flat `SliverGrid` with the corresponding views:
     - `months` → `DriveTimelineMonthsView`.
     - `days` → `DriveTimelineDaysView`.
     - `photos` → reserved for `DriveTimelinePhotosView` integration in 42.9. Do not select an arbitrary day or introduce a fallback.
  3. Keep all Timeline content inside the existing `CustomScrollView`. The monthly and daily views must contribute slivers to the parent scrollable without introducing nested independent scroll views.
  4. Preserve the existing narrowly scoped `Selector<DriveState, (bool, List<DriveItem>)>` or an equivalent selector, consuming the already-loaded `driveItems` without introducing another data source.
  5. Apply `_matchesFilter` to the loaded items before generating both monthly and daily projections through `DriveTimelineProjection`. Do not duplicate grouping or sorting logic inside `DriveScreen`.
  6. Preserve all six existing filter chips and their semantics: All, Photos, Videos, Audio, PDF and Likes. Filter changes must update both projections without resetting the selected Timeline level.
  7. Preserve the existing loading and empty-state behavior for initial loading, an empty Drive and filters producing no results.
  8. Preserve media opening through a shared callback that calls `context.read<DriveState>().loadSingleItem(item.id)` and opens `AppRoutes.driveItem` with `item.id` as the route argument. Keep detail-navigation logic outside the Timeline widgets.
  9. Preserve the existing `RefreshIndicator` and `loadData(force: true)` behavior, including `DriveState.initialLoad()` and cache checkpoint invalidation.
  10. Keep the existing upload functionality unchanged, including the Upload FAB, `_pickFile()`, `_uploadFile()`, `DriveUploadProgressBanner` and upload feedback.
  11. Keep manual Show More pagination unchanged. Automatic scroll pagination and its removal belong to 42.12.
  12. Do not modify `DriveState`, `DriveRepository`, `DriveSyncCoordinator`, `DriveFavoritesCoordinator` or `DriveMutationCoordinator`. Preserve existing soft-delete, tombstone, realtime synchronization and media-cache behavior. Temporal context preservation, selected-day resolution, pinch gestures and slider controls remain separate items.
  13. Create `Flutter/test/drive_timeline_integration_test.dart` covering:
      - Initial Days level and switching between Months and Days through the controller.
      - All six filters retaining their existing semantics and applying before temporal grouping.
      - Filter changes preserving the selected Timeline level.
      - Initial loading, empty Drive and no-filtered-results states.
      - Existing media-opening and pull-to-refresh behavior.
      - Upload FAB, progress banner and manual Show More functionality.
      - Controller listener cleanup and disposal.
      - Single-scrollable composition and absence of additional repository, network or cache requests during Timeline rendering.
  14. Update `docs/features/shared-drive/doc.md` to document the integrated Timeline architecture, controller lifecycle, filter-before-projection flow, existing DriveState reuse and responsibilities remaining outside DriveScreen.
- **Acceptance**:
  - `DriveScreen` uses `DriveTimelineController` as the single source of truth for Timeline level state and initially displays Days.
  - Monthly and daily views render inside the existing `CustomScrollView`; the old flat grid is no longer used for these levels.
  - All existing

### 42.9 Preserve Temporal Context Across Timeline Level Changes (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-15, on `dev`)** — Added `drive_timeline_context_manager.dart` with immutable `DriveTimelineAnchor` (`itemId`, `viewportOffset`) and `DriveTimelineContextManager`, kept separate from `DriveTimelineController`. `capture` walks the built viewport subtree and records the first media cell intersecting the leading edge (headers ignored), while every rendered cell in the months/days/photos views carries shared `ValueKey<String>('timeline-cell-<id>')` identity via `KeyedSubtree` (no GlobalKeys on sliver cells; the three views no longer accept an `itemKeyBuilder`). `restore` runs in a post-frame callback, locates the anchor cell and adjusts the single `CustomScrollView`'s owned `ScrollController` by the current-vs-recorded viewport delta; when the anchor is not built yet it runs a bounded bisection (`maxRestoreAttempts` 10) using lazily supplied IDs in rendered order from the filtered projection, and `ensureVisualUpdate()` schedules the post-frame pass. A generation counter bumped by `capture`/`dispose` discards stale restorations, missing anchors and empty projections do no index lookup or jump, and all transitions (Months↔Days, Days→Photos, Photos→Days) share this path. `DriveScreenState` owns one manager and public `timelineScrollController`, captures before `setState`, restores after layout, and builds Photos only from `dayGroupFor(dailyGroups)` (empty sliver when unresolved; never an arbitrary/newest day). The filter is applied before anchor/projection resolution and remains unchanged across transitions. No data-layer files (`DriveState`, `DriveRepository`, `DriveSyncCoordinator`, `DriveFavoritesCoordinator`, `DriveMutationCoordinator`) were modified. Updated `docs/features/shared-drive/doc.md` with the context-preservation section, component role, view cell identities, screen wiring and status-matrix row. · **Verification**: `flutter analyze` clean (0 issues); `dart format --output=none --set-exit-if-changed` clean on changed Dart files; `flutter test test/drive_timeline_context_manager_test.dart` 9 passed (capture, header ignoring, layout-change restore, empty projections, missing anchor, day resolution, outdated-restoration guard, deep bisection fallback, stable cell IDs); `flutter test test/drive_timeline_context_integration_test.dart` 5 passed (Months↔Days anchor, Photos reference day + return, filter preservation, rapid transitions, removed anchor during sync); combined `flutter test` over the two new files plus `drive_timeline_integration_test.dart`, `drive_filter_test.dart`, `drive_grid_item_test.dart`, `drive_timeline_days_view_test.dart`, `drive_timeline_months_view_test.dart`, `drive_timeline_photos_view_test.dart`, `drive_timeline_controller_test.dart`, `drive_timeline_projection_test.dart`, `drive_timeline_date_formatter_test.dart`, `drive_timeline_thumbnail_test.dart` and `import_hygiene_test.dart` 87 passed (42.8's integration expectation was updated: `photos` now renders the anchor's resolved day instead of nothing). · **Residual**: the unbuilt-anchor fallback is bounded to 10 bisection frames and only searches items present in the current filtered projection; on Photos a day shorter than the viewport clamps the restored offset to the scrollable range, and multi-column reflow can leave a different cell of the same leading row at the anchor's vertical offset; pinch navigation (42.10), the level slider (42.11), automatic scroll pagination (42.12-42.15) and context preservation across sync updates (42.16) remain separate items.
- **Dependencies**:
  - 42.1 — Add the Drive Timeline Date Projection.
  - 42.3 — Introduce the Drive Timeline View Controller.
  - 42.5 — Implement the Continuous Monthly Timeline Grid.
  - 42.6 — Implement the Continuous Daily Timeline Grid.
  - 42.7 — Implement the Selected-Day Photos Grid.
  - 42.8 — Integrate the Drive Timeline into DriveScreen.
- **Sources**:
  - Approved Drive Timeline specification — Preserve temporal context and use the media item at the current scroll position as the reference when changing levels.
  - `Flutter/lib/features/drive/screens/drive_screen.dart` — Existing CustomScrollView and Drive item rendering.
  - `Flutter/lib/features/drive/data/drive_models.dart` — Stable DriveItem identifiers and createdAt timestamps.
  - `docs/features/shared-drive/doc.md` — Drive frontend architecture and Timeline integration.
- **Files**:
  - `Flutter/lib/features/drive/timeline/drive_timeline_context_manager.dart` (new).
  - `Flutter/lib/features/drive/screens/drive_screen.dart`.
  - `Flutter/lib/features/drive/timeline/widgets/drive_timeline_months_view.dart`.
  - `Flutter/lib/features/drive/timeline/widgets/drive_timeline_days_view.dart`.
  - `Flutter/lib/features/drive/timeline/widgets/drive_timeline_photos_view.dart`.
  - `Flutter/test/drive_timeline_context_manager_test.dart` (new).
  - `Flutter/test/drive_timeline_context_integration_test.dart` (new).
  - `docs/features/shared-drive/doc.md`.
- **Defect**:
  - Switching between Timeline levels changes the number and dimensions of grid sections, so preserving the previous raw scroll offset does not preserve the same temporal context.
  - The Photos level requires a selected day, but selecting an arbitrary day or always opening the newest group would disconnect the view from the user's current browsing position.
  - The current Timeline integration does not yet preserve the visible media item's position when changing levels.
- **Fix**:
  1. Create `drive_timeline_context_manager.dart` containing a dedicated `DriveTimelineContextManager` responsible for capturing and restoring the visible temporal anchor during Timeline level transitions.
  2. Keep this responsibility separate from `DriveTimelineController`. The controller continues to own only the selected Timeline level.
  3. Introduce a lightweight immutable anchor representation containing:
     - The reference `DriveItem.id`.
     - The item's vertical position relative to the visible scroll viewport.
  4. Capture the anchor immediately before a Timeline level transition:
     - Identify the first media item intersecting the visible scroll viewport, starting from its leading edge.
     - Record its stable item ID.
     - Record its vertical displacement relative to the viewport's leading edge.
     - Do not use month/day headers as reference elements.
  5. Give every rendered media cell a stable, discoverable identity based on `DriveItem.id`. The same item must remain identifiable across monthly, daily and Photos views.
  6. After the new Timeline level has been rendered and its layout completed, locate the same reference item in the new view.
  7. Restore its previous vertical position relative to the viewport by adjusting the existing scroll position by the difference between its previous and current viewport coordinates.
  8. Use the same anchor-preservation mechanism for every transition:
     - Months → Days.
     - Days → Photos.
     - Photos → Days.
     - Days → Months.
  9. Resolve the selected Photos day exclusively from the captured reference item's daily temporal group:
     - Find the item by its stable ID in the filtered Drive collection.
     - Use its local `createdAt` date and the existing daily projection to identify the corresponding `yyyy-MM-dd` group.
     - Pass that exact group to `DriveTimelinePhotosView`.
     - Never select the newest day by default or derive the selected day from an unrelated item.
  10. When returning from Photos to Days, use the same reference item to restore the corresponding daily section and its previous vertical position.
  11. When moving between Days and Months, preserve the same item rather than attempting to preserve a group header or its raw scroll offset.
  12. Keep the existing `CustomScrollView` as the single vertical scrollable. Use its existing scroll controller or introduce one owned by `DriveScreen` if required. Do not create independent scroll controllers for individual Timeline levels.
  13. Ensure anchor capture and restoration are coordinated with the controller transition lifecycle. Do not attempt to restore positions before the new view has completed layout.
  14. Prevent overlapping restoration operations. If multiple transitions occur before a previous restoration completes, only the restoration associated with the latest selected level may be applied.
  15. Handle an anchor item that is no longer available because of an external data update without crashing or attempting to resolve an invalid index. Retain a valid clamped scroll position and allow normal Timeline rendering to continue.
  16. Preserve the active media filter when resolving the anchor and selected daily group. Do not use items excluded by the current filter as temporal references.
  17. Do not introduce a second copy of DriveItem data, another repository query, additional cache storage or persistent selected-date state.
  18. Do not change the existing `DriveRepository`, `DriveState`, `DriveSyncCoordinator` or tombstone synchronization behavior.
  19. Create `Flutter/test/drive_timeline_context_manager_test.dart` covering:
      - Capturing the first visible media item as the temporal anchor.
      - Recording its stable item ID and viewport-relative vertical position.
      - Ignoring temporal headers when identifying the anchor.
      - Restoring an anchor to its previous vertical position after a layout change.
      - Handling an anchor that is no longer present in the new projection.
      - Handling empty projections without invalid index access.
      - Preventing an outdated restoration from overriding a newer transition.
  20. Create `Flutter/test/drive_timeline_context_integration_test.dart` covering:
      - Months → Days preserving the same visible reference item.
      - Days → Photos selecting the day containing the visible reference item.
      - Photos → Days returning to the same reference item and daily context.
      - Days → Months preserving the same reference item.
      - Correct anchor preservation when the reference item is not the first item in its temporal group.
      - Correct restoration when group headers and grid dimensions change.
      - Preserving the active filter during all level transitions.
      - No arbitrary newest-day selection when entering Photos.
      - Rapid consecutive transitions applying only the latest valid restoration.
      - Missing reference items during synchronization not causing crashes.
      - A single continuous scrollable being used across all Timeline levels.
  21. Update `docs/features/shared-drive/doc.md` to document the temporal anchor, viewport-relative position preservation, selected-day resolution and restoration lifecycle.
- **Acceptance**:
  - Every Timeline level transition uses the currently visible media item as its temporal reference.
  - The reference item's stable ID and viewport-relative vertical position are captured before changing levels.
  - The same item is restored to its previous vertical position after the new Timeline layout completes, whenever it remains available.
  - Photos always displays the daily group containing the captured reference item.
  - Returning from Photos restores the corresponding daily context.
  - Months, Days and Photos transitions do not rely on arbitrary date selection or raw scroll-offset preservation.
  - The active media filter remains unchanged during transitions.
  - Overlapping transitions cannot apply outdated restoration operations.
  - Missing reference items and empty projections do not cause crashes or invalid index access.
  - The Timeline continues using one continuous CustomScrollView.
  - No changes are made to repositories, database queries, synchronization, tombstones or existing cache infrastructure.
  - `flutter analyze` reports no issues.
  - `flutter test test/drive_timeline_context_manager_test.dart` passes.
  - `flutter test test/drive_timeline_context_integration_test.dart` passes.
  - Existing Drive and Timeline tests continue to pass.
  - `docs/features/shared-drive/doc.md` accurately documents temporal context preservation.

### 42.10 Implement Single-Level Two-Finger Pinch Navigation (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-15, on `dev`)** — Added `drive_timeline_pinch_detector.dart` with reusable `DriveTimelinePinchDetector` (`child`, required `onZoomIn`/`onZoomOut`, configurable `scaleThreshold` defaulting to `defaultScaleThreshold = 0.2` and asserted between 0 and 1). It wraps the child in a transparent raw-pointer `Listener` (`HitTestBehavior.translucent`) rather than a gesture recognizer, so single-pointer events are never claimed from the gesture arena and one-finger vertical scrolling keeps working. Recognition requires at least two tracked pointers: the second pointer down records the baseline distance, pointer moves compare the current distance ratio against the threshold (`>= 1 + threshold` → `onZoomIn`, `<= 1 - threshold` → `onZoomOut`), values inside the band leave the baseline unchanged, and the first crossing latches the gesture so later scale changes or reversals are ignored until all participating pointers are released or cancelled. Pointer release/cancellation clears the baseline and an empty pointer set resets the latch for the next gesture. `DriveScreenState` wraps the single `CustomScrollView` with the detector inside the existing `RefreshIndicator`; its pinch handlers ignore requests while `DriveTimelineContextManager.isRestoring` is true (added read-only `isRestoring`, set while a restoration callback is pending and cleared on completion, supersession or `dispose`) and otherwise call `timelineController.zoomIn()`/`zoomOut()`, so controller boundaries enforce one-level moves and accepted transitions reuse the existing capture-before-`setState`/post-frame-restore pipeline with the shared scroll controller. No data-layer file was modified, the barrel was regenerated (`dart tool/generate_imports.dart`), the framework-only detector is listed in `_standalone` in `test/import_hygiene_test.dart`, and `docs/features/shared-drive/doc.md` now documents the detector role, new pinch-navigation section, context-manager restoring flag, screen integration and status matrix. · **Verification**: `flutter analyze` clean (0 issues); `dart format --output=none --set-exit-if-changed` clean on changed Dart files; `flutter test test/drive_timeline_pinch_detector_test.dart` 8 passed (both directions once, below-threshold increase/decrease, custom threshold, continuous scale changes, reset after release, reset after cancellation, single-pointer ignored, controller boundaries with one request per gesture); `flutter test test/drive_timeline_pinch_integration_test.dart` 6 passed (sequential one-level Months↔Days↔Photos with anchor restoration and selected reference day, one-finger scrolling, rapid pointer movement within one gesture, overlapping gesture ignored while restoration is pending, boundaries at both ends, active filter and upload controls preserved); combined `flutter test` over both new files plus the 13 Drive/Timeline test files used for 42.9 passed (101 tests). · **Residual**: with more than two pointers the detector measures the first two tracked pointers; only raw pointer gestures are recognized (no trackpad/scroll-wheel zoom synthesis); the overlap guard is scoped to pinch requests while `isRestoring` is pending, so the upcoming level slider (42.11) must reuse the same guard, and automatic scroll pagination (42.12-42.15) plus context preservation across sync updates (42.16) remain separate items.
- **Dependencies**:
  - 42.3 — Introduce the Drive Timeline View Controller.
  - 42.8 — Integrate the Drive Timeline into DriveScreen.
  - 42.9 — Preserve Temporal Context Across Timeline Level Changes.
- **Sources**:
  - Approved Drive Timeline specification — Two-finger pinch navigation, one-level transitions and uninterrupted one-finger scrolling.
  - `Flutter/lib/features/drive/screens/drive_screen.dart` — Existing `CustomScrollView` and Timeline integration.
  - `Flutter/lib/features/drive/timeline/drive_timeline_controller.dart` — Timeline level transitions.
  - `Flutter/lib/features/drive/timeline/drive_timeline_context_manager.dart` — Temporal anchor preservation.
  - `docs/features/shared-drive/doc.md` — Drive frontend architecture.
- **Files**:
  - `Flutter/lib/features/drive/timeline/widgets/drive_timeline_pinch_detector.dart` (new).
  - `Flutter/lib/features/drive/screens/drive_screen.dart`.
  - `Flutter/test/drive_timeline_pinch_detector_test.dart` (new).
  - `Flutter/test/drive_timeline_pinch_integration_test.dart` (new).
  - `docs/features/shared-drive/doc.md`.
- **Defect**:
  - The Timeline has no dedicated two-finger pinch interaction for navigating between Months, Days and Photos.
  - Gesture recognition inside `DriveScreen` would mix interaction handling with navigation and temporal-context responsibilities.
  - Pinch gestures must never skip intermediate levels or interfere with ordinary one-finger scrolling.
- **Fix**:
  1. Create `drive_timeline_pinch_detector.dart` containing a reusable `DriveTimelinePinchDetector` widget. Accept the Timeline content as its child and callbacks for requesting zoom-in and zoom-out transitions.
  2. Recognize pinch gestures exclusively when at least two pointers participate. Single-pointer gestures must remain available to the parent scrollable without being intercepted.
  3. Determine gesture direction from the distance between the pointers:
     - Increasing distance → request `zoomIn`.
     - Decreasing distance → request `zoomOut`.
  4. Use a configurable scale threshold to distinguish intentional pinches from minor finger movement. A transition must occur only after crossing the threshold.
  5. Allow at most one navigation callback per gesture, ignoring subsequent scale changes until all participating pointers are released. Reset recognition state after pointer release or cancellation.
  6. Delegate level changes to `DriveTimelineController.zoomIn()` and `zoomOut()`. Each gesture must move exactly one level, respecting both navigation boundaries:
     - Months → Days → Photos.
     - Photos → Days → Months.
  7. Coordinate accepted transitions with `DriveTimelineContextManager`, capturing the visible reference item and viewport-relative position before changing levels and restoring them after the new layout completes. Prevent additional transitions while a previous transition or anchor restoration is in progress.
  8. Integrate the detector around the Timeline content in `DriveScreen`, preserving the existing `CustomScrollView`, scroll physics and one-finger vertical scrolling. Do not introduce competing gesture recognizers, independent scrollables, third-party gesture dependencies, global pointer listeners or platform-specific implementations.
  9. Preserve existing filters, refresh, uploads, media navigation and pagination behavior.
  10. Create `Flutter/test/drive_timeline_pinch_detector_test.dart` covering:
      - Both gesture directions requesting the correct callback exactly once.
      - Gestures below the threshold producing no transition.
      - Continuous scale changes not triggering duplicate callbacks.
      - State resetting after pointer release or cancellation.
      - Single-pointer gestures not triggering navigation.
      - Navigation boundaries preventing level changes.
  11. Create `Flutter/test/drive_timeline_pinch_integration_test.dart` covering:
      - Months → Days → Photos and Photos → Days → Months through separate gestures.
      - No intermediate level being skipped.
      - Anchor capture before transitions and restoration after layout.
      - One-finger scrolling remaining functional.
      - Rapid pointer movement and overlapping gestures not causing duplicate transitions.
      - Navigation boundaries and existing filter/upload interactions remaining functional.
  12. Update `docs/features/shared-drive/doc.md` to document the pinch detector, pointer-count requirement, scale threshold, one-transition-per-gesture behavior and coordination with the controller and context manager.
- **Acceptance**:
  - Only two-finger gestures trigger Timeline navigation, with direction determined by pointer distance and the configured threshold.
  - Each gesture triggers at most one transition and never skips an intermediate level.
  - Gesture state resets correctly after release or cancellation.
  - Navigation boundaries remain enforced by `DriveTimelineController`.
  - Every accepted transition preserves temporal context through `DriveTimelineContextManager`.
  - One-finger vertical scrolling remains fully functional.
  - No duplicate navigation state, competing scrollables or additional gesture dependencies are introduced.
  - Existing Drive functionality remains unchanged.
  - `flutter analyze` reports no issues.
  - Both new pinch detector and integration test suites pass.
  - Existing Drive and Timeline tests continue to pass.
  - `docs/features/shared-drive/doc.md` accurately documents the implementation.

### 42.11 Add the Synchronized Three-Level Timeline Slider (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-15, on `dev`)** — Added `drive_timeline_level_slider.dart` with `DriveTimelineLevelSlider`: exactly three discrete segments ordered `months`, `days`, `photos`, bound to the shared `DriveTimelineController.level` through an `AnimatedBuilder` so pinch and controller navigation update it immediately, with no local or screen-level duplicate level state. Tapping a different segment invokes `onLevelSelected`; the selected segment uses the primary fill and the control dims/disables while transitions run. Each option exposes localized `button`/`selected`/`enabled`/`onTap` semantics and a ≥48×48 touch target, using new `drive_timelineMonths`/`drive_timelineDays`/`drive_timelinePhotos` ARB keys in English and Italian with regenerated localization. `DriveTimelineContextManager` became a `ChangeNotifier`, gained `waitForRestoration()`, and now verifies the adjusted layout (bounded by `maxRestoreAttempts`) before clearing `isRestoring`, so callers observe the restored frame. `DriveScreenState` adds a `_timelineTransitioning` flag and a shared guard (`_timelineTransitioning || _contextManager.isRestoring`) for pinch and slider; non-adjacent selections run one-level `zoomIn()`/`zoomOut()` steps, waiting for each layout and restoration before the next step so Months↔Photos always passes through Days and every intermediate transition captures/restores the temporal anchor, without queuing stale selections. The slider is a persistent bottom-only safe-area `Positioned` overlay outside the `CustomScrollView` (24 px horizontal, 16 px bottom, 360 px max width), final content padding grew from 100 to 160 px so the last row scrolls clear, and the FAB is raised above the slider. No projection, grouping, filter, pagination, repository, synchronization or cache file was modified. · **Verification**: `flutter analyze` clean (0 issues); `dart format --output=none --set-exit-if-changed` clean on changed Dart files; `flutter gen-l10n` regenerated the three locale files and `dart tool/generate_imports.dart` exported the new widget; `flutter test test/drive_timeline_level_slider_test.dart` 6 passed (three ordered positions, controller-notification selection and distinct styling, different-only requests, disabled interaction, EN/IT accessible labels and ≥48 px targets); `flutter test test/drive_timeline_slider_integration_test.dart` 6 passed (adjacent transitions with anchor/viewport restoration, sequential Months↔Photos through Days with per-step temporal anchors, slider sync after pinch and controller navigation, conflicting selections ignored while transitioning, safe-area overlay/FAB separation/final-row clearance, filters + refresh + upload preserved); combined `flutter test` over all 28 `drive*` files plus `import_hygiene_test.dart` 198 passed. · **Residual**: restoration verification can add an extra layout frame per transition; multi-column reflow can leave a different cell of the same leading row at the anchor offset (shared with 42.9); automatic scroll pagination (42.12-42.15) and context preservation across sync updates (42.16) remain separate items.
- **Dependencies**:
  - 42.3 — Introduce the Drive Timeline View Controller.
  - 42.8 — Integrate the Drive Timeline into DriveScreen.
  - 42.9 — Preserve Temporal Context Across Timeline Level Changes.
  - 42.10 — Implement Single-Level Two-Finger Pinch Navigation.
- **Sources**:
  - `Flutter/lib/features/drive/screens/drive_screen.dart` — Main Drive UI and integration point.
  - `Flutter/lib/features/drive/timeline/drive_timeline_controller.dart` — Shared Timeline level state.
  - `Flutter/lib/features/drive/timeline/drive_timeline_context_manager.dart` — Temporal context preservation.
  - `docs/features/shared-drive/doc.md` — Drive frontend architecture.
- **Files**:
  - `Flutter/lib/features/drive/timeline/widgets/drive_timeline_level_slider.dart` (new).
  - `Flutter/lib/features/drive/screens/drive_screen.dart`.
  - `Flutter/test/drive_timeline_level_slider_test.dart` (new).
  - `Flutter/test/drive_timeline_slider_integration_test.dart` (new).
  - `docs/features/shared-drive/doc.md`.
- **Defect**:
  - The Timeline has no persistent control for directly selecting its three navigation levels.
  - An independent slider state could become inconsistent with pinch navigation or other controller-driven transitions.
  - Direct level selection must preserve sequential navigation and temporal context.
- **Fix**:
  1. Create a dedicated `DriveTimelineLevelSlider` widget with exactly three discrete positions, ordered Months, Days and Photos. Do not use a continuous slider or allow intermediate values.
  2. Bind its selected position directly to `DriveTimelineController.level`. Do not introduce duplicate authoritative level state inside the slider or `DriveScreen`.
  3. When a different level is selected, execute the required transitions through the existing controller. Non-adjacent selections must pass through the intermediate level:
     - Months → Days → Photos.
     - Photos → Days → Months.
  4. Coordinate every intermediate transition with `DriveTimelineContextManager`, capturing the current reference item before changing levels and restoring its viewport position after the new layout completes.
  5. Keep the slider synchronized with pinch and controller-driven navigation through controller notifications. Prevent conflicting selections while a transition is in progress; do not queue stale selections.
  6. Place the slider in a persistent bottom overlay within `DriveScreen`, outside the `CustomScrollView`. Respect the device's bottom safe area and add sufficient scrollable content padding so the overlay never obscures the final media row.
  7. Provide a clear selected-state visual distinction, localized labels through the existing localization system and accessible touch interaction for all three positions.
  8. Do not modify Timeline projection, grouping, filters, pagination, repository, synchronization or cache architecture.
  9. Create `Flutter/test/drive_timeline_level_slider_test.dart` covering:
     - Exactly three positions in the correct order and the displayed position matching each controller level.
     - Correct transition requests when selecting adjacent or unchanged levels.
     - Slider updates following controller notifications.
     - Disabled interaction during transitions.
     - Localized and accessible labels.
  10. Create `Flutter/test/drive_timeline_slider_integration_test.dart` covering:
      - All adjacent and non-adjacent transitions, including sequential Months ↔ Photos navigation.
      - Slider synchronization after pinch and other controller-driven navigation.
      - Temporal context capture and restoration for every intermediate transition.
      - Persistent slider visibility, safe-area handling and accessibility of the final media row while scrolling.
      - Existing filters, refresh and upload interactions remaining functional.
  11. Update `docs/features/shared-drive/doc.md` to document the slider, controller binding, sequential transitions, pinch synchronization and bottom-overlay layout.
- **Acceptance**:
  - The slider always displays exactly three positions and its selection matches `DriveTimelineController.level`.
  - Slider and pinch navigation remain synchronized without duplicated level state.
  - Non-adjacent selections execute sequential transitions through intermediate levels.
  - Every transition preserves the temporal anchor and viewport position.
  - Conflicting interactions are prevented while a transition is in progress.
  - The slider remains visible, respects the bottom safe area and does not obscure the final media row.
  - All labels are localized and accessible.
  - Existing Drive functionality and data-layer behavior remain unchanged.
  - `flutter analyze` reports no issues.
  - Both new slider test suites pass.
  - Existing Drive and Timeline tests continue to pass.
  - `docs/features/shared-drive/doc.md` accurately documents the implementation.

### 42.12 Replace Manual Show More with Automatic Scroll Pagination (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-15, on `dev`)** — Added `Flutter/lib/features/drive/timeline/drive_timeline_pagination_listener.dart`: `DriveTimelinePaginationListener` attaches one scroll listener to the existing `DriveScreenState.timelineScrollController` (no second scrollable/position), is created in `initState` and disposed with the screen, and calls only `DriveState.loadMore()` after checking not disposed, mounted, no in-flight listener request, `hasMore == true`, `isLoadingMore == false`, attached controller and `extentAfter < threshold` (`defaultThreshold = 600` logical pixels, configurable and asserted > 0). A synchronous in-flight guard collapses multiple scroll notifications during one request into one call; after a page adds items and grows `maxScrollExtent` (checked after layout) the near-bottom condition is reevaluated so the next page can load in a new cycle, while no item-count growth (failed load) or no layout growth (empty/filter-hidden page) schedules no retry loop. Removed the manual Show more `TextButton.icon` and its spinner from `DriveScreen`; while `isLoadingMore` is true a non-interactive 18×18 `CircularProgressIndicator` (`ValueKey('drive-timeline-pagination-indicator')`) renders in a bottom `SliverToBoxAdapter` with no tap handler or extra `Scrollable`. Existing 30-item pages, repository offsets, deduplication, cache, pull-to-refresh, incremental sync/tombstones, uploads and favorites paging are untouched; all three Timeline levels share the same loaded items and controller, filters still apply before projection with the single global offset, newly loaded older items keep stable temporal-group keys and preserve the visible anchor/viewport, and the manual test in `drive_timeline_integration_test.dart` now verifies automatic pagination instead. Added `drive_timeline_pagination_listener_test.dart` and `drive_timeline_pagination_integration_test.dart`, regenerated `all_imports.dart` via `dart tool/generate_imports.dart` (142 entries), and updated `docs/features/shared-drive/doc.md` (component role, new automatic scroll pagination section, screen integration, status matrix and stale Show more references). · **Verification**: `flutter analyze` clean (0 issues); `dart format --output=none --set-exit-if-changed` clean on changed Dart files; `flutter test test/drive_timeline_pagination_listener_test.dart` 10 passed (default threshold 600, inside vs outside threshold, `hasMore` false, `isLoadingMore` true, multiple notifications during one request, next page after completion, disposal detach, unmounted suppression, failed-page no loop); `flutter test test/drive_timeline_pagination_integration_test.dart` 17 passed (automatic first page near bottom, consecutive cycles and final stop, new cycle still near bottom after sparse LIKE page, non-interactive keyed indicator during gated load, temporal anchor/offset stability, new items in correct daily/monthly groups, Months/Days/Photos, all six filters with shared `(30, 30)` offsets and preserved filter semantics, pull-to-refresh + incremental sync, failed-page no retry loop); `flutter test test/drive_timeline_integration_test.dart` 11 passed; combined `flutter test` over all 29 `drive*` test files plus `import_hygiene_test.dart` 225 passed. · **Residual**: the listener reacts to scroll notifications and post-page layout growth, so a viewport that starts within the threshold without any scroll event or page completion is not sampled until the first scroll; after a failed request `hasMore` stays true and another request requires a later near-bottom scroll (no automatic retry loop); the post-page recheck waits two post-frame callbacks before another near-bottom cycle; progressive temporal-group completion (42.13-42.15) and context preservation across sync updates (42.16) remain separate items.
- **Dependencies**:
- 42.8 — Integrate the Drive Timeline into DriveScreen.
- 42.9 — Preserve Temporal Context Across Timeline Level Changes.
- **Sources**:
- `Flutter/lib/features/drive/screens/drive_screen.dart` — Existing manual `Show More` control and `CustomScrollView`.
- `Flutter/lib/features/drive/state/drive_state.dart` — Existing `hasMore`, `isLoadingMore` and `loadMore()`.
- `Flutter/lib/features/drive/state/drive_sync_coordinator.dart` — Existing 30-item pagination and synchronization.
- `Flutter/test/drive_paging_test.dart` — Existing paging behavior and repository test doubles.
- `docs/features/shared-drive/doc.md` — Drive architecture documentation.
- **Files**:
- `Flutter/lib/features/drive/timeline/drive_timeline_pagination_listener.dart` (new).
- `Flutter/lib/features/drive/screens/drive_screen.dart`.
- `Flutter/test/drive_timeline_pagination_listener_test.dart` (new).
- `Flutter/test/drive_timeline_pagination_integration_test.dart` (new).
- `docs/features/shared-drive/doc.md`.
- **Defect**:
- Drive pagination currently depends on a visible manual `Show More` button.
- The Timeline should load additional content naturally as the user approaches the end of the continuous grid.
- Pagination must remain compatible with the existing `DriveState` loading flags and repository paging implementation.
- **Fix**:
1. Create a dedicated `DriveTimelinePaginationListener` responsible for detecting when the user approaches the end of the Timeline.
2. Reuse the existing `ScrollController` associated with the single Timeline `CustomScrollView`. Do not introduce another scrollable or independent scroll position.
3. Trigger `DriveState.loadMore()` when the remaining scroll extent falls below a configurable threshold. Use a default threshold of approximately 600 logical pixels.
4. Register the scroll listener once and remove it correctly during widget disposal.
5. Before requesting another page, verify:
   - `DriveState.hasMore` is true.
   - `DriveState.isLoadingMore` is false.
   - The widget is still mounted.
   - No pagination request is already being initiated by the listener.
6. Call only the existing `DriveState.loadMore()` method. Do not access `DriveRepository` or `DriveSyncCoordinator` directly from the UI.
7. Preserve the existing page size of 30 items and the repository's current offset management.
8. Remove the manual `Show More` button and its associated loading indicator from `DriveScreen`.
9. Keep a discreet loading indicator at the bottom of the Timeline while a page is being fetched. It must not behave as an interactive control or create a separate scrollable.
10. Stop requesting pages when `hasMore` becomes false.
11. Prevent duplicate requests when multiple scroll notifications occur during the same loading operation.
12. Ensure the listener reevaluates the scroll position after a page finishes loading. If the user is still near the bottom and more data is available, another page may be requested through a new loading cycle.
13. Keep pagination independent of the selected Timeline level. Months, Days and Photos must use the same underlying loaded `DriveItem` collection and pagination state.
14. Apply the existing Drive filters before building the Timeline projection. Pagination must not change filter semantics or create separate page offsets for individual filters.
15. Preserve the current temporal anchor and viewport position when newly loaded items extend the Timeline, using the existing context-management implementation.
16. Do not introduce automatic repeated requests merely because a filter produces no visible items. The listener must require a genuine near-bottom scroll condition, and loading failures must not cause an uncontrolled request loop.
17. Keep pull-to-refresh, incremental synchronization, tombstone reconciliation, uploads and favorites pagination unchanged.
18. Create `Flutter/test/drive_timeline_pagination_listener_test.dart` covering:
    - Pagination triggers inside the configured remaining-extent threshold.
    - Pagination does not trigger outside the threshold.
    - No request occurs when `hasMore` is false.
    - No duplicate request occurs while `isLoadingMore` is true.
    - Multiple scroll notifications during one request produce only one request.
    - The listener can request another page after the previous request completes.
    - The listener is safely detached when disposed.
    - An unmounted widget cannot initiate pagination.
19. Create `Flutter/test/drive_timeline_pagination_integration_test.dart` covering:
    - The first additional page loads automatically near the bottom.
    - Additional pages load in subsequent loading cycles.
    - The final page stops further requests.
    - The existing 30-item page size remains unchanged.
    - Pagination works in Months, Days and Photos.
    - Pagination works with each existing Drive filter.
    - Newly loaded items appear in the correct temporal groups.
    - The current temporal anchor and viewport position remain stable.
    - Pull-to-refresh and incremental synchronization remain functional.
    - No manual `Show More` control remains in the Timeline.
20. Update `docs/features/shared-drive/doc.md` to document automatic scroll pagination, the remaining-extent threshold, the existing `DriveState.loadMore()` integration and the loading indicator.
- **Acceptance**:
- The manual `Show More` button is completely removed.
- Additional pages load automatically when the user approaches the Timeline's end.
- Existing 30-item pagination and repository offset management remain unchanged.
- Only one pagination request can be active at a time.
- Pagination stops when no more items are available.
- The listener is correctly registered and disposed.
- All three Timeline levels use the same pagination mechanism.
- Filters do not introduce independent pagination state.
- Newly loaded items are inserted into the correct temporal groups.
- The visible temporal context is preserved during pagination.
- Failed requests cannot create uncontrolled retry loops.
- Existing synchronization, tombstones, caching, refresh and upload behavior remain unchanged.
- `flutter analyze` reports no issues.
- `flutter test test/drive_timeline_pagination_listener_test.dart` passes.
- `flutter test test/drive_timeline_pagination_integration_test.dart` passes.
- Existing Drive paging and Timeline tests continue to pass.
- `docs/features/shared-drive/doc.md` accurately documents the implementation.

### 42.13 Complete Temporal Groups Through Progressive Pagination (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-16, on `dev`)** — Added `Flutter/lib/features/drive/timeline/drive_timeline_group_completion.dart` with read-only `DriveTimelineGroupCompletion` (level, target period, oldest loaded period, `hasMore`; no items, offsets, repositories, caches or requests). Target selection reuses the filtered projection: oldest non-empty monthly group (`yyyy-MM`) on Months, oldest non-empty daily group (`yyyy-MM-dd`) on Days, and the Photos selected day from `DriveTimelineContextManager.dayGroupFor`; empty filtered projections and unresolved Photos days have no target and request nothing. Period keys and local-date conversion come from `DriveTimelineProjection` (added `localCreatedAt`, `monthKeyFor`, `dayKeyFor`) with no duplicated parsing, timezone or grouping logic. Completeness is decided from the complete unfiltered `DriveState.driveItems`: same period as the oldest globally loaded item stays incomplete, an earlier period completes the group, and `hasMore == false` completes the final group. Filters still run only before visible projection and never feed completion, so boundary-crossing items that fail the active filter still complete the group. `DriveScreenState` wires the pagination listener's `onPageStarting`/`onPageSettled` hooks and level/day changes into progressive loading through the existing `DriveState.loadMore()`, serialized by `_completingTimelineGroup`/`isLoadingMore`, reevaluating the captured target after each successful page, continuing only while level and filter are unchanged, and stopping on completion, no more pages, item-count progress loss, failure or stall with no automatic retry; it captures the temporal anchor and restores the viewport after each page through `DriveTimelineContextManager`. Page size (30), global offset, merge/sort, cache, incremental sync and tombstone behavior are unchanged; no parallel pagination mechanism, offset, collection, repository or cache was added. Added `test/drive_timeline_group_completion_test.dart` (10 tests) and `test/drive_timeline_group_pagination_test.dart` (9 tests covering consecutive pages, stop at boundary, final page, Months/Days/Photos, filters, failure/stall, concurrency and anchor/viewport stability); adjusted two existing level-change integration flows to pump real async storage work while the new automatic page load runs. Regenerated `all_imports.dart` via `dart tool/generate_imports.dart` (143 entries) and updated `docs/features/shared-drive/doc.md` (component role, new temporal group completion section, pagination integration, status matrix). · **Verification**: `flutter analyze` clean (0 issues); `dart format --output=none --set-exit-if-changed` clean on changed Dart files; `flutter test test/drive_timeline_group_completion_test.dart` 10 passed; `flutter test test/drive_timeline_group_pagination_test.dart` 9 passed; combined `flutter test` over all 29 `drive*` test files plus `import_hygiene_test.dart` 244 passed. · **Residual**: progressive loading is triggered by near-bottom pagination or a level/selected-day change, not by selecting a filter or by an initial layout that already has an incomplete group, so such a group completes on the next pagination or level change; failed or stalled pages stop without automatic retry until a later scroll/level change (42.15); reevaluating in-flight zoom changes is 42.14; the existing level-change integration tests needed an async-wait helper because the loading indicator animates while storage persistence finishes.
- **Dependencies**:
  - 42.1 — Add the Drive Timeline Date Projection.
  - 42.3 — Introduce the Drive Timeline View Controller.
  - 42.8 — Integrate the Drive Timeline into DriveScreen.
  - 42.9 — Preserve Temporal Context Across Timeline Level Changes.
  - 42.12 — Replace Manual Show More with Automatic Scroll Pagination.
- **Sources**:
  - `Flutter/lib/features/drive/timeline/drive_timeline_projection.dart` — Temporal grouping and period keys.
  - `Flutter/lib/features/drive/screens/drive_screen.dart` — Timeline rendering, filters and pagination integration.
  - `Flutter/lib/features/drive/state/drive_sync_coordinator.dart` — Existing page loading, item merging and pagination state.
  - `Flutter/lib/features/drive/data/drive_repository.dart` — Existing 30-item page size and chronological retrieval.
  - `Flutter/test/drive_paging_test.dart` — Existing pagination behavior.
  - `docs/features/shared-drive/doc.md` — Drive architecture documentation.
- **Files**:
  - `Flutter/lib/features/drive/timeline/drive_timeline_group_completion.dart` (new).
  - `Flutter/lib/features/drive/timeline/drive_timeline_projection.dart`.
  - `Flutter/lib/features/drive/screens/drive_screen.dart`.
  - `Flutter/test/drive_timeline_group_completion_test.dart` (new).
  - `Flutter/test/drive_timeline_group_pagination_test.dart` (new).
  - `docs/features/shared-drive/doc.md`.
- **Defect**:
  - Drive pagination retrieves 30 items per page, so a page boundary can split a monthly or daily group.
  - Rendering the oldest loaded group as complete before crossing its temporal boundary can leave the Timeline missing items from that same period.
  - The Timeline needs to progressively load additional pages until the relevant group is complete or no more data is available, without introducing independent pagination mechanisms or incorrect completion decisions caused by active filters.
- **Fix**:
  1. Create `drive_timeline_group_completion.dart` containing a dedicated `DriveTimelineGroupCompletion` responsible for determining whether the currently relevant temporal group is complete.
  2. Reuse the local date conversion and stable period keys defined by `DriveTimelineProjection`. Do not duplicate date parsing, timezone conversion, grouping or sorting logic.
  3. Determine the group that must be completed according to the active Timeline level:
     - **Months**: the oldest non-empty monthly group in the current filtered projection (`yyyy-MM`).
     - **Days**: the oldest non-empty daily group in the current filtered projection (`yyyy-MM-dd`).
     - **Photos**: the selected day's period (`yyyy-MM-dd`), obtained from `DriveTimelineContextManager`.
  4. Determine pagination completeness using the oldest item in the complete, unfiltered `DriveState.driveItems` collection. Do not use only the filtered projection to establish whether a temporal boundary has been crossed.
  5. Compare the target group's period key with the period key of the oldest globally loaded item:
     - If both belong to the same period, the target group may still contain unloaded items and remains incomplete.
     - If the oldest globally loaded item belongs to an earlier period, the target group is complete.
     - If `DriveState.hasMore` becomes false, the remaining target group is complete even without encountering an earlier period.
  6. Keep the two data flows separate: apply existing filters before generating the visible monthly and daily projections, while using the complete unfiltered collection exclusively to verify temporal group boundaries. Never pass unfiltered items into the visible Timeline projection or create separate filtered pagination collections.
  7. Start progressive loading when the existing pagination mechanism requests additional data or when a Timeline level/selected-day change requires further items to complete its target group. Do not initiate repeated requests merely because an active filter produces an empty projection.
  8. When the target group remains incomplete and `DriveState.hasMore` is true, continue loading through the existing `DriveState.loadMore()` method. After every successful page, reevaluate the target group's completeness against the updated unfiltered collection.
  9. Stop progressive loading as soon as the target period is complete, no more pages are available, or a request fails or produces no pagination progress. Do not automatically retry failed or stalled requests; explicit retry handling belongs to 42.15.
  10. Preserve the existing 30-item page size and serialize progressive requests. Maintain a single active loading operation and never call `loadMore()` while `DriveState.isLoadingMore` is true.
  11. Keep already loaded media visible during progressive loading. Use the existing `DriveTimelineContextManager` to preserve the temporal anchor and viewport position as additional items extend the Timeline.
  12. Do not introduce separate pagination offsets, item collections, repository queries, synchronization mechanisms or cache systems for individual Timeline levels.
  13. Keep existing soft-delete reconciliation, incremental synchronization, cache persistence and tombstone handling unchanged.
  14. Create `Flutter/test/drive_timeline_group_completion_test.dart` covering:
      - Monthly and daily groups remaining incomplete while the global pagination boundary belongs to the same period.
      - Monthly and daily groups becoming complete when the global boundary crosses into an earlier period.
      - Completion detection remaining correct when boundary-crossing items do not match the active filter.
      - Photos completion using the selected day's period.
      - The final available page completing the remaining group.
      - Multiple temporal boundaries within one page.
      - Empty filtered projections not initiating progressive-loading loops.
  15. Create `Flutter/test/drive_timeline_group_pagination_test.dart` covering:
      - Sequential loading when the target group remains incomplete.
      - Stopping immediately after its temporal boundary is crossed.
      - Loading multiple consecutive pages when a group spans more than two pages.
      - Correct completion when `hasMore` becomes false.
      - No concurrent or duplicate requests.
      - Failed or stalled requests stopping without automatic retries.
      - Correct completion across Months, Days and Photos.
      - Active filters not causing premature group completion.
      - Temporal anchor and viewport position remaining stable during progressive loading.
      - Preservation of the existing 30-item page size.
  16. Update `docs/features/shared-drive/doc.md` to document temporal group completion, target-period selection, global pagination boundaries, filtered projection separation and progressive-loading behavior.
- **Acceptance**:
  - Monthly, daily and Photos groups are considered complete only after their corresponding temporal boundaries have been crossed or no more pages are available.
  - Visible projections use filtered items, while completion detection uses the complete unfiltered loaded collection.
  - Boundary-crossing items are recognized even when they do not match the active filter.
  - A 30-item page boundary alone never marks a temporal group as complete.
  - Additional pages load sequentially until the target group is complete or pagination ends.
  - Failed or stalled requests stop progressive loading without uncontrolled retries.
  - Empty filtered projections do not trigger automatic repeated requests.
  - Already loaded media remains visible and temporal context is preserved during progressive loading.
  - No additional repositories, queries, pagination offsets, caches or synchronization mechanisms are introduced.
  - Existing Drive pagination, soft-delete, tombstone and cache behavior remain unchanged.
  - `flutter analyze` reports no issues.
  - `flutter test test/drive_timeline_group_completion_test.dart` passes.
  - `flutter test test/drive_timeline_group_pagination_test.dart` passes.
  - Existing Drive paging and Timeline tests continue to pass.
  - `docs/features/shared-drive/doc.md` accurately documents the implementation.

### 42.14 Reevaluate Timeline Loading After In-Flight Zoom Changes (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-16, on `dev`)** — Confirmed the defect: progressive group completion captured the level/filter at request start, so levels changed during an in-flight `DriveState.loadMore()` could leave stale target decisions active. Added monotonic `DriveTimelineController.navigationRevision` that advances only on successful level transitions (blocked boundary calls leave it unchanged). Extended read-only `DriveTimelineGroupCompletion` with `navigationRevision`, `matchesNavigation(level, revision)` and `reevaluateLatest(...)`: same revision keeps the captured target and only moves the oldest loaded period, while a revision change discards the previous completion decision and evaluates the latest level, filtered projection, unfiltered boundary and Photos selected-day context from scratch, so multiple zoom changes collapse to the latest state. `DriveScreenState` keeps one serialized progressive operation (`_completingTimelineGroup`) across zooms, never cancels in-flight `DriveState.loadMore()` and lets its items merge once with offset advancement intact; after each page it reevaluates against the latest `DriveTimelineController.level`/revision and latest `DriveTimelineContextManager` anchor (`dayGroupFor` for Photos), stops when the latest group completes, `hasMore` is false, a page adds no items or a request fails, and otherwise continues sequentially after checking `isLoadingMore`/`hasMore`. Pagination listener blocking now also includes `_timelineTransitionBlocked`, so no overlapping request starts during level transitions; temporal anchor/viewport restoration runs across zoom and after every page. No changes to the 30-item page size, repository queries/offsets, global offset, filters, merge/sort, cache persistence, sync or tombstones; no parallel pagination state, offsets, collections or requests. Added `Flutter/test/drive_timeline_inflight_zoom_test.dart` (7 tests: revision increments and boundaries, Months→Days, Days→Photos, Photos→Months reevaluation, multi-change latest state, stale decision discard, real `DriveState` in-flight request not cancelled/duplicated) and `Flutter/test/drive_timeline_pagination_zoom_integration_test.dart` (9 tests: Months→Days, Days→Photos with latest selected-day anchor and complete stop, Photos→Days, Days→Months, rapid zoom without overlap, single merge/offset advancement, anchor/viewport stability across zoom and pages, final-page stop, failed in-flight page no retry). Updated `docs/features/shared-drive/doc.md` (navigation revision, screen integration, temporal completion, new In-Flight Navigation Reevaluation section, status matrix, out-of-scope line). · **Verification**: `flutter analyze` clean (0 issues); `dart format --output=none --set-exit-if-changed` clean on all changed Dart files; `flutter test test/drive_timeline_inflight_zoom_test.dart` 7 passed; `flutter test test/drive_timeline_pagination_zoom_integration_test.dart` 9 passed; combined `flutter test` over all 33 `drive*_test.dart` files plus `import_hygiene_test.dart` (34 files) 260 passed. · **Residual**: failed/stalled pagination still stops without automatic retry (explicit retry remains 42.15); context preservation across sync updates remains 42.16; a widget test that drives progressive loading must pump real async storage work rather than `pumpAndSettle` while the loading spinner animates.
- **Sources**:
- `Flutter/lib/features/drive/screens/drive_screen.dart:126` — Existing Timeline `CustomScrollView`.
- `Flutter/lib/features/drive/state/drive_state.dart:54-55, 89-92` — Existing pagination state and `loadMore()` delegation.
- `Flutter/lib/features/drive/state/drive_sync_coordinator.dart:266-290` — Asynchronous page loading, item merging and loading-state lifecycle.
- `Flutter/lib/features/drive/data/drive_repository.dart:7-24` — Fixed 30-item page size and ordered retrieval.
- `docs/features/shared-drive/doc.md` — Drive architecture documentation.
- **Files**:
- `Flutter/lib/features/drive/timeline/drive_timeline_controller.dart`.
- `Flutter/lib/features/drive/timeline/drive_timeline_group_completion.dart`.
- `Flutter/lib/features/drive/timeline/drive_timeline_context_manager.dart`.
- `Flutter/lib/features/drive/timeline/drive_timeline_pagination_listener.dart`.
- `Flutter/lib/features/drive/screens/drive_screen.dart`.
- `Flutter/test/drive_timeline_inflight_zoom_test.dart` (new).
- `Flutter/test/drive_timeline_pagination_zoom_integration_test.dart` (new).
- `docs/features/shared-drive/doc.md`.
- **Defect**:
- Progressive pagination can still be running when the user changes Timeline level through pinch navigation or the three-position slider.
- If the pagination process retains the level or temporal boundary captured when the request started, it can evaluate group completion using outdated information.
- This can cause unnecessary page requests, premature termination of progressive loading, or incorrect completion decisions when switching between Months, Days and Photos.
- Multiple rapid level changes must not create parallel progressive-loading operations or leave stale loading decisions active.
- **Fix**:
1. Extend `DriveTimelineController` with a monotonically increasing navigation revision, updated whenever the active Timeline level actually changes.
2. Ensure the progressive pagination process can identify whether the navigation state changed while a page request was in progress.
3. Keep a single active progressive-loading operation regardless of how many times the user changes Timeline level.
4. Do not cancel an in-flight `DriveState.loadMore()` request. Allow it to finish so its returned items are merged and persisted through the existing synchronization coordinator.
5. Capture the previous oldest loaded item before starting each page request. Use it as the reference for detecting whether newly loaded items cross a temporal boundary.
6. After the page finishes loading, reevaluate group completion using the **latest** `DriveTimelineController.level`, not the level captured when the request started.
7. Use the latest temporal context from `DriveTimelineContextManager` when evaluating the Photos level. The selected day must remain associated with the current scroll-reference item.
8. Apply the correct completion granularity after every page:
   - **Months**: continue until an item from an earlier month is encountered.
   - **Days**: continue until an item from an earlier day is encountered.
   - **Photos**: evaluate the currently selected day's temporal context and its daily boundary.
9. If the user changes levels while a request is running, discard the previous completion decision and calculate a new one using the latest active level and temporal context.
10. If multiple level changes occur during the same request, use only the latest state when reevaluating. Do not replay intermediate stale decisions.
11. Before requesting another page, verify that:
    - The previous request has completed.
    - `DriveState.isLoadingMore` is false.
    - `DriveState.hasMore` is true.
    - The progressive-loading operation is still active.
    - The current temporal group remains incomplete according to the latest Timeline state.
12. If the latest temporal group is complete, stop progressive loading even when the previous level's completion condition would have required more pages.
13. If the latest temporal group remains incomplete, continue loading sequentially through the existing `DriveState.loadMore()` method.
14. Ensure that a level change does not reset repository offsets, discard loaded items, duplicate requests or restart pagination from the first page.
15. Preserve the existing temporal anchor and viewport-relative position throughout the level change and subsequent page completion.
16. Ensure that a pending progressive-loading operation cannot continue indefinitely using an obsolete navigation revision.
17. Keep failed-request behavior unchanged: stop the current progressive sequence and leave explicit recovery to Phase 42.15.
18. Do not modify the 30-item page size, repository queries, filters, synchronization, cache persistence, tombstone handling or media loading.
19. Create `Flutter/test/drive_timeline_inflight_zoom_test.dart` covering:
    - Navigation revision increments when the active level changes.
    - Navigation revision does not increment when the same level is selected.
    - A request started in Months is reevaluated in Days after a level change.
    - A request started in Days is reevaluated in Photos after a level change.
    - A request started in Photos is reevaluated in Months after a level change.
    - Multiple level changes during one request use only the latest active level.
    - The previous completion decision is discarded after a navigation revision change.
    - An in-flight request is not cancelled or duplicated.
20. Create `Flutter/test/drive_timeline_pagination_zoom_integration_test.dart` covering:
    - Months → Days while a page request is in flight.
    - Days → Photos while a page request is in flight.
    - Photos → Days while a page request is in flight.
    - Days → Months while a page request is in flight.
    - Multiple rapid zoom changes during the same request.
    - Progressive loading continuing when the newly active level's group remains incomplete.
    - Progressive loading stopping when the newly active level's group is complete.
    - Photos completion using the latest selected-day anchor.
    - No overlapping page requests during level transitions.
    - Correct item merging and repository offset advancement after an in-flight request.
    - Temporal anchor and viewport position remaining stable.
    - Pagination stopping correctly when no more pages exist.
    - Failed requests not triggering uncontrolled retries.
21. Update `docs/features/shared-drive/doc.md` to document navigation revisions, in-flight pagination behavior, latest-level reevaluation and the single-operation guarantee.
- **Acceptance**:
- Pagination always evaluates temporal group completion against the currently active Timeline level.
- Level changes during an in-flight request cannot leave stale completion decisions active.
- Multiple rapid level changes are handled using the latest navigation state.
- Photos uses the latest selected-day temporal context.
- In-flight requests finish normally and their results are merged exactly once.
- Progressive pagination remains sequential, with no overlapping requests.
- Loading continues or stops according to the latest temporal group boundary.
- Repository offsets and the existing 30-item page size remain unchanged.
- Temporal anchors and viewport positions are preserved during navigation and loading.
- Existing synchronization, filters, caching, tombstones and media loading remain unaffected.
- `flutter analyze` reports no issues.
- `flutter test test/drive_timeline_inflight_zoom_test.dart` passes.
- `flutter test test/drive_timeline_pagination_zoom_integration_test.dart` passes.
- Existing Drive paging and Timeline tests continue to pass.
- `docs/features/shared-drive/doc.md` accurately documents the implementation.

### 42.15 Add Retry Handling for Failed Timeline Pagination (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-16, on `dev`)** - Added `DrivePaginationOutcome` (`loaded`, `failed`, `skipped`) in `drive_sync_coordinator.dart` as the explicit result contract of `DriveSyncCoordinator.loadMore()` and `DriveState.loadMore()`: the coordinator returns `skipped` when a request is active or `hasMore` is false, `failed` after the existing `_onResultError` when the repository returns an unsuccessful `ResultWrapper`, and `loaded` after merging; `DriveState.loadMore()` preserves those explicit outcomes and maps exceptions caught by the existing `runSafe()` to `failed` without modifying `BaseState.runSafe()`, repository queries, page size, offsets, merge, cache or synchronization. `DriveTimelinePaginationListener` is now a `ChangeNotifier` exposing `hasFailed`, `canRetry`, `markFailed()` and `retry()`: a `failed` outcome stops progressive completion, marks failure, preserves loaded items/context and blocks automatic scroll or completion requests; a `skipped` outcome is not treated as failure and never shows retry. `DriveScreenState` blocks completion requests from level, pinch, slider and filter changes while failed (preserving the failed state without retry), replaces the bottom pagination spinner with a discreet localized `common_retry` `TextButton.icon` (`ValueKey('drive-timeline-pagination-retry')`, disabled while a request is active or `hasMore` is false, shown only while failed with `hasMore` true) and keeps the normal indicator during active requests; explicit retry clears failure and issues exactly one `DriveState.loadMore()` without resetting offsets or discarding items, restores failure on repeated failure without automatic retry, and on success reevaluates temporal group completion with the latest level/context before continuing only while the target remains incomplete. No ARB key was added (`common_retry` reused) and no repository, page-size, offset, merge, cache, sync or tombstone behavior changed. Added `test/drive_timeline_pagination_retry_test.dart` (9 tests: outcomes, `ResultWrapper` and `runSafe` failures without merge/offset advance, concurrent/exhausted `skipped`, failed state blocking requests, skipped non-failure, single explicit retry, repeated failure, retry unavailable while loading/exhausted) and `test/drive_timeline_pagination_retry_integration_test.dart` (10 tests: localized retry UI, progressive resume, boundary stop, repeated failures, level/pinch/slider/filter preservation, latest Months/Photos context, anchor/viewport stability, single active request/no loop, retry disappearing when exhausted). Updated `docs/features/shared-drive/doc.md` (component roles, pagination outcomes/failure/retry contract, completion and in-flight navigation notes, status matrix, out-of-scope line). · **Verification**: `flutter analyze` clean (0 issues); `dart format --output=none --set-exit-if-changed` clean on all changed/new Dart files except pre-existing unrelated drift in `drive_sync_coordinator.dart`; `flutter test test/drive_timeline_pagination_retry_test.dart` 9 passed; `flutter test test/drive_timeline_pagination_retry_integration_test.dart` 10 passed; combined `flutter test` over all 35 `drive*` test files plus `import_hygiene_test.dart` (36 files) 279 passed. · **Residual**: retry is explicit user-driven only (no automatic backoff or retry loop); `hasFailed` clears lazily when `hasMore` becomes false (UI hides the control and the next getter resets the flag); the retry control reuses the generic localized `common_retry` label; context preservation across sync updates remains 42.16.
- **Dependencies**:
  - 42.8 — Integrate the Drive Timeline into DriveScreen.
  - 42.9 — Preserve Temporal Context Across Timeline Level Changes.
  - 42.12 — Replace Manual Show More with Automatic Scroll Pagination.
  - 42.13 — Complete Temporal Groups Through Progressive Pagination.
  - 42.14 — Reevaluate Timeline Loading After In-Flight Zoom Changes.
- **Sources**:
  - `Flutter/lib/features/drive/state/drive_state.dart` — Existing `loadMore()` delegation through `runSafe()`.
  - `Flutter/lib/features/drive/state/drive_sync_coordinator.dart` — Page retrieval, error handling and pagination lifecycle.
  - `Flutter/lib/shared/utils/state/base_state.dart` — Existing centralized error handling through `runSafe()`.
  - `Flutter/lib/features/drive/screens/drive_screen.dart` — Timeline pagination UI and state integration.
  - `Flutter/lib/features/drive/timeline/drive_timeline_pagination_listener.dart` — Automatic pagination and loading state.
  - `docs/features/shared-drive/doc.md` — Drive pagination and Timeline behavior.
- **Files**:
  - `Flutter/lib/features/drive/state/drive_state.dart`.
  - `Flutter/lib/features/drive/state/drive_sync_coordinator.dart`.
  - `Flutter/lib/features/drive/timeline/drive_timeline_pagination_listener.dart`.
  - `Flutter/lib/features/drive/timeline/drive_timeline_group_completion.dart`.
  - `Flutter/lib/features/drive/screens/drive_screen.dart`.
  - Existing Flutter localization ARB files.
  - `Flutter/test/drive_timeline_pagination_retry_test.dart` (new).
  - `Flutter/test/drive_timeline_pagination_retry_integration_test.dart` (new).
  - `docs/features/shared-drive/doc.md`.
- **Defect**:
  - Failed automatic pagination requests stop progressive group completion, potentially leaving temporal groups incomplete.
  - `DriveState.loadMore()` does not expose whether a request succeeded, failed or was skipped, preventing the Timeline pagination listener from reliably handling failures.
  - Repeated scroll notifications and state updates must not automatically restart failed requests or create retry loops.
- **Fix**:
  1. Introduce a `DrivePaginationOutcome` enum with three outcomes: `loaded`, `failed` and `skipped`.
  2. Make `DriveSyncCoordinator.loadMore()` return the explicit outcome:
     - `loaded` — the page was successfully retrieved and processed.
     - `failed` — the repository returned an unsuccessful `ResultWrapper`.
     - `skipped` — pagination was unavailable because another request was active or no more items existed.
     Preserve the existing `_onResultError` behavior.
  3. Update `DriveState.loadMore()` to expose the outcome to the Timeline pagination listener. Map exceptions caught by the existing `runSafe()` to `failed`, while preserving the explicit outcomes returned by the coordinator.
  4. Keep this data-layer modification limited to the pagination result contract. Do not change repository queries, page size, offset management, item merging, cache persistence or synchronization behavior. Do not modify `BaseState.runSafe()` or introduce another error-reporting mechanism.
  5. Extend `DriveTimelinePaginationListener` with an explicit failed state. When a request fails:
     - Stop the current progressive-loading operation.
     - Mark pagination as failed.
     - Preserve already loaded items and temporal context.
     - Prevent automatic subsequent requests until an explicit retry.
  6. Display a discreet, localized retry control in the bottom pagination area when a failure occurs and `hasMore` is true. Replace the normal loading indicator while failed and retain it during active requests.
  7. Disable retry while a request is active or when `hasMore` is false. Clear the failed state when no more pages are available.
  8. When the user explicitly selects Retry:
     - Clear the failed state and initiate exactly one request through `DriveState.loadMore()`.
     - Reuse the existing pagination mechanism without resetting offsets or discarding loaded items.
     - If the request fails again, restore the failed state without automatically retrying.
     - If it succeeds, reevaluate temporal group completion using the latest active Timeline level and context. Resume progressive loading only if the target group remains incomplete.
  9. Preserve the failed state across Timeline level changes, pinch gestures, slider interactions and filter changes. None of these operations may implicitly retry a failed request.
  10. Ensure repeated scroll notifications, widget rebuilds and state updates cannot trigger requests while the listener is in its failed state. Treat `skipped` outcomes separately from failures and never display a retry control for a skipped request.
  11. Preserve the existing 30-item page size, sequential-request guarantee, temporal anchor, viewport position and all existing synchronization, soft-delete, tombstone and cache behavior.
  12. Create `Flutter/test/drive_timeline_pagination_retry_test.dart` covering:
      - Successful, failed and skipped pagination outcomes.
      - `ResultWrapper` failures and exceptions handled by `runSafe()`.
      - Failed page retrieval not merging items or advancing repository offsets.
      - Skipped requests not being treated as failures.
      - Failed state preventing automatic subsequent requests.
      - Repeated notifications not triggering additional requests.
      - Explicit retry clearing the failed state and issuing exactly one request.
      - Retry being unavailable while loading or when `hasMore` is false.
  13. Create `Flutter/test/drive_timeline_pagination_retry_integration_test.dart` covering:
      - Automatic pagination failure displaying the retry control.
      - Explicit retry resuming progressive group completion.
      - Successful retry stopping when the temporal group is complete.
      - Repeated failures restoring the retry control.
      - Level and filter changes preserving the failed state without triggering retries.
      - Retry using the latest Timeline level and temporal context.
      - Temporal anchor and viewport position remaining stable.
      - No overlapping requests or uncontrolled retry loops.
      - Retry control disappearing when no more pages exist.
  14. Update `docs/features/shared-drive/doc.md` to document pagination outcomes, failure states, explicit retry behavior, automatic loading suspension and progressive-loading recovery.
- **Acceptance**:
  - Pagination reports explicit `loaded`, `failed` and `skipped` outcomes.
  - Repository errors and exceptions are correctly exposed to the Timeline pagination listener.
  - Failed automatic requests stop progressive loading without triggering automatic retries.
  - A discreet, localized retry control appears only when more items are available.
  - Only explicit user interaction can restart failed pagination.
  - Successful retries reevaluate group completion using the latest Timeline level and temporal context.
  - Repeated failures correctly restore the retry state.
  - No duplicate or overlapping requests occur.
  - Failed page retrievals do not merge items or advance pagination offsets.
  - Existing error handling, 30-item pagination, caching, synchronization and tombstone behavior remain unchanged.
  - No new repository, query, RPC, endpoint or cache mechanism is introduced.
  - `flutter analyze` reports no issues.
  - `flutter test test/drive_timeline_pagination_retry_test.dart` passes.
  - `flutter test test/drive_timeline_pagination_retry_integration_test.dart` passes.
  - Existing Drive pagination and Timeline tests continue to pass.
  - `docs/features/shared-drive/doc.md` accurately documents the implementation.
  
### 42.16 Preserve Timeline Context Across Drive Synchronization Updates (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-16, on `dev`)** — Extended `DriveTimelineContextManager` (`Flutter/lib/features/drive/timeline/drive_timeline_context_manager.dart:29-399`) for continuous viewport tracking (`recordViewport`), independent Photos day retention (`selectedDayKey`, `selectDay`, `dayGroupFor` returning `null` without fallback when missing), monotonic revision invalidation (`collectionRevision`, `contextRevision`, `userScrollRevision`, `daySelectionRevision`), `isJumping` tracking around programmatic restore jumps, missing/filtered anchor retention of the clamped scroll position (`finishAtCurrentViewport`) and `isDisposed` cleanup. Exposed `realtimeRefreshRevision` on `DriveState` (`Flutter/lib/features/drive/state/drive_state.dart:56,117-125`) incremented only when `refreshFromRealtime()` succeeds and replaces `driveItems` (no UI callbacks, `ScrollController` awareness or changes to `DriveSyncCoordinator`, queries, offsets, cache or tombstones). Wired `DriveScreenState` (`Flutter/lib/features/drive/screens/drive_screen.dart:54-365,595-610`) to listen to `DriveState` collection signatures, track scroll gestures/updates via `NotificationListener<ScrollNotification>` (`depth == 0`, ignoring zero-delta pinch starts), preserve the active anchor across mid-restore zoom/filter changes, keep automatic pagination unblocked during non-level sync restores while blocking `isJumping` and `_restoringLevelTransition`, and sequentially recover anchors omitted by realtime first-page replacement via `DriveState.loadMore()` with 42.15 failure/retry reuse (`_recoverAnchor`). Decision: exposed only a monotonic `realtimeRefreshRevision` counter on `DriveState` rather than introducing UI callbacks or altering `DriveSyncCoordinator`, keeping scroll ownership entirely in `DriveScreenState`. Extended `Flutter/test/drive_timeline_context_manager_test.dart` (16 passed) and added `Flutter/test/drive_timeline_context_sync_integration_test.dart` (15 passed), and updated `docs/features/shared-drive/doc.md`. · **Verification**: `dart format --output=none --set-exit-if-changed` clean (0 changed across all 5 touched/new Dart files); `cd Flutter && flutter analyze` clean (0 issues); `flutter test test/drive_timeline_context_manager_test.dart` 16 passed; `flutter test test/drive_timeline_context_sync_integration_test.dart` 15 passed; combined `flutter test` across all 36 `drive*` test files plus `import_hygiene_test.dart` (37 files) 301 passed. · **Residual**: realtime recovery starts only on `refreshFromRealtime()` list replacements when `hasMore` is true (a forced full refresh on `loadData(force: true)` intentionally keeps its bounded first page without paging for older anchors); `DriveScreenState._collectionSignature` checks item `id`/`type`/`content`/`createdAt`/`updatedAt`/`isFavorite` only, so an in-place reaction change without an `updatedAt` bump does not trigger restoration; pre-existing unrelated `dart format` drift in `drive_sync_coordinator.dart` was left untouched.
- **Dependencies:** 42.1 date projection; 42.3 context manager; 42.8 DriveScreen integration; 42.9 Photos level; 42.10 pinch navigation; 42.11 level slider; 42.13 group completion; 42.15 pagination retry.
- **Sources:**
  - `Flutter/lib/features/drive/state/drive_sync_coordinator.dart:151-178` — cached item loading.
  - `Flutter/lib/features/drive/state/drive_sync_coordinator.dart:180-258` — incremental synchronization and full refresh.
  - `Flutter/lib/features/drive/state/drive_sync_coordinator.dart:298-340` — realtime refresh and collection replacement.
  - `Flutter/lib/features/drive/state/drive_state.dart:75-108` — state methods exposing synchronization updates.
  - `Flutter/lib/core/realtime/handlers/drive_realtime_handler.dart:35-58` — realtime tombstone and refresh handling.
  - `Flutter/lib/features/drive/data/drive_repository.dart:14-27`.
  - `docs/features/shared-drive/doc.md`.
- **Files:** `drive_timeline_context_manager.dart`, `drive_state.dart` (only if needed to expose existing state information), `drive_sync_coordinator.dart` (no synchronization changes), `drive_screen.dart`, `drive_realtime_handler.dart` (only if needed for integration), context-manager and integration tests, shared-drive documentation.
- **Defect:** Synchronization can change the collection while the user is browsing the timeline. Incremental updates insert or reorder items, tombstones remove them, and realtime refresh replaces the loaded collection with the first page. These changes can shift the grid, invalidate the visible anchor or remove an older item from memory. Restoring only the numeric scroll offset can therefore display different media, while restoring to the newest item would unexpectedly reset the user's browsing context.
- **Fix:**
  1. Extend `DriveTimelineContextManager` to preserve the latest viewport context continuously, rather than relying on a snapshot captured by the data layer immediately before synchronization.
  2. Represent the viewport anchor using the visible `DriveItem.id` and its vertical position relative to the scroll viewport. Also retain the selected `yyyy-MM-dd` period when browsing Photos.
  3. Keep scroll ownership in the mounted DriveScreen. Do not introduce callbacks from `DriveState` or `DriveSyncCoordinator` into the UI, and do not make synchronization code aware of `ScrollController` or viewport state.
  4. Use the existing timeline `ScrollController` and stable item keys to identify and measure the anchor after the collection or layout changes.
  5. Detect collection updates through the existing DriveState notifications. After a relevant update, schedule restoration after layout and adjust the scroll position so the same anchor returns to its previous viewport position.
  6. Preserve the anchor across incremental merges, item updates, reordering, cache hydration, full refreshes, realtime refreshes and tombstone changes.
  7. **Handle realtime refresh replacement:** when the anchor is no longer loaded because `refreshFromRealtime()` replaced the collection with its first page, use the existing `DriveState.loadMore()` pagination sequentially until the anchor is loaded again or `hasMore` becomes false. Reevaluate after every successful page and restore only when the anchor is available. Reuse the existing pagination flow and its failure/retry behavior from 42.15; do not introduce new queries, endpoints or caches.
  8. If the anchor was removed or is no longer part of the active filtered projection, do not jump to the newest item or reset the timeline. Retain the current clamped scroll position.
  9. In Photos, preserve the selected day independently from the individual anchor item. If the anchor disappears but other media from that day remain available, keep browsing that day. If the day no longer contains matching media, show the existing empty state rather than selecting an unrelated day.
  10. Track user interaction with a `userScrollRevision`. If the user scrolls after the context was recorded, discard the stale restoration and keep the newer position.
  11. Track collection changes and navigation/context changes with revisions so older asynchronous restorations cannot overwrite newer synchronization updates, scroll activity, zoom transitions or day selections. Only the latest valid restoration may be applied.
  12. Handle multiple realtime updates safely. A batch may apply tombstones and then trigger a refresh, with asynchronous work between the two operations; do not assume they produce a single notification or restoration. Keep one authoritative latest context, invalidate outdated restores and let the latest data revision determine the final position.
  13. Perform restoration only after the relevant layout is available. Skip it when the screen or context manager has been disposed or detached.
  14. Preserve the active timeline level, filters, slider state, projection and existing scroll behavior. Continue using the single `CustomScrollView`; do not introduce nested or competing scroll views.
  15. Do not persist viewport anchors locally. They are temporary UI state.
  16. Do not change synchronization strategy, repository queries, page size, offsets, merge behavior, cache strategy, tombstone handling or retention logic. The only additional data loading allowed is sequential use of the existing pagination to recover an anchor omitted by a first-page realtime replacement.
  17. Add unit tests for anchor capture, viewport-relative positioning, restoration after insertion/reordering/removal, revision invalidation, user scrolling during restoration, missing anchors and Photos day preservation.
  18. Add integration tests for incremental sync, cache hydration, full refresh, realtime first-page replacement, sequential pagination until the anchor is recovered, pagination exhaustion/failure, tombstones, combined realtime updates, zoom/filter changes during restoration and disposed screens.
  19. Update the shared-drive documentation with the viewport-preservation behavior and the realtime anchor-recovery flow.
- **Acceptance:**
  - Incremental synchronization, full refreshes, cache hydration, realtime updates and tombstones preserve the user's timeline context whenever the anchor remains available.
  - The same media item returns to its previous viewport position after layout changes; restoration uses item identity, never an old grid index or raw scroll offset alone.
  - When realtime refresh removes an older anchor from the loaded collection, existing pagination recovers it before restoration, or stops when no more pages are available or pagination fails.
  - Missing or deleted anchors never cause an automatic jump to the newest item or an unexpected timeline reset.
  - Photos preserves its selected day while matching media remains available.
  - User scrolling and newer navigation or synchronization changes invalidate stale restorations.
  - Multiple realtime updates cannot cause outdated restorations to overwrite the latest context.
  - No new query, endpoint, cache, persistent anchor or synchronization behavior is introduced.
  - Existing Drive synchronization, pagination, tombstone and timeline tests continue to pass; new tests pass and documentation is updated.

### 42.17 Replace the Timeline Level Slider with a Minimal Three-Step Control (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-12-16, on `dev`)** — Replaced the labeled three-segment pill with the Compact Zoom Rail in `Flutter/lib/features/drive/timeline/widgets/drive_timeline_level_slider.dart:1-197`: a centered pill (`height` 50, 216 wide, `surfaceElevated` fill, border and shared shadow) holding a minus `IconButton`, three dot buttons and a plus `IconButton`, with no visible text. The active dot is a 10 px bright `primary` circle with a soft glow; inactive dots are 8 px `primary` at 28% alpha (muted purple-gray). Tapping a non-selected dot requests it; minus/plus request the previous/next level and are disabled at the `months`/`photos` boundaries and while `enabled` is false. The shared `DriveTimelineController` binding via `AnimatedBuilder`, the `enabled` dim/disable behavior, the `optionKeyFor` keys, the `button`/`selected`/`enabled`/`onTap` dot semantics and the localized `drive_timelineMonths`/`drive_timelineDays`/`drive_timelinePhotos` labels are preserved; new `drive_timelineZoomOut`/`drive_timelineZoomIn` ARB keys (en + it) label the zoom buttons and their tooltips. Removed the now-unnecessary 360 px `ConstrainedBox` in `Flutter/lib/features/drive/screens/drive_screen.dart:924-930`; the FAB offset follows the new 50 px height. Decision: plus/minus go through `onLevelSelected` with the adjacent level instead of calling `zoomIn()`/`zoomOut()` directly, so dot taps and zoom buttons share the screen's existing transition guard and sequential orchestration. Updated `Flutter/test/drive_timeline_level_slider_test.dart` (7 tests, adds zoom-button boundaries and rail layout coverage) and `docs/features/shared-drive/doc.md`. · **Verification**: `flutter gen-l10n` regenerated en/it localizations; `dart format` clean on the touched Dart files; `flutter analyze` clean (0 issues); `flutter test test/drive_timeline_level_slider_test.dart` 7 passed; combined `flutter test` across all 36 `drive*` test files 300 passed. · **Residual**: not committed or pushed on request; the rail shows no level names visually, so the three levels are conveyed only by dot position and accessibility labels.
- **Files:**
  - `Flutter/lib/features/drive/timeline/widgets/drive_timeline_level_slider.dart`
  - Relevant slider widget tests.
- **Defect:** The current slider displays the visible labels "Months", "Days" and "Photos", making the bottom navigation control unnecessarily bulky.
- **Fix:**
  1. Replace the labeled slider with a compact, centered zoom rail: a pill-shaped control with a minus icon, three selectable dots and a plus icon.
  2. Display the three levels as dots only, with a bright purple active dot and muted purple-gray inactive dots.
  3. Remove visible text labels while preserving accessibility semantics for all three levels.
  4. Support selecting a level by tapping its dot; the minus and plus buttons step one level and disable at the `months` and `photos` boundaries.
  5. Preserve the existing `DriveTimelineController` binding and pinch-to-zoom synchronization. Do not introduce duplicate state or change navigation logic.
- **Acceptance:**
  - The slider is small, minimal and visually unobtrusive.
  - Exactly three selectable positions remain available.
  - Dot selection, plus/minus and pinch navigation remain synchronized.
  - Accessibility semantics are preserved.
  - Existing slider and Timeline tests pass.

### 42.18 Require a Non-Null Drive Item Creation Timestamp (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-12-17, on `dev`)** — Declared `public.drive_items.created_at` as `timestamp with time zone NOT NULL DEFAULT now()` in `supabase/schemas/public/tables/drive_items.sql:9` (no backfill, no separate migration file; `DEFAULT now()` and the upload/write contract are unchanged). Added `supabase/test/drive_items_created_at_not_null.test.sql` pinning the column nullability/default plus an omitted-insert default and explicit-`NULL` rejection (`23502`), and updated `docs/supabase/schema/doc.md` and `docs/features/shared-drive/doc.md` to state the required creation timestamp for Timeline grouping. · **Verification**: remote pre-check showed `created_at` nullable with 0 NULL rows; applied `ALTER TABLE public.drive_items ALTER COLUMN created_at SET NOT NULL` to the linked project with `npx supabase@3.4.0 db query --remote --yes …`; live `information_schema` reports `is_nullable=NO` and `column_default=now()`; `supabase/test/drive_items_created_at_not_null.test.sql` passed on the remote; `supabase/test/media_complete_drive_upload.test.sql` passed on the remote; `node scripts/db/generate_pgdelta_manifest.js --check` up to date. · **Residual**: no local `psql` run was possible (remote only); no existing rows were modified or backfilled.
- **Dependencies:**
  - 42.1 — Add the Drive Timeline Date Projection.
- **Sources:**
  - `supabase/schemas/public/tables/drive_items.sql:9` — `created_at` currently has `DEFAULT now()` but is nullable.
  - `supabase/test/media_complete_drive_upload.test.sql` — Existing Drive upload database behavior.
  - `docs/features/shared-drive/doc.md` — Timeline date grouping contract.
- **Files:**
  - `supabase/schemas/public/tables/drive_items.sql`.
  - `supabase/test/drive_items_created_at_not_null.test.sql` (new).
  - `supabase/test/media_complete_drive_upload.test.sql`, only if existing assertions need to cover the default.
  - `docs/features/shared-drive/doc.md`, if the required timestamp contract is not already explicit.
- **Defect:**
  - `drive_items.created_at` is a nullable `timestamp with time zone`, even though the Timeline requires a creation timestamp for monthly and daily grouping.
  - `DEFAULT now()` handles inserts that omit the column, but it does not prevent an explicit `NULL`.
  - There are currently no existing rows with `created_at IS NULL`; no existing data needs to be backfilled.
- **Fix:**
  1. Declare `drive_items.created_at` as `timestamp with time zone NOT NULL DEFAULT now()` in the canonical table schema.
  2. Do not add a backfill or create a separate migration file. The existing table contains no null timestamps.
  3. Apply the direct `ALTER TABLE public.drive_items ALTER COLUMN created_at SET NOT NULL` change to the linked Supabase project using the repository's existing remote schema workflow. Keep the remote database and `supabase/schemas/**` source of truth aligned.
  4. Preserve `DEFAULT now()` and the existing upload/write contract. Inserts that omit `created_at` must continue to receive the database-generated timestamp. Do not add a client-supplied timestamp or change the upload function.
  5. Add a focused SQL regression test proving that an omitted timestamp receives the default and an explicit `NULL` is rejected. Reuse the existing Supabase SQL test conventions.
  6. Update the shared-drive documentation only if needed to state that `created_at` is required.
- **Acceptance:**
  - The canonical schema declares `created_at TIMESTAMPTZ NOT NULL DEFAULT now()`.
  - No existing rows are backfilled or otherwise modified.
  - The remote column reports `is_nullable = 'NO'` and retains the `now()` default.
  - An insert omitting `created_at` receives a non-null database timestamp, while an explicit `NULL` is rejected.
  - The existing Drive upload completion test and the new SQL regression test pass.
  - The schema change is applied to the linked remote Supabase project; changing the schema file alone is not sufficient.

### 42.19 Trigger Automatic Pagination After Initial Layout and Filter Changes (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-17, on `dev`)** — Extended `DriveTimelinePaginationListener` with `reevaluateAfterLayout()` and automatic post-page continuation whenever `DriveState.driveItems.length` grows, reusing the existing `ScrollController`, threshold, in-flight/failure and mounted/blocked guards and no longer requiring `maxScrollExtent` growth; `DriveScreenState` reevaluates after initial layout, cache/network collection population or replacement, filter changes, synchronization/restoration and group-completion updates, hides the filtered-empty state while `hasMore` is true, and adds `shouldContinueAfterPage`/`_shouldContinueAutomaticPagination()` to suppress automatic continuation when the Photos selected-day group is already complete so existing retry and temporal-group completion behavior stays intact. Updated listener/integration/context-sync tests and `docs/features/shared-drive/doc.md`. · **Verification**: `flutter analyze lib/features/drive test/drive_timeline_pagination_*_test.dart` clean; focused pagination listener/integration/retry tests 62 passed; all 27 `drive*` test files 316 passed. · **Residual**: Photos automatic-continuation suppression uses the existing unfiltered oldest-period boundary; no new repository/query/cache/offset behavior was introduced.
- **Dependencies:**
  - 42.12 — Replace Manual Show More with Automatic Scroll Pagination.
  - 42.13 — Complete Temporal Groups Through Progressive Pagination.
  - 42.15 — Add Retry Handling for Failed Timeline Pagination.
  - 42.16 — Preserve Timeline Context Across Drive Synchronization Updates.
- **Sources:**
  - `Flutter/lib/features/drive/timeline/drive_timeline_pagination_listener.dart:63-78` — Pagination checks currently start from scroll notifications.
  - `Flutter/lib/features/drive/timeline/drive_timeline_pagination_listener.dart:150-169` — Post-page continuation currently stops when the scroll extent does not grow.
  - `Flutter/lib/features/drive/screens/drive_screen.dart:55-81` — Initial Timeline setup schedules viewport recording but no pagination check.
  - `Flutter/lib/features/drive/screens/drive_screen.dart:612-622` — Filter changes update the projection/context but do not reevaluate pagination.
  - `Flutter/lib/features/drive/state/drive_state.dart:54-57,91-101` — Existing pagination flags and `loadMore()` contract.
  - `docs/features/shared-drive/doc.md` — Timeline pagination and filter behavior.
- **Files:**
  - `Flutter/lib/features/drive/timeline/drive_timeline_pagination_listener.dart`.
  - `Flutter/lib/features/drive/screens/drive_screen.dart`.
  - `Flutter/test/drive_timeline_pagination_listener_test.dart`.
  - `Flutter/test/drive_timeline_pagination_integration_test.dart`.
  - `docs/features/shared-drive/doc.md`.
- **Defect:**
  - Automatic pagination is evaluated on scroll, so an initially underfilled Timeline is not loaded further until the user scrolls.
  - Changing a filter can leave the visible projection empty or underfilled even when matching items exist in later global pages; the filter change does not trigger a new pagination check.
  - After a successful page, continuation is currently skipped when `maxScrollExtent` does not grow. A page containing only items excluded by the active filter therefore stops pagination even though the underlying `DriveState.driveItems` collection has progressed.
- **Fix:**
  1. Extend the existing `DriveTimelinePaginationListener` with a way to reevaluate the current viewport after layout, using its existing `ScrollController`, threshold and request guards. Do not create another listener, scrollable or pagination component.
  2. Trigger the same check after the initial Timeline layout and after the initial cached/network collection has been populated or replaced. Run it only when the screen is mounted and the existing scroll position is attached.
  3. Trigger the check again after `_selectFilter()` applies the new filter and the updated projection/layout is available.
  4. After every successful page that increases the underlying `DriveState.driveItems.length`, reevaluate pagination after layout while the current `extentAfter` remains below the existing threshold. Do not require `maxScrollExtent` to increase: a page may contain valid Drive items that are all hidden by the active filter.
  5. Continue sequentially across pages with no filter matches until the filtered Timeline has the existing threshold of remaining content or `DriveState.hasMore` becomes false. Show the empty state only after the available pages are exhausted and no matching items exist.
  6. Reuse only `DriveState.loadMore()` and the listener's existing in-flight, `hasMore`, `isLoadingMore`, mounted/disposed and blocked-state guards. Preserve the existing `DrivePaginationOutcome` and explicit `retry()` behavior: failures must stop automatic continuation and must not create retry loops.
  7. Preserve the 30-item page size, global offset, filter semantics, temporal group-completion callbacks, context/anchor restoration, cache and synchronization behavior. Do not add a repository query, second offset, parallel collection, provider, controller or pagination service.
  8. Extend the existing listener and integration tests to cover:
     - Initial underfilled content loading further pages without a user scroll.
     - Reevaluation after cache hydration and initial/network collection updates.
     - Automatic reevaluation after each filter change.
     - One or more pages containing no matching items followed by a page containing matching items.
     - A filter with no matches stopping only after `hasMore` becomes false.
     - No duplicate concurrent requests, no automatic retry after failure, explicit retry still working and disposed screens not scheduling further requests.
  9. Update the shared-drive documentation with the initial-load and filter-triggered pagination behavior.
- **Acceptance:**
  - An initially underfilled Timeline automatically loads until the existing remaining-content threshold is reached or `hasMore` becomes false, without requiring user scrolling.
  - Every filter change reevaluates pagination after the new projection is laid out.
  - Pages containing only non-matching items do not stop loading while more pages are available and the filtered Timeline remains underfilled.
  - A genuinely empty filter result is shown only after all available pages have been checked.
  - Only the existing `DriveTimelinePaginationListener` and `DriveState.loadMore()` path are used; no duplicate pagination state, request, offset or scrollable is introduced.
  - Existing retry, group completion, anchor restoration, synchronization, cache and 30-item paging behavior remain unchanged.
  - The focused listener and integration tests pass, `flutter analyze` is clean and existing Drive/Timeline tests continue to pass.
  - `docs/features/shared-drive/doc.md` accurately describes the implemented behavior.

# Phase 43 — Fix Flutter/Backend Release Pipeline and Version Publishing

### 43.1 Configure and validate GitHub Actions release inputs (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-16, on `dev`)** — Configured the repository secrets and variables with `gh` (names checked with `gh secret list` / `gh variable list`): secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`, `SSH_PRIVATE_KEY`, `SSH_KNOWN_HOSTS`, `SSH_HOST`, `SSH_PORT`, `SSH_USER`, `JUSTUS_DATA_DIR`, `SENTRY_AUTH_TOKEN`; variables `SENTRY_ORG`, `SENTRY_FLUTTER_PROJECT`, `SENTRY_BACKEND_PROJECT`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `TURNSTILE_PUB_SITE_KEY`. Decision: the SSH connection values and `JUSTUS_DATA_DIR` are stored as secrets rather than variables because the repository is public and `vars` are unmasked and exposed to fork `pull_request` workflows; only public client configuration (Supabase, Turnstile) and Sentry slugs stay variables. Added `scripts/generate-release-env.sh`, whose key list comes from the `dotenv.env[...]` census in `Flutter/lib` (`SUPABASE_ANON_KEY`, `SUPABASE_URL`, `TURNSTILE_PUB_SITE_KEY`), failing on any missing/empty value by key name, asserting one entry per key with no extras and writing mode 600 without printing values; and `scripts/validate-release-signing.sh`, which Base64-decodes the keystore into a `mktemp -d` cleaned by `trap`, then checks store password and alias with `keytool -list`. `Flutter/.env.example` already documented the three census keys, API origins stay fixed per build mode in `api_config.dart` (removed the `JUSTUS_DEV/PROD_SERVER_ORIGIN` dart-defines on 2026-12-16), and `build.gradle.kts` already rejects a missing/incomplete `key.properties` with no debug fallback and was left unchanged. · **Verification**: Git Bash run of `scripts/generate-release-env.sh` wrote 3 keys and exited 1 without a file on a missing key; `scripts/validate-release-signing.sh` exited 0 for the real keystore/alias and 1 for a wrong alias; `gh secret list` / `gh variable list` show exactly the names above; SSH login to the configured host confirmed `/var/www/justus/JustUS-Data` exists. · **Residual**: workflow reference checks (`vars.SENTRY_FLUTTER_PROJECT` in Flutter workflows, `vars.SENTRY_BACKEND_PROJECT` in Backend workflows, calls to both scripts) can only be asserted once 43.2/43.4 add those workflows; the key password is not validated by `keytool`, the 43.2 Gradle build exercises it.
- **Sources:**
  - `Flutter/pubspec.yaml` — Application version and build number.
  - `Flutter/.env.example` — Required Flutter dotenv keys.
  - `Flutter/lib/main.dart` — Dotenv loading.
  - `Flutter/lib/core/network/supabase_service.dart` — Supabase dotenv consumers.
  - `Flutter/lib/features/auth/captcha_service.dart` — Turnstile dotenv consumer.
  - `Flutter/lib/core/network/api_config.dart` — Per-build-mode API origins fixed in code.
  - `Flutter/android/app/build.gradle.kts` — Android release signing configuration.
  - `.github/workflows/validate.yml` — Existing CI conventions.
- **Files:**
  - GitHub Actions repository secrets and variables.
  - `Flutter/.env.example` (only if the dotenv census identifies missing documented keys).
  - Workflow-focused validation tests or scripts, if needed.
- **Defect:**
  - There is no verified release-ready set of GitHub Actions credentials and configuration for building and publishing a signed APK.
  - The release environment must provide all dotenv values consumed by Flutter, while API origins are fixed per build mode in code rather than dotenv entries.
  - Android signing credentials and Sentry upload credentials must be available without exposing their values.
  - Flutter and Backend use two separate Sentry projects, so their project identifiers must not be shared or confused.
  - Public client configuration values must not be unnecessarily stored as GitHub Actions secrets.
- **Fix:**
  1. Configure these GitHub Actions **secrets**:
     - `ANDROID_KEYSTORE_BASE64`
     - `ANDROID_KEYSTORE_PASSWORD`
     - `ANDROID_KEY_ALIAS`
     - `ANDROID_KEY_PASSWORD`
     - `SENTRY_AUTH_TOKEN`
     - `SSH_PRIVATE_KEY`
     - `SSH_KNOWN_HOSTS`
     - `SSH_HOST`
     - `SSH_PORT`
     - `SSH_USER`
     - `JUSTUS_DATA_DIR`
  2. Configure these GitHub Actions **variables**:
     - `SENTRY_ORG`
     - `SENTRY_FLUTTER_PROJECT`
     - `SENTRY_BACKEND_PROJECT`
     - `SUPABASE_URL`
     - `SUPABASE_ANON_KEY`
     - `TURNSTILE_PUB_SITE_KEY`
  3. Use `SENTRY_FLUTTER_PROJECT` for Flutter release creation, source-map/debug-symbol uploads and other Flutter-specific Sentry operations.
  4. Use `SENTRY_BACKEND_PROJECT` for Backend release tracking and other Backend-specific Sentry operations. Do not use the Flutter project identifier in Backend workflows or vice versa.
  5. Share `SENTRY_ORG` and `SENTRY_AUTH_TOKEN` between the two projects, provided the token has the required permissions for both. Do not expose `SENTRY_AUTH_TOKEN` to the application runtime.
  6. Generate the release `.env` from the exact dotenv keys consumed by the Flutter application. Include:
     - `SUPABASE_URL`, populated from the corresponding GitHub Actions variable.
     - `SUPABASE_ANON_KEY`, populated from the corresponding GitHub Actions variable.
     - `TURNSTILE_PUB_SITE_KEY`, populated from the corresponding GitHub Actions variable.
  7. Perform a repository-wide census of `dotenv.env` reads before finalizing the environment-variable list. Ensure every runtime dotenv consumer is represented in the generated release environment.
  8. Keep API origins out of `.env`: they are fixed per build mode in `lib/core/network/api_config.dart` and take no dart-define overrides.
  9. Keep all credential values masked. Never print secret values, generated `.env` contents, keystore bytes, private keys or signing properties in workflow logs or artifacts. Treat public client configuration as non-secret even though it is supplied through GitHub Actions variables.
  10. Preserve the mandatory release-signing contract in `build.gradle.kts`; do not add a debug-signing fallback.
  11. Validate that all configured secret and variable names match the workflow references and the application's actual configuration consumers. Ensure that Flutter and Backend workflows reference their respective Sentry project variables.
- **Tests:**
  - Add or update a focused validation script/test to assert that every required dotenv key is generated exactly once and that no required key is missing.
  - Validate the generated environment file using key-name checks without printing its values.
  - Validate keystore Base64 decoding and the configured alias with `keytool` in a credential-safe CI step.
  - Verify that a release build fails clearly when a mandatory signing input is absent and never falls back to debug signing.
  - Verify that Flutter Sentry operations reference `SENTRY_FLUTTER_PROJECT` and Backend Sentry operations reference `SENTRY_BACKEND_PROJECT`.
  - Verify that both Sentry project variables and the shared organization/token configuration are correctly referenced by their respective workflows.
  - Run the existing `validate.yml` checks and ensure secrets are absent from logs and test artifacts.
- **Acceptance:**
  - Every runtime dotenv consumer is represented in the generated release environment.
  - API origins remain separate from dotenv configuration.
  - All listed GitHub secrets and variables are configured and referenced by their exact names.
  - Flutter and Backend workflows use their respective Sentry projects without cross-project configuration.
  - The shared Sentry organization and authentication token have the required access to both projects.
  - Public Supabase and Turnstile client configuration is stored in GitHub Actions variables, not secrets.
  - Release signing remains mandatory and uses the configured upload keystore.
  - No credential value is exposed in logs, artifacts or committed files.
  - The new configuration checks and existing CI validation pass.

### 43.2 Build, publish and atomically register a signed Android release (🟠 HIGH)
- [x] **Status: ✅ FIXED (2026-12-16, on `dev`)** — Added `.github/workflows/release-android.yml` (`workflow_dispatch` only; jobs `validate` → `checks` → `build` → `publish`, top-level `contents: read`, `contents: write` only on `publish`, concurrency `release-android-${{ github.ref }}` with `cancel-in-progress: false`). `validate` runs `scripts/release-android.js validate`, which rejects refs other than `dev`, parses `Flutter/pubspec.yaml` `x.y.z+build` (failing on missing/malformed values), validates `min_build` (non-negative integer ≤ build number), preserves `force_update` as boolean `true`/`false` and rejects empty/whitespace `changelog`, then writes `app_version.json` with the exact `versionService.js` fields (`version`, `build`, `min_build`, `force_update`, `apk_url`, `changelog`) and `GITHUB_OUTPUT` values (`tag=v<versionName>` without build number, `sentry_release=justus-flutter@<versionName>+<buildNumber>`, `sentry_dist=<buildNumber>`). `scripts/release-android.js check-tag` makes retries idempotent: an existing tag must resolve to `github.sha` (reuse) or the run fails, and a release is only updated when that tag matches. `checks` mirrors the `validate.yml` Flutter job (hardcoded-string scan, `flutter analyze`, `flutter test`) on `windows-latest`; `build` reconstructs the keystore and `Flutter/android/key.properties` from the `ANDROID_*` secrets under `$RUNNER_TEMP` (mode 600/700, removed in an `if: always()` step together with `Flutter/.env`), calls `scripts/generate-release-env.sh`, builds `flutter build apk --release` with no obfuscation or `--split-debug-info`, copies to `dist/justus.apk`, and verifies the file is non-empty, `apksigner verify` passes, its signer SHA-256 matches the keystore alias certificate and `aapt dump badging` reports the expected `versionName`/`versionCode`. Sentry upload uses `sentry_dart_plugin` 3.7.0 (added to `Flutter/pubspec.yaml`, checked compatible with the installed `sentry_flutter` 10.8.0) with `SENTRY_FLUTTER_PROJECT`, the validation release/dist outputs and `commits=false`; `SentrySetup.init()` now also sets runtime `options.release`/`options.dist` from `PackageInfo` so runtime events match the uploaded release. `publish` reuses or safely updates the GitHub Release for `v<versionName>`, uploads `justus.apk` with `--clobber`, asserts the API `browser_download_url` resolves to `justus.apk` and probes it with `curl`, then pipes a `{dataDir, metadata}` payload over SSH (temp key and `SSH_KNOWN_HOSTS` file mode 600, `StrictHostKeyChecking=yes`, `IdentitiesOnly=yes`, `BatchMode=yes`, single command, cleaned unconditionally) to `scripts/update-app-version-remote.js`, which validates the six fields/types, writes a temp file inside `$JUSTUS_DATA_DIR/versions`, fsyncs, re-validates it, atomically renames over `app_version.json`, reads it back, and leaves the previous metadata intact on any failure while never printing `JUSTUS_DATA_DIR`. `scripts/release-android.test.js` (14 `node:test` cases) covers branch rejection, pubspec parsing, tag/Sentry mapping, `min_build`, `force_update`, `changelog`, metadata shape exactness, CLI outputs, tag/release idempotency and conflict, remote path/field types and validation/truncated-upload failures leaving the old file intact; a `tooling` job in `validate.yml` runs it. Updated `README.md` and `docs/app/architecture/doc.md`. · **Verification**: `node --test scripts/release-android.test.js` 14 passed; `flutter analyze` clean; `flutter test` 853 passed; `flutter build apk --release` with JDK 21 (Android Studio JBR 21.0.10, matching the workflow's Temurin 21) produced a 71,669,025-byte signed APK whose `apksigner` certificate SHA-256 matches the configured keystore alias and which is non-debuggable with `versionCode='1'`, `versionName='1.0.0'`; the real `v1.0.0` tag reported `reuse; release exists: true` from `check-tag`, a mismatched SHA was rejected, and `validate-release-signing.sh` passed with the real keystore. · **Residual**: the workflow can only be dispatched once it exists on the default branch `main`, so no end-to-end GitHub Actions run (Sentry upload, release asset probe, SSH metadata write) was executed from this `dev`-only change; `scripts/update-app-version-remote.js` was tested against local temp directories, not the live server, and the live `app_version.json` was left untouched.
- **Dependencies:**
  - 43.1 — Configure and validate GitHub Actions release inputs.
- **Sources:**
  - `Flutter/pubspec.yaml` — `version: x.y.z+build` source of truth.
  - `Flutter/android/app/build.gradle.kts` — Signed release APK configuration.
  - `Flutter/lib/core/error_handling/sentry_setup.dart` — Existing Sentry initialization and privacy settings.
  - `Backend/services/versionService.js` — Server-side version metadata contract and canonical file path.
  - `.env.example` — `JUSTUS_DATA_DIR` and backend data-directory configuration.
  - `.github/workflows/validate.yml` — Existing CI workflow conventions.
- **Files:**
  - `.github/workflows/release-android.yml` (new).
  - `Flutter/pubspec.yaml` (read version only).
  - `Flutter/lib/core/error_handling/sentry_setup.dart` (release/dist wiring only if required).
  - `Backend/services/versionService.js` (reference only; no backend behavior change).
  - Workflow-focused tests or validation scripts.
- **Defect:**
  - The repository has validation CI but no verified automated signed-APK release pipeline.
  - The release process must publish an APK and update backend version metadata using the exact contract consumed by `versionService.js`.
  - The backend reads `$JUSTUS_DATA_DIR/versions/app_version.json`, not `app.json`; writing the latter would leave the application update endpoint serving stale metadata.
  - Version name and Android build number are separate values and must not be conflated when creating GitHub tags or Sentry release identifiers.
  - Release metadata currently requires explicit values for `min_build`, `force_update` and `changelog`, which must be configurable for each manual workflow execution rather than hardcoded in the workflow.
- **Fix:**
  1. Add a manually triggered `workflow_dispatch` workflow and reject execution unless the selected branch is `dev`.
  2. Define the following required `workflow_dispatch` inputs:
     - `min_build`: numeric input representing the minimum supported application build.
     - `force_update`: boolean input indicating whether the update is mandatory.
     - `changelog`: string input containing the release changelog.
  3. Validate all workflow inputs before starting the build:
     - `min_build` must be a valid non-negative integer and must not exceed the new `buildNumber`.
     - `force_update` must be interpreted as a boolean, preserving both `true` and `false` values correctly.
     - `changelog` must not be empty or contain only whitespace.
     - Fail before building if any input is invalid.
  4. Parse `Flutter/pubspec.yaml` version `x.y.z+build` into:
     - `versionName = x.y.z`
     - `buildNumber = build`
  5. Validate both version values and fail before building if either is missing or malformed.
  6. Use `v<versionName>` as the GitHub tag, without appending the build number:
     - `1.0.1+2` → `v1.0.1`
     - `1.0.2+3` → `v1.0.2`
     - `1.0.3+4` → `v1.0.3`
  7. Use the Android build number as the Sentry dist and in the server metadata.
  8. Make retries idempotent: detect an existing tag/release, verify that it refers to the intended commit and reuse or safely update the release rather than creating duplicates or silently overwriting a different release.
  9. Reconstruct the signing keystore and required signing properties from configured secrets in temporary runner files. Restrict file permissions and remove all temporary credentials in an unconditional cleanup step.
  10. Generate the complete release `.env` using the configuration validated in 43.1, resolve dependencies, run the required Flutter checks and build the signed release APK using the existing Android signing configuration.
  11. Do not enable obfuscation or `--split-debug-info` in this task.
  12. Produce the canonical asset name `justus.apk`. Verify that the APK exists, is non-empty and is signed with the expected release certificate before publishing.
  13. Configure Flutter Sentry release tracking using the dedicated Flutter Sentry project configured in 43.1:
      - Sentry project: `SENTRY_FLUTTER_PROJECT`
      - Release identifier: `justus-flutter@<versionName>+<buildNumber>`
      - Dist: `<buildNumber>`
  14. Upload matching release debug symbols/source artifacts using a Sentry-compatible Flutter upload workflow. Verify compatibility with the installed `sentry_flutter` version before adding or configuring `sentry_dart_plugin`; do not assume the proposed plugin version is compatible.
  15. Create or update the GitHub Release for tag `v<versionName>` and attach the verified `justus.apk`.
  16. Set the server's `apk_url` to the actual downloadable GitHub Release asset URL.
  17. After the GitHub Release asset is available, update `$JUSTUS_DATA_DIR/versions/app_version.json` over SSH. Preserve the backend contract and include:
      - `version`: `<versionName>`
      - `build`: numeric `<buildNumber>`
      - `min_build`: validated `min_build` workflow input
      - `force_update`: validated `force_update` workflow input
      - `apk_url`: the published `justus.apk` asset URL
      - `changelog`: validated `changelog` workflow input
  18. Use host-key verification through `SSH_KNOWN_HOSTS`; do not disable SSH host checking. Use a restricted deployment account and least-privilege filesystem permissions.
  19. On the remote host, validate the generated JSON against the fields and types consumed by `Backend/services/versionService.js`.
  20. Write to a temporary file in the same directory/filesystem, validate it, then atomically replace `app_version.json`.
  21. Read the file back and verify the published values. On any SSH, validation or write failure, leave the previous metadata file intact and fail the workflow.
  22. Do not modify backend version-service behavior, the metadata schema, application update behavior or the existing API.
  23. Apply least-privilege workflow permissions, concurrency protection and explicit job dependencies. Do not expose secrets in command output, release notes or artifacts.
- **Tests:**
  - Add workflow validation tests for branch rejection, required input validation, version parsing, tag generation (`1.0.1+2` → `v1.0.1`; `1.0.2+3` → `v1.0.2`) and build-number extraction.
  - Test invalid `min_build` values, including negative values, non-integers and values greater than the new `buildNumber`.
  - Test both `force_update: true` and `force_update: false`, ensuring the boolean is not accidentally converted into a string or defaulted.
  - Test empty and whitespace-only `changelog` values.
  - Test malformed/missing versions, duplicate tag handling, retry/idempotency and a tag already pointing to a different commit.
  - Test that the generated server JSON uses the exact `app_version.json` path and contains the expected field names and types, including numeric `build` and `min_build`, boolean `force_update` and string `changelog`.
  - Verify that the metadata values exactly match the inputs supplied to `workflow_dispatch`.
  - Test remote validation failure and interrupted upload/write behavior; verify that the old metadata remains intact unless the validated atomic replacement succeeds.
  - Verify that the release asset URL resolves to the published `justus.apk`, and that the Sentry release/dist values match the APK version/build.
  - Run `flutter analyze`, `flutter test` and the existing repository validation workflow before release publication.
  - Run a signed release build on the CI JDK supported by the project, verify the APK signature and inspect the produced artifact. Do not treat a debug build as release verification.
- **Acceptance:**
  - The workflow is manually triggerable from `dev` only and is safe to retry.
  - `min_build`, `force_update` and `changelog` can be supplied independently for each manual workflow execution and are validated before the build starts.
  - The generated server metadata contains exactly the validated values supplied through the workflow inputs.
  - `1.0.1+2` produces GitHub tag `v1.0.1`; `1.0.2+3` produces `v1.0.2`. Build metadata is not appended to the GitHub tag.
  - A signed, verified `justus.apk` is attached to the matching GitHub Release.
  - Sentry release and dist identify the exact application version and Android build that produced the APK, using the dedicated Flutter Sentry project, and matching debug symbols are uploaded.
  - Backend metadata is written only to `$JUSTUS_DATA_DIR/versions/app_version.json` and matches the existing `versionService.js` contract.
  - The remote update is validated, atomic, read back successfully and leaves the previous file intact on failure.
  - No backend behavior, update API contract, signing policy, obfuscation setting or unrelated workflow is changed.
  - All new workflow tests and existing Flutter/repository checks pass; a signed release build is verified.

### 43.3 Configure the Runtime Sentry Release (🟡 MEDIUM)
- **Sources**:
  - Sentry Backend Architectural Plan — Sections 2.1, 3.1 and 4.3.
  - `Backend/core/sentry.js` — `initSentry()`.
  - `Backend/config/env.js` — `env` configuration.
- **Files**:
  - `Backend/config/env.js`
  - `Backend/core/sentry.js`
  - Existing Sentry-related tests under `Backend/test/`
  - Existing Backend environment and Sentry documentation.
- **Defect**: Sentry is already initialized by the Backend, but the SDK does not receive a release identifier. Consequently, runtime events cannot be reliably associated with the corresponding Sentry release.
- **Fix**:
  1. Add the optional `SENTRY_RELEASE` environment variable to the centralized Backend environment configuration.
  2. Pass its value to `Sentry.init()` through the existing `initSentry()` implementation.
  3. Use the exact release format `justus-backend@<FULL_COMMIT_SHA>`.
  4. Preserve the existing Sentry initialization order and the current behavior when the DSN is missing or Sentry initialization fails.
  5. Preserve `sendDefaultPii: false`, the existing data-collection restrictions and the current error-handling behavior.
  6. Do not expose or require `SENTRY_AUTH_TOKEN` in the Backend runtime.
  7. Add or extend automated tests covering:
     - A configured release being passed to `Sentry.init()`.
     - Missing `SENTRY_RELEASE`.
     - Missing Sentry DSN.
     - Sentry initialization failures not preventing Backend startup.
     - Existing privacy options remaining unchanged.
  8. Update the Backend documentation with the new variable, its format and its relationship with the running commit.
- **Acceptance**:
  - `Sentry.init()` receives the configured release identifier.
  - The identifier uses the full commit SHA.
  - The Backend remains operational when `SENTRY_RELEASE` is absent.
  - No server-side Sentry authentication token is introduced.
  - Existing Sentry privacy, initialization and shutdown behavior remains unchanged.
  - Relevant Backend tests pass.
  - Backend environment and Sentry documentation accurately describe the implementation.

### 43.4 Create the GitHub Actions Release Workflow (🟡 MEDIUM)
- **Sources**:
  - Sentry Backend Architectural Plan — Sections 2.3, 3.2 and 5.1.
  - `.github/workflows/validate.yml` — existing validation workflow.
- **Files**:
  - `.github/workflows/sentry-backend-release.yml`
  - Relevant GitHub Actions tests or workflow validation configuration, if available.
  - Backend deployment and observability documentation.
- **Defect**: The repository has a validation workflow, but no dedicated workflow that creates and finalizes Sentry releases for Backend commits pushed to `main`.
- **Fix**:
  1. Create a dedicated GitHub Actions workflow, independent of `validate.yml`.
  2. Trigger it on pushes to `main`.
  3. Check out the commit associated with the workflow execution.
  4. Retrieve the full commit SHA from `github.sha`.
  5. Generate the release identifier `justus-backend@<FULL_COMMIT_SHA>`.
  6. Install a pinned stable version of Sentry CLI.
  7. Authenticate using:
     - `SENTRY_AUTH_TOKEN` as a GitHub Secret.
     - `SENTRY_ORG` as a GitHub Variable.
     - `SENTRY_PROJECT` as a GitHub Variable.
  8. Create the release in the Sentry Backend project.
  9. Associate commits using `set-commits --auto`.
  10. Verify the GitHub integration and provide an explicit fallback if automatic commit association is unavailable.
  11. Finalize the release.
  12. Register the `production` deploy only under the agreed assumption that a push to `main` corresponds to the Backend version actually running in production.
  13. Do not execute a deployment or modify the running server.
  14. Validate the workflow configuration and release identifier generation.
  15. Document the workflow, required GitHub Secrets and Variables, commit association and production deployment assumption.
- **Acceptance**:
  - A push to `main` triggers the dedicated workflow.
  - The generated release identifier uses the full commit SHA.
  - The Sentry release is created and finalized.
  - Commits are associated with the release, or the documented fallback is used.
  - The `production` deploy is registered only when the agreed deployment assumption is satisfied.
  - The workflow does not deploy or modify the Backend.
  - Existing validation workflow behavior remains unchanged.
  - Workflow validation and relevant tests pass.
  - Documentation accurately describes the release process.

# Phase 44 — Add Sentry HTTP Performance Monitoring and Cron Monitoring

### 44.1 Instrument existing HTTP requests with privacy-safe Sentry performance spans (🟠 HIGH)
- **Dependencies:**
- 43.1 — Configure Sentry and release workflow credentials.
- 43.2 — Publish the matching Sentry release and build dist.
- **Sources:**
- `Flutter/pubspec.yaml` — Installed `sentry_flutter` dependency.
- `Flutter/lib/core/error_handling/sentry_setup.dart` — Existing Sentry initialization and privacy configuration.
- `Flutter/lib/core/network/logging_http_client.dart` — Shared HTTP client, request tags, stopwatch and exception propagation.
- `Flutter/lib/core/network/supabase_service.dart` — Supabase HTTP client integration.
- `Flutter/lib/core/network/api_service.dart` — Backend API HTTP client integration.
- `Flutter/test/logging_restrictions_test.dart` — Existing logging restrictions.
- **Files:**
- `Flutter/lib/core/error_handling/sentry_setup.dart`.
- `Flutter/lib/core/network/logging_http_client.dart`.
- Relevant HTTP client and Sentry tests under `Flutter/test/`.
- Relevant observability/architecture documentation, if applicable.
- **Defect:**
- Sentry is initialized, but application HTTP requests do not currently create explicit application-level performance spans.
- The existing `LoggingHttpClient` already wraps the API and Supabase HTTP clients and measures request duration. Adding another HTTP client layer would duplicate instrumentation and risk changing request behavior.
- Its formatted request description may contain query parameters, request bodies or sensitive values and must never be forwarded to Sentry.
- The existing stopwatch ends when response headers arrive; it does not measure complete response-body download time.
- **Fix:**
1. Add performance instrumentation to the existing `LoggingHttpClient`; do not introduce a second client, interceptor or parallel request path.
2. Reuse the existing `_tag` to distinguish services, such as backend API and Supabase.
3. Record only:
   - Service category.
   - HTTP method.
   - Normalized endpoint category.
   - Response status.
   - Elapsed time to response headers.
   - Request outcome.
4. Normalize endpoint names to stable route templates or safe categories. Never attach raw URLs, query strings, path identifiers, request/response headers, request/response bodies, authorization values, Supabase keys, tokens, signed URLs or user-provided data.
5. Do not forward `_formatRequestDescription()`, existing log messages or raw exception messages to Sentry. Preserve current local logging behavior and `AnsiLogger` restrictions.
6. Create and finish a Sentry child span around the existing `_inner.send(request)` operation. Record status and elapsed time when response headers arrive. Name and document the measurement as time-to-response-headers; do not describe it as full download duration.
7. Mark spans with the appropriate success, HTTP-error or internal-error status.
8. Preserve current exception rethrow behavior and ensure spans are finished on both success and failure.
9. Avoid duplicate spans if automatic Sentry HTTP instrumentation already captures the same request. Verify SDK behavior and disable only overlapping instrumentation if necessary; retain one trace per request.
10. Configure a conservative production `tracesSampleRate` (initial target: `0.1`) and a higher development/debug sample rate. Keep the value configurable and document the chosen rates.
11. Preserve `sendDefaultPii = false`, existing Replay sampling and masking settings, and all current error-reporting behavior. Do not enable session replay or change its sampling as part of performance monitoring.
12. Keep Sentry release and dist aligned with Phase 43:
    - Release: `justus_flutter@<versionName>+<buildNumber>`
    - Dist: `<buildNumber>`
13. Keep Supabase Realtime, database queries outside this HTTP client and unrelated operations out of scope.
14. Update relevant observability/architecture documentation with span fields, sampling rates, timing semantics, privacy exclusions and known instrumentation boundaries.
- **Tests:**
- Add unit tests using a controlled/fake inner HTTP client to verify successful spans, HTTP error spans, transport exceptions, span completion and elapsed-time capture.
- Verify that the measured duration ends when response headers are returned and does not claim to include response-body consumption.
- Verify that API and Supabase tags produce the expected safe service categories and that method, normalized route, status and outcome are recorded.
- Add privacy regression tests proving that query parameters, request/response bodies, headers, tokens, keys, signed URLs, raw URLs and formatted request descriptions never appear in Sentry span data.
- Verify that exceptions are still rethrown unchanged and existing local logging behavior remains intact.
- Verify that each request produces at most one HTTP span when SDK automatic instrumentation is enabled/configured.
- Verify release/debug sampling configuration and that `sendDefaultPii`, Replay sampling and masking settings remain unchanged.
- Run `flutter analyze`, the new focused tests, `flutter test test/logging_restrictions_test.dart` and the complete `flutter test` suite.
- **Acceptance:**
- Both backend API and Supabase HTTP requests are instrumented through the existing `LoggingHttpClient`.
- Each request produces no more than one Sentry span with only approved low-cardinality, privacy-safe fields.
- The recorded duration is explicitly time-to-response-headers.
- HTTP failures and transport exceptions are observable without changing returned responses or exception propagation.
- No request/response payload, header, token, key, query string, raw URL, signed URL or PII is sent as span data.
- Production sampling starts at `0.1`; development/debug sampling is higher and configurable.
- Existing Sentry error reporting, PII opt-out, Replay sampling/masking, local logging and logging restrictions are preserved.
- Sentry release/dist match the APK generated by Phase 43.
- All new tests, logging restriction tests, Flutter analysis and the complete Flutter test suite pass.

### 44.2 Implement the Shared Cron Monitoring Wrapper (🟢 LOW) 
- **Sources**:
  - Sentry Backend Architectural Plan — Sections 3.3 and 3.5.
  - `Backend/core/jobs/retentionJob.js` — existing job functions and startup scheduling.
  - `Backend/core/sentry.js` — existing Sentry initialization.
- **Files**:
  - New shared module under `Backend/core/jobs/` for Cron Monitoring.
  - `Backend/core/jobs/retentionJob.js`
  - New or existing tests under `Backend/test/`
  - Backend observability documentation.
- **Defect**: Retention jobs currently handle exceptions internally. A wrapper that only catches thrown exceptions would therefore report some failed executions as successful.
- **Fix**:
  1. Implement a shared wrapper responsible for monitored job execution.
  2. Associate each execution with a stable Sentry monitor slug.
  3. Send an `in_progress` check-in before starting the job.
  4. Execute the job and obtain its explicit outcome.
  5. Send the final check-in with the appropriate `ok` or `error` status.
  6. Support explicit outcomes for successful execution, failure, partial failure and legitimate skip.
  7. Ensure exceptions and failures are recorded without losing the original error information.
  8. Ensure a Sentry check-in failure never prevents the underlying retention job from running or completing.
  9. Avoid introducing duplicate error reporting when a job already records an error through `logError()`.
  10. Add automated tests covering:
      - Successful execution.
      - Thrown exceptions.
      - Explicit failure results.
      - Partial failure results.
      - Legitimate skipped executions.
      - Sentry check-in failures.
      - Final check-in behavior when the job itself fails.
  11. Document the wrapper contract, supported outcomes and error-handling behavior.
- **Acceptance**:
  - Every monitored execution sends an initial check-in.
  - The final check-in reflects the actual execution outcome.
  - Partial failures cannot be silently reported as successful.
  - Legitimate skips are distinguishable from failures.
  - Sentry unavailability does not interrupt job execution.
  - Original job errors remain available to the existing logging system.
  - All wrapper tests pass.
  - Documentation describes the actual implementation.

### 44.3 Make All Nine Retention Jobs Report Their Actual Outcomes (🟢 LOW)
- **Sources**:
  - Sentry Backend Architectural Plan — Sections 2.2 and 3.5.
  - `Backend/core/jobs/retentionJob.js` — all nine retention functions.
- **Files**:
  - `Backend/core/jobs/retentionJob.js`
  - Relevant Backend tests under `Backend/test/`
  - Backend retention and observability documentation.
- **Defect**: Several retention jobs catch exceptions internally and return without exposing failure to their caller. Other jobs can partially fail while continuing execution. This prevents Cron Monitoring from determining the actual result.
- **Fix**:
  1. Review and adapt the following nine jobs:
| Job                             | Monitor slug                         |
| ------------------------------- | ------------------------------------ |
| `sweepExpiredNonces()`          | `retention-expired-nonces`           |
| `sweepOldLogs()`                | `retention-old-logs`                 |
| `sweepStaleUserDevices()`       | `retention-stale-user-devices`       |
| `sweepStaleMultipartUploads()`  | `retention-stale-multipart-uploads`  |
| `sweepStaleOrphanObjects()`     | `retention-stale-orphan-objects`     |
| `sweepExpiredInvitations()`     | `retention-expired-invitations`      |
| `sweepSentNotifications()`      | `retention-sent-notifications`       |
| `sweepExpiredCancellations()`   | `retention-expired-cancellations`    |
| `sweepExpiredDriveTombstones()` | `retention-expired-drive-tombstones` |
2. Make each job expose an explicit outcome that can be interpreted by the shared monitoring wrapper.
3. Ensure `sweepOldLogs()` reports partial failures when one or more tables fail, even if the remaining tables are processed.
4. Ensure `fetchReferencedKeys()` errors are distinguishable from a legitimate empty result.
5. Ensure `sweepStaleOrphanObjects()` reports a failed execution when referenced-key retrieval fails.
6. Ensure `sweepStaleMultipartUploads()` reports partial failures when individual multipart uploads cannot be aborted.
7. Ensure `sweepExpiredDriveTombstones()` reports partial failures when individual tombstones cannot be purged.
8. Preserve legitimate skips, including jobs that cannot execute because R2 is not configured.
9. Preserve existing retention behavior, database operations, R2 cleanup logic and execution intervals.
10. Add or update tests for all nine jobs, covering successful execution, failures, partial failures and legitimate skips where applicable.
11. Update the retention documentation to describe the outcome semantics and the behavior of each job.
- **Acceptance**:
- All nine jobs expose an explicit execution outcome.
- Internally handled exceptions cannot make failed jobs appear successful.
- Partial failures are reported accurately.
- R2 configuration skips are not reported as failures.
- Existing retention operations and intervals remain unchanged.
- Tests cover the relevant outcomes of all nine jobs.
- Retention documentation matches the implementation.

### 44.4 Integrate Cron Monitoring and Configure the Nine Sentry Monitors (🟢 LOW)
- **Sources**:
  - Sentry Backend Architectural Plan — Sections 3.3, 3.4 and 5.2.
  - `Backend/core/jobs/retentionJob.js` — `startRetentionJobs()` and existing interval constants.
- **Files**:
  - `Backend/core/jobs/retentionJob.js`
  - Shared Cron Monitoring module.
  - Backend Cron Monitoring tests under `Backend/test/`
  - Sentry Backend project monitor configuration.
  - Backend observability documentation.
- **Defect**: The nine retention jobs are started by `startRetentionJobs()` without Sentry check-ins. Sentry therefore cannot identify failed, delayed or missing executions.
- **Fix**:
  1. Integrate all nine jobs with the shared Cron Monitoring wrapper.
  2. Use the stable monitor slugs defined in item 44.2.
  3. Preserve the existing initial execution on Backend startup.
  4. Preserve the existing scheduling intervals:
     - Six hours: `sweepExpiredNonces`, `sweepStaleMultipartUploads`, `sweepStaleOrphanObjects`, `sweepExpiredInvitations`, `sweepExpiredCancellations`.
     - Twenty-four hours: `sweepOldLogs`, `sweepStaleUserDevices`, `sweepSentNotifications`, `sweepExpiredDriveTombstones`.
  5. Create one Sentry Cron Monitor for each retention job.
  6. Configure the monitor schedules to match the actual job intervals.
  7. Verify the schedule type and timezone against the existing `setInterval()`-based execution model. Do not silently convert the jobs to a different scheduling mechanism.
  8. Configure check-in margin and maximum runtime using observed execution durations and the actual scheduling behavior.
  9. Add automated tests verifying:
     - All nine jobs are wrapped.
     - Each job uses the correct monitor slug.
     - The correct schedule is associated with each job.
     - Initial executions are monitored.
     - Periodic executions are monitored.
     - Existing stop and shutdown behavior is preserved.
  10. Verify the monitor configuration in the Sentry Backend project and perform practical check-in tests.
  11. Document the nine monitors, their slugs, schedules, timezone, tolerances and operational behavior.
- **Acceptance**:
  - All nine retention jobs are monitored.
  - Each job uses its correct stable monitor slug.
  - Sentry receives `in_progress` and final check-ins.
  - Monitor schedules match the actual six-hour and twenty-four-hour intervals.
  - Missing and delayed executions can be detected according to the configured schedules.
  - Initial and periodic executions are both monitored.
  - Existing startup, shutdown and retention behavior remains unchanged.
  - All relevant automated tests pass.
  - Practical monitor check-ins are verified in Sentry.
  - Backend observability documentation is updated.