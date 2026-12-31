# Flutter Frontend Static Analysis Audit

Date: 2026-12-30
Scope: `Flutter/lib/**` (182 Dart files, excluding generated l10n and `all_imports.dart`; 1,224 methods).

## Tooling

- **flutter_lints**: already present (`flutter_lints: ^6.0.0`) and included by `Flutter/analysis_options.yaml`. No dependency change needed.
- **dart_code_metrics**: not installed. The package is discontinued on pub.dev and its last release (`5.7.6`) requires Dart `>=2.18.0 <3.0.0`, while this project uses Dart `3.14.2` (`sdk: >=3.12.0 <4.0.0`). Adding it would break `pub get`.
- **Metric limits**: `scripts/ci/flutter_metrics.js` (run via `npm run metrics:flutter`, add `--check` to fail on limits). Limits: method > 120 lines, widget build > 100 lines, block nesting > 5, > 40 capitalised calls in one builder, file > 500 lines. Default mode is report-only because the current baseline exceeds the limits; `--check` is not wired into `test-all.sh` yet.
- **Duplication**: existing `jscpd` config (`.jscpd.json`) and `npm run scan:duplicates`.
- **Analyzer additions** (all pass cleanly): `sort_child_properties_last`, `avoid_renaming_method_parameters`, `collection_methods_unrelated_type`, `prefer_final_fields`, `prefer_final_in_for_each`, `use_super_parameters`. Stricter candidates (`avoid_dynamic_calls`, `avoid_catches_without_on_clauses`, `unnecessary_lambdas`, `use_colored_box`, `prefer_final_locals`) were rejected because they add ~189 info-level findings across existing app and test code.

### Baseline

- `flutter analyze`: 0 issues.
- `jscpd` (Dart, excluding generated): 15 exact clones, 340 duplicated lines (~1.15%) across 145 files.
- Metric limit violations: 22 methods > 120 lines, 21 widget/build methods > 100 lines, 3 methods with nesting > 5, 8 builders with > 40 capitalised calls, 15 files > 500 lines.

### Phase 1 completed

- `Flutter/lib/features/drive/screens/drive_screen.dart`: 1,036 L / 43 methods (`build` 251 L) reduced to 201 L / 8 methods (`build` 80 L).
- Extracted `DriveFilterBar`, `DriveTimelineContentSliver`, `DriveTimelinePaginationSliver`, `DriveUploadFab`, `DriveTimelineScreenCoordinator`, `DriveTimelineAnchorRecovery` and timeline projection helpers. Behaviour unchanged; all 347 Drive and import-hygiene tests pass.
- Remaining violations: 21 methods > 120 lines, 20 widget/build methods > 100 lines, 3 methods with nesting > 5, 7 builders with > 40 capitalised calls, 14 files > 500 lines.

### Phase 2 completed

- `Flutter/lib/features/drive/state/drive_sync_coordinator.dart`: 824 L / 42 methods (`_syncOnce` 116 L) reduced to 500 L / 28 methods (`_syncOnce` 65 L).
- Extracted `DriveChangeProbeService` (probe cache, change gate, stale-sync check), `DriveSyncPager` (incremental change/tombstone/active-ID paging), `DriveTombstoneReconciler` (buffered tombstone merge/reconcile), `DriveStaleCacheReconciler` (stale-cache reconciliation) and `DriveSyncCache` (serialized cache snapshot, media eviction and checkpoint helpers). Behaviour unchanged; `flutter analyze` clean and all 347 Drive and import-hygiene tests pass.
- Remaining violations: 21 methods > 120 lines, 20 widget/build methods > 100 lines, 3 methods with nesting > 5, 7 builders with > 40 capitalised calls, 13 files > 500 lines.

### Phase 3 completed

- `Flutter/lib/features/drive/screens/drive_item_screen.dart`: 568 L / 15 methods (`_buildContent` 150 L) reduced to 447 L / 15 methods (`_buildContent` 29 L).
- Extracted `DriveImageContent`, `DriveVideoContent`, `DriveAudioContent`, `DrivePdfContent`, `DriveFallbackContent` and `DriveItemErrorView` into `features/drive/widgets/drive_item_media_content.dart`, plus a shared `_acquireMedia` cache-key helper. Behaviour unchanged; `flutter analyze` clean and all 12 Drive item screen + import-hygiene tests pass.
- Remaining violations: 20 methods > 120 lines, 19 widget/build methods > 100 lines, 3 methods with nesting > 5, 7 builders with > 40 capitalised calls, 12 files > 500 lines.

