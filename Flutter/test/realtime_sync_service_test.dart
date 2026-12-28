import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'package:justus/all_imports.dart';

import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/realtime_payload_factory.dart';

class _MockSupabaseClient extends Mock implements sb.SupabaseClient {}

class _MockRealtimeChannel extends Mock implements sb.RealtimeChannel {}

class _MockRealtimeClient extends Mock implements sb.RealtimeClient {}

class _MockGoTrueClient extends Mock implements sb.GoTrueClient {}

class _MockAuthState extends Mock implements AuthState {}

class _MockPartnerState extends Mock implements PartnerState {}

class _MockProfileState extends Mock implements ProfileState {}

class _MockDriveState extends Mock implements DriveState {}

class _MockGameState extends Mock implements GameState {}

class _MockBucketState extends Mock implements BucketState {}

class _MockHomepageState extends Mock implements HomepageState {}

/// Real `MoodRepository` without a network: the counters prove which refetch
/// path the pipeline chose, and the returned values prove the state really
/// changed.
class _FakeMoodRepository extends MoodRepository {
  final String partnerEmoji = 'partner-emoji';
  int fetchPartnerMoodCalls = 0;
  int fetchMyMoodCalls = 0;
  int fetchRecentCoupleEmojisCalls = 0;
  int fetchTimelineCalls = 0;

  @override
  Future<ResultWrapper<MoodResponse>> fetchPartnerMood() async {
    fetchPartnerMoodCalls++;
    return Success(MoodResponse(
      success: true,
      emoji: partnerEmoji,
      createdAt: '2026-05-02T00:00:00.000Z',
    ));
  }

  @override
  Future<ResultWrapper<MoodResponse>> fetchMyMood() async {
    fetchMyMoodCalls++;
    return Success(MoodResponse(success: true, emoji: 'my-emoji'));
  }

  @override
  Future<ResultWrapper<List<String>>> fetchRecentCoupleEmojis() async {
    fetchRecentCoupleEmojisCalls++;
    return const Success<List<String>>([]);
  }

  @override
  Future<ResultWrapper<List<MoodEntry>>> fetchTimeline({
    int limit = 4,
    int offset = 0,
  }) async {
    fetchTimelineCalls++;
    return const Success<List<MoodEntry>>([]);
  }
}

