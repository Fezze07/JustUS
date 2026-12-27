import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:justus/all_imports.dart';

import 'test_helpers/mock_secure_storage.dart';

class FakeMoodRepository extends MoodRepository {
  @override
  Future<ResultWrapper<MoodResponse>> fetchMyMood() async {
    return Success(MoodResponse(success: true, emoji: '😄'));
  }

  @override
  Future<ResultWrapper<MoodResponse>> fetchPartnerMood() async {
    return Success(MoodResponse(success: true, emoji: '🥰'));
  }

  @override
  Future<ResultWrapper<List<String>>> fetchRecentCoupleEmojis() async {
    return const Success<List<String>>(['😄', '🥰', '🎉']);
  }

  @override
  Future<ResultWrapper<MoodEntry>> updateMood(String emojiChar) async {
    return Success(
      MoodEntry(
        id: 1,
        userId: 42,
        emoji: emojiChar,
        createdAt: DateTime(2026, 5, 6).toIso8601String(),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
  });

  test('updateMood updates the local state and caches the emoji', () async {
    final state = MoodState(repository: FakeMoodRepository());

    await state.updateMood('🔥');

    expect(state.userMood, '🔥');
    expect(await StorageService.getMood('me'), '🔥');
  });

  test('updateMood on error rolls the optimistic mood back and reports nothing',
      () async {
    // Initial value.
    await StorageService.saveMood('me', '😄');
    final state = MoodState(
      repository: ConfigurableFakeMoodRepository(
        updateResult: const NetworkError(),
      ),
    );
    await state.initHome();

    expect(state.userMood, '😄');

    await state.updateMood('👿');

    // The failed update must be invisible: the previous emoji is restored and
    // no error is surfaced to the user.
    expect(state.userMood, '😄');
    expect(state.isLoading, isFalse);
    expect(state.message, isNull);
    // The cache is never written optimistically (asserted in full below).
    expect(await StorageService.getMood('me'), '😄');
  });

  test('initHome loads cached moods from storage', () async {
    await StorageService.saveMood('me', '😄');
    await StorageService.saveMood('partner', '🥰');

    final state = MoodState(repository: FakeMoodRepository());

    await state.initHome();

    expect(state.userMood, '😄');
    expect(state.partnerMood, '🥰');
  });

  test(
      'updateMood on error fully rolls back _recentEmojis/timeline and leaves '
      'the cache unchanged (F-SM12, F-SC14)', () async {
    await StorageService.saveMood('me', '😐');
    await StorageService.saveRecentEmojis(['😄', '🥰']);
    await StorageService.saveTimeline([
      MoodEntry(
        id: 7,
        userId: 42,
        emoji: '😐',
        createdAt: '2026-05-01T00:00:00.000Z',
      ),
    ]);

    final state = MoodState(
        repository: ConfigurableFakeMoodRepository(
      updateResult: const NetworkError(),
    ));
    await state.initMoodScreen();

    await state.updateMood('👿');

    // In-memory state restored completely.
    expect(state.userMood, '😐');
    expect(state.recentEmojis, ['😄', '🥰']);
    expect(state.timeline.single.id, 7);
    expect(state.timeline.single.emoji, '😐');

    // Cache was never written optimistically, so it still holds pre-update
    // data — no failed emoji, no phantom timeline entry.
    expect(await StorageService.getMood('me'), '😐');
    expect(await StorageService.getRecentEmojis(), ['😄', '🥰']);
    expect((await StorageService.getTimeline()).map((e) => e.id), [7]);
  });

  test(
      'updateMood never persists or shows the optimistic phantom; success adds '
      'the server-confirmed entry (F-SC14)', () async {
    final update = Completer<ResultWrapper<MoodEntry>>();
    final state = MoodState(repository: _GatedMoodUpdateRepository(update));

    await StorageService.saveMood('me', '😐');
    await StorageService.saveRecentEmojis(['😄']);
    await StorageService.saveTimeline([
      MoodEntry(
        id: 7,
        userId: 42,
        emoji: '😐',
        createdAt: '2026-05-01T00:00:00.000Z',
      ),
    ]);
    await state.initMoodScreen();

    final flight = state.updateMood('🔥');
    // Let the optimistic portion run; the network future is still held.
    await pumpEventQueue();

    // While in flight, the cache must still hold the pre-update state.
    expect(await StorageService.getMood('me'), '😐');
    expect(await StorageService.getRecentEmojis(), ['😄']);
    expect((await StorageService.getTimeline()).map((e) => e.id), [7]);
    expect(state.timeline.map((e) => e.id), [7],
        reason: 'no phantom id:0 entry before the server confirms');

    update.complete(Success(MoodEntry(
      id: 1,
      userId: 42,
      emoji: '🔥',
      createdAt: '2026-05-10T00:00:00.000Z',
    )));
    await flight;

    expect(state.userMood, '🔥');
    final persisted = await StorageService.getTimeline();
    expect(persisted.map((e) => e.id), [1, 7]);
    expect(persisted.first.userId, 42);
    expect(persisted.first.emoji, '🔥');
    expect(await StorageService.getMood('me'), '🔥');
    expect(await StorageService.getRecentEmojis(), contains('🔥'));
  });

  test('the first mood is added to the timeline only with the server timestamp',
      () async {
    final update = Completer<ResultWrapper<MoodEntry>>();
    final state = MoodState(repository: _GatedMoodUpdateRepository(update));

    expect(state.timeline, isEmpty);

    final flight = state.updateMood('🔥');
    await pumpEventQueue();

    expect(state.timeline, isEmpty,
        reason: 'no undated provisional entry before the server confirms');
    expect(state.userMood, '🔥',
        reason: 'the selected mood is still optimistic');

    update.complete(Success(MoodEntry(
      id: 11,
      userId: 42,
      emoji: '🔥',
      createdAt: '2026-05-10T09:30:00.000Z',
    )));
    await flight;

    expect(state.timeline.single.id, 11);
    expect(state.timeline.single.createdAt, '2026-05-10T09:30:00.000Z');
    expect(AppDateUtils.tryParse(state.timeline.single.createdAt), isNotNull);
  });

  group('timeline pagination (network path)', () {
    MoodEntry entry(int id) => MoodEntry(
          id: id,
          userId: 42,
          emoji: 'e$id',
          createdAt: DateTime.utc(2026, 5, id).toIso8601String(),
        );

    test('fetchTimeline stores a defensive copy, not the repository list',
        () async {
      final repo = _PagedMoodRepository(pageSize: 4);
      final state = MoodState(repository: repo);

      await state.fetchTimeline(epoch: CacheService.checkpointEpoch);

      // The state took its own copy, so mutating the repository's list cannot
      // corrupt the state (and vice versa).
      expect(state.timeline.map((e) => e.id), [1, 2, 3, 4]);
      expect(state.hasMoreTimeline, isTrue,
          reason: 'a full page of 4 means there may be more');

      // Feed a second page through the optimistic in-place insert path: with an
      // aliased (possibly unmodifiable) list this would throw.
      expect(() => state.loadMoreTimeline(), returnsNormally);
      await pumpEventQueue();
      expect(state.timeline.map((e) => e.id), [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(repo.offsets, [0, 4],
          reason: 'the second page must request the current offset');
      expect(state.hasMoreTimeline, isTrue);
    });

    test('loadMoreTimeline appends and stops on a short page', () async {
      final repo = _PagedMoodRepository(pageSize: 2);
      final state = MoodState(repository: repo);

      await state.fetchTimeline(epoch: CacheService.checkpointEpoch);
      // 2 < 4 -> the page was short, so there is nothing left to page.
      expect(state.hasMoreTimeline, isFalse);

      await state.loadMoreTimeline();
      await pumpEventQueue();

      expect(state.timeline.map((e) => e.id), [1, 2, 3, 4]);
      expect(state.hasMoreTimeline, isFalse,
          reason: 'a short page means the timeline is exhausted');
      // Persisted state must match the in-memory list, not just the last page.
      expect(
          (await StorageService.getTimeline()).map((e) => e.id), [1, 2, 3, 4]);
    });

    test('a cached page of exactly the page size reports more, not fewer',
        () async {
      // Regression: the cache path used `>` instead of `>=`, so a cold start
      // with exactly one full page locked the user out of older entries.
      await StorageService.saveTimeline(
          [entry(1), entry(2), entry(3), entry(4)]);

      final repo = _PagedMoodRepository(pageSize: 4);
      final state = MoodState(repository: repo);
      // No user id in storage -> `_hasMoodChanges` returns false, so
      // `initMoodScreen` deterministically takes the cache path only.
      await state.initMoodScreen();

      expect(state.timeline, hasLength(4));
      expect(state.hasMoreTimeline, isTrue);
      expect(repo.offsets, isEmpty,
          reason: 'precondition: the network path must not have run');
    });

    test('a cached short page reports no more', () async {
      await StorageService.saveTimeline([entry(1), entry(2), entry(3)]);

      final state = MoodState(repository: _PagedMoodRepository(pageSize: 4));
      await state.initMoodScreen();

      expect(state.hasMoreTimeline, isFalse);
    });

    test('loadMoreTimeline continues from a cache-loaded page', () async {
      // End-to-end pagination: the cached page is followed by a network page,
      // which is the flow the `>=` fix enables on a cold start.
      await StorageService.saveTimeline(
          [entry(1), entry(2), entry(3), entry(4)]);
      final repo = _PagedMoodRepository(pageSize: 4);

      final state = MoodState(repository: repo);
      await state.initMoodScreen();
      expect(state.timeline.map((e) => e.id), [1, 2, 3, 4]);

      await state.loadMoreTimeline();
      await pumpEventQueue();

      expect(repo.offsets, [4],
          reason: 'paging must resume after the 4 cached entries');
      expect(state.timeline.map((e) => e.id), [1, 2, 3, 4, 5, 6, 7, 8]);
    });

    test('a full refetch keeps the older pages instead of collapsing to 4',
        () async {
      var refetched = false;
      final repo = _PagedMoodRepository(
        pageSize: 4,
        emojiFor: (id) => refetched && id <= 4 ? 'fresh$id' : 'e$id',
      );
      final state = MoodState(repository: repo);

      await state.fetchTimeline(epoch: CacheService.checkpointEpoch);
      await state.loadMoreTimeline();
      await pumpEventQueue();
      await state.loadMoreTimeline();
      await pumpEventQueue();
      expect(state.timeline.map((e) => e.id),
          [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]);

      // A full refetch (init, pull-to-refresh, partner activity) returns the
      // first page again; the 8 older entries must survive.
      refetched = true;
      await state.fetchTimeline(epoch: CacheService.checkpointEpoch);

      expect(state.timeline.map((e) => e.id),
          [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]);
      expect(state.timeline.first.emoji, 'fresh1',
          reason: 'the fresh page leads the merged history');
      expect((await StorageService.getTimeline()).map((e) => e.id),
          [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12],
          reason: 'the cache must hold the merged list, not just the page');

      await state.loadMoreTimeline();
      await pumpEventQueue();
      expect(repo.offsets.last, 12,
          reason: 'paging resumes after the merged history');
      expect(state.timeline.map((e) => e.id),
          [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]);
    });

    test('a refetch with only the first page loaded replaces it', () async {
      await StorageService.saveTimeline(
          [entry(1), entry(2), entry(3), entry(4)]);
      final repo = _PagedMoodRepository(pageSize: 4, idBase: 100);
      final state = MoodState(repository: repo);
      await state.initMoodScreen();
      expect(state.timeline.map((e) => e.id), [1, 2, 3, 4],
          reason: 'precondition: the cached first page is loaded');

      await state.fetchTimeline(epoch: CacheService.checkpointEpoch);

      expect(state.timeline.map((e) => e.id), [100, 101, 102, 103],
          reason: 'a shifted first page must not merge with the stale page');
      expect((await StorageService.getTimeline()).map((e) => e.id),
          [100, 101, 102, 103]);

      await state.loadMoreTimeline();
      await pumpEventQueue();
      expect(repo.offsets.last, 4,
          reason: 'paging resumes right after the replaced page');
    });
  });

  group('concurrent mood fetches (48.5)', () {
    test('overlapping initHome calls share one network fetch', () async {
      await StorageService.saveUserId(42);
      await StorageService.savePartner(77, 'Partner');
      final repo = _GatedInitHomeMoodRepository();
      final state = MoodState(repository: repo);

      final first = state.initHome();
      final second = state.initHome();
      await Future.wait([first, second]).timeout(const Duration(seconds: 5));
      await repo.myStarted.future.timeout(const Duration(seconds: 5));

      expect(repo.hasNewMoodsCalls, 1);
      expect(repo.myCalls, 1);
      expect(repo.partnerCalls, 1);

      repo.myGate.complete();
      repo.partnerGate.complete();
      await pumpEventQueue();
      expect(state.userMood, '😄');
      expect(state.partnerMood, '🥰');

      state.clear();
    });

    test('older gated my-mood response cannot overwrite newer state or cache',
        () async {
      final repo = _SequencedMyMoodRepository(
        gates: [Completer<void>(), Completer<void>()],
        started: [Completer<void>(), Completer<void>()],
        emojis: ['😄', '😡'],
      );
      final state = MoodState(repository: repo);

      final older = state.fetchMyMood();
      await repo.started[0].future.timeout(const Duration(seconds: 5));
      final newer = state.fetchMyMood();
      await repo.started[1].future.timeout(const Duration(seconds: 5));

      repo.gates[1].complete();
      await newer.timeout(const Duration(seconds: 5));
      expect(state.userMood, '😡');
      expect(await StorageService.getMood('me'), '😡');

      repo.gates[0].complete();
      await older.timeout(const Duration(seconds: 5));

      expect(state.userMood, '😡');
      expect(await StorageService.getMood('me'), '😡',
          reason: 'the stale response must not overwrite the newer cache');

      state.clear();
    });

    test(
        'older gated timeline response cannot overwrite newer history or '
        'checkpoint', () async {
      final repo = _SequencedTimelineRepository(
        gates: [Completer<void>(), Completer<void>()],
        started: [Completer<void>(), Completer<void>()],
        ids: [
          [1, 2],
          [9, 10],
        ],
      );
      final state = MoodState(repository: repo);

      final older =
          state.fetchTimeline(epoch: CacheService.checkpointEpoch);
      await repo.started[0].future.timeout(const Duration(seconds: 5));
      final newer =
          state.fetchTimeline(epoch: CacheService.checkpointEpoch);
      await repo.started[1].future.timeout(const Duration(seconds: 5));

      repo.gates[1].complete();
      await newer.timeout(const Duration(seconds: 5));
      expect(state.timeline.map((e) => e.id), [9, 10]);
      expect((await StorageService.getTimeline()).map((e) => e.id), [9, 10]);
      final newerCheckpoint =
          await CacheService.getCheckpoint(CacheService.kMoods);

      repo.gates[0].complete();
      await older.timeout(const Duration(seconds: 5));

      expect(state.timeline.map((e) => e.id), [9, 10]);
      expect((await StorageService.getTimeline()).map((e) => e.id), [9, 10]);
      expect(await CacheService.getCheckpoint(CacheService.kMoods),
          newerCheckpoint);

      state.clear();
    });
  });
}

class _GatedInitHomeMoodRepository extends MoodRepository {
  final Completer<void> myGate = Completer<void>();
  final Completer<void> partnerGate = Completer<void>();
  final Completer<void> myStarted = Completer<void>();
  int hasNewMoodsCalls = 0;
  int myCalls = 0;
  int partnerCalls = 0;

  @override
  Future<bool> hasNewMoods(int uid, int? partnerId) async {
    hasNewMoodsCalls++;
    return true;
  }

  @override
  Future<ResultWrapper<MoodResponse>> fetchMyMood() async {
    myCalls++;
    if (!myStarted.isCompleted) myStarted.complete();
    await myGate.future;
    return Success(MoodResponse(success: true, emoji: '😄'));
  }

  @override
  Future<ResultWrapper<MoodResponse>> fetchPartnerMood() async {
    partnerCalls++;
    await partnerGate.future;
    return Success(MoodResponse(success: true, emoji: '🥰'));
  }
}

class _SequencedMyMoodRepository extends MoodRepository {
  _SequencedMyMoodRepository({
    required this.gates,
    required this.started,
    required this.emojis,
  });

  final List<Completer<void>> gates;
  final List<Completer<void>> started;
  final List<String> emojis;
  int _calls = 0;

  @override
  Future<ResultWrapper<MoodResponse>> fetchMyMood() async {
    final call = _calls++;
    started[call].complete();
    await gates[call].future;
    return Success(MoodResponse(success: true, emoji: emojis[call]));
  }
}

class _SequencedTimelineRepository extends MoodRepository {
  _SequencedTimelineRepository({
    required this.gates,
    required this.started,
    required this.ids,
  });

  final List<Completer<void>> gates;
  final List<Completer<void>> started;
  final List<List<int>> ids;
  int _calls = 0;

  @override
  Future<ResultWrapper<List<MoodEntry>>> fetchTimeline(
      {int limit = 4, int offset = 0}) async {
    final call = _calls++;
    started[call].complete();
    await gates[call].future;
    return Success<List<MoodEntry>>([
      for (final id in ids[call])
        MoodEntry(
          id: id,
          userId: 42,
          emoji: 'e$id',
          createdAt: DateTime.utc(2026, 5, id).toIso8601String(),
        ),
    ]);
  }
}

/// Serves deterministic, page-sized timeline slices and records the offsets it
/// was asked for, so pagination can be asserted without a live backend.
class _PagedMoodRepository extends MoodRepository {
  _PagedMoodRepository({
    required this.pageSize,
    this.emojiFor,
    this.idBase = 1,
  });

  /// Required rather than defaulted: every test states the page size it is
  /// asserting against instead of silently relying on a default.
  final int pageSize;
  final String Function(int id)? emojiFor;
  final int idBase;
  final List<int> offsets = <int>[];

  @override
  Future<ResultWrapper<List<MoodEntry>>> fetchTimeline(
      {int limit = 4, int offset = 0}) async {
    offsets.add(offset);
    final slice = <MoodEntry>[
      for (var i = idBase + offset; i < idBase + offset + pageSize; i++)
        MoodEntry(
          id: i,
          userId: 42,
          emoji: emojiFor?.call(i) ?? 'e$i',
          // Newest first, like the server's `created_at DESC` ordering.
          createdAt:
              DateTime.utc(2027).subtract(Duration(days: i)).toIso8601String(),
        ),
    ];
    return Success<List<MoodEntry>>(slice);
  }
}

class _GatedMoodUpdateRepository extends MoodRepository {
  _GatedMoodUpdateRepository(this.updateCompletion);

  final Completer<ResultWrapper<MoodEntry>> updateCompletion;

  @override
  Future<ResultWrapper<MoodEntry>> updateMood(String emojiChar) {
    return updateCompletion.future;
  }
}

class ConfigurableFakeMoodRepository extends MoodRepository {
  final ResultWrapper<MoodResponse>? fetchResult;
  final ResultWrapper<MoodEntry>? updateResult;

  ConfigurableFakeMoodRepository({this.fetchResult, this.updateResult});

  @override
  Future<ResultWrapper<MoodResponse>> fetchMyMood() async {
    return fetchResult ?? Success(MoodResponse(success: true, emoji: '😄'));
  }

  @override
  Future<ResultWrapper<MoodResponse>> fetchPartnerMood() async {
    return Success(MoodResponse(success: true, emoji: '🥰'));
  }

  @override
  Future<ResultWrapper<List<String>>> fetchRecentCoupleEmojis() async {
    return const Success<List<String>>([]);
  }

  @override
  Future<ResultWrapper<MoodEntry>> updateMood(String emojiChar) async {
    return updateResult ?? const NetworkError();
  }
}