### Phase 4 completed

- `Flutter/lib/features/games/game_state.dart`: 880 L / 36 methods reduced to 494 L / 22 methods. Extracted `GameHistoryController`, `GameReminderCooldown`, `GameCheckpointWriter` (with `CheckpointMixin`), `GameCacheLoader`, `GameAvailabilityChecker` and `GameLocaleRefresh`; `GameState` keeps its public API and delegates to them. Behaviour unchanged; `flutter analyze` clean and all game tests pass.
- Remaining violations: 20 methods > 120 lines, 19 widget/build methods > 100 lines, 3 methods with nesting > 5, 7 builders with > 40 capitalised calls, 11 files > 500 lines.

### Phase 5 completed

- `Flutter/lib/features/games/screens/game_screen.dart`: 439 L / 9 methods (`build` 155 L) reduced to 210 L / 3 methods (`build` 85 L). Extracted `GameDailyCard`, `GameOptionButton`, `GameStatusSection` and `GameNotificationButton` into `features/games/widgets/`; the history section stays a private builder in the screen. Behaviour unchanged; `flutter analyze` clean and all game tests pass.
- Remaining violations: 19 methods > 120 lines, 18 widget/build methods > 100 lines, 3 methods with nesting > 5, 7 builders with > 40 capitalised calls, 11 files > 500 lines.

### Phase 6 completed

- `Flutter/lib/features/settings/screens/profile_screen.dart`: 805 L / 21 methods (`build` 399 L) reduced to 426 L / 17 methods (`build` 92 L). Extracted `ProfilePreferencesSection`, `ProfileRelationshipSection`, `ProfileIdentitySection`, `ProfileDangerAction` and `ProfileVersionFooter` into `features/settings/widgets/`; moved notification load/apply/rollback/cooldown/`Retry-After` state into the shared `NotificationToggleMixin` (`core/notifications/notification_toggle_mixin.dart`) used by `ProfileScreen` and `PersonalOnboardingScreen`; shared the themed date picker as `showThemedDatePicker` (`shared/utils/ui/date_picker_utils.dart`) used by `ProfileRelationshipSection` and `CoupleOnboardingScreen`. Behaviour unchanged; `flutter analyze` clean and all Flutter tests pass.
- Remaining violations: 18 methods > 120 lines, 17 widget/build methods > 100 lines, 3 methods with nesting > 5, 6 builders with > 40 capitalised calls, 9 files > 500 lines.

## Worst Frontend Files