/// Long enough to clear the 120 ms mood batch and the 150 ms refetch debounce.
const _afterDebounce = Duration(milliseconds: 400);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(_MockRealtimeChannel() as sb.RealtimeChannel);
    registerFallbackValue(const <DriveItemTombstone>[]);
  });

  late _MockSupabaseClient client;
  late _MockRealtimeChannel channel;
  late _MockRealtimeClient realtimeClient;
  late _MockGoTrueClient goTrue;
  late StreamController<sb.AuthState> authChanges;
  late Map<String, void Function(sb.PostgresChangePayload)> callbacks;
  late void Function(sb.RealtimeSubscribeStatus, Object?)? statusCallback;

  late RealtimeSyncService service;
  late _FakeMoodRepository moodRepository;
  late MoodState moodState;
  late _MockGameState game;
  late _MockBucketState bucket;
  late _MockHomepageState home;
  late _MockPartnerState partnerState;
  late _MockAuthState authState;
  late _MockDriveState driveState;
  late _MockProfileState profileState;

  /// Configure the identity, then subscribe without waiting for the reconnect
  /// backoff timer (`refreshChannel` cancels it and subscribes right away).
  Future<void> connect() async {
    service.configure(userId: 42, partnerId: 77, partnershipId: 9001);
    await service.refreshChannel();
    statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
    await pumpEventQueue();
  }

  /// Same as [connect], for `testWidgets` where the fake clock only advances
  /// through `tester.pump()` (so `pumpEventQueue()` would never return).
  Future<void> connectWith(WidgetTester tester) async {
    service.configure(userId: 42, partnerId: 77, partnershipId: 9001);
    await service.refreshChannel();
    statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
    await tester.pump();
  }

  void emit(
    String table,
    sb.PostgresChangeEvent eventType, {
    Map<String, dynamic> newRecord = const {},
    Map<String, dynamic> oldRecord = const {},
    DateTime? at,
  }) {
    callbacks[table]!.call(realtimePayload(
      table: table,
      eventType: eventType,
      newRecord: newRecord,
      oldRecord: oldRecord,
      commitTimestamp: at ?? DateTime.utc(2026),
    ));
  }

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();

    callbacks = {};
    statusCallback = null;

    channel = _MockRealtimeChannel();
    // `event: all` is matched literally on purpose: every table must be
    // subscribed for all four event types.
    when(() => channel.onPostgresChanges(
          event: sb.PostgresChangeEvent.all,
          schema: any(named: 'schema'),
          table: any(named: 'table'),
          callback: any(named: 'callback'),
        )).thenAnswer((invocation) {
      final named = invocation.namedArguments;
      callbacks[named[#table] as String] =
          named[#callback] as void Function(sb.PostgresChangePayload);
      return channel;
    });
    when(() => channel.subscribe(any())).thenAnswer((invocation) {
      statusCallback = invocation.positionalArguments[0] as void Function(
          sb.RealtimeSubscribeStatus, Object?)?;
      return channel;
    });

    authChanges = StreamController<sb.AuthState>.broadcast();
    goTrue = _MockGoTrueClient();
    when(() => goTrue.onAuthStateChange).thenAnswer((_) => authChanges.stream);

    realtimeClient = _MockRealtimeClient();
    when(() => realtimeClient.setAuth(any())).thenAnswer((_) async {});

    client = _MockSupabaseClient();
    when(() => client.channel(any())).thenReturn(channel);
    when(() => client.realtime).thenReturn(realtimeClient);
    when(() => client.auth).thenReturn(goTrue);
    when(() => client.removeChannel(any())).thenAnswer((_) async => 'removed');

    moodRepository = _FakeMoodRepository();
    moodState = MoodState(repository: moodRepository);

    game = _MockGameState();
    when(() => game.handleQuestionInsert(any())).thenAnswer((_) async {});
    when(() => game.handleQuestionUpdate(any())).thenAnswer((_) async {});
    when(() => game.handleAnswerInsert(any())).thenAnswer((_) async {});
    when(() => game.handleAnswerUpdate(any())).thenAnswer((_) async {});
    when(() => game.handleAnswerDelete(any())).thenAnswer((_) async {});
    when(() => game.handleQuestionDelete(any())).thenAnswer((_) async {});

    bucket = _MockBucketState();
    when(() => bucket.applyRealtimeEvent(
          eventType: any(named: 'eventType'),
          newRecord: any(named: 'newRecord'),
          oldRecord: any(named: 'oldRecord'),
        )).thenAnswer((_) async {});

    home = _MockHomepageState();
    when(() => home.addMissYou(rowId: any(named: 'rowId'))).thenReturn(null);
    when(() => home.refreshFromRealtime()).thenAnswer((_) async {});

    // Every state that takes part in `refreshAll()` (fired once the channel
    // reports `subscribed`) must answer, otherwise the refresh throws.
    partnerState = _MockPartnerState();
    when(partnerState.refreshFromRealtime).thenAnswer((_) async {});
    authState = _MockAuthState();
    when(authState.refreshPartnershipFromRealtime).thenAnswer((_) async {});
    when(authState.fetchInvitations).thenAnswer((_) async {});
    when(() => bucket.refreshFromRealtime()).thenAnswer((_) async {});
    when(() => game.refreshFromRealtime()).thenAnswer((_) async {});
    driveState = _MockDriveState();
    when(driveState.refreshFromRealtime).thenAnswer((_) async {});
    when(() => driveState.applyTombstones(any()))
        .thenAnswer((_) async => true);
    when(driveState.waitForInFlightUploads).thenAnswer((_) async {});
    when(() => driveState.containsItem(any())).thenReturn(false);
    profileState = _MockProfileState();
    when(() => profileState.loadProfile(force: any(named: 'force')))
        .thenAnswer((_) async {});
    when(profileState.clearPartnerProfile).thenReturn(null);
    when(profileState.refreshFromRealtime).thenAnswer((_) async {});

    service = RealtimeSyncService(
      authState: authState,
      moodState: moodState,
      homepageState: home,
      partnerState: partnerState,
      bucketState: bucket,
      gameState: game,
      driveState: driveState,
      profileState: profileState,
      client: client,
    );
  });

  tearDown(() async {
    await service.dispose();
    await authChanges.close();
    moodState.clear();
  });

  group('RealtimeSyncService binding wiring', () {
    test('the first channel binds all nine tables to their handlers', () async {
      await connect();

      expect(callbacks.keys.toSet(), {
        'moods',
        'partnerships',
        'missyou',
        'bucket_items',
        'game_questions',
        'game_answers',
        'drive_items',
        'drive_item_reactions',
        'user_profiles',
      });
      verify(() => client.channel('justus-sync-42-1')).called(1);
    });

    test('an identity change opens a new channel instead of reusing it',
        () async {
      await connect();

      service.configure(userId: 42, partnerId: 77, partnershipId: 4242);
      await service.refreshChannel();

      verify(() => client.channel('justus-sync-42-2')).called(1);
      // The stale generation must be removed before resubscribing.
      verify(() => client.removeChannel(channel)).called(1);
    });

    test('the lazy factory resolves feature states only for their own events',
        () async {
      final resolved = <String>{};
      final lazyService = RealtimeSyncService.lazy(
        authState: authState,
        moodState: () {
          resolved.add('mood');
          return moodState;
        },
        homepageState: () {
          resolved.add('homepage');
          return home;
        },
        partnerState: partnerState,
        bucketState: () {
          resolved.add('bucket');
          return bucket;
        },
        gameState: () {
          resolved.add('game');
          return game;
        },
        driveState: () {
          resolved.add('drive');
          return driveState;
        },
        profileState: () {
          resolved.add('profile');
          return profileState;
        },
        client: client,
      );
      addTearDown(lazyService.dispose);

      lazyService.configure(userId: 42, partnerId: 77, partnershipId: 9001);
      await lazyService.refreshChannel();
      lazyService.suppress();

      expect(resolved, {'profile'});
      lazyService.resume(refresh: false);

      emit('game_questions', sb.PostgresChangeEvent.insert,
          newRecord: {'id': 5, 'partnership_id': 9001});
      emit('bucket_items', sb.PostgresChangeEvent.insert,
          newRecord: {'id': 3, 'partnership_id': 9001});
      await pumpEventQueue();

      expect(resolved, {'bucket', 'game', 'profile'});
    });
  });

  group('RealtimeSyncService payload pipeline (channel -> handler -> state)',
      () {
    test('a partner mood insert refreshes the real MoodState', () async {
      await connect();
      // The connect-time refresh already refetched everything once: the event
      // must add exactly one partner refresh of its own.
      final partnerCallsBefore = moodRepository.fetchPartnerMoodCalls;
      final myCallsBefore = moodRepository.fetchMyMoodCalls;

      emit('moods', sb.PostgresChangeEvent.insert,
          newRecord: {'id': 1, 'user_id': 77, 'emoji_char': 'partner-emoji'});
      await Future<void>.delayed(_afterDebounce);

      expect(moodRepository.fetchPartnerMoodCalls, partnerCallsBefore + 1);
      expect(moodState.partnerMood, 'partner-emoji',
          reason: 'the real state must hold the fetched value');
      expect(moodRepository.fetchMyMoodCalls, myCallsBefore,
          reason: "a partner's change must not refetch our own mood");
    });

    test('a burst of partner mood inserts coalesces into one refetch',
        () async {
      await connect();
      final partnerCallsBefore = moodRepository.fetchPartnerMoodCalls;

      for (var i = 1; i <= 3; i++) {
        emit('moods', sb.PostgresChangeEvent.insert,
            newRecord: {'id': i, 'user_id': 77}, at: DateTime.utc(2026, 1, i));
      }
      await Future<void>.delayed(_afterDebounce);

      expect(moodRepository.fetchPartnerMoodCalls, partnerCallsBefore + 1,
          reason: 'the trailing-edge batch must collapse the burst');
    });

    test('a game_questions insert reaches the game state without a debounce',
        () async {
      await connect();

      emit('game_questions', sb.PostgresChangeEvent.insert,
          newRecord: {'id': 5, 'partnership_id': 9001});
      await pumpEventQueue();

      verify(() => game.handleQuestionInsert(any())).called(1);
    });

    test('a replayed missyou insert reaches the counter once', () async {
      await connect();

      emit('missyou', sb.PostgresChangeEvent.insert,
          newRecord: {'id': 7, 'partnership_id': 9001, 'user_id': 77});
      emit('missyou', sb.PostgresChangeEvent.insert,
          newRecord: {'id': 7, 'partnership_id': 9001, 'user_id': 77});
      await pumpEventQueue();

      verify(() => home.addMissYou(rowId: 7)).called(1);
    });

    test("another partnership's bucket row never reaches the state", () async {
      await connect();

      emit('bucket_items', sb.PostgresChangeEvent.insert,
          newRecord: {'id': 3, 'partnership_id': 4});
      await pumpEventQueue();

      verifyNever(() => bucket.applyRealtimeEvent(
            eventType: any(named: 'eventType'),
            newRecord: any(named: 'newRecord'),
            oldRecord: any(named: 'oldRecord'),
          ));
    });

    test('a PK-only partnership DELETE triggers a PartnershipState refresh',
        () async {
      await connect();
      clearInteractions(partnerState);

      emit('partnerships', sb.PostgresChangeEvent.delete,
          oldRecord: {'id': 9001});
      await Future<void>.delayed(_afterDebounce);

      verify(partnerState.refreshFromRealtime).called(1);
    });

    test(
      'a partnership metadata UPDATE refreshes PartnerState, AuthState and ProfileState',
      () async {
        await connect();
        clearInteractions(profileState);
        clearInteractions(partnerState);
        clearInteractions(authState);

        emit('partnerships', sb.PostgresChangeEvent.update, newRecord: {
          'id': 9001,
          'user_id_1': 42,
          'status': 'accepted',
          'couple_emojis': '💜',
          'anniversary_date': '2025-02-14',
        });
        await Future<void>.delayed(_afterDebounce);

        verify(partnerState.refreshFromRealtime).called(1);
        verify(authState.refreshPartnershipFromRealtime).called(1);
        verify(profileState.refreshFromRealtime).called(1);
      },
    );

    test(
      'an anniversary_date UPDATE refreshes PartnerState, AuthState and ProfileState',
      () async {
        await connect();
        clearInteractions(profileState);
        clearInteractions(partnerState);
        clearInteractions(authState);

        emit('partnerships', sb.PostgresChangeEvent.update, newRecord: {
          'id': 9001,
          'user_id_1': 42,
          'status': 'accepted',
          'anniversary_date': '2024-10-12',
        });
        await Future<void>.delayed(_afterDebounce);

        verify(partnerState.refreshFromRealtime).called(1);
        verify(authState.refreshPartnershipFromRealtime).called(1);
        verify(profileState.refreshFromRealtime).called(1);
      },
    );

    test('a cancelled partnership UPDATE triggers the full refresh path',
        () async {
      await connect();
      clearInteractions(profileState);
      clearInteractions(partnerState);
      clearInteractions(authState);

      emit('partnerships', sb.PostgresChangeEvent.update, newRecord: {
        'id': 9001,
        'user_id_1': 42,
        'status': 'cancelled',
      });
      await Future<void>.delayed(_afterDebounce);

      verify(partnerState.refreshFromRealtime).called(1);
      verify(authState.refreshPartnershipFromRealtime).called(1);
      verify(profileState.refreshFromRealtime).called(1);
    });

    test('an unpaired partnership acceptance UPDATE triggers full refresh',
        () async {
      service.configure(userId: 42, partnerId: null, partnershipId: null);
      await service.refreshChannel();
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await pumpEventQueue();
      clearInteractions(profileState);
      clearInteractions(partnerState);
      clearInteractions(authState);

      emit('partnerships', sb.PostgresChangeEvent.update, newRecord: {
        'id': 9001,
        'user_id_1': 42,
        'user_id_2': 77,
        'status': 'accepted',
      });
      await Future<void>.delayed(_afterDebounce);

      verify(authState.fetchInvitations).called(1);
      verify(partnerState.refreshFromRealtime).called(1);
      verify(authState.refreshPartnershipFromRealtime).called(1);
      verify(profileState.refreshFromRealtime).called(1);
    });
  });

  group('RealtimeSyncService drive tombstone batching (41.8)', () {
    Map<String, dynamic> softDeleted(int id, {String? name}) => {
          'id': id,
          'partnership_id': 9001,
          'name': name ?? 'uploads/$id.png',
          'deleted_at': '2026-02-01T00:00:00.000Z',
        };

    test('a tombstone-only burst reaches applyTombstones without a refresh',
        () async {
      await connect();
      clearInteractions(driveState);

      emit('drive_items', sb.PostgresChangeEvent.update,
          newRecord: softDeleted(1),
          oldRecord: {'id': 1, 'partnership_id': 9001},
          at: DateTime.utc(2026, 2));
      emit('drive_items', sb.PostgresChangeEvent.update,
          newRecord: softDeleted(2),
          oldRecord: {'id': 2, 'partnership_id': 9001},
          at: DateTime.utc(2026, 2, 2));
      await Future<void>.delayed(_afterDebounce);

      final captured =
          verify(() => driveState.applyTombstones(captureAny())).captured;
      expect(captured, hasLength(1));
      final batch = captured.single as Iterable<DriveItemTombstone>;
      expect(batch.map((t) => t.id).toSet(), {1, 2});
      verifyNever(driveState.refreshFromRealtime);
    });

    test('a mixed tombstone and partner insert burst refreshes exactly once',
        () async {
      await connect();
      clearInteractions(driveState);

      emit('drive_items', sb.PostgresChangeEvent.update,
          newRecord: softDeleted(3),
          oldRecord: {'id': 3, 'partnership_id': 9001},
          at: DateTime.utc(2026, 3));
      emit('drive_items', sb.PostgresChangeEvent.insert,
          newRecord: {'id': 4, 'partnership_id': 9001, 'name': 'uploads/4.png'},
          at: DateTime.utc(2026, 3, 2));
      await Future<void>.delayed(_afterDebounce);

      verify(() => driveState.applyTombstones(any())).called(1);
      verify(driveState.waitForInFlightUploads).called(1);
      verify(driveState.refreshFromRealtime).called(1);
    });

    test('an own upload INSERT burst performs no refresh', () async {
      when(() => driveState.containsItem(4)).thenReturn(true);
      await connect();
      clearInteractions(driveState);

      emit('drive_items', sb.PostgresChangeEvent.insert,
          newRecord: {'id': 4, 'partnership_id': 9001, 'name': 'uploads/4.png'},
          at: DateTime.utc(2026, 3, 3));
      await Future<void>.delayed(_afterDebounce);

      verify(driveState.waitForInFlightUploads).called(1);
      verifyNever(() => driveState.applyTombstones(any()));
      verifyNever(driveState.refreshFromRealtime);
    });

    test('suppress() drops a pending tombstone batch', () async {
      await connect();
      clearInteractions(driveState);

      emit('drive_items', sb.PostgresChangeEvent.update,
          newRecord: softDeleted(5),
          oldRecord: {'id': 5, 'partnership_id': 9001},
          at: DateTime.utc(2026, 4));
      service.suppress();
      await Future<void>.delayed(_afterDebounce);

      verifyNever(() => driveState.applyTombstones(any()));
    });

    test('an identity change drops a pending tombstone batch', () async {
      await connect();
      clearInteractions(driveState);

      emit('drive_items', sb.PostgresChangeEvent.update,
          newRecord: softDeleted(6),
          oldRecord: {'id': 6, 'partnership_id': 9001},
          at: DateTime.utc(2026, 5));
      service.configure(userId: 42, partnerId: 78, partnershipId: 9002);
      await Future<void>.delayed(_afterDebounce);

      verifyNever(() => driveState.applyTombstones(any()));
    });
  });

  group('RealtimeSyncService connection lifecycle', () {
    test('a token refresh is left to Supabase without resubscribing', () async {
      service.start();
      await connect();

      authChanges.add(const sb.AuthState(
        sb.AuthChangeEvent.tokenRefreshed,
        null,
      ));
      await pumpEventQueue();

      verifyNever(() => realtimeClient.setAuth(any()));
      verify(() => client.channel(any())).called(1);
      verifyNever(() => client.removeChannel(any()));
    });

    testWidgets(
        'signedOut disconnects immediately and stops reconnects and polling',
        (tester) async {
      service.start();
      await connectWith(tester);

      // Three failures activate the 15 s polling fallback before sign-out.
      statusCallback?.call(sb.RealtimeSubscribeStatus.closed, null);
      statusCallback?.call(sb.RealtimeSubscribeStatus.closed, null);
      await tester.pump();

      clearInteractions(partnerState);
      clearInteractions(client);

      authChanges.add(const sb.AuthState(
        sb.AuthChangeEvent.signedOut,
        null,
      ));
      await tester.pump();

      verify(() => client.removeChannel(channel)).called(1);

      await tester.pump(const Duration(seconds: 30));

      verifyNever(() => client.channel(any()));
      verifyNever(() => partnerState.refreshFromRealtime());
    });

    testWidgets(
        'lifecycle resume resubscribes with the current mode and refreshes',
        (tester) async {
      service.start();
      await connectWith(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      verify(() => client.removeChannel(channel)).called(1);

      clearInteractions(client);
      clearInteractions(partnerState);
      callbacks.clear();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 1400));

      // Reconnect keeps the paired mode's nine bindings.
      expect(callbacks.keys.toSet(), {
        'moods',
        'partnerships',
        'missyou',
        'bucket_items',
        'game_questions',
        'game_answers',
        'drive_items',
        'drive_item_reactions',
        'user_profiles',
      });
      verify(() => client.channel('justus-sync-42-2')).called(1);

      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump();

      verify(partnerState.refreshFromRealtime).called(1);
    });

    testWidgets(
        'an inactive -> resumed picker round trip keeps the channel and skips the refresh',
        (tester) async {
      service.start();
      await connectWith(tester);
      clearInteractions(client);
      clearInteractions(authState);
      clearInteractions(partnerState);
      clearInteractions(profileState);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 5));

      verifyNever(() => client.channel(any()));
      verifyNever(() => client.removeChannel(any()));
      verifyNever(partnerState.refreshFromRealtime);
      verifyNever(authState.refreshPartnershipFromRealtime);
      verifyNever(profileState.refreshFromRealtime);
    });

    testWidgets(
        'a drive picker resume reconnects without the global refresh and syncs only Drive',
        (tester) async {
      service.start();
      await connectWith(tester);
      clearInteractions(client);
      clearInteractions(authState);
      clearInteractions(partnerState);
      clearInteractions(profileState);
      clearInteractions(driveState);
      final moodCallsBefore = moodRepository.fetchPartnerMoodCalls;

      service.beginExternalActivity();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      verify(() => client.removeChannel(channel)).called(1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 1400));
      verify(() => client.channel('justus-sync-42-2')).called(1);
      service.endExternalActivity();

      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump();

      verify(driveState.refreshFromRealtime).called(1);
      verifyNever(partnerState.refreshFromRealtime);
      verifyNever(authState.refreshPartnershipFromRealtime);
      verifyNever(profileState.refreshFromRealtime);
      expect(moodRepository.fetchPartnerMoodCalls, moodCallsBefore);
    });

    testWidgets('an external-activity picker without suspension adds no sync',
        (tester) async {
      service.start();
      await connectWith(tester);
      clearInteractions(client);
      clearInteractions(driveState);

      service.beginExternalActivity();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 5));
      service.endExternalActivity();

      verifyNever(() => client.channel(any()));
      verifyNever(driveState.refreshFromRealtime);
    });

    testWidgets(
        'a drive picker scope does not suppress a later normal resume refresh',
        (tester) async {
      service.start();
      await connectWith(tester);
      clearInteractions(driveState);

      service.beginExternalActivity();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 1400));
      service.endExternalActivity();
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump();
      verify(driveState.refreshFromRealtime).called(1);

      clearInteractions(client);
      clearInteractions(partnerState);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 1400));
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump();

      verify(partnerState.refreshFromRealtime).called(1);
    });

    testWidgets('an identity change clears a pending external-activity scope',
        (tester) async {
      service.start();
      await connectWith(tester);

      service.beginExternalActivity();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      service.configure(userId: 42, partnerId: 78, partnershipId: 9002);
      clearInteractions(client);
      clearInteractions(partnerState);
      clearInteractions(driveState);
      callbacks.clear();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 1400));
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump();

      verify(partnerState.refreshFromRealtime).called(1);
      service.endExternalActivity();
    });

    testWidgets(
        'a lifecycle resume refresh survives a failed subscription and runs once on retry',
        (tester) async {
      service.start();
      await connectWith(tester);
      clearInteractions(partnerState);
      clearInteractions(driveState);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 1400));
      verify(() => client.channel('justus-sync-42-2')).called(1);
      verifyNever(partnerState.refreshFromRealtime);

      statusCallback?.call(sb.RealtimeSubscribeStatus.closed, null);
      await tester.pump();
      verifyNever(partnerState.refreshFromRealtime);
      verifyNever(driveState.refreshFromRealtime);

      await tester.pump(const Duration(milliseconds: 2600));
      verify(() => client.channel('justus-sync-42-3')).called(1);

      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump();
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump();

      verify(partnerState.refreshFromRealtime).called(1);
      verify(driveState.refreshFromRealtime).called(1);
    });

    testWidgets(
        'a drive picker resume retries without losing the targeted Drive sync',
        (tester) async {
      service.start();
      await connectWith(tester);
      clearInteractions(authState);
      clearInteractions(partnerState);
      clearInteractions(profileState);
      clearInteractions(driveState);
      final moodCallsBefore = moodRepository.fetchPartnerMoodCalls;

      service.beginExternalActivity();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 1400));
      verify(() => client.channel('justus-sync-42-2')).called(1);
      service.endExternalActivity();

      statusCallback?.call(sb.RealtimeSubscribeStatus.closed, null);
      await tester.pump();
      verifyNever(driveState.refreshFromRealtime);

      await tester.pump(const Duration(milliseconds: 2600));
      verify(() => client.channel('justus-sync-42-3')).called(1);

      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump();
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump();

      verify(driveState.refreshFromRealtime).called(1);
      verifyNever(partnerState.refreshFromRealtime);
      verifyNever(authState.refreshPartnershipFromRealtime);
      verifyNever(profileState.refreshFromRealtime);
      expect(moodRepository.fetchPartnerMoodCalls, moodCallsBefore);
    });

    testWidgets(
        'a failed resume refresh does not replay after an identity change',
        (tester) async {
      service.start();
      await connectWith(tester);
      clearInteractions(authState);
      clearInteractions(partnerState);
      clearInteractions(profileState);
      clearInteractions(driveState);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 350));

      service.configure(userId: 42, partnerId: 78, partnershipId: 9002);
      await tester.pump(const Duration(milliseconds: 1400));
      verify(() => client.channel('justus-sync-42-2')).called(1);

      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump();

      verifyNever(partnerState.refreshFromRealtime);
      verifyNever(authState.refreshPartnershipFromRealtime);
      verifyNever(profileState.refreshFromRealtime);
      verifyNever(driveState.refreshFromRealtime);
    });

    testWidgets('a pending resume refresh is discarded on dispose',
        (tester) async {
      service.start();
      await connectWith(tester);
      clearInteractions(client);
      clearInteractions(partnerState);
      clearInteractions(driveState);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 350));

      unawaited(service.dispose());
      await tester.pump(const Duration(seconds: 5));

      verifyNever(() => client.channel(any()));
      verifyNever(partnerState.refreshFromRealtime);
      verifyNever(driveState.refreshFromRealtime);
    });

    testWidgets('returning from hidden reconnects and refreshes exactly once',
        (tester) async {
      service.start();
      await connectWith(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      verify(() => client.removeChannel(channel)).called(1);

      clearInteractions(client);
      clearInteractions(partnerState);
      callbacks.clear();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 1400));

      verify(() => client.channel('justus-sync-42-2')).called(1);

      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump();

      verify(partnerState.refreshFromRealtime).called(1);
    });

    testWidgets(
        'an in-flight subscription cannot create a channel after signedOut',
        (tester) async {
      service.start();
      await connectWith(tester);

      final gate = Completer<String>();
      when(() => client.removeChannel(any())).thenAnswer((_) => gate.future);

      service.configure(userId: 42, partnerId: 77, partnershipId: 4242);
      await tester.pump(const Duration(seconds: 2));

      authChanges.add(const sb.AuthState(
        sb.AuthChangeEvent.signedOut,
        null,
      ));
      await tester.pump();

      gate.complete('removed');
      await tester.pump();

      verify(() => client.channel('justus-sync-42-1')).called(1);
      verifyNever(() => client.channel('justus-sync-42-2'));
    });

    testWidgets('an authenticated configure reconnects after signedOut',
        (tester) async {
      service.start();
      await connectWith(tester);

      authChanges.add(const sb.AuthState(
        sb.AuthChangeEvent.signedOut,
        null,
      ));
      await tester.pump();

      service.configure(userId: null, partnerId: null, partnershipId: null);
      await tester.pump();

      service.configure(userId: 42, partnerId: 77, partnershipId: 9001);
      await service.refreshChannel();
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump();

      verify(() => client.channel(any())).called(2);
    });

    test('dispose removes the channel and stops the auth listener', () async {
      service.start();
      await connect();

      await service.dispose();

      verify(() => client.removeChannel(channel)).called(1);
      verifyNever(() => realtimeClient.setAuth(any()));
    });
  });

  group('RealtimeSyncService reconnect backoff', () {
    testWidgets('a channel error schedules a reconnect that resubscribes',
        (tester) async {
      service.start();
      await connectWith(tester);

      statusCallback?.call(sb.RealtimeSubscribeStatus.closed, null);
      await tester.pump(const Duration(milliseconds: 1400));

      verify(() => client.channel('justus-sync-42-2')).called(1);
    });

    testWidgets(
        'a recovery before the timer fires cancels the pending reconnect',
        (tester) async {
      service.start();
      await connectWith(tester);

      statusCallback?.call(sb.RealtimeSubscribeStatus.closed, null);
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump(const Duration(seconds: 5));

      verify(() => client.channel(any())).called(1);
      verifyNever(() => client.removeChannel(any()));
    });

    testWidgets('a genuine failure after a recovery reconnects again',
        (tester) async {
      service.start();
      await connectWith(tester);

      statusCallback?.call(sb.RealtimeSubscribeStatus.closed, null);
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump(const Duration(seconds: 5));

      statusCallback?.call(sb.RealtimeSubscribeStatus.closed, null);
      await tester.pump(const Duration(milliseconds: 1400));

      verify(() => client.channel('justus-sync-42-2')).called(1);
    });
  });

  group('RealtimeSyncService unpaired mode', () {
    Future<void> connectUnpaired() async {
      service.configure(userId: 42, partnerId: null, partnershipId: null);
      await service.refreshChannel();
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await pumpEventQueue();
    }

    test('unauthenticated user never creates a Realtime channel', () async {
      service.configure(userId: null, partnerId: null, partnershipId: null);
      await service.refreshChannel();
      await pumpEventQueue();

      verifyNever(() => client.channel(any()));
      expect(callbacks, isEmpty);
    });

    test('unpaired user subscribes exclusively to partnerships', () async {
      await connectUnpaired();

      expect(callbacks.keys.toSet(), {'partnerships'});
      verify(() => client.channel('justus-sync-42-1')).called(1);
    });

    test('unpaired refreshChannel does not fetch couple-specific data',
        () async {
      await connectUnpaired();

      verify(authState.fetchInvitations).called(1);
      verify(partnerState.refreshFromRealtime).called(1);
      verify(authState.refreshPartnershipFromRealtime).called(1);

      expect(moodRepository.fetchPartnerMoodCalls, 0);
      expect(moodRepository.fetchMyMoodCalls, 0);
      verifyNever(() => home.refreshFromRealtime());
      verifyNever(() => bucket.refreshFromRealtime());
      verifyNever(() => game.refreshFromRealtime());
      verifyNever(driveState.refreshFromRealtime);
    });

    test(
        'send, accept and withdraw refresh invitations on both the sender and recipient device',
        () async {
      await connectUnpaired();
      clearInteractions(authState);
      clearInteractions(partnerState);
      when(authState.fetchInvitations).thenAnswer((_) async {});
      when(authState.refreshPartnershipFromRealtime).thenAnswer((_) async {});
      when(partnerState.refreshFromRealtime).thenAnswer((_) async {});

      // Sender device: the request INSERT carries the sender in user_id_1.
      emit(
        'partnerships',
        sb.PostgresChangeEvent.insert,
        newRecord: {
          'id': 501,
          'user_id_1': 42,
          'user_id_2': 77,
          'status': 'pending',
        },
        at: DateTime.utc(2026, 1, 1, 0, 0, 1),
      );
      await Future<void>.delayed(_afterDebounce);

      verify(authState.fetchInvitations).called(1);
      verify(partnerState.refreshFromRealtime).called(1);
      verify(authState.refreshPartnershipFromRealtime).called(1);

      clearInteractions(authState);
      clearInteractions(partnerState);

      // Recipient device: acceptance arrives as an UPDATE with user_id_2 = me.
      emit(
        'partnerships',
        sb.PostgresChangeEvent.update,
        newRecord: {
          'id': 501,
          'user_id_1': 77,
          'user_id_2': 42,
          'status': 'accepted',
        },
        at: DateTime.utc(2026, 1, 1, 0, 0, 2),
      );
      await Future<void>.delayed(_afterDebounce);

      verify(authState.fetchInvitations).called(1);

      clearInteractions(authState);
      clearInteractions(partnerState);

      // Reject/withdraw deletes the pending row; the payload carries only the PK.
      emit(
        'partnerships',
        sb.PostgresChangeEvent.delete,
        oldRecord: {'id': 501},
        at: DateTime.utc(2026, 1, 1, 0, 0, 3),
      );
      await Future<void>.delayed(_afterDebounce);

      verify(authState.fetchInvitations).called(1);
      verify(partnerState.refreshFromRealtime).called(1);

      clearInteractions(authState);

      // A burst still collapses into one refresh.
      emit(
        'partnerships',
        sb.PostgresChangeEvent.insert,
        newRecord: {'id': 502, 'user_id_1': 42, 'user_id_2': 77},
        at: DateTime.utc(2026, 1, 1, 0, 0, 4),
      );
      emit(
        'partnerships',
        sb.PostgresChangeEvent.update,
        newRecord: {'id': 502, 'user_id_1': 42, 'user_id_2': 77},
        at: DateTime.utc(2026, 1, 1, 0, 0, 5),
      );
      await Future<void>.delayed(_afterDebounce);

      verify(authState.fetchInvitations).called(1);
    });

    test('AuthState.fetchInvitations ignores stale overlapping responses',
        () async {
      final firstCompleter =
          Completer<ResultWrapper<List<PartnershipInvitation>>>();
      final secondCompleter =
          Completer<ResultWrapper<List<PartnershipInvitation>>>();
      var callCount = 0;

      final repo = _OverlappingInvitationsRepo(() {
        callCount++;
        return callCount == 1 ? firstCompleter.future : secondCompleter.future;
      });
      final realAuth = AuthState(partnershipRepo: repo);
      await realAuth.setLoginData(
        accessToken: 'token',
        user: User(id: 42, displayName: 'me', partnershipCode: 'CODE'),
      );

      final firstFuture = realAuth.fetchInvitations();
      final secondFuture = realAuth.fetchInvitations();

      secondCompleter.complete(Success([
        PartnershipInvitation(
          id: 2,
          status: 'pending',
          createdAt: DateTime.utc(2026),
          partnerId: 88,
          partnerDisplayName: 'newer',
          isReceived: true,
        ),
      ]));
      await secondFuture;

      firstCompleter.complete(Success([
        PartnershipInvitation(
          id: 1,
          status: 'pending',
          createdAt: DateTime.utc(2026),
          partnerId: 77,
          partnerDisplayName: 'older',
          isReceived: true,
        ),
      ]));
      await firstFuture;

      expect(realAuth.receivedInvitations.map((i) => i.id).toList(), [2]);
    });
  });

  group('RealtimeSyncService mode transitions (28.2)', () {
    test(
        'unpaired -> paired switches to 9-table channel and loads partner profile',
        () async {
      service.configure(userId: 42, partnerId: null, partnershipId: null);
      await service.refreshChannel();
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await pumpEventQueue();
      expect(callbacks.keys.toSet(), {'partnerships'});

      callbacks.clear();
      service.configure(userId: 42, partnerId: 77, partnershipId: 9001);
      await service.refreshChannel();
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await pumpEventQueue();

      expect(callbacks.keys.toSet(), {
        'moods',
        'partnerships',
        'missyou',
        'bucket_items',
        'game_questions',
        'game_answers',
        'drive_items',
        'drive_item_reactions',
        'user_profiles',
      });
      verify(() => profileState.loadProfile(force: true)).called(1);
      verify(() => client.removeChannel(channel)).called(1);
    });

    test(
        'paired -> unpaired restores partnerships-only channel and clears partner profile',
        () async {
      await connect();
      expect(callbacks.length, 9);

      callbacks.clear();
      service.configure(userId: 42, partnerId: null, partnershipId: null);
      await service.refreshChannel();
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await pumpEventQueue();

      expect(callbacks.keys.toSet(), {'partnerships'});
      verify(profileState.clearPartnerProfile).called(1);
      verify(() => client.removeChannel(channel)).called(1);
    });

    test('invalid partnershipId (<= 0) stays in unpaired mode', () async {
      service.configure(userId: 42, partnerId: 77, partnershipId: 0);
      await service.refreshChannel();
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await pumpEventQueue();

      expect(callbacks.keys.toSet(), {'partnerships'});
    });

    test('a mode change drops a refresh queued under the previous mode',
        () async {
      service.configure(userId: 42, partnerId: null, partnershipId: null);
      await service.refreshChannel();
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await pumpEventQueue();
      clearInteractions(authState);
      clearInteractions(partnerState);

      // The pending 150 ms partnership debounce must not outlive the switch.
      emit(
        'partnerships',
        sb.PostgresChangeEvent.insert,
        newRecord: {'id': 501, 'user_id_1': 42, 'user_id_2': 77},
      );
      service.configure(userId: 42, partnerId: 77, partnershipId: 9001);
      await Future<void>.delayed(_afterDebounce);

      verifyNever(authState.fetchInvitations);
      verifyNever(partnerState.refreshFromRealtime);
    });

    test(
        'mode change during in-flight subscribe serializes and applies latest mode',
        () async {
      await connect();

      final removeGate = Completer<String>();
      when(() => client.removeChannel(any()))
          .thenAnswer((_) => removeGate.future);

      // Start a refreshChannel (which awaits removeChannel inside subscribe/refreshChannel).
      service.configure(userId: 42, partnerId: null, partnershipId: null);
      final firstRefresh = service.refreshChannel();
      await pumpEventQueue();

      // While removeChannel is still pending, transition back to paired and refresh.
      callbacks.clear();
      service.configure(userId: 42, partnerId: 77, partnershipId: 9001);
      final secondRefresh = service.refreshChannel();

      removeGate.complete('removed');
      await firstRefresh;
      await secondRefresh;
      await pumpEventQueue();

      expect(callbacks.length, 9);
    });
  });

  group('RealtimeSyncService idempotent configure (28.4)', () {
    testWidgets('a redundant configure does not reset the retry budget',
        (tester) async {
      service.start();
      await connectWith(tester);
      clearInteractions(partnerState);
      clearInteractions(authState);

      statusCallback?.call(sb.RealtimeSubscribeStatus.closed, null);
      statusCallback?.call(sb.RealtimeSubscribeStatus.closed, null);

      // Same ids: the failure counter must survive the no-op configure.
      service.configure(userId: 42, partnerId: 77, partnershipId: 9001);

      // The third consecutive failure must still activate polling fallback.
      statusCallback?.call(sb.RealtimeSubscribeStatus.closed, null);
      await tester.pump();

      verify(partnerState.refreshFromRealtime).called(1);

      unawaited(service.dispose());
      await tester.pump();
    });

    testWidgets(
        'a redundant configure keeps the channel and schedules no reconnect',
        (tester) async {
      service.start();
      await connectWith(tester);
      clearInteractions(client);

      service.configure(userId: 42, partnerId: 77, partnershipId: 9001);
      await tester.pump(const Duration(seconds: 5));

      verifyNever(() => client.channel(any()));
      verifyNever(() => client.removeChannel(any()));
    });
  });

  group('Realtime identity resolution (28.6)', () {
    test('a pending cancellation keeps the cancelled partnership identity', () {
      when(() => authState.userId).thenReturn(42);
      when(() => partnerState.cancellation).thenReturn(PartnershipCancellation(
        partnershipId: 9001,
        partnerId: 77,
        requestedByMe: true,
      ));

      final identity = resolveRealtimeIdentity(authState, partnerState);

      expect(identity.userId, 42);
      expect(identity.partnerId, 77);
      expect(identity.partnershipId, 9001);
    });

    test('the accepted pair wins over a stale cancellation', () {
      when(() => authState.userId).thenReturn(42);
      when(() => authState.partnerId).thenReturn(77);
      when(() => authState.partnershipId).thenReturn(9001);

      final identity = resolveRealtimeIdentity(authState, partnerState);

      expect(identity.partnerId, 77);
      expect(identity.partnershipId, 9001);
    });
  });

  group('RealtimeSyncService pending cancellation (28.6)', () {
    testWidgets('a decline UPDATE is delivered while the pair is cancelled',
        (tester) async {
      service.start();
      await connectWith(tester);
      clearInteractions(client);
      clearInteractions(authState);
      clearInteractions(partnerState);
      clearInteractions(profileState);

      // The cancelled row is not in `v_active_partnership`, but the scope keeps
      // configuring the cancelled ids, so the subscription is not torn down.
      when(() => partnerState.cancellation).thenReturn(PartnershipCancellation(
        partnershipId: 9001,
        partnerId: 77,
        requestedByMe: false,
      ));
      service.configure(userId: 42, partnerId: 77, partnershipId: 9001);
      await tester.pump(const Duration(seconds: 5));

      verifyNever(() => client.channel(any()));
      verifyNever(() => client.removeChannel(any()));

      // The partner declines: the row is accepted again.
      emit(
        'partnerships',
        sb.PostgresChangeEvent.update,
        newRecord: {
          'id': 9001,
          'user_id_1': 42,
          'user_id_2': 77,
          'status': 'accepted',
        },
      );
      await tester.pump(const Duration(milliseconds: 400));

      verify(authState.refreshPartnershipFromRealtime).called(1);
      verify(partnerState.refreshFromRealtime).called(1);
      verify(profileState.refreshFromRealtime).called(1);
      expect(callbacks.keys, contains('moods'));
    });

    testWidgets('an accepted cancellation is received, then drops to unpaired',
        (tester) async {
      service.start();
      await connectWith(tester);
      clearInteractions(authState);
      clearInteractions(partnerState);

      // The partner accepts: the row is deleted (PK-only payload).
      emit(
        'partnerships',
        sb.PostgresChangeEvent.delete,
        oldRecord: {'id': 9001},
      );
      await tester.pump(const Duration(milliseconds: 400));

      verify(authState.refreshPartnershipFromRealtime).called(1);
      verify(partnerState.refreshFromRealtime).called(1);

      // Both states now report no pair and no cancellation.
      callbacks.clear();
      service.configure(userId: 42, partnerId: null, partnershipId: null);
      await service.refreshChannel();
      statusCallback?.call(sb.RealtimeSubscribeStatus.subscribed, null);
      await tester.pump();

      expect(callbacks.keys.toSet(), {'partnerships'});
      verify(profileState.clearPartnerProfile).called(1);
    });
  });
}

class _OverlappingInvitationsRepo extends PartnershipRepository {
  _OverlappingInvitationsRepo(this._next);

  final Future<ResultWrapper<List<PartnershipInvitation>>> Function() _next;

  @override
  Future<ResultWrapper<List<PartnershipInvitation>>> getPendingInvitations() =>
      _next();
}
