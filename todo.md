# JustUS — Fixing Phase · Master Todo List

> **Purpose**: the live worklist for verified defects. Everything already closed is archived in [`docs/fixing-phase-log.md`](docs/fixing-phase-log.md) (→ Outcome by phase, → Item index, → Decisions of record).
> **This file is tracked and committed with each fix.** Rules for working an item: `.agents/skills/fix-workflow/SKILL.md`.
> **How to use**: tick `[ ]` → `[x]` as you complete an item. Each item lists the source doc(s), target `file:line`, the exact defect, the concrete fix and acceptance criteria.
> **Finding-ID prefixes**: `17.x` media delivery, `18.x` retention/backend safety, `21.x` schema/RLS/DB invariants, `22.x` docs/dead code, `23.x` regression tests, `24.x` first-use correctness/security, `25.x` auth/logout/session lifecycle, `32.x` auth/navigation test fidelity, `33.x` lifecycle and async test reliability, `34.x` backend test infrastructure.
>
> **Priority tags**:
> - 🔴 `CRITICAL` — breaks core flows or leaks data for real users
> - 🟠 `HIGH` — significant functional defect / security gap
> - 🟡 `MEDIUM` — degraded UX / correctness under specific conditions
> - 🟢 `LOW` — cleanup, dead code, docs, test coverage

**Latest audit baseline (2026-11-24, branch `dev`)**: Flutter analysis clean and **439 tests passed**; `Backend/npm test` **305 passed / 27 suites**, lint 0 errors / 4 warnings; backend syntax and circular-dependency checks passed; duplication scan exited 0 (with reported clones). `npm run validate` could not start in this Windows PowerShell environment because `bash` is unavailable. SQL scripts were not run locally (no `bash` or `psql`); read-only checks against the linked Supabase project are documented in the audit. The Android debug build did not complete with the installed JDK 26; a build on the CI's JDK 21 and a signed release build remain unverified.

**Test-suite fidelity audit (2026-12-01, branch `dev`)**: static/read-only review of 85 Flutter test files, 27 Backend Jest test files and 21 SQL test files. No tests were executed during this audit. Findings and coverage gaps are tracked in Phases 32–34; the SQL runner's optional-skip behavior is tracked in 34.2.

---

## Phase 0 — Ground truth & safety net

- [ ] **0.1 Re-run the baseline before touching anything**
  - Commands: `cd Flutter && flutter analyze && flutter test`; `cd Backend && npm test && npm run check && npm run madge:circular`; root `npm run scan:duplicates`.
  - Latest observed: 439 Flutter tests pass and analysis is clean; 305 backend tests / 27 suites pass, lint has 0 errors / 4 warnings; syntax, circular-dependency and duplication commands exit 0.
  - `npm run validate` currently stops before checks on this Windows host because it invokes `bash`; SQL tests were not run locally.
  - Acceptance: the baseline is reproducible in the chosen CI environment, including SQL tests, and any runner limitations are resolved or documented.

- [ ] **0.2 Confirm the migration/apply path before any SQL item**
  - `supabase/schemas/**` is the source of truth; there are no tracked migrations. Applying a schema change means `npx supabase@3.4.0 db query --remote --yes --file <script>.sql` (fix-workflow §1.9).
  - Acceptance: the linked project is reachable, or every Phase 21 item is explicitly left `Unverified` with the query that still needs to run.

## Phase 26 — Change Splash Screen Behavior

### 26.1 Add the shared couple emoji to Supabase schema (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — added `couple_emojis text NOT NULL DEFAULT '❤️'` to `public.partnerships` and exposed it in `v_active_partnership` (column placed after `anniversary_date`; view recreated because Postgres only allows adding columns at the end of `CREATE OR REPLACE VIEW`) · **Verification**: applied to the linked project with `npx supabase@3.4.0 db query --remote --yes --file`; read-only check returned `col_default = '❤️'::text`, `is_nullable = NO`, `null_rows = 0` of `total_rows = 1`, `view_columns` includes `couple_emojis`, `view_options = security_invoker=true`, `authenticated` still has `SELECT` · **Residual**: the Flutter model/repository still ignore the column (26.2); the change is additive, so clients selecting `*` keep working · **Not changed**: no column length limit — emoji strings are free-form `text` as specified
- **Sources**: Agreed feature requirements.
- **Files**: `supabase/schemas/public/tables/partnerships.sql`, `supabase/schemas/public/views/v_active_partnership.sql`.
- **Defect**: `public.partnerships` does not store a shared couple emoji, and `v_active_partnership` does not expose one.
- **Fix**: Add `couple_emojis TEXT NOT NULL DEFAULT '❤️'` to `public.partnerships`, ensure existing rows receive the default, and expose the column through `v_active_partnership`. Apply the change using the repository's documented Supabase schema workflow; do not introduce a migrations directory.
- **Acceptance**: Existing and newly created partnerships return `❤️` by default, and the active partnership view exposes `couple_emojis`.

### 26.2 Add couple emoji support to the partnership model and repository (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — `PartnershipResponse` now carries `coupleEmojis` (default `'❤️'`, parsed from `couple_emojis`, supported by `copyWith`); added `PartnershipRepository.updateCoupleEmojis()`, which clears the static cache and updates only `couple_emojis` on the active row via the existing `withPartnership` helper instead of duplicating `updateAnniversaryDate`'s id lookup · **Verification**: `flutter analyze` clean; `flutter test` 481 passed · **Residual**: the cached `_activePartnershipFuture` still holds the pre-update row until Realtime invalidates it (same convention as `updateAnniversaryDate`) — 26.5 closes the gap; state wiring is 26.4, feature docs are 26.11 · **Not changed**: `updateAnniversaryDate` was left as-is (no drive-by refactor)
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/partnership/partnership_models.dart`, `Flutter/lib/features/partnership/partnership_repository.dart`.
- **Defect**: `PartnershipResponse` does not read the shared emoji, and `PartnershipRepository` has no method to update it.
- **Fix**: Add the `coupleEmojis` model field, parse `couple_emojis` from Supabase, and implement a repository method to update it on the current partnership. Preserve the existing repository error-handling and cache-invalidation conventions.
- **Acceptance**: The model correctly reads the value returned by Supabase, and the repository can update it without changing unrelated partnership fields.

### 26.3 Add partnership-scoped local storage for the couple emoji (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — `StorageService` stores one `couple_emojis` preference holding `{partnership_id, emojis}`; `saveCoupleEmojis(partnershipId, emojis)` writes it, `getCoupleEmojis(partnershipId)` returns `null` unless the stored id matches the requested one, and `clearCoupleEmojis()` removes it. Logout already drops it because `clearAll()` wipes SharedPreferences. Deliberately **not** added to `_partnershipScopedCacheKeys`: `clearPartner()` runs whenever `v_active_partnership` has no accepted row, which includes a reversible cancellation, and 26.5 requires the cached emoji to survive that · **Verification**: `flutter analyze` clean; `flutter test` 481 passed · **Residual**: no caller yet (26.4 / 26.10), and clearing when a partnership definitively ends is wired in 26.5; the key format is not covered by a test until 26.12
- **Sources**: Current storage architecture.
- **Files**: `Flutter/lib/core/local_storage/storage_service.dart`.
- **Defect**: The shared emoji is not available locally before remote data is loaded.
- **Fix**: Add methods to save, retrieve, and clear the emoji together with its `partnershipId`. A cached emoji must only be returned for the matching partnership. Ensure `StorageService.clearAll()` also removes it on logout.
- **Acceptance**: The emoji can be retrieved without a network request, an old partnership's emoji cannot appear in a new pairing, and logout clears the cache.

### 26.4 Add couple emoji state management to ProfileState (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — `ProfileState` now owns `coupleEmojis` (default `'❤️'`): `_loadProfile` seeds it from the partnership-scoped cache and then from `v_active_partnership` whenever the row carries a `partnershipId`, so an empty view (reversible cancellation) keeps the cached value; the new `updateCoupleEmojis()` calls `PartnershipRepository.updateCoupleEmojis` and mutates the in-memory value plus the local cache only inside `handleResult`'s `onSuccess`, so a failed update leaves the previous emoji untouched; `_coupleEmojis` is persisted keyed by the partnership id stored in secure storage, and `clear()` resets it to `'❤️'` (logout and wipe already call it) · **Verification**: `flutter analyze` clean; `flutter test` 481 passed · **Residual**: nothing consumes the value yet — UI is 26.8 / 26.9, splash 26.10, Realtime 26.5, tests 26.12
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/settings/profile_state.dart`.
- **Defect**: `ProfileState` manages the anniversary date but does not expose or update the shared couple emoji.
- **Fix**: Add a `coupleEmojis` property, load it from local storage and partnership data, and provide an update method that uses `PartnershipRepository` and refreshes the local cache after a successful update.
- **Acceptance**: Both the cached and remotely loaded values are reflected in the state, successful changes notify listeners, and failed updates do not overwrite the current value.

### 26.5 Synchronize couple emoji changes through Realtime (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — the partnership `RefetchRealtimeHandler` closure and the paired branch of `_refreshAll()` now end with `ProfileState.refreshCoupleEmojis()`, which re-reads `v_active_partnership` and applies + persists `couple_emojis` without reloading user/partner profiles. When the view has no row it reads `partnership_get_cancellation`: a live cancellation, or a failed read, keeps the cached emoji; it is cleared only when the row is gone and no cancellation exists. `_refreshAll()` clears the partnership cache first so resume/polling refresh observes the current value instead of the static cache · **Verification**: `flutter analyze` clean; `flutter test` 481 passed (mock stub added in `realtime_sync_service_test.dart`) · **Residual**: a partnership deleted while the device is fully offline keeps the stored blob until the next successful sync or logout — it can never be displayed because reads validate the partnership id; direct regression coverage is 26.12
- **Sources**: Current Realtime implementation.
- **Files**: `Flutter/lib/core/realtime/realtime_sync_service.dart`, `Flutter/lib/core/realtime/refetch_realtime_handler.dart`, `Flutter/lib/features/settings/profile_state.dart`, `Flutter/lib/core/local_storage/storage_service.dart`.
- **Defect**: Partnership events refresh `PartnerState` and `AuthState`, but do not refresh the shared emoji in `ProfileState`.
- **Fix**: Extend the existing partnership event flow to refresh only partnership metadata, update `ProfileState`, and persist the received emoji locally. Do not clear the cached emoji when a cancellation is merely requested or is still reversible; clear it only after the partnership is definitively deleted or ended.
- **Acceptance**: An emoji changed on one device appears on the other through Realtime. A reversible cancellation preserves the cached value, while a confirmed partnership deletion clears it.

