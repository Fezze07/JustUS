// =============================================================================
// MoodState - Mood screen state management
// =============================================================================

import 'package:justus/all_imports.dart';

class MoodState extends BaseState with CheckpointMixin {
  MoodState({MoodRepository? repository})
      : _repo = repository ?? MoodRepository();

  final MoodRepository _repo;
  MoodRepository get repository => _repo;

  String _userMood = '😐';
  String _partnerMood = '😐';
  List<String> _recentEmojis = [];
  String? _userMoodUpdatedAt;
  String? _partnerMoodUpdatedAt;
  List<MoodEntry> _timeline = [];
  int _timelineOffset = 0;
  bool _hasMoreTimeline = false;
  bool _isLoadingMoreTimeline = false;
  final RequestGuard _myMoodRequests = RequestGuard();
  final RequestGuard _partnerMoodRequests = RequestGuard();
  final RequestGuard _recentEmojisRequests = RequestGuard();
  final RequestGuard _timelineRequests = RequestGuard();
  String get userMood => _userMood;
  String get partnerMood => _partnerMood;
  List<String> get recentEmojis => _recentEmojis;
  String? get userMoodUpdatedAt => _userMoodUpdatedAt;
  String? get partnerMoodUpdatedAt => _partnerMoodUpdatedAt;
  List<MoodEntry> get timeline => _timeline;
  bool get hasMoreTimeline => _hasMoreTimeline;

  Future<void> initHome() async {
    final epoch = CacheService.checkpointEpoch;
    final token = _beginCheckpointToken();
    await loadWithChangeDetection(
      loadFromCache: loadCache,
      hasChanges: () => _hasMoodChanges(epoch: epoch),
      fetchFromNetwork: () async {
        await Future.wait([
          fetchMyMood(),
          fetchPartnerMood(),
        ]);
        await _updateMoodsCheckpoint(epoch: epoch, token: token);
      },
      requestKey: 'initHome',
    );
  }

  Future<void> initMoodScreen() async {
    final epoch = CacheService.checkpointEpoch;
    final token = _beginCheckpointToken();
    await loadWithChangeDetection(
      loadFromCache: _loadMoodScreenCache,
      hasChanges: () => _hasMoodChanges(epoch: epoch),
      fetchFromNetwork: () async {
        await Future.wait([
          fetchRecentEmojis(),
          fetchTimeline(epoch: epoch, token: token),
        ]);
        await _updateMoodsCheckpoint(epoch: epoch, token: token);
      },
      requestKey: 'initMoodScreen',
    );
  }

  Future<bool> _hasMoodChanges({required int epoch}) async {
    final uid = await StorageService.getUserId();
    if (uid == null) return false;

    final changed =
        await _repo.hasNewMoods(uid, await StorageService.getPartnerId());
    if (changed) {
      // Optimistic checkpoint: prevent redundant fetches during rapid init cycles
      await CacheService.saveCheckpoint(
          CacheService.kMoods, CacheService.kCheckpointEmpty,
          epoch: epoch);
    }
    return changed;
  }

  /// Monotonic checkpoint writer token (F-RT10): bumped at the start of every
  /// checkpoint-writing operation; only the latest-started operation may write
  /// the checkpoint, so an older-observed refresh can never regress it.
  int _checkpointToken = 0;

  int _beginCheckpointToken() => ++_checkpointToken;

  Future<void> _updateMoodsCheckpoint({required int epoch, int? token}) async {
    final timestamps = [
      ..._timeline.map((entry) => entry.createdAt),
      _userMoodUpdatedAt,
      _partnerMoodUpdatedAt,
    ];

    // Forward-skew guard: a checkpoint written by the old device-clock path
    // can sit ahead of every server row and suppress fetches forever. The
    // write below resets it to the newest row actually returned; log that so
    // the recovery is visible instead of silent.
    final newest = timestamps
        .whereType<String>()
        .map(DateTime.tryParse)
        .whereType<DateTime>()
        .fold<DateTime?>(null,
            (latest, t) => latest == null || t.isAfter(latest) ? t : latest);
    final stored = await CacheService.getCheckpoint(CacheService.kMoods);
    final storedAt = stored == null || stored == CacheService.kCheckpointEmpty
        ? null
        : DateTime.tryParse(stored);
    if (newest != null && storedAt != null && storedAt.isAfter(newest)) {
      AnsiLogger.log(
        'mood checkpoint $stored is ahead of the newest returned row '
        '${newest.toUtc().toIso8601String()}; resetting',
        color: AnsiLogger.yellow,
        tag: 'MoodState',
      );
    }

    await saveMaxTimestampCheckpoint(
      checkpointKey: CacheService.kMoods,
      timestamps: timestamps,
      epoch: epoch,
      writerToken: token,
      currentToken: token == null ? null : _checkpointToken,
    );
  }