| Rank | File | Size | Main problems | Suggested extraction (behaviour-preserving) |
| --- | --- | --- | --- | --- |
| 1 | `Flutter/lib/features/drive/screens/drive_screen.dart` | 1,036 L, 43 methods | **Resolved in Phase 1:** now 201 L / 8 methods, `build` 80 L | Extracted timeline coordinator, anchor recovery, projection helpers and screen widgets |
| 2 | `Flutter/lib/features/games/game_state.dart` | 880 L, 36 methods | **Resolved in Phase 4:** now 494 L / 22 methods | Extracted `GameHistoryController`, `GameReminderCooldown`, `GameCheckpointWriter`, `GameCacheLoader`, `GameAvailabilityChecker` and `GameLocaleRefresh`; `GameState` remains a thin facade so screens do not change |
| 3 | `Flutter/lib/features/drive/state/drive_sync_coordinator.dart` | 824 L, 42 methods | **Resolved in Phase 2:** now 500 L / 28 methods, `_syncOnce` 65 L | Extracted probe, pager, tombstone/stale-cache reconcilers and cache helper; coordinator keeps its public methods |
| 4 | `Flutter/lib/features/settings/screens/profile_screen.dart` | 805 L, 21 methods | **Resolved in Phase 6:** now 426 L / 17 methods, `build` 92 L | Extracted profile settings, danger and footer widgets; shared `NotificationToggleMixin` and `showThemedDatePicker` with onboarding |
| 5 | `Flutter/lib/features/onboarding/screens/onboarding_complete_screen.dart` | 576 L, 7 methods | `build` 191 L, `_Hero.build` 105 L, `_ActionCard.build` 150 L (lines 27, 236, 405) | Move `_Hero`, `_HeroAvatar`, `_ActionCard`, `_GlowOrb` into `features/onboarding/widgets/` and split action-card variants into data + widget |
| 6 | `Flutter/lib/features/drive/screens/drive_item_screen.dart` | 568 L, 15 methods | **Resolved in Phase 3:** now 447 L / 15 methods, `_buildContent` 29 L | Extracted media content widgets and shared media-key helper into `drive_item_media_content.dart` |
| 7 | `Flutter/lib/features/onboarding/screens/personal_onboarding_screen.dart` | 491 L, 11 methods | `build` 234 L (line 256); notification apply/rollback and continue logic in State | Notification toggle flow is shared via `NotificationToggleMixin`; extract language/theme/notification section widgets |
| 8 | `Flutter/lib/core/media/media_service.dart` | 605 L, 15 methods | `uploadMedia` 298 L (line 26) runs validation, signed URLs, upload, thumbnail and metadata registration | Split into stage methods or a `MediaUploadPipeline`: prepare/validate, request upload URLs, send original, thumbnail pipeline, complete registration |
| 9 | `Flutter/lib/core/network/api_service.dart` | 600 L, 42 methods | `_safeCall` 120 L; header/signing, session refresh, retry and endpoint wrappers in one class | Extract request execution/signing into a request-runner/helper and keep endpoint methods thin; preserve `_safeCall` semantics and error mapping |
| 10 | `Flutter/lib/shared/design_system/vp_widgets.dart` | 765 L, 14 widgets | 14 widgets in one file; `VPAuthLayout.build` 162 L (line 563) | Split design-system widgets into one file per component (`vp_button.dart`, `vp_text_field.dart`, `vp_setting_tile.dart`, ...) and extract auth-layout background/header sections; export through existing barrel |
| 11 | `Flutter/lib/features/home/screens/homepage_screen.dart` | 719 L, 17 methods | `_buildMoodCard` 102 L; screen holds app bar, profile, mood and bucket sections plus 8 private widgets | Move private widgets to `features/home/widgets/`; extract `HomeMoodCard`, `HomeBucketSection`, `HomeProfileSection` widgets |
| 12 | `Flutter/lib/features/partnership/screens/partner_screen.dart` | 626 L, 10 methods | `build` 303 L (line 61) with 41 capitalised calls; cancellation actions duplicated at lines 142-161 and 255-273 | Convert `_buildPartnerCard`, `_buildAddPartnerCard`, `_buildConnectionCard`, `_buildInvitationsList`, `_buildInviteByEmailButton`, `_buildYourCodeCard` into widgets; share one cancellation action helper |
| 13 | `Flutter/lib/features/bucket_list/screens/bucket_list_screen.dart` | 493 L, 10 methods | `build` 149 L and `_buildBucketItem` 140 L (lines 153, 340) | Extract `BucketItemCard`, `BucketAddDialog` and `BucketEmptyState`; keep State for callbacks only |
| 14 | `Flutter/lib/core/realtime/realtime_connection.dart` | 467 L, 15 methods | `subscribe` 134 L with brace depth 7 (line 288); `scheduleReconnect` 75 L | Extract subscription lifecycle/backoff helpers or a small subscription manager; flatten nested guards in `subscribe` |
| 15 | `Flutter/lib/features/games/screens/game_screen.dart` | 439 L, 9 methods | **Resolved in Phase 5:** now 210 L / 3 methods, `build` 85 L | Extracted `GameDailyCard`, `GameOptionButton`, `GameStatusSection` and `GameNotificationButton` into `features/games/widgets/` |
| 16 | `Flutter/lib/features/mood/screens/mood_screen.dart` | 407 L, 7 methods | `build` 214 L (line 70), `_buildTimelineItem` 100 L | Extract `MoodPickerSection`, `MoodSelectionCard`, `MoodTimelineTile` widgets |
| 17 | `Flutter/lib/shared/widgets/photo_crop_screen.dart` | 302 L, 9 methods | `build` 146 L with nesting 6 (line 122) | Extract crop canvas/controls/overlay widgets; flatten nested conditionals |
| 18 | `Flutter/lib/features/onboarding/screens/couple_onboarding_screen.dart` | 410 L, 13 methods | `build` 188 L (line 221); themed date picker duplication resolved in Phase 6 | Extract onboarding step sections; anniversary uses shared `showThemedDatePicker` |