### 26.6 Make the existing emoji picker reusable (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — `EmojiPickerSheet` is now state-agnostic: it takes `title`, `initialEmoji` (highlighted in the grid), `recentEmojis` and a `bool Function(String)` selection callback, and pops only when the callback returns `true`. Every `MoodState` read/write moved to `MoodScreen._selectMood()`, which keeps the duplicate guard and calls `updateMood()`. The picker no longer fetches recents itself; `MoodScreen` passes `MoodState.recentEmojis`, already loaded by `initMoodScreen()` · **Verification**: `flutter analyze` clean; `flutter test test/emoji_picker_sheet_test.dart test/mood_screen_test.dart` 5 passed; full `flutter test` 471 passed / 16 failed, all 16 pre-existing and tracked as 26.13 · **Residual**: the full suite stays red until 26.13; the file stays under `features/mood/widgets/` (26.7/26.8 import it from there)
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/mood/widgets/emoji_picker_sheet.dart`, `Flutter/lib/features/mood/screens/mood_screen.dart`.
- **Defect**: `EmojiPickerSheet` is coupled directly to `MoodState`, so it cannot be reused by other features.
- **Fix**: Refactor the existing picker to accept a selection callback, an optional initial emoji, and a configurable title. Keep mood-specific behavior in the mood screen rather than inside the reusable picker.
- **Acceptance**: The picker can return a selected emoji without directly modifying `MoodState`, and the existing mood selection flow continues to work.

### 26.7 Replace the Drive reaction picker with the reusable emoji picker (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — `DriveItemScreen._showReactionPicker()` now opens the shared `EmojiPickerSheet` (title `drive_reactTooltip`, the previous eight reaction emojis passed as `recentEmojis` so they stay first, any single emoji accepted) and hands the pick to `DriveState.addReaction`; the custom `VPSheet`/`InkWell` grid is gone · **Verification**: `flutter analyze` clean; `flutter test test/drive_item_screen_test.dart` 2 passed (the new test taps the reaction action, picks 🔥 and asserts both the repository call and the item reaction); full `flutter test` 472 passed / 16 failed, all 16 pre-existing (26.13) · **Residual**: reactions are no longer limited to the eight hardcoded emojis — intended by the reuse; the old per-emoji `Semantics(label: drive_reactTooltip)` is replaced by the emoji text as the label
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/screens/drive_item_screen.dart`.
- **Defect**: Drive reactions use a separate bottom sheet with a hardcoded list of eight emojis.
- **Fix**: Replace the custom reaction bottom sheet with the reusable emoji picker from 26.6. Pass the selected emoji to the existing Drive reaction flow.
- **Acceptance**: Drive reactions use the shared picker and continue to save and display reactions correctly.

### 26.8 Add the couple emoji setting to ProfileScreen (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — added a `VPSettingTile` ("Emoji della coppia") under `CONNECTION` after the anniversary tile: it shows the current `ProfileState.coupleEmojis` in the trailing slot and opens the shared `EmojiPickerSheet` (title = the setting name, `initialEmoji` = the current value); picking a different emoji calls `ProfileState.updateCoupleEmojis`, picking the same one closes silently. The `Selector` now carries `coupleEmojis` as a sixth field. New IT/EN keys `profile_coupleEmojiTitle` / `profile_coupleEmojiSubtitle` and regenerated l10n · **Verification**: `flutter analyze` clean; `flutter gen-l10n`; `flutter test test/profile_screen_test.dart` 11 passed (new test taps the tile, picks 😀 and asserts `updateCoupleEmojis`); full `flutter test` 473 passed / 16 failed, all 16 pre-existing (26.13) · **Residual**: the tile is always shown (same convention as the anniversary tile), so without an accepted partnership the update surfaces the repository error; rendering the emoji between the avatars is 26.9
- **Sources**: Agreed feature requirements.
- **Files**: `Flutter/lib/features/settings/screens/profile_screen.dart`, `Flutter/lib/core/localization/intl_*.arb`.
- **Defect**: Partners have no interface for changing their shared emoji.
- **Fix**: Add an `Emoji della coppia` setting under the existing `Connessione` section. Open the reusable picker and save the selected emoji through `ProfileState`. Add the required translations.
- **Acceptance**: Both partners can open the setting, select an emoji, and update the same partnership value.

### 26.9 Display the shared emoji between the avatars (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — `HomepageScreen._buildProfileSection()` now selects `ProfileState.coupleEmojis` as a fourth selector field and passes it to `_GlassLinkNode`, which renders the emoji inside its 40×40 glass circle instead of `Icons.link_rounded`; `ProfileScreen`'s 48×48 gradient node renders the emoji (already selected as `$6` in 26.8) instead of the fixed heart. Both screens read through `Selector<ProfileState>`, so a state/Realtime change repaints them · **Verification**: `flutter analyze` clean; `flutter test test/profile_screen_test.dart test/main_shell_partner_redirect_test.dart` 16 passed (new assertions: the homepage node shows 💜 and the profile header node + setting tile both show 💜); full `flutter test` 491 passed · **Residual**: unpaired users now see the default ❤️ on the homepage where the static link icon used to be
- **Sources**: Agreed feature requirements.
- **Files**: `Flutter/lib/features/home/screens/homepage_screen.dart`, `Flutter/lib/features/settings/screens/profile_screen.dart`.
- **Defect**: The HomeScreen uses a fixed link icon between the avatars, while ProfileScreen uses a fixed heart icon.
- **Fix**: Replace both static connectors with the current `coupleEmojis` value from `ProfileState`. Keep the existing layout and styling around the avatars.
- **Acceptance**: Both screens display the same shared emoji and update automatically when `ProfileState` changes.

### 26.10 Display the cached couple emoji on the splash screen (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — `SplashScreen` now holds `_coupleEmojis` (default `❤️`) and renders it in the 80 px hero instead of the hardcoded `💖`; `initState` fires `_loadCoupleEmojis()` alongside `_checkAuth()`. It reads the active `partnershipId` from secure storage, then `StorageService.getCoupleEmojis(partnershipId)` from the partnership-scoped prefs cache, and repaints only when a matching value exists. No Supabase call, no `await` on the auth/routing path · **Verification**: `flutter analyze` clean; new `flutter test test/splash_screen_test.dart` 2 passed (cached 💜 shown; `❤️` fallback with no cache); full `flutter test` 493 passed · **Residual**: the splash shows the last cached value, so a partner's change is only visible after `ProfileState` refreshes the cache (splash never waits for the network, as required)
- **Sources**: Agreed feature requirements.
- **Sources**: Agreed feature requirements.
- **Files**: `Flutter/lib/features/auth/screens/splash_screen.dart`, `Flutter/lib/core/local_storage/storage_service.dart`.
- **Defect**: The splash screen always displays a hardcoded heart.
- **Fix**: Load the cached emoji locally and display it instead of the hardcoded value. Use `❤️` when no matching cached value exists. Do not wait for Supabase or delay authentication routing to retrieve the emoji.
- **Acceptance**: The splash screen displays the last cached emoji immediately, works offline, and falls back to `❤️` when no valid cache exists.

### 26.11 Update documentation for the shared couple emoji (🟢 LOW)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — documented the whole feature as current behavior: `docs/features/partnership/doc.md` gains the `couple_emojis` column/view output, a §10 "Shared Couple Emoji" (ownership, picker edit, realtime sync, cache/splash) and the `ProfileState.refreshCoupleEmojis()` step in the realtime pipeline + matrix row; `docs/features/profile-settings/doc.md` gains the realtime propagation bullet and status row; `docs/app/storage-and-caching/doc.md` documents `_keyCoupleEmojis` (inline partnership-id check, logout/wipe/invalidation lifecycle); `docs/app/state-management/doc.md` corrects the stale "ProfileState not wired into RealtimeSyncService" claim and describes the couple-emoji ownership; `docs/app/architecture/doc.md` and `docs/app/realtime/doc.md` include the couple-emoji refresh in startup/`_refreshAll`; mood/shared-drive docs already described the reusable picker from 26.6/26.7 · **Verification**: docs-only — re-read every claim against `supabase/schemas/public/tables/partnerships.sql`, `views/v_active_partnership.sql`, `partnership_repository.dart:157`, `profile_state.dart:185-231`, `realtime_sync_service.dart:47,259`, `splash_screen.dart:25-33`, `storage_service.dart:251-280`; grep for `couple_emojis|coupleEmojis|refreshCoupleEmojis` across `docs/` returns 29 references in 10 docs; grep for stale claims (`fixed heart`, `separate Drive picker`, `not wired into RealtimeSyncService`, `except ProfileState`) returns 0 matches · **Residual**: line-number references in older state-management prose were not swept beyond the couple-emoji paragraphs
- **Sources**: Updated implementation from Phase 26.
- **Sources**: Updated implementation from Phase 26.
- **Files**: `docs/features/partnership/doc.md`, `docs/features/profile-settings/doc.md`, `docs/features/mood/doc.md`, `docs/features/shared-drive/doc.md`, `docs/app/architecture/doc.md`.
- **Defect**: Existing documentation does not describe the shared emoji, its editing flow, local cache, or reuse of the emoji picker.
- **Fix**: Update the relevant feature and architecture documentation to describe the database field, state ownership, picker reuse, Realtime synchronization, splash behavior, and cache lifecycle.
- **Acceptance**: Documentation matches the implemented behavior and does not describe the old fixed icons or separate Drive picker.

### 26.12 Add regression tests for the shared couple emoji flow (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — added `Flutter/test/couple_emoji_test.dart` (model parsing incl. `❤️` default; `PartnershipRepository.updateCoupleEmojis` writes `couple_emojis` on the active partnership and fails without writing when none; cache reads only the matching partnership id, survives `clearPartner()` for a reversible cancellation, and is removed by `clearAll()` on logout), extended `profile_state_test.dart` (cache restore for the active partnership, old-partnership cache ignored, update success/rollback, realtime apply, cancellation keeps, gone pair clears, `clear()` resets) and `realtime_sync_service_test.dart` (a `partnerships` UPDATE calls `ProfileState.refreshCoupleEmojis` once). Picker selection and splash fallback were already covered by `profile_screen_test.dart` / `emoji_picker_sheet_test.dart` / `splash_screen_test.dart` · **Verification**: `flutter analyze` clean; focused `flutter test test/couple_emoji_test.dart test/profile_state_test.dart test/realtime_sync_service_test.dart` 51 passed (16 new); full `flutter test` 509 passed · **Residual**: no true two-device end-to-end test exists; the repository test drives the real `v_active_partnership.select().maybeSingle()` chain against a mocked Supabase client
- **Sources**: Phase 26 implementation.
- **Files**: `Flutter/test/`.
- **Defect**: The new shared emoji flow has no regression coverage across its persistence and UI lifecycle.
- **Fix**: Add focused tests covering model parsing, repository updates, local cache scoping, ProfileState updates, Realtime synchronization, picker selection, and splash fallback.
- **Acceptance**: Tests verify that both partners receive the same emoji, cached values survive app restarts, reversible cancellation does not clear the value, confirmed partnership deletion and logout clear it, and a new partnership falls back to `❤️`.

## Phase 27 — Adjust drive bugs and non-correct behavior