  Future<void> _loadMoodScreenCache() async {
    final results = await Future.wait([
      StorageService.getRecentEmojis(),
      StorageService.getTimeline(),
    ]);

    final cachedRecent = results[0] as List<String>;
    if (cachedRecent.isNotEmpty) {
      _recentEmojis = cachedRecent;
    }

    final cachedTimeline = results[1] as List<MoodEntry>;
    if (cachedTimeline.isNotEmpty) {
      const initialPageSize = 4;
      _timeline = cachedTimeline.take(initialPageSize).toList();
      _timelineOffset = _timeline.length;
      // Same "a full page means there may be more" rule as the network paths
      // (`fetchTimeline`/`loadMoreTimeline`). This used to be `>` instead of
      // `>=`, so a cache holding exactly one full page reported "no more" and
      // the user could never reach the older timeline entries on a cold start.
      _hasMoreTimeline = cachedTimeline.length >= initialPageSize;
    }

    notifyListeners();
  }

  Future<void> loadCache() async {
    final results = await Future.wait([
      StorageService.getMood('me'),
      StorageService.getMood('partner'),
      StorageService.getRecentEmojis(),
    ]);

    final myMood = results[0] as String?;
    if (myMood != null) {
      _userMood = myMood;
    }

    final partnerMood = results[1] as String?;
    if (partnerMood != null) {
      _partnerMood = partnerMood;
    }

    final recent = results[2] as List<String>?;
    if (recent != null && recent.isNotEmpty) {
      _recentEmojis = recent;
    }

    notifyListeners();
  }

  Future<void> fetchMyMood() async {
    final token = _myMoodRequests.begin();
    await runSafe(() async {
      final result = await _repo.fetchMyMood();
      if (!_myMoodRequests.isCurrent(token)) return;

      await result.handleAsync(
        onSuccess: (value) async {
          if (!_myMoodRequests.isCurrent(token)) return;
          _userMood = value.emoji ?? '😐';
          _userMoodUpdatedAt = value.createdAt;
          await StorageService.saveMood('me', _userMood);
        },
      );
    }, showLoading: false);
  }

  Future<void> fetchPartnerMood() async {
    final token = _partnerMoodRequests.begin();
    await runSafe(() async {
      final result = await _repo.fetchPartnerMood();
      if (!_partnerMoodRequests.isCurrent(token)) return;

      await result.handleAsync(
        onSuccess: (value) async {
          if (!_partnerMoodRequests.isCurrent(token)) return;
          _partnerMood = value.emoji ?? '😐';
          _partnerMoodUpdatedAt = value.createdAt;
          await StorageService.saveMood('partner', _partnerMood);
        },
      );
    }, showLoading: false);
  }

  Future<void> fetchRecentEmojis() async {
    final token = _recentEmojisRequests.begin();
    await runSafe(() async {
      final result = await _repo.fetchRecentCoupleEmojis();
      if (!_recentEmojisRequests.isCurrent(token)) return;

      await result.handleAsync(
        onSuccess: (value) async {
          if (!_recentEmojisRequests.isCurrent(token)) return;
          _recentEmojis = value;
          await StorageService.saveRecentEmojis(value);
        },
      );
    }, showLoading: false);
  }

  Future<void> fetchTimeline({required int epoch, int? token}) async {
    final writeToken = token ?? _beginCheckpointToken();
    final requestToken = _timelineRequests.begin();
    await runSafe(() async {
      final result = await _repo.fetchTimeline();
      if (!_timelineRequests.isCurrent(requestToken)) return;
      await result.handleAsync(
        onSuccess: (value) async {
          if (!_timelineRequests.isCurrent(requestToken)) return;
          // Merge the fresh first page with the pages already loaded instead
          // of replacing them: a full refetch (init, pull-to-refresh, partner
          // activity) used to truncate the history the user had scrolled back
          // to, both in memory and in the cache. Build a new list: it is
          // mutated in place by the optimistic path and `loadMoreTimeline`,
          // and aliasing the repository's (possibly const) list crashed them.
          final fresh = List<MoodEntry>.from(value);
          // Merge only when the user has pages below the first one: a cached
          // page can be shifted by rows added since it was written, and
          // merging it would leave a hole the offset cannot page past. A short
          // page is the whole server timeline, so nothing older can survive.
          if (fresh.length < 4 || _timeline.length <= fresh.length) {
            _timeline = fresh;
          } else {
            final freshIds = fresh.map((entry) => entry.id).toSet();
            final cutoff = DateTime.tryParse(fresh.last.createdAt);
            _timeline = [
              ...fresh,
              ..._timeline.where((entry) =>
                  entry.id != 0 &&
                  !freshIds.contains(entry.id) &&
                  (cutoff == null ||
                      (DateTime.tryParse(entry.createdAt)?.isBefore(cutoff) ??
                          false))),
            ];
          }
          _timelineOffset = _timeline.length;
          _hasMoreTimeline = fresh.length >= 4;
          await StorageService.saveTimeline(_timeline);
          if (!_timelineRequests.isCurrent(requestToken)) return;
          await _updateMoodsCheckpoint(epoch: epoch, token: writeToken);
          if (!_timelineRequests.isCurrent(requestToken)) return;
          notifyListeners();
        },
      );
    }, showLoading: false);
  }