Secondary offenders (under 500 L but over method/widget limits): auth screens (`register_screen.dart` build 132 L, `change_password_screen.dart` 124 L, `login_screen.dart` 118 L, `reset_password_screen.dart` 116 L), `favorites_screen.dart` build 149 L, `drive_timeline_context_manager.dart:206` restore 127 L, `auth_state.dart:115` init 123 L, `app_theme.dart:60` `_build` 233 L (large theme literal; low-risk to leave), and `base_state.dart:63` `loadWithChangeDetection` nesting 6.

## Duplicated Logic (jscpd)

| Locations | Duplication | Suggested extraction |
| --- | --- | --- |
| `drive_timeline_days_view.dart`, `drive_timeline_months_view.dart`, `drive_timeline_photos_view.dart` (multiple 18-56 line clones) | Repeated timeline section/header/sliver scaffolding | Shared `DriveTimelineSection` widget/builder with level-specific configuration |
| `drive_timeline_thumbnail.dart:35-68` vs `drive_grid_item.dart:92-125` | Same thumbnail/placeholder rendering (34 lines) | Single shared `DriveThumbnail` widget |
| `partner_invite_dialog.dart:61-81` vs `partner_invite_email_dialog.dart:57-77` | Same dialog actions/Consumer form wiring (21 lines) | Shared `PartnerInviteForm`/`_InviteActions` widget |
| `couple_onboarding_screen.dart` vs `profile_relationship_section.dart` date picker | Themed `showDatePicker` builder (resolved in Phase 6) | Extracted to shared `showThemedDatePicker` in `shared/utils/ui/date_picker_utils.dart` |
| `partner_state.dart:35-58` vs `109-132` | `fetchPartnership` and `refreshFromRealtime` share guard/serialize/fetch/cancellation flow | One private helper parameterised by `showLoading` |
| `partner_screen.dart:142-161` vs `255-273` | Duplicate revert-cancellation async action | Shared helper or extracted cancellation card widget |
| `profile_screen.dart` danger actions | Duplicate danger-outlined action container (resolved in Phase 6) | Extracted `ProfileDangerAction` widget |
| `checkpoint_mixin.dart:22-41` vs `56-75` | Duplicate timestamp parsing/sorting and checkpoint save | One private helper used by both `saveMaxTimestampCheckpoint*` methods |
| `bucket_state.dart:117-135` vs `140-158` | `fetchBucket` and `refreshFromRealtime` duplicate fetch/handle/cache flow | One private fetch helper with `showLoading` flag |
| `drive_timeline_pagination_listener.dart:85-111` vs `119-145` | `_requestPage` and `retry` duplicate load/outcome handling | Shared `_loadPage` helper |
| `logging_http_client.dart:303-315` vs `315-327` | `_logRequest` and `_logResponse` duplicate tag routing | Shared `_logForTag` helper |
| `result_extensions.dart:42-56` vs `65-79` | `handle` and `handleAsync` duplicate switch/error branching | Shared branch helper or keep intentional sync/async pair |

## Recommended Order

1. Start with pure widget extractions in `partner_screen`, `onboarding_complete_screen`, `personal_onboarding_screen`, `couple_onboarding_screen` and `homepage_screen`; these are mechanical and behaviour-preserving.
2. Remove exact clones in shared helpers (thumbnail widget, timeline section, checkpoint/pagination helpers) to reduce `jscpd` output.
3. Split remaining state/orchestration classes (`game_state`, `drive_sync_coordinator`, `media_service`) behind existing public APIs.
4. After the worst files are below limits, wire `node scripts/ci/flutter_metrics.js --check` into `scripts/ci/test-all.sh` and the Flutter phase of CI.

## Commands

```bash
cd Flutter && flutter analyze
npm run metrics:flutter                 # report
node scripts/ci/flutter_metrics.js --check   # enforce limits (currently fails baseline)
npm run scan:duplicates
```

## Caveats

- `scripts/ci/flutter_metrics.js` is a lightweight lexer, not a full Dart AST parser: line counts and capitalised-call counts are exact for parsed blocks, nesting is brace-based (block depth, not only control flow), and generated/excluded files are skipped. `AppTheme._build` is counted under builders because its name starts with `_build`, although it returns `ThemeData`.
- No UI or app behaviour was changed as part of this audit or the Phase 1–6 refactors.