### 27.1 Add video selection to the Drive picker (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — `MediaPickerService.showPickerSheet()` now offers a "Video" tile inside the existing `!imagesOnly` block, calling `ImagePicker.pickVideo(source: ImageSource.gallery)` and wrapping the result in `XFile(video.path, mimeType: _mimeFromName(video.name))`; `_mimeFromName` gained the video extensions so `DriveState.addFileItemR2` classifies the pick as `MediaType.video` instead of falling back to `image/jpeg` (the platform returns `XFile(path)` with no MIME). New `drive_fromVideo` key in EN/IT + regenerated l10n; the profile avatar's `imagesOnly: true` sheet still shows only camera/gallery · **Verification**: `flutter analyze` clean; `flutter test test/media_picker_service_test.dart` 2 passed (default sheet shows Take Photo / From Gallery / Video / Audio / Document (PDF); `imagesOnly` hides Video, Audio and Document); full `flutter test` 510 passed · **Residual**: `pickVideo` can return `.m4v`/`.webm`/`.mkv`/`.3gp`, which now carry their true MIME and are rejected by `MediaService`'s existing `video` allow-list (mp4/quicktime/avi) with the standard invalid-MIME error; `DriveScreen._uploadFile`'s null-MIME `image/jpeg` fallback remains tracked as 27.2; the platform picker itself is not exercised by a test (`_picker` is static)
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/shared/utils/ui/media_picker_service.dart`, `Flutter/lib/features/drive/screens/drive_screen.dart`, `Flutter/lib/core/localization/intl_it.arb`, `Flutter/lib/core/localization/intl_en.arb`, `Flutter/test/media_picker_service_test.dart`.
- **Defect**: Users cannot select existing videos from the Drive picker despite the application already supporting video uploads and playback.
- **Fix**: Add a video selection option using `ImagePicker.pickVideo()` with `ImageSource.gallery`. Preserve the existing image, audio and PDF options and keep `imagesOnly: true` restricted to images for profile-picture selection. Add the corresponding Italian and English translations.
- **Acceptance**: Videos can be selected from the Drive picker and passed to the existing upload flow. All existing picker options continue working, and the profile-picture picker remains image-only.

### 27.2 Resolve missing MIME types correctly (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-30, on `dev`)** — removed the unconditional `image/jpeg` fallback from `DriveScreen._uploadFile()`. `MediaService.inferMimeFromPath()` is now the single nullable extension→MIME map (images, video, audio, PDF), used by both `MediaService._inferMime()` (which keeps `application/octet-stream` only for the generic file type) and `MediaPickerService` when the platform returns no MIME. Unknown extensions arrive at `DriveScreen` with a null MIME and are rejected with the new `drive_unsupportedFile` message instead of being uploaded as images · **Verification**: `flutter gen-l10n`; `flutter analyze` clean; `flutter test test/media_mime_test.dart test/media_picker_service_test.dart` 4 passed; full `flutter test` 512 passed; grep `image/jpeg` 0 fallback call sites in `drive_screen.dart` · **Residual**: the platform picker itself is still not exercised by a test (`_picker` is static); formats outside the upload allow-list (`.m4v`, `.webm`, `.mkv`, `.3gp`, `.aac`, `.flac`, HEIC) are now rejected client-side before upload; `MediaType.file` still accepts `application/octet-stream` from other callers that pass it explicitly
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/drive/screens/drive_screen.dart`, `Flutter/lib/features/drive/drive_state.dart`, `Flutter/lib/shared/utils/ui/media_picker_service.dart`, `Flutter/lib/core/media/media_service.dart`, relevant media upload tests.
- **Defect**: Files without MIME metadata can be incorrectly classified as images, causing videos and other supported formats to enter the wrong upload path.
- **Fix**: Remove the unconditional `image/jpeg` fallback. Resolve missing MIME types from the actual file extension using a shared mapping, preserving the existing supported image, video, audio and PDF formats. Reject unsupported or unrecognized formats instead of silently treating them as images.
- **Acceptance**: Missing MIME metadata is resolved correctly for supported formats. Videos reach `MediaType.video`, and unknown formats never default to `image/jpeg`.

### 27.3 Align video upload metadata with LightCompressor output (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `MediaService.uploadMedia()` derives the MIME type and upload filename from the original file before compression, while `CompressionService.compressVideo()` can return a generated `.mp4` file.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/core/media/media_service.dart`, `Flutter/lib/core/media/compression_service.dart`, relevant media upload tests.
- **Defect**: When LightCompressor produces an MP4 from an input with another extension, the uploaded content can have a different format from the MIME type and extension used for its R2 object.
- **Fix**: Determine the effective MIME type and upload filename extension from the actual file returned by compression. Keep the original filename separately in metadata. When compression falls back to the original file, preserve its actual format and extension.
- **Acceptance**: The uploaded file's actual format, R2 object extension and `Content-Type` always agree, both when compression succeeds and when it falls back to the original file. Original filename metadata remains preserved.

-- Raw
CORREZIONI DOPO FULL TEST MANUALE:

-- arriva la mail dell'invito, ma se nella mail clicco sul sito justus.serverfede.eu non mi da nulla, infatti da come come errore " CANNOT GET /" non mostrando nulla. servirebbe una pagina statica con delle info (a cui in seguito inseriremo privacy, policy e altre cose)

-- batch presigned URL generation: Replace the two /media/upload-url requests with one /media/upload-urls request that generates URLs for both the original photo and thumbnail.

-- improve upload logging: Add distinct logs for compression, original photo upload, thumbnail upload, metadata registration and notification. Include duration, file size and upload ID.

-- optimize RealtimeSync: Avoid refreshing all application states after every reconnection. Refresh only what is necessary and prevent redundant subscriptions or refreshes.

-- decouple notifications: Move partner notification dispatch into the backend's media completion flow, using reliable background processing.

-- in drive screen posso solo selezionare foto o video o like, no audio o pdf.

-- posso reagire alle foto solo con un set di 8 emoji predefinite, io vorrei lo stesso emoji picker personalizzabile del mood, possiamo riutilizzare lo stesso.

-- non c'è la possibilità di scaricare gli item dal drive

-- gli oggetti all'interno di cloudflare vengono divisi per userid, non per partnershipId, quindi ogni utente ha il proprio spazio privato, questo non serve, lo spazio deve essere di copia, così tutto è più ordinato.

-- quando provo ad aprire un pdf/audio dall'app non vedo nulla, la sola scritta "file"

-- un file audio viene catalogato come pdf e la miniatura corretta

-- non c'è nessun resize image prima del caricamento, questo deve essere implementato soppratutto per le foto profilo.

## Phase 28 — Realtime Synchronization

**### 28.1 Enable limited Realtime synchronization for unpaired users (🟡 MEDIUM)**
- [x] **Status: ✅ FIXED (2026-11-27, on `dev`)** — Added `RealtimeSyncMode` (`unauthenticated`, `unpaired`, `paired`) in `realtime_sync_session.dart:6-27`, switched `RealtimeSyncConnection` to `bindingsForMode` in `realtime_connection.dart:14-262`, updated `RealtimeSyncService.configure()`, `_partnershipHandler`, and `_refreshAll()` in `realtime_sync_service.dart:37-232` so unpaired users subscribe exclusively to `public.partnerships` and refresh invitations + partnership/cancellation state without fetching couple-specific data, and added `_invitationsGeneration` in `auth_state.dart:72,661-689,897` so overlapping `fetchInvitations()` responses cannot overwrite newer lists. · **Verification**: `flutter analyze` clean; `flutter test test/realtime_sync_service_test.dart test/partner_state_test.dart test/partner_screen_test.dart` 38/38 passed. · **Residual**: Full mode transitions and connection lifecycle hardening remain tracked in 28.2.
- **Sources**: `Flutter/lib/core/realtime/realtime_sync_service.dart:34-45,67-90,151-204`, `Flutter/lib/core/realtime/realtime_sync_scope.dart:57-69`, `Flutter/lib/core/realtime/realtime_sync_session.dart:84-130`, `Flutter/lib/core/realtime/realtime_connection.dart:107-184,194-245`, `Flutter/lib/features/auth/auth_state.dart:583-617`, `Flutter/lib/features/partnership/partner_state.dart:25-45`, `Flutter/lib/features/partnership/screens/partner_screen.dart:25-35,78-96,255-300`, `supabase/schemas/_cluster/publications.sql:15-17`, `supabase/schemas/public/tables/partnerships.sql:34-50`.
- **Files**: `Flutter/lib/core/realtime/realtime_sync_service.dart`, `Flutter/lib/core/realtime/realtime_connection.dart`, `Flutter/lib/core/realtime/realtime_sync_scope.dart`, `Flutter/lib/core/realtime/realtime_sync_session.dart`, `Flutter/lib/core/realtime/realtime_table_binding.dart`, `Flutter/lib/core/realtime/realtime_handler.dart`, `Flutter/lib/core/realtime/refetch_realtime_handler.dart`, `Flutter/lib/features/auth/auth_state.dart`, `Flutter/lib/features/partnership/partner_state.dart`, `Flutter/lib/features/partnership/partnership_repository.dart`, `Flutter/lib/features/partnership/screens/partner_screen.dart`, `Flutter/test/realtime_sync_service_test.dart`, `Flutter/test/partner_screen_test.dart`, `Flutter/test/partner_state_test.dart`, `supabase/schemas/_cluster/publications.sql`, `supabase/schemas/public/tables/partnerships.sql`, `docs/app/realtime/doc.md`, `docs/features/partnership/doc.md`.
- **Defect**:
  - `RealtimeSyncService.configure()` unsubscribes and defers subscription whenever `partnershipId` is null. This leaves authenticated unpaired users without Realtime synchronization.
  - The existing partnership handler only refreshes `PartnerState` and partnership identity in `AuthState`. It never calls `AuthState.fetchInvitations()`, so `sentInvitations` and `receivedInvitations` remain unchanged after remote requests.
  - `PartnerScreen` renders its invitation lists directly from those collections, requiring a manual refresh to display incoming, accepted or rejected requests.
- **Fix**: Implement the limited Realtime configuration within the existing architecture, without introducing another `RealtimeSyncService`, `RealtimeSyncConnection`, independent channel or subscription manager.
  - Introduce explicit subscription modes:
    - `UNAUTHENTICATED`: no active channel when `userId == null`.
    - `UNPAIRED`: authenticated user without an active partnership; subscribe exclusively to `public.partnerships`.
    - `PAIRED`: authenticated user with an active partnership; preserve the existing nine-table configuration.
  - Make the existing `RealtimeTableBinding` configuration selectable by mode. Reuse the current `RefetchRealtimeHandler`, `RealtimeHandler`, session filtering, deduplication and debounce infrastructure.
  - In `UNPAIRED` mode, relevant partnership INSERT, UPDATE and DELETE events must trigger a debounced refresh of:
    - `AuthState.fetchInvitations()` for sent and received requests.
    - `PartnerState.refreshFromRealtime()` for partnership and cancellation state.
    - `AuthState.refreshPartnershipFromRealtime()` for partnership identity reconciliation.
  - Ensure `AuthState.fetchInvitations()` safely handles overlapping requests. Realtime refreshes must not allow older responses to overwrite newer invitation lists after a request has been sent, accepted, rejected or withdrawn.
  - Preserve the existing `isRelevantPartnership()` filtering for INSERT and UPDATE events. Handle DELETE payloads containing only the primary key, including when `partnershipId` is null. Since such payloads cannot identify the original members, use them only to trigger a scoped refresh; never expose or infer deleted row contents.
  - Keep the existing authenticated Supabase client, JWT and RLS policies. The limited configuration restricts subscribed tables and client-side processing; it does not introduce a new privilege level.
  - Do not add unnecessary database permissions or publication entries. `public.partnerships` is already included in `supabase_realtime` and has an existing member-scoped SELECT policy.
  - Preserve the current paired-mode bindings and handlers. The full mode transition and connection lifecycle hardening are handled in 28.2.
- **Acceptance**:
  - An unauthenticated user never establishes a Realtime channel.
  - An authenticated unpaired user maintains exactly one active channel with only the `public.partnerships` binding.
  - A paired user continues using the existing nine-table configuration.
  - Sending a request automatically updates the sender's pending sent list and the recipient's pending received list.
  - Rejecting or withdrawing a request automatically removes it from the affected pending lists.
  - Repeated or simultaneous partnership events are deduplicated and coalesced without causing duplicate or stale invitation entries.
  - PK-only DELETE events trigger the necessary scoped refresh without requiring a locally known partnership ID.
  - Realtime refreshes do not fetch couple-specific data in `UNPAIRED` mode.
  - Manual pull-to-refresh continues working and no longer becomes necessary for ordinary invitation updates.
  - Existing paired-mode Realtime and invitation-flow tests continue passing.