  Future<void> loadMoreTimeline() async {
    if (_isLoadingMoreTimeline) return;
    _isLoadingMoreTimeline = true;
    final epoch = CacheService.checkpointEpoch;
    final token = _beginCheckpointToken();
    final requestToken = _timelineRequests.begin();
    try {
      await runSafe(() async {
        final result = await _repo.fetchTimeline(offset: _timelineOffset);
        if (!_timelineRequests.isCurrent(requestToken)) return;
        await result.handleAsync(
          onSuccess: (value) async {
            if (!_timelineRequests.isCurrent(requestToken)) return;
            _timeline.addAll(value);
            _timelineOffset += value.length;
            _hasMoreTimeline = value.length >= 4;
            await StorageService.saveTimeline(_timeline);
            if (!_timelineRequests.isCurrent(requestToken)) return;
            await _updateMoodsCheckpoint(epoch: epoch, token: token);
            if (!_timelineRequests.isCurrent(requestToken)) return;
            notifyListeners();
          },
        );
      }, showLoading: false);
    } finally {
      _isLoadingMoreTimeline = false;
    }
  }

  Future<void> refreshFromRealtime({int? changedUserId}) async {
    final epoch = CacheService.checkpointEpoch;
    final token = _beginCheckpointToken();
    final uid = await StorageService.getUserId();

    // Own action: optimistic update already handled everything
    if (changedUserId != null && changedUserId == uid) {
      await _updateMoodsCheckpoint(epoch: epoch, token: token);
      return;
    }

    final futures = <Future<void>>[
      fetchRecentEmojis(),
      fetchTimeline(epoch: epoch, token: token),
    ];

    if (changedUserId != null) {
      // Partner's action: skip our mood, fetch partner's
      futures.add(fetchPartnerMood());
    } else {
      // Unknown: safe fallback — fetch everything
      futures.addAll([fetchMyMood(), fetchPartnerMood()]);
    }

    await Future.wait(futures);
    await _updateMoodsCheckpoint(epoch: epoch, token: token);
  }

  Future<void> updateMood(String emoji) async {
    final epoch = CacheService.checkpointEpoch;
    final token = _beginCheckpointToken();
    _invalidateFetches();
    await runSafe(() async {
      // Optimistic update — in-memory only. The cache is never written before
      // the server confirms, so a failed (or killed) update cannot persist a
      // phantom `id:0,userId:0` timeline entry (F-SC14).
      final previousMood = _userMood;
      final previousTimestamp = _userMoodUpdatedAt;
      final previousRecentEmojis = List<String>.from(_recentEmojis);
      final previousTimeline = List<MoodEntry>.from(_timeline);
      final previousTimelineOffset = _timelineOffset;
      _userMood = emoji;
      // Keep the last server timestamp until the server returns the new row:
      // these values feed the checkpoint, and a device-clock stamp would
      // poison it (audit 3.7).
      _recentEmojis = [emoji, ..._recentEmojis.where((e) => e != emoji)];
      notifyListeners();

      final result = await _repo.updateMood(emoji);

      await result.handleAsync(
        onSuccess: (value) async {
          _invalidateFetches();
          _userMood = value.emoji;
          _userMoodUpdatedAt = value.createdAt;
          // The timeline only receives the server-confirmed row, so the first
          // mood never shows an empty date.
          const maxTimelineItems = 5;
          _timeline.insert(0, value);
          if (_timeline.length > maxTimelineItems) {
            _timeline.removeLast();
          } else {
            _timelineOffset++;
          }
          await StorageService.saveMood('me', _userMood);
          await StorageService.saveRecentEmojis(_recentEmojis);
          await StorageService.saveTimeline(_timeline);
          await _updateMoodsCheckpoint(epoch: epoch, token: token);
          setMessage(LanguageHelper.appLoc.mood_updated);
        },
      );

      if (result.isError) {
        // Restore the optimistic mood/recents; the timeline and offset copies
        // are a safety net even though they are no longer mutated before the
        // server confirms. The cache was never written optimistically,
        // so it already reflects the pre-update state.
        _userMood = previousMood;
        _userMoodUpdatedAt = previousTimestamp;
        _recentEmojis = previousRecentEmojis;
        _timeline = previousTimeline;
        _timelineOffset = previousTimelineOffset;
        notifyListeners();
      }
    });
  }

  void _invalidateFetches() {
    _myMoodRequests.invalidate();
    _recentEmojisRequests.invalidate();
    _timelineRequests.invalidate();
  }

  void clear() {
    _myMoodRequests.invalidate();
    _partnerMoodRequests.invalidate();
    _recentEmojisRequests.invalidate();
    _timelineRequests.invalidate();
    _userMood = '😐';
    _partnerMood = '😐';
    _recentEmojis = [];
    _userMoodUpdatedAt = null;
    _partnerMoodUpdatedAt = null;
    _timeline = [];
    _timelineOffset = 0;
    _hasMoreTimeline = false;
    _isLoadingMoreTimeline = false;
    notifyListeners();
  }
}
