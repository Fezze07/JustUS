import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';

import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/mock_supabase_client.dart';

/// Focused coverage for the production `RealtimeSyncScope`: provider wiring,
/// feature-state cleanup registration, service startup and disposal.
///
/// The scope/service/connection are real; only the external Supabase surface
/// is faked (see `RealtimeTestClient`). The logout integration tests rely on
/// this scope instead of assigning `AuthState.onClearFeatureStates` by hand.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(registerRealtimeFallbacks);

  late RealtimeTestClient supabase;
  late AuthState auth;
  late MoodState mood;
  late HomepageState homepage;
  late PartnerState partner;
  late BucketState bucket;
  late GameState game;
  late DriveState drive;
  late ProfileState profile;
  RealtimeSyncService? providedService;

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();

    supabase = RealtimeTestClient();
    auth = AuthState();
    mood = MoodState();
    homepage = HomepageState();
    partner = PartnerState();
    bucket = BucketState();
    game = GameState();
    drive = DriveState();
    profile = ProfileState();
    providedService = null;
  });

  tearDown(() async {
    await supabase.dispose();
  });

  Widget app() => MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthState>.value(value: auth),
          ChangeNotifierProvider<MoodState>.value(value: mood),
          ChangeNotifierProvider<HomepageState>.value(value: homepage),
          ChangeNotifierProvider<PartnerState>.value(value: partner),
          ChangeNotifierProvider<BucketState>.value(value: bucket),
          ChangeNotifierProvider<GameState>.value(value: game),
          ChangeNotifierProvider<DriveState>.value(value: drive),
          ChangeNotifierProvider<ProfileState>.value(value: profile),
        ],
        child: RealtimeSyncScope(
          client: supabase.client,
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                providedService =
                    Provider.of<RealtimeSyncService>(context, listen: false);
                return const SizedBox();
              },
            ),
          ),
        ),
      );

  testWidgets('provides the service and registers the feature-state cleanup',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.pump();

    expect(providedService, isNotNull,
        reason: 'the scope must expose its service to the widget tree');
    expect(auth.onClearFeatureStates, isNotNull,
        reason: 'the scope must register the logout cleanup hook');

    // Seed a real feature state, then invoke the production-registered
    // callback: cleanup must actually run, not merely be non-null.
    await bucket.applyRealtimeEvent(
      eventType: 'insert',
      newRecord: {
        'id': 5,
        'text': 'Skydive',
        'done': false,
        'created_at': '2026-09-01T00:00:00.000Z',
        'updated_at': '2026-09-01T00:00:00.000Z',
        'category': 'Avventura',
      },
      oldRecord: const {},
    );
    expect(bucket.items, hasLength(1));

    auth.onClearFeatureStates!();
    expect(bucket.items, isEmpty,
        reason: 'the registered callback must clear the real feature states');

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('starts the realtime service and disposes its channel on unmount',
      (tester) async {
    await auth.setLoginData(
      accessToken: 'access-token',
      user: User(id: 1, email: 'user@example.com', displayName: 'Alex'),
    );

    await tester.pumpWidget(app());
    // First pump builds the scope, the post-frame callback configures it.
    await tester.pump();
    await tester.pump();

    final service = providedService!;
    await service.refreshChannel();

    expect(supabase.tableCallbacks.keys, ['partnerships'],
        reason:
            'an authenticated but unpaired user subscribes to partnerships');
    expect(supabase.removedChannels, isEmpty);

    await tester.pumpWidget(const SizedBox());
    // Scope disposal is unawaited by the widget and its first await (the auth
    // subscription cancel) completes on the real event loop. Alternate
    // `runAsync` and `pump` until the connection has actually removed its
    // channel, with a wall-clock bound so a regression fails fast.
    final stopwatch = Stopwatch()..start();
    while (supabase.removedChannels.isEmpty &&
        stopwatch.elapsed < const Duration(seconds: 5)) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1)));
      await tester.pump();
    }

    expect(supabase.removedChannels, contains(supabase.channel),
        reason: 'unmounting the scope must dispose the realtime subscription');
  });

  testWidgets('mounting signed out does not create feature states',
      (tester) async {
    final created = <String>[];
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthState>.value(value: auth),
          ChangeNotifierProvider<PartnerState>.value(value: partner),
          ChangeNotifierProvider<HomepageState>(create: (_) {
            created.add('homepage');
            return homepage;
          }),
          ChangeNotifierProvider<MoodState>(create: (_) {
            created.add('mood');
            return mood;
          }),
          ChangeNotifierProvider<BucketState>(create: (_) {
            created.add('bucket');
            return bucket;
          }),
          ChangeNotifierProvider<GameState>(create: (_) {
            created.add('game');
            return game;
          }),
          ChangeNotifierProvider<DriveState>(create: (_) {
            created.add('drive');
            return drive;
          }),
          ChangeNotifierProvider<ProfileState>(create: (_) {
            created.add('profile');
            return profile;
          }),
        ],
        child: RealtimeSyncScope(
          client: supabase.client,
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                providedService =
                    Provider.of<RealtimeSyncService>(context, listen: false);
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(providedService, isNotNull);
    expect(auth.onClearFeatureStates, isNotNull);
    expect(created, isEmpty);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