**### 28.2 Handle automatic transitions between Unpaired and Paired Realtime modes (🟡 MEDIUM)**
- [x] **Status: ✅ FIXED (2026-11-27, on `dev`)** — Added `configGeneration` and serialized subscribe via `_resubscribePending`/`_pendingRefreshAfterSubscribe` in `realtime_connection.dart:34-36,224-350`; updated `configure()` in `realtime_sync_service.dart:176-232` to unsubscribe stale channel on mode/partnershipId change, call `ProfileState.clearPartnerProfile()` on transition to unpaired, and `ProfileState.loadProfile(force: true)` on new partner; tightened `syncPartnership()` and `_applyPartnership()` to gate `PAIRED` on `status == 'accepted' && partnershipId > 0 && partner != null`; added `clearPartnerProfile()` to `profile_state.dart:184-191`; updated `RealtimeSyncScope` to pass only confirmed accepted `partnershipId`; cleared partner profile storage on `clearPartner()`. · **Verification**: `flutter analyze` clean; `flutter test test/realtime_sync_service_test.dart test/partner_state_test.dart test/partner_screen_test.dart` 42/42 passed. · **Residual**: Regression test suite and final doc pass handled in 28.3.
- **Sources**: `Flutter/lib/core/realtime/realtime_sync_scope.dart`, `Flutter/lib/core/realtime/realtime_sync_service.dart`, `Flutter/lib/core/realtime/realtime_connection.dart`, `Flutter/lib/features/auth/auth_state.dart`, `Flutter/lib/features/partnership/partner_state.dart`, `Flutter/lib/features/partnership/partnership_repository.dart`.
- **Files**: `Flutter/lib/core/realtime/realtime_sync_scope.dart`, `Flutter/lib/core/realtime/realtime_sync_service.dart`, `Flutter/lib/core/realtime/realtime_connection.dart`, `Flutter/lib/core/realtime/realtime_sync_session.dart`, `Flutter/lib/features/auth/auth_state.dart`, `Flutter/lib/features/partnership/partner_state.dart`, `Flutter/lib/features/partnership/partnership_repository.dart`, `Flutter/lib/features/settings/profile_state.dart`, `Flutter/test/realtime_sync_service_test.dart`, `Flutter/test/partner_state_test.dart`.
- **Defect**:
  - The current configuration does not dynamically switch between limited and full Realtime synchronization.
  - Temporary or incomplete partnership state can cause incorrect configuration decisions.
  - Configuration changes during an active subscription may be ignored, leaving an obsolete channel active.
- **Fix**:
  - Automatically switch the existing Realtime service between `UNPAIRED` and `PAIRED` after verifying the partnership through the authoritative active-partnership query.
  - Activate `PAIRED` only when an accepted partnership with a valid `partnershipId` is confirmed. Never rely solely on `partnerId` or cached IDs.
  - Return to `UNPAIRED` when the server confirms that no active partnership exists.
  - Ensure acceptance, removal and cancellation transitions trigger the appropriate configuration change.
  - Serialize subscription changes so the latest requested configuration always wins, without creating overlapping channels or ignoring changes during an ongoing subscription.
  - Make reconnects, lifecycle resume and polling fallback preserve the current mode.
  - Refresh or clear `ProfileState.partnerProfile` when the active partner changes or is removed.
  - Ignore obsolete callbacks and refresh operations from previous configurations.
- **Acceptance**:
  - Accepting a partnership automatically activates the full nine-table configuration on both devices.
  - Removing or cancelling an active partnership restores the limited `partnerships`-only configuration.
  - Incomplete or stale partnership data never activates `PAIRED`.
  - Only one Realtime channel remains active during and after transitions.
  - Reconnect and lifecycle recovery preserve the correct configuration.
  - Existing partnership and cancellation behavior remains functional.

**### 28.3 Add regression tests and update Realtime documentation (🟡 MEDIUM)**
- [ ] **Status: 🔴 OPEN** — Depends on 28.1 and 28.2. The new Realtime modes and their transitions need focused regression coverage and updated documentation.
- **Sources**: `Flutter/test/realtime_sync_service_test.dart`, `Flutter/test/partner_screen_test.dart`, `Flutter/test/partner_state_test.dart`, `docs/app/realtime/doc.md`, `docs/app/architecture/doc.md`, `docs/app/state-management/doc.md`, `docs/features/partnership/doc.md`.
- **Files**: `Flutter/test/realtime_sync_service_test.dart`, `Flutter/test/partner_screen_test.dart`, `Flutter/test/partner_state_test.dart`, `Flutter/test/partnership_scope_test.dart`, `Flutter/test/partnership_cancellation_test.dart`, `docs/app/realtime/doc.md`, `docs/app/architecture/doc.md`, `docs/app/state-management/doc.md`, `docs/features/partnership/doc.md`.
- **Defect**:
  - Existing tests do not cover the complete `UNAUTHENTICATED`, `UNPAIRED` and `PAIRED` subscription behavior or their transitions.
  - Realtime documentation describes only the previous paired-mode configuration and must reflect the new architecture.
- **Fix**:
  - Add focused regression tests covering:
    - Correct bindings for all three subscription modes.
    - Automatic invitation-list updates on both devices after sending, accepting, rejecting or withdrawing a request.
    - Automatic transitions between `UNPAIRED` and `PAIRED` after partnership acceptance or removal.
    - Correct behavior during reconnect, lifecycle resume and logout.
    - Prevention of duplicate channels and stale state after mode changes.
  - Update the four documentation files to describe the subscription modes, their bindings, transition conditions and mode-aware refresh behavior.
  - Remove outdated statements claiming that authenticated users without an active partnership have no Realtime subscription.
  - Run the relevant Flutter tests and fix any regressions introduced by the implementation.
- **Acceptance**:
  - Focused tests cover the three modes and their main transitions.
  - Invitation updates work automatically on both devices.
  - Existing paired-mode synchronization and partnership cancellation tests continue passing.
  - Documentation matches the implemented behavior.
  - Relevant Flutter tests pass.

**### 28.4 Prevent redundant Realtime configuration calls (🟢 LOW)**
- [ ] **Status: 🔴 OPEN** — `RealtimeSyncScope` schedules `configure()` after every `AuthState` or `PartnerState` notification, even when the effective identity parameters remain unchanged.
- **Sources**: `Flutter/lib/core/realtime/realtime_sync_scope.dart:58-81`, `Flutter/lib/core/realtime/realtime_sync_service.dart:143-160`, `Flutter/lib/core/realtime/realtime_connection.dart:68-76`.
- **Files**: `Flutter/lib/core/realtime/realtime_sync_scope.dart`, `Flutter/lib/core/realtime/realtime_sync_service.dart`, `Flutter/lib/core/realtime/realtime_connection.dart`, `Flutter/test/realtime_sync_service_test.dart`.
- **Defect**:
  - `Consumer2<AuthState, PartnerState>` schedules `configure()` after every notification, including unrelated state updates.
  - Although `configure()` correctly avoids recreating the channel when IDs are unchanged, it resets reconnect and failure counters before returning.
  - Repeated calls therefore cannot directly cause unnecessary subscriptions, but can interfere with exponential backoff and polling-fallback activation.
- **Fix**:
  - Prevent `RealtimeSyncScope` from scheduling `configure()` when `userId`, `partnerId` and `partnershipId` have not changed.
  - Move `resetRetryCounters()` after the identity-change check so retry state is reset only after a genuine configuration change.
  - Keep `configure()` idempotent as a safeguard, without modifying connection or session state on unchanged parameters.
- **Acceptance**:
  - Unrelated `AuthState` and `PartnerState` notifications do not trigger redundant configuration calls.
  - Repeated calls with identical IDs do not reset retry counters, recreate channels, unsubscribe or schedule reconnections.
  - Genuine identity changes still trigger the required Realtime reconfiguration.
  - Existing retry, polling-fallback and Realtime synchronization behavior remains unchanged.

### 28.5 Fix realtime propagation of anniversary date and partner name (🟡 MEDIUM)
- [ ] **Status: ⚠️ PARTIAL (2026-11-30, on `dev`)** — unified the `partnerships` refresh: `ProfileState.refreshFromRealtime()` replaces the bespoke `refreshCoupleEmojis()` and applies both `anniversary_date` and `couple_emojis` from one `getPartnership()` read (cancellation-aware, generation-guarded, emoji cache updated), and `RealtimeSyncService` calls it like every other state (partnership handler + inside `_refreshAll()`'s `Future.wait`). A partner's anniversary/emoji change now reaches `ProfileState` on the other device. **Remaining**: the homepage still reads `AuthState.partnerDisplayName` through `context.read<AuthState>()` inside `Selector<ProfileState, …>`, so a realtime display-name change does not rebuild it, and no homepage widget test covers the rebuild · **Verification**: `flutter analyze` clean; `flutter test test/profile_state_test.dart test/realtime_sync_service_test.dart` 51 passed (the three refresh tests now assert the anniversary too); full `flutter test` 509 passed; grep `refreshCoupleEmojis` 0 matches in `lib`/`test`/`docs`
- **Sources**:
  - `RealtimeSyncService` partnership and user-profile handlers.
  - `ProfileState.loadProfile()` and `_anniversaryDate`.
  - `HomepageScreen._buildProfileSection()` and `ProfileScreen.build()`.
- **Files**:
  - `Flutter/lib/features/home/screens/homepage_screen.dart`
  - Add a focused homepage realtime widget test under `Flutter/test/`.
- **Defect**: The homepage does not subscribe to `AuthState` changes, leaving the partner's displayed name stale even when the realtime handler successfully updates it.
- **Fix**:
  - Make the homepage observe `AuthState.partnerDisplayName`, including it in the selector or using an equivalent reactive provider subscription.
  - Preserve the existing realtime flow for profile images and display names.
- **Acceptance**:
  - Changing the display name updates the partner's name on the homepage and profile screen in realtime.
  - Tests verify homepage rebuild after an `AuthState` name change, without requiring an unrelated `ProfileState` mutation.

### 28.6 Keep Realtime connected while a partnership cancellation is pending (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code:
  - `v_active_partnership` returns only `accepted` rows. When a cancellation is requested, `getPartnership()` therefore returns no active partner.
  - `AuthState.syncPartnership()` clears `_partnerId`, `_partnershipId` and `_partnerDisplayName` when no accepted partner is returned.
  - `PartnerState` retains the cancelled partnership's `partnershipId` and `partnerId` inside `PartnershipCancellation`.
  - `RealtimeSyncScope` resolves the Realtime identity only from `AuthState` and `PartnerState.partnershipInfo`, ignoring `PartnerState.cancellation`. It consequently calls `configure()` with a null partnership ID, causing `RealtimeSyncService` to unsubscribe.
  - The partner's subsequent `partnership_cancel_revert` changes the database row back to `accepted`, but the requester is no longer subscribed and cannot receive the UPDATE. The reported recovery after restarting the app is consistent with this behavior.
  - Existing tests cover cancellation and deletion separately, but not the complete decline-and-restore flow across Realtime.
- **Sources**:
  - `v_active_partnership` filters for `status = 'accepted'`.
  - `AuthState.syncPartnership()` clears the active partnership identity.
  - `RealtimeSyncScope` resolves the subscription identity.
  - `RealtimeSyncService.configure()` unsubscribes when the partnership ID is null.
  - `partnership_cancel_revert.sql` restores the row to `accepted`.
- **Files**:
  - `Flutter/lib/core/realtime/realtime_sync_scope.dart`
  - `Flutter/lib/core/realtime/realtime_sync_service.dart`
  - `Flutter/lib/features/auth/auth_state.dart`
  - `Flutter/lib/features/partnership/partner_state.dart`
  - `Flutter/lib/features/partnership/partnership_models.dart`
  - `supabase/schemas/public/views/v_active_partnership.sql`
  - `supabase/schemas/public/functions/partnership_cancel_revert.sql`
  - `Flutter/test/partner_state_test.dart`
  - `Flutter/test/realtime_sync_service_test.dart`
- **Defect**: Realtime loses the partnership subscription while a cancellation is pending, precisely when it is still needed to receive the partner's decision.
- **Fix**: Keep the Realtime subscription bound to the pending cancellation by falling back to `PartnerState.cancellation.partnershipId` and `partnerId` when no active partnership is available. Restore the normal active-partnership identity after a decline, while preserving the existing deletion flow when cancellation is accepted.
- **Acceptance**:
  - When either user requests cancellation, both devices remain subscribed to the cancelled partnership.
  - When the other user declines, the requester receives the UPDATE, restores `AuthState` and `PartnerState`, and returns to the normal app state without restarting the app.
  - When cancellation is accepted, the DELETE event is still received and both users correctly transition to the no-partnership state.
  - Tests cover the full request → decline → realtime restoration flow and the request → accept → deletion flow.

### 28.7 Prevent unnecessary Realtime reconnections when opening system pickers (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code and user-provided logs: `RealtimeSyncConnection.didChangeAppLifecycleState()` schedules a reconnect on every `resumed` event, including transitions from `inactive` where the existing Realtime channel was never disconnected. `flush()` then requests a full refresh after subscription.
- **Sources**: Current-code review; user-provided Android lifecycle and Realtime logs.
- **Files**: `Flutter/lib/core/realtime/realtime_connection.dart`, `Flutter/test/realtime_sync_service_test.dart`.
- **Defect**: Opening or closing Android system pickers (photo, video, audio and PDF) triggers `inactive → resumed`. The app unnecessarily removes and recreates its Realtime channel, then executes `_refreshAll()`, refetching multiple feature states despite no actual background suspension or connection loss.
- **Fix**: Track whether the app actually entered a background lifecycle state. Only schedule the resume reconnection when returning from `paused`, `hidden` or another state that caused the channel to disconnect. An `inactive → resumed` transition must preserve the existing channel without reconnecting or refreshing. Preserve the existing reconnection and refresh behavior after genuine background suspension and actual Realtime errors.
- **Acceptance**: Opening and closing system pickers does not recreate the Realtime channel or trigger `_refreshAll()`. Returning from `paused` or `hidden` reconnects and performs exactly one refresh. Genuine channel errors continue using the existing retry mechanism. Add lifecycle regression tests covering both transitions.

## Phase 29 — Partnership & Notifications

**### 29.1 Show a partner-specific message when no partner is linked (🟡 MEDIUM)**
- [x] **Status: ✅ FIXED (2026-11-27, on `dev`)** — added the client-only `LOCAL-PARTNER-001` (`ErrorCodes.localPartnerNotFound` + `error_localPartnerNotFound` in both ARBs), raised by `PartnershipRepository.fetchPartnerProfile()` only when the partnership lookup succeeds without a partner; a failed lookup now forwards its original `GenericError`/`NetworkError` instead of overwriting it with `DB-NOT_FOUND-001` (`Flutter/lib/features/partnership/partnership_repository.dart:68-91`). Chose a `LOCAL-*` code because the backend never emits this condition. · **Verification**: `flutter analyze` clean; `flutter gen-l10n` regenerated both locales; `flutter test test/profile_state_test.dart test/error_and_message_hygiene_test.dart test/rpc_error_codes_test.dart test/logout_state_reset_test.dart` 31 pass. · **Residual**: the message still surfaces as a snackbar on each cold profile load when no partner is linked; `ProfileState` keeps any cached partner on a failed lookup (unchanged behavior, out of scope).
- **Sources**: no doc — current-code review.
- **Files**: `Flutter/lib/features/partnership/partnership_repository.dart:68-88`, `Flutter/lib/features/settings/profile_state.dart:85-108`, `Flutter/lib/features/settings/screens/profile_screen.dart:23-50`, `Flutter/lib/shared/utils/state/base_state.dart:67-86`, `Flutter/lib/core/error_handling/error_handler.dart:163-173`, `Flutter/lib/core/error_handling/error_codes.dart:26-30,106-130`, `Flutter/lib/core/localization/intl_it.arb:315-316`, `Flutter/lib/core/localization/intl_en.arb:285-286`, `Flutter/test/profile_state_test.dart`.
- **Defect**: when the user has no linked partner, `fetchPartnerProfile()` returns a generic database not-found error. `ProfileState.loadProfile()` passes it to `handleResult()`, which displays `Risorsa non trovata` in release mode. Additionally, failed partnership lookups are currently treated as if the partner did not exist.
- **Fix**: introduce a dedicated partner-not-found error code and localized messages (`Partner non trovato` / `Partner not found`). Use it only when the partnership lookup succeeds but contains no partner. Preserve the original error when the lookup itself fails. Keep the existing generic not-found message for unrelated resources.
- **Acceptance**: a successful partnership lookup with no linked partner displays `Partner non trovato` in Italian and `Partner not found` in English. A failed partnership lookup retains its actual error message. Other `DB-NOT_FOUND-001` errors continue displaying `Risorsa non trovata` / `Resource not found`.

**### 29.2 Block account-invite emails to existing JustUS users (🟡 MEDIUM)**
- [x] **Status: ✅ FIXED (2026-11-27, on `dev`)** — `inviteUserController()` now checks for an exact case-insensitive match in `public.users` before dispatch (escaping `ILIKE` wildcards); existing accounts return HTTP 409 `API-VALIDATION-002`, and lookup failures return `DB-READ-001` without sending email (`Backend/features/auth/auth.controller.js:232-255`). The dialog's existing API error handling displays the localized account/code message (`Flutter/lib/core/error_handling/error_codes.dart:132-135`). · **Verification**: `Set-Location Backend; npm test` — 307 tests / 27 suites passed; lint 0 errors (4 existing warnings). `git diff --check` clean. · **Residual**: the existing email + 6-character pairing flow is unchanged; database and Resend outages remain surfaced failures. Changes intentionally remain uncommitted and unpushed per request.
- **Sources**: `docs/features/partnership/doc.md` (Email Policy and account invite flow), `docs/audits/email.md` (account invite flow and implementation matrix) — the account-invite flow is for users without an account; existing users should use the email + 6-character code pairing request.
- **Files**: `Flutter/lib/features/partnership/screens/partner_screen.dart:312-316,523-548`, `Flutter/lib/features/partnership/widgets/partner_invite_email_dialog.dart:6-9,75-91`, `Flutter/lib/features/partnership/widgets/partner_invite_dialog.dart:39-62,79-96` (existing-account invitation), `Flutter/lib/features/auth/auth_state.dart:566-579`, `Flutter/lib/core/network/api_service.dart:520-529`, `Backend/features/auth/auth.controller.js:227-238`, `Backend/core/errors/AppError.js:22-29` (`API-VALIDATION-002`), `Backend/test/auth.routes.test.js:647-701`, `supabase/schemas/public/tables/users.sql:1-10,23-40`, `Flutter/lib/core/error_handling/error_codes.dart:31-44,130-137`, `Flutter/lib/core/localization/intl_it.arb:317`, `Flutter/lib/core/localization/intl_en.arb:287`, `docs/features/partnership/doc.md`, `docs/audits/email.md`.
- **Defect**: `PartnerScreen` offers the account-invitation action whenever the user has no linked partner. The dialog accepts any email address, and `inviteUserController()` immediately calls `sendPartnerInviteEmail()`. Consequently, someone who already has a JustUS account can receive an email telling them to download the app and register again, instead of receiving a normal partnership request.
- **Fix**: before sending the email, check case-insensitively whether the address exists in `public.users`. If it does, reject the request with the existing `API-VALIDATION-002` error (HTTP 409), whose localized message already tells the sender that the email has a JustUS account and asks them to use the 6-character partnership code. Treat database lookup failures as `DB-READ-001` and never send the email when the check fails. Update the documentation to remove the previous decision that redundant invitations are harmless.
- **Acceptance**: an existing account's email is rejected without calling Resend and returns `API-VALIDATION-002`; the Flutter dialog displays the localized message. An email not registered in JustUS still receives exactly one invitation. A database lookup failure prevents sending and returns `DB-READ-001`. The existing email + 6-character code invitation flow continues working.

### 29.3 Fix partnership cancellation button overflow (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-27, on `dev`)** — constrained the localized label with `Flexible` and centered its wrapped text, preserving the existing icon, styling, and tappable confirmation flow (`Flutter/lib/features/settings/screens/profile_screen.dart:533-546`). · **Verification**: `Set-Location Flutter; flutter analyze` — no issues; `Set-Location Flutter; flutter test test/profile_screen_test.dart` — 9 passed, including a 420px viewport regression test; `git diff --check` clean. · **Residual**: testing at 320px exposed a separate overflow in the logout button; tracked as 29.5 and left unchanged.
- **Sources**: User-reported runtime error; current-code review.
- **Files**: `Flutter/lib/features/settings/screens/profile_screen.dart`, `Flutter/test/profile_screen_test.dart`.
- **Defect**: The cancellation button does not constrain or wrap its label, causing the `Row` to overflow horizontally on smaller screens.
- **Fix**: Constrain the label with `Flexible` or `Expanded`, allow it to wrap, and keep the icon and text centered. Preserve the existing button styling and localized label.
- **Acceptance**: The button displays without overflow on narrow and standard screen widths, remains fully visible and tappable, and still opens the confirmation dialog. Add a widget test using a narrow viewport and verify that no layout exception occurs.

### 29.4 Prevent duplicate installation-id requests when changing notification preferences (🟡 MEDIUM)
- [x] **Status**: ✅ FIXED (2026-11-27, on `dev`) — `_registerInstallationId()` now tracks pending FID lookups, and the `onRegistered` handler waits for them and skips a matching ID, so the explicit registration persists it once while independent FID changes still upsert (`Flutter/lib/features/auth/auth_state.dart:289-313`). Existing serialized toggle behavior is preserved. · **Verification**: `Set-Location Flutter; flutter analyze` — no issues; `Set-Location Flutter; flutter test test/notification_preference_sync_test.dart test/login_installation_id_guard_test.dart test/logout_installation_id_revoke_test.dart` — 13 passed, covering exactly one explicit-registration request, independent FID rotation, toggle serialization/latest value, and login/logout registration guards; `git diff --check` clean. · **Residual**: FCM events are simulated in tests; real-device registration is not verified. Changes remain uncommitted and unpushed per request.
- **Sources**: Current-code review; user-reported duplicate API requests.
- **Files**: `Flutter/lib/features/auth/auth_state.dart`, `Flutter/lib/features/auth/installation_id_service.dart`, `Flutter/lib/features/settings/screens/profile_screen.dart`, `Flutter/test/notification_preference_sync_test.dart`, `docs/app/notifications/doc.md`.
- **Defect**: Explicit FID registration and the persistent `onRegistered` listener both persist the same installation ID, causing duplicate backend requests.
- **Fix**: Ensure that an FID obtained during an explicit registration flow is persisted only once. Keep the `onRegistered` listener for independent FID changes, without allowing it to duplicate an update already handled by `_registerInstallationId()`. Preserve the existing serialization of rapid notification-toggle changes and the latest-preference behavior.
- **Acceptance**: A single notification toggle produces exactly one `POST /api/v1/auth/installation-id`. Independent FID changes still trigger registration, rapid consecutive toggles remain serialized, and the final `notifications_enabled` value matches the last switch position. Add regression tests covering both explicit registration events and independent FID changes.

### 29.5 Prevent logout button overflow on narrow ProfileScreen widths (🟡 MEDIUM)
- [x] **Status: ✅ FIXED (2026-11-27, on `dev`)** — constrained the logout label with `Flexible` and centered its wrapped text, preserving the existing button styling and logout confirmation (`Flutter/lib/features/settings/screens/profile_screen.dart:586-599`). · **Verification**: `Set-Location Flutter; flutter analyze` — no issues; `Set-Location Flutter; flutter test test/profile_screen_test.dart` — 10 passed, including the 320px regression test; `git diff --check` clean. · **Residual**: none known; tapping the button still opens the existing logout confirmation.
- **Sources**: Current-code review during verification of item 29.3.
- **Files**: `Flutter/lib/features/settings/screens/profile_screen.dart`, `Flutter/test/profile_screen_test.dart`.
- **Defect**: The logout button combines an icon, fixed spacing, and an unconstrained localized label. On narrow screens, its label exceeds the available width and overflows horizontally.
- **Fix**: Constrain and wrap the logout label while preserving the existing button styling and interaction.
- **Acceptance**: The logout button renders without layout exceptions and remains fully visible and tappable at a 320px viewport. Add a focused widget regression test.

## Phase 30 — Games

### 30.1 Prevent GameScreen empty-state flicker on cold start (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `GameState._noQuestionAvailable` is initialized to `false`, and `clear()` resets it to `false` as well. On a cold start with no cached question, `GameScreen` therefore initially displays `game_allCaughtUp` (`Pronti per una nuova domanda?`). When the background `fetchActiveQuestion()` returns `null`, `_noQuestionAvailable` becomes `true` and the UI switches to `game_noQuestionAvailable` (`Nessuna domanda disponibile`), causing the reported flicker.
- **Sources**: Current-code review.
- **Files**: `Flutter/lib/features/games/game_state.dart`, `Flutter/test/game_state_test.dart`.
- **Defect**: The initial empty state incorrectly assumes the couple has already completed a game, before the first active-question fetch has established the actual state.
- **Fix**: Initialize `_noQuestionAvailable` to `true` and preserve that default when clearing the game state. Set it to `false` when an active question is successfully loaded or created. Keep the existing `game_allCaughtUp` behavior after a question is completed during the current session.
- **Acceptance**: A cold start with no cached question immediately displays `Nessuna domanda disponibile`, without first displaying `Pronti per una nuova domanda?`. A remotely loaded or newly created active question replaces the empty state correctly. Completing a question during the current session still displays `Pronti per una nuova domanda?`. Add regression tests for initial state, `clear()`, and these transitions.

### 30.2 Stop replaying previously answered game questions (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `game_pick_question.sql` prioritizes locale order before checking whether a question was already played. When all questions in the preferred locale have been used, it can select a previously played question even if the fallback locale still has unused questions. When every question is used, it continues selecting old questions instead of returning `NULL`. The existing SQL test explicitly expects this replay behavior in test C.
- **Sources**: Current-code review; `supabase/test/game_pick_question.test.sql`.
- **Files**: `supabase/schemas/public/functions/game_pick_question.sql`, `supabase/test/game_pick_question.test.sql`, `docs/features/game/doc.md`.
- **Defect**: The question-selection function allows the same question to be assigned repeatedly to the same partnership, creating an endless cycle after the available catalogue has been completed.
- **Fix**: Exclude every `question_code` already used by the partnership, regardless of locale. Select only unused questions across the entire locale fallback chain, preferring the requested locale when multiple unused choices exist. Return `NULL` when no unused questions remain. Update the SQL tests and remove the documented replay fallback.
- **Acceptance**: A partnership never receives the same question code twice. Exhausting the preferred locale correctly falls back to unused questions in another supported locale. Once all available question codes have been used, the selection function returns `NULL` without creating another game.

### 30.3 Show an explicit all-questions-completed state (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `GameState` uses a single `_noQuestionAvailable` boolean for different situations. Both `fetchActiveQuestion()` returning no active question and `fetchNewGameQuestion()` returning `NULL` set this flag. `GameScreen` consequently cannot distinguish an empty question catalogue from a partnership that has completed every available question.
- **Sources**: Current-code review; agreed UI behavior.
- **Files**: `Flutter/lib/features/games/game_question_bank_repository.dart`, `Flutter/lib/features/games/game_repository.dart`, `Flutter/lib/features/games/game_state.dart`, `Flutter/lib/features/games/screens/game_screen.dart`, `Flutter/lib/core/localization/intl_it.arb`, `Flutter/lib/core/localization/intl_en.arb`, `Flutter/test/game_state_test.dart`.
- **Defect**: The UI does not represent question exhaustion separately, and can continue offering the `Nuova domanda` action even when the partnership has no unused questions.
- **Fix**: Introduce a distinct `allQuestionsCompleted` state and check question availability when loading the Game screen and after an unsuccessful new-question request. Preserve the existing empty-catalog state separately. When all questions are completed, display `Avete terminato tutte le domande, attendete nuovi aggiornamenti.` and hide the `Nuova domanda` button. Recheck availability on screen refresh so newly added questions become available without requiring an app update. Do not mark the catalogue as exhausted when the availability request fails.
- **Acceptance**: When unused questions remain, the existing `Pronti per una nuova domanda?` state and action remain available. When all questions have been completed, the new message is displayed and no further question can be requested. An actually empty catalogue retains its separate message, and newly added questions restore the normal flow after refreshing.

## Phase 31 — Mood, Bucket List & Drive

**### 31.1 Shorten the Italian Bucket List title (🟢 LOW)**
- [ ] **Status: 🔴 OPEN** — The Italian translation `La nostra lista dei desideri` is too long for the available UI space.
- **Sources**: `Flutter/lib/core/localization/intl_it.arb` (`home_bucketListTitle`, `bucket_title`), `Flutter/lib/features/home/screens/homepage_screen.dart:443`, `Flutter/lib/features/bucket_list/screens/bucket_list_screen.dart` (header).
- **Files**: `Flutter/lib/core/localization/intl_it.arb`, `Flutter/lib/core/localization/generated/app_localizations_it.dart`, `Flutter/lib/core/localization/generated/app_localizations.dart`, `docs/features/bucket-list/doc.md`.
- **Defect**:
  - The Italian title `La nostra lista dei desideri` is unnecessarily long and can compromise the layout in the Home section and Bucket List screen header.
- **Fix**:
  - Replace `La nostra lista dei desideri` with `I nostri sogni` in both `home_bucketListTitle` and `bucket_title`.
  - Regenerate the localization files using the existing localization generation workflow.
  - Keep the English translation and all other locales unchanged.
- **Acceptance**:
  - Both the Home section and Bucket List screen display `I nostri sogni` in Italian.
  - The shorter title fits the existing layouts without overflow.
  - Other languages remain unchanged.

### 31.2 Prevent invalid date labels when adding the first mood (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `MoodState.updateMood()` inserts an optimistic `MoodEntry` with `createdAt: previousTimestamp ?? ''`. When adding the first mood, `previousTimestamp` is `null`, producing an invalid empty timestamp. `EmojiPickerSheet` calls `updateMood()` using `unawaited()` and closes immediately, so this provisional entry can appear before the server returns the actual timestamp. `MoodScreen._buildTimelineItem()` displays `mood_noneSet` whenever the timestamp cannot be parsed.
- **Sources**: User-reported behavior; current-code review.
- **Files**: `Flutter/lib/features/mood/mood_state.dart`, `Flutter/lib/features/mood/widgets/emoji_picker_sheet.dart`, `Flutter/lib/features/mood/screens/mood_screen.dart`, `Flutter/test/mood_state_test.dart`, `Flutter/test/mood_screen_test.dart`.
- **Defect**: The optimistic timeline entry has no valid date when the user adds their first mood, causing the timeline to display `Nessun mood inserito` next to an emoji that was just selected.
- **Fix**: Stop inserting an invalid provisional entry into the timeline. Keep the current mood and recent emojis optimistic, but add the timeline entry only after the repository returns the server-confirmed `MoodEntry` with its actual timestamp. Preserve the existing rollback behavior when the update fails.
- **Acceptance**: Adding the first mood never displays `Nessun mood inserito` as its date. The timeline receives the new entry with the server timestamp after a successful update, and a failed update never leaves a phantom entry. Existing mood updates and timeline pagination continue working correctly.

### 31.3 Prevent unnecessary Favorites reloads (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current code: `FavoritesScreen.loadData()` schedules `DriveState.loadFavorites()` on every tab activation. `DriveState.loadFavorites()` always calls `DriveRepository.fetchFavoriteDriveItems()`, even when the favorites were already loaded. Unlike the main Drive list, favorites have no dedicated local cache or change-detection gate. The existing `drive_change_probe()` only reads `drive_items` and does not detect changes in `public.favorites`, so it cannot safely validate the favorites list by itself.
- **Sources**: User-reported network logs; current-code review.
- **Files**: `Flutter/lib/features/drive/screens/favorites_screen.dart`, `Flutter/lib/features/drive/drive_state.dart`, `Flutter/lib/features/drive/drive_repository.dart`, `Flutter/lib/core/local_storage/storage_service.dart`, `Flutter/test/drive_paging_test.dart`, `Flutter/test/drive_sync_test.dart`.
- **Defect**: Returning to Favorites always triggers a full `v_drive_dashboard` request, causing an unnecessary loading cycle even when the list has not changed.
- **Fix**: Add a persistent, partnership-scoped cache for favorites and a lightweight revalidation mechanism that detects changes in `public.favorites`. Restore cached favorites immediately and fetch the list again only when changes are detected or an explicit refresh is requested. Preserve independent pagination and optimistic favorite updates. Do not rely exclusively on `drive_change_probe()` unless it is extended to cover favorite changes.
- **Acceptance**: The first Favorites visit loads and caches the list. Returning without changes displays cached content without another full favorites request. When favorites change, the list refreshes correctly. Pull-to-refresh forces a full fetch, and pagination, adding and removing favorites continue working correctly.


## Phase 32 — Authentication & screen-flow test fidelity (🟡 MEDIUM)

### 32.1 Exercise the production partnership route after login (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `Flutter/test/auth_navigation_consistency_test.dart` manually calls `repo.getPartnership()` and `authState.syncPartnership(...)`, then supplies a custom `MaterialApp` route that reimplements `MainShell`'s post-frame redirect. The test can pass without exercising the production route resolver and `MainShell` together.
- **Sources**: Test-suite audit (F-01); current-code review.
- **Files**: `Flutter/test/auth_navigation_consistency_test.dart:58,68-86`, `Flutter/lib/shared/utils/auth/auth_navigation_utils.dart:9-31`, `Flutter/lib/features/home/screens/main_shell.dart:131-136`.
- **Defect**: The test prepares the state and reproduces production navigation logic inside the test, so a regression in the real route table or `MainShell` redirect can remain undetected.
- **Fix**: Drive the test through the production route table and real `MainShell`. Keep `AuthState`, `PartnerState` and their lifecycle behavior real; fake only the partnership repository response. Remove the manual `getPartnership()`/`syncPartnership()` setup and the custom redirect route.
- **Acceptance**: The test starts from the real login/navigation flow, exercises the failed initial partnership lookup and subsequent successful route-time lookup, and verifies the actual app settles on the correct screen with `AuthState` and `PartnerState` reconciled.

### 32.2 Keep the real AuthState logout teardown in the disposal-race test (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `_ControllableLogoutAuthState.logout()` (`Flutter/test/logout_navigation_lifecycle_test.dart:14-25`) replaces the production method with a Completer gate and a boolean. The test therefore never runs installation revocation, Supabase sign-out, cache/storage clearing, identity invalidation or feature-state reset.
- **Sources**: Test-suite audit (F-02); current-code review.
- **Files**: `Flutter/test/logout_navigation_lifecycle_test.dart:14-25,71`, `Flutter/lib/features/auth/auth_state.dart:884-911`, `Flutter/lib/shared/utils/auth/logout_utils.dart:37-40`.
- **Defect**: The test verifies navigation around a fake teardown, not whether the real logout sequence remains safe when the initiating screen is disposed during an awaited operation.
- **Fix**: Use the production `AuthState.logout()` implementation and control only the external repository operation with a Completer-backed fake `AuthRepository`. Preserve the screen-disposal timing and assert the real teardown completes before navigation.
- **Acceptance**: The test blocks the real sign-out/revocation boundary, disposes the caller screen, releases the Completer, and verifies that the production logout sequence clears the session and still reaches Login without using the disposed context.

### 32.3 Trigger logout through the actual ProfileScreen controls (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `main_shell_partner_redirect_test.dart` selects Profile using `MainShellState.switchToTab(6)` and invokes `LogoutUtils.performLogout(profileContext)` directly (`:141-149`). The stale-redirect test also changes a fake auth boolean in a post-frame callback instead of performing logout (`:191-203`).
- **Sources**: Test-suite audit (F-03); current-code review.
- **Files**: `Flutter/test/main_shell_partner_redirect_test.dart:141-149,191-203`, `Flutter/lib/features/settings/screens/profile_screen.dart:99-100`, `Flutter/lib/shared/utils/auth/logout_utils.dart:9-40`, `Flutter/lib/features/home/screens/main_shell.dart:131-136`.
- **Defect**: These tests bypass the user's tab selection, logout button, confirmation dialog and production `AuthState.logout()` transition. They cannot catch a broken UI callback or a redirect that runs against a stale session.
- **Fix**: Exercise the real tab control, tap the ProfileScreen logout action, confirm the dialog, and use real `AuthState` with only external auth/repository boundaries faked. Coordinate the in-flight teardown with Completers instead of toggling `isLoggedIn` manually.
- **Acceptance**: A widget test reaches Profile through the actual tab UI, confirms logout through the visible dialog, waits for the real logout operation, and verifies that Login is the final route and no queued partnership redirect runs afterward.

### 32.4 Register logout feature-state cleanup through RealtimeSyncScope (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `logout_state_reset_test.dart:180-188` and `logout_unconditional_test.dart:142` assign `auth.onClearFeatureStates` directly. Production registers this callback inside `RealtimeSyncScope.didChangeDependencies()` and creates/starts the realtime service there.
- **Sources**: Test-suite audit (F-04); missing RealtimeSyncScope integration coverage.
- **Files**: `Flutter/test/logout_state_reset_test.dart:180-188`, `Flutter/test/logout_unconditional_test.dart:142-144`, `Flutter/test/realtime_sync_service_test.dart:239-270,370-454`, `Flutter/lib/core/realtime/realtime_sync_scope.dart:22-46,104-110`, `Flutter/lib/features/auth/auth_state.dart:910`.
- **Defect**: Manually assigning the callback duplicates production wiring and allows the logout tests to pass even if the app root stops registering feature-state cleanup or fails to dispose the realtime service.
- **Fix**: Mount the real `RealtimeSyncScope` in the logout integration tests and let it register `onClearFeatureStates`. Add focused scope-level coverage for provider wiring, service startup and disposal. Keep only external Supabase/realtime boundaries fake; do not recreate the callback in test setup.
- **Acceptance**: With the production scope mounted, a real `AuthState.logout()` clears the registered feature states without test-assigned callbacks. Unmounting the scope disposes its service and subscriptions, and the test fails if either registration or cleanup is removed.

### 32.5 Start logout reset coverage from a genuinely authenticated AuthState (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `logout_state_reset_test.dart` saves `userId` to `StorageService` in setup (`:160-162`) but never establishes an access token in `AuthState`. `AuthState.isLoggedIn` is derived from `_accessToken`, not the stored user ID, so the test enters `logout()` already logged out and its final `isLoggedIn == false` assertion is vacuous. `_revokeInstallationId()` is skipped by its logged-in guard.
- **Sources**: Test-suite audit (F-06); current-code review.
- **Files**: `Flutter/test/logout_state_reset_test.dart:160-162,190-190,250-252`, `Flutter/lib/features/auth/auth_state.dart:92,735-746,961-963`.
- **Defect**: The reset test does not exercise the authenticated logout path even though its storage fixture appears to represent a logged-in user; installation revocation and the before/after session transition are not verified.
- **Fix**: Establish the session through `AuthState.setLoginData()` (or the same production login path used by the app), then configure the fake repository/installation-ID boundary to observe revocation. Keep stored profile data as test fixtures, not as a substitute for the in-memory auth session.
- **Acceptance**: Assert `auth.isLoggedIn == true` before logout, verify the authenticated revoke/sign-out path is reached exactly as configured, and assert `auth.isLoggedIn == false` only after the real teardown completes. The test must fail if logout begins without a valid in-memory session.

### 32.6 Exercise PartnerScreen startup with production feature states (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `partner_screen_test.dart` supplies `_FakeAuthState` and `_FakeProfileState` (`:98-134`) even though `PartnerScreen.initState()` is responsible for calling `ProfileState.loadProfile()`, `AuthState.fetchInvitations()` and `PartnerState.fetchPartnership()` (`partner_screen.dart:29-36`). Its setup also writes a stored user ID for every test, including the signed-out case (`:172-174`).
- **Sources**: Test-suite audit (F-05); current-code review.
- **Files**: `Flutter/test/partner_screen_test.dart:98-134,172-190,218-220`, `Flutter/lib/features/partnership/screens/partner_screen.dart:29-36`.
- **Defect**: Lifecycle-sensitive widget coverage bypasses the real auth/profile state implementations, and the signed-out fixture combines a stored user ID with a fake unauthenticated state. This can hide missing startup loads and inconsistent session bootstrap.
- **Fix**: Add production-flow widget coverage using real `AuthState`, `ProfileState` and `PartnerState`, with fake external repositories only. Keep isolated presentation tests separate where useful, and seed stored user identity only in scenarios whose real auth session is authenticated.
- **Acceptance**: Pumping `PartnerScreen` through the normal provider tree triggers the expected profile, invitation and partnership loads. The signed-out scenario has no authenticated storage/session residue and remains on the correct route without manual state preparation.

### 32.7 Exercise ProfileScreen lifecycle and actions with production state (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `profile_screen_test.dart` replaces `AuthState` and `ProfileState` with fakes and `RealtimeSyncService` with a mock (`:34-76,94-116`). Production `ProfileScreen.initState()` loads the profile, while the logout and wipe actions depend on the real auth, profile and realtime state contracts.
- **Sources**: Test-suite audit (F-05); current-code review.
- **Files**: `Flutter/test/profile_screen_test.dart:34-76,94-116,327-352`, `Flutter/lib/features/settings/screens/profile_screen.dart:43-47,99-100`, `Flutter/lib/core/realtime/realtime_sync_scope.dart:22-46`.
- **Defect**: The screen tests can verify rendered controls against fake behavior while missing regressions in profile loading, session state, wipe/logout side effects and realtime-scope integration.
- **Fix**: Add production-state widget scenarios for profile startup and the lifecycle-sensitive actions. Use real `AuthState`, `ProfileState` and the real scope; fake external repositories, storage plugins and platform services only. Retain narrow fake-backed tests only for presentation-only cases.
- **Acceptance**: Mounting the screen triggers the real profile load; tapping the relevant actions runs the production state methods and produces the expected repository calls and state transitions. No test manually calls the state load method to compensate for a missing screen lifecycle.

## Phase 33 — Lifecycle, realtime & async test determinism (🟢 LOW)

### 33.1 Let MoodScreen load its own initial mood (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `mood_screen_test.dart:168-172` calls `state.fetchMyMood()` before mounting `MoodScreen` so the picker duplicate guard sees an existing mood. Production screen loading goes through `MoodScreen.loadData()` and `MoodState.initMoodScreen()`.
- **Sources**: Test-suite audit (F-07); current-code review.
- **Files**: `Flutter/test/mood_screen_test.dart:168-184`, `Flutter/lib/features/mood/screens/mood_screen.dart:28-34`, `Flutter/lib/features/mood/mood_state.dart:46-58,174-185`, `Flutter/lib/core/realtime/realtime_sync_service.dart:233-260`.
- **Defect**: The test manually performs the initial fetch that the production screen/bootstrap is responsible for, so it cannot detect a regression that leaves the current mood unloaded when the user opens MoodScreen.
- **Fix**: Mount the screen under the same production bootstrap/scope used by the app and provide only a fake mood repository. Remove the pre-pump `fetchMyMood()` call and let the normal screen lifecycle populate `userMood`.
- **Acceptance**: The duplicate-selection test begins with an empty in-memory `MoodState`, pumps the real screen/provider tree, and observes the initial mood load before tapping the already-selected emoji. No test-only fetch is required.

### 33.2 Dispatch Bucket lifecycle changes through Flutter's binding (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `bucket_flush_test.dart:41` directly calls `state.didChangeAppLifecycleState(AppLifecycleState.paused)`. Production relies on `BucketState` registering itself as a `WidgetsBindingObserver` in its constructor.
- **Sources**: Test-suite audit (F-08); current-code review.
- **Files**: `Flutter/test/bucket_flush_test.dart:41`, `Flutter/lib/features/bucket_list/bucket_state.dart:15,51-63`.
- **Defect**: Directly invoking the observer callback tests its implementation but not the registration that makes Flutter deliver the lifecycle event in production.
- **Fix**: Dispatch the pause event through `tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused)` (or the supported binding lifecycle dispatcher) while the real state/provider is mounted. Unmount the provider when verifying observer removal.
- **Acceptance**: A binding-dispatched pause flushes pending bucket data without a direct call to `didChangeAppLifecycleState`; after disposal, later lifecycle events do not reach the state.

### 33.3 Test MoodRealtimeHandler through its registered handle entry point (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: two tests call `MoodRealtimeHandler.onNewEvent()` directly (`mood_realtime_handler_test.dart:88-113`). The production `RealtimeSyncService` registers `MoodRealtimeHandler.handle`, whose relevance filter returns before `onNewEvent` for a payload without a relevant `user_id`; the test comment explicitly acknowledges that its null-ID case is unreachable through `handle()`.
- **Sources**: Test-suite audit (F-09); current-code review.
- **Files**: `Flutter/test/mood_realtime_handler_test.dart:88-113`, `Flutter/lib/core/realtime/handlers/mood_realtime_handler.dart:16-28`, `Flutter/lib/core/realtime/realtime_sync_service.dart:74-78`.
- **Defect**: Calling an internal template-method hook bypasses the public event pipeline and creates coverage for a state the production binding cannot deliver.
- **Fix**: Route test payloads through `handler.handle()` and cover only events that pass the production relevance filter. Remove the unreachable direct-hook null-ID test or move any genuinely shared decoding invariant to a separately testable helper; do not call `onNewEvent()` directly.
- **Acceptance**: Every handler behavior test enters through `handle()` with production-shaped payloads. The tests verify relevant-user coalescing and ignored irrelevant events without directly invoking the subclass hook.

### 33.4 Replace BaseState timing delays with observable completion signals (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `base_state_test.dart` uses fixed `Future.delayed` waits (20–40 ms and repeated 20 ms waits at lines 489, 498, 512, 631, 680, 703 and 721) to observe fire-and-forget `loadWithChangeDetection()` work.
- **Sources**: Test-suite audit (F-10); current-code review.
- **Files**: `Flutter/test/base_state_test.dart:472,484-512,631,680,703,721`, `Flutter/lib/core/state/base_state.dart:56-69`.
- **Defect**: The assertions depend on wall-clock timing rather than the completion of the network-fetch/error-handler operation. Slow CI can fail a correct implementation, while a scheduling change can make the test pass before the relevant work finishes.
- **Fix**: Add Completer-backed signals to the fake cache/probe/fetch callbacks and await the exact started/completed/error-handled event. Keep a separate assertion that the public method returns before the fire-and-forget fetch finishes.
- **Acceptance**: The tests deterministically prove both sides of the contract: `loadWithChangeDetection()` returns without waiting for the background fetch, and the test can then await that fetch or its handled error without arbitrary delays.

### 33.5 Replace GameState polling loops with repository completion gates (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `game_state_test.dart:245,262,286,326` polls cache/state up to 50 times with 10 ms delays while locale refresh and cold-start network work run in the background.
- **Sources**: Test-suite audit (F-10); current-code review.
- **Files**: `Flutter/test/game_state_test.dart:245-286,326`, `Flutter/lib/features/games/game_state.dart`.
- **Defect**: The tests infer completion from repeated reads and elapsed time instead of synchronizing with the repository operations that cause the state change.
- **Fix**: Give the fake `GameRepository` explicit Completers for active-question and history fetch start/completion, and await those signals before asserting cache and state transitions. Preserve assertions that the production listener starts the requests without the test calling internal refresh methods.
- **Acceptance**: Locale refresh, partner-created cold-start restoration and stale-cache removal tests complete without polling loops or fixed sleeps, and each assertion runs only after the relevant repository operation has settled.

### 33.6 Replace PartnerState started-flag polling with a Completer (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `partner_state_test.dart:309-310,334-335,358-360` repeatedly yields with `Future.delayed(Duration.zero)` until `repository.started` becomes true, even though each operation already uses a result gate.
- **Sources**: Test-suite audit (F-10); current-code review.
- **Files**: `Flutter/test/partner_state_test.dart:309-310,334-335,358-360`.
- **Defect**: The tests spin the event queue to detect request start, obscuring the exact ordering they intend to control.
- **Fix**: Add a `Completer<void> started` to the fake repository and complete it at the request boundary. Await `started.future`, then release the existing result gate to control completion.
- **Acceptance**: All three tests coordinate request start and result completion through explicit Completers and contain no `Duration.zero` polling loop.

### 33.7 Await signup confirmation event handling instead of counting microtask turns (🟢 LOW)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test code: `signup_confirmation_prefill_test.dart:137-138,193-194,220-221` awaits two `Future.delayed(Duration.zero)` turns after emitting Supabase auth events to give the asynchronous listener time to run.
- **Sources**: Test-suite audit (F-10); current-code review.
- **Files**: `Flutter/test/signup_confirmation_prefill_test.dart:15-25,132-138,189-194,216-221`, `Flutter/lib/features/auth/auth_state.dart:884-910`.
- **Defect**: The test relies on an assumed number of event-loop turns rather than knowing when the auth listener has completed the confirmation/revocation work.
- **Fix**: Expose a test-observable completion signal at the fake auth repository/listener boundary, or await a Completer completed by the expected repository operation. Do not add delays or production-only test hooks.
- **Acceptance**: Confirmation and unrelated-event tests await the specific observable event they care about and pass deterministically without double-zero delays.

## Phase 34 — Backend test infrastructure & suite gates (🟡 MEDIUM)

### 34.1 Make unconfigured Supabase mock operations fail closed (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current test helper: `mockSupabase.js` gives `upsert`, `maybeSingle` and `single` successful default results (`data: null, error: null`). An unexpected terminal database call can therefore look like a valid empty/successful response instead of failing the test.
- **Sources**: Test-suite audit (F-11); current-code review.
- **Files**: `Backend/test/support/mockSupabase.js:1-16`, `Backend/test/auth.routes.test.js`, `Backend/test/media.routes.test.js`, `Backend/test/partnership.routes.test.js`, `Backend/test/security-integration.test.js`.
- **Defect**: The shared Supabase fake silently accepts unconfigured query endings, allowing route/security tests to pass when production performs a database operation the test did not explicitly expect.
- **Fix**: Make unconfigured terminal operations (`upsert`, `maybeSingle`, `single`, and equivalent terminal methods) reject or throw by default. Configure the expected result explicitly in each test that reaches the operation; make unexpected table/query usage fail with an actionable message.
- **Acceptance**: An unconfigured terminal call fails the test immediately. Existing route and security tests still pass after every expected query is explicitly configured, and a deliberately unexpected query cannot return a default success.

### 34.2 Make full validation fail when the SQL suite is skipped (🟡 MEDIUM)
- [ ] **Status**: 🔴 OPEN — Confirmed in the current runner: `scripts/test-all.sh` invokes `run-sql-tests.sh` without setting `SQL_REQUIRED=1` (`:191`). When no database URL or `psql` is available, the SQL runner exits with status 0 and reports the SQL tests as skipped (`run-sql-tests.sh:21-22,89-113`). A green `npm run validate` can therefore omit all 21 SQL test files.
- **Sources**: Test-suite audit; current-code review of the root test runner.
- **Files**: `package.json:6-9`, `scripts/test-all.sh:187-196`, `scripts/run-sql-tests.sh:21-22,89-113`.
- **Defect**: The full validation command does not distinguish an intentional offline run from a complete test run at its exit status; missing SQL prerequisites can leave the SQL suite unexecuted while validation succeeds.
- **Fix**: Preserve an explicit offline/local mode, but make CI and the full validation path set `SQL_REQUIRED=1` when SQL coverage is expected. Ensure the final summary distinguishes `SKIPPED` from `PASSED`; do not silently treat a skipped SQL suite as a complete validation.
- **Acceptance**: CI/full validation fails when SQL tests are required but the database URL or `psql` is unavailable, and passes only after all SQL files have run successfully. An explicitly selected offline run remains usable and reports the SQL stage as skipped.

## Finding-to-section index — Test suite audit

| Finding | Todo item(s) |
| :--- | :--- |
| F-01 | 32.1 |
| F-02 | 32.2 |
| F-03 | 32.3 |
| F-04 + missing RealtimeSyncScope integration coverage | 32.4 |
| F-05 | 32.6, 32.7 |
| F-06 | 32.5 |
| F-07 | 33.1 |
| F-08 | 33.2 |
| F-09 | 33.3 |
| F-10 | 33.4–33.7 |
| F-11 | 34.1 |
| SQL runner skip gate | 34.2 |

## Suggested fix order — Test suite

1. **Auth and screen-flow fidelity** — 32.1 → 32.2 → 32.3 → 32.4 → 32.5 → 32.6 → 32.7. These protect the production login/logout/navigation lifecycle and its state cleanup.
2. **Lifecycle and deterministic async tests** — 33.1 → 33.2 → 33.3 → 33.4 → 33.5 → 33.6 → 33.7. These remove test-only setup and timing assumptions from the app's normal execution paths.
3. **Backend and full-suite gates** — 34.1 → 34.2. These make unexpected database calls and incomplete validation visible.



## Known non-bugs & deliberate test isolation

- **Direct PartnerState method tests** — calling `fetchPartnership()` or `refreshFromRealtime()` is valid in state-unit tests that explicitly test those methods. The issue tracked in 32.x is using such calls to replace a screen or app bootstrap flow.
- **DriveItemScreen preloaded item fixtures** — seeding `DriveState.singleItem` before mounting the detail screen represents the parent-to-detail handoff; the detail screen consumes that selected item rather than owning its initial fetch. Do not remove this setup unless the production ownership of the load changes.
- **RealtimeSyncService unit tests** — configuring the service directly and using mocked feature states is valid for service-level subscription/payload tests. The missing coverage is the separate app-scope integration that verifies `RealtimeSyncScope` provider wiring, callback registration and disposal (32.4).
- **Backend route middleware stubs** — auth/signing middleware may be stubbed in route-focused tests; `security-integration.test.js` is the suite that verifies the real security middleware pipeline. The finding in 34.1 concerns only unconfigured Supabase terminal calls returning success by default.
- **Supabase SQL test structure** — the 21 SQL test files use transactional fixtures, role/JWT setup and explicit `RAISE EXCEPTION` assertions. The static audit found no arbitrary sleep-based synchronization; their runtime execution remains unverified in this audit.

## Known non-bugs & deliberate decisions

- **Shared media rate-limit bucket (40/user/min for reads, uploads and deletes)** — deliberate, recorded in `docs/audits/media-delete-audit.md` §F-5. Do not "fix" without a product decision.
- **15 MB pre-compression upload cap** — deliberate (phase 5.4).
- **Fingerprint survives logout** — deliberate (phase 10.1); `docs/app/storage-and-caching/doc.md:51,207` is correct.
- **Notification preference is device-level across accounts** — documented in `storage_service.dart:446-452`; distinct from the background-delivery bug archived as 19.7.
- **Homepage does not use `TabScreenMixin`; Profile is not wired to realtime** — documented in `docs/app/architecture/doc.md:460-464` and `docs/app/state-management/doc.md:140`.
- **`debug_` table/function prefix** — deliberate (phase 10.17).
- **Nonce fail-open, `session_is_live` fail-open, orphan-sweep read-failure skip** — accepted decisions #36, #37, #45 in `docs/fixing-phase-log.md`.
- **Authenticated `SECURITY DEFINER` partnership read RPCs** — the live advisor flags `partnership_get_cancellation()` and `partnership_get_pending_invitations()`, but both functions filter through `user_current_id()` (`users.auth_id = auth.uid()`) and return only the caller's own partnership rows; anonymous execution is revoked. Do not revoke without preserving the client flow.
- **Supabase RLS status** — a read-only live catalog query found RLS enabled on all 26 public tables. This does not replace per-policy behavior tests.
- **Unused-index advisor notices** — not treated as removal tasks: low/zero usage on this project's current traffic is not proof an index is dead.

---

## Not confirmed (do not track as fixes until reproduced)

S6 mood recent chips · S7 first drive tile highlight · S9 302 forwards `Authorization` to R2 · S11 cancellation cleanup race · S12 timeout double-response · S13 idempotency caches errors · S14 custom rate-limit window · S15 logger stdout before sanitization · S16 pre-relationship moods · S17 crafted `drive_items` key (closed by 17.2)· S19 hosted SQL test privileges · S20 `game_questions` FKs without `ON DELETE`