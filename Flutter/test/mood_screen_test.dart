import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';

import 'test_helpers/mock_secure_storage.dart';

class FakeMoodRepository extends MoodRepository {
  int fetchMyMoodCalls = 0;
  int fetchPartnerMoodCalls = 0;
  int fetchRecentCoupleEmojisCalls = 0;
  int fetchTimelineCalls = 0;
  final List<int> fetchTimelineOffsets = [];
  int updateMoodCalls = 0;
  int hasNewMoodsCalls = 0;

  @override
  Future<ResultWrapper<MoodResponse>> fetchMyMood() async {
    fetchMyMoodCalls++;

    return Success(MoodResponse(success: true, emoji: '😄'));
  }

  @override
  Future<ResultWrapper<MoodResponse>> fetchPartnerMood() async {
    fetchPartnerMoodCalls++;

    return Success(MoodResponse(success: true, emoji: '🥰'));
  }

  @override
  Future<ResultWrapper<List<String>>> fetchRecentCoupleEmojis() async {
    fetchRecentCoupleEmojisCalls++;

    return const Success<List<String>>(['😄', '🥰', '🎉']);
  }

  @override
  Future<ResultWrapper<List<MoodEntry>>> fetchTimeline(
      {int limit = 4, int offset = 0}) async {
    fetchTimelineCalls++;
    fetchTimelineOffsets.add(offset);

    return const Success<List<MoodEntry>>([]);
  }

  @override
  Future<ResultWrapper<MoodEntry>> updateMood(String emojiChar) async {
    updateMoodCalls++;

    return Success(
      MoodEntry(
        id: 1,
        userId: 42,
        emoji: emojiChar,
        createdAt: DateTime(2026, 5, 6).toIso8601String(),
      ),
    );
  }

  @override
  Future<bool> hasNewMoods(int uid, int? partnerId) async {
    hasNewMoodsCalls++;

    // Force the network path: without this the screen would only ever paint
    // whatever `SharedPreferences` happened to be seeded with.
    return true;
  }
}

class TimelineMoodRepository extends FakeMoodRepository {
  @override
  Future<ResultWrapper<List<MoodEntry>>> fetchTimeline(
      {int limit = 4, int offset = 0}) async {
    return Success<List<MoodEntry>>([
      MoodEntry(
        id: 1,
        userId: 42,
        emoji: '😄',
        createdAt: DateTime(2026, 11, 4, 12).toIso8601String(),
      ),
    ]);
  }
}

class _NoopHomepageState extends HomepageState {
  @override
  Future<void> init() async {}
}

class _NoopProfileState extends ProfileState {
  @override
  Future<void> loadProfile({bool force = false}) async {}

  @override
  User? get userProfile => User(id: 42, displayName: 'Me');

  @override
  String get coupleEmojis => '💜';
}

class _NoopBucketState extends BucketState {
  @override
  Future<void> init() async {}
}

Widget _shell(MoodState mood, AuthState auth) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthState>.value(value: auth),
      ChangeNotifierProvider<PartnerState>(create: (_) => PartnerState()),
      ChangeNotifierProvider<ProfileState>(create: (_) => _NoopProfileState()),
      ChangeNotifierProvider<HomepageState>(
          create: (_) => _NoopHomepageState()),
      ChangeNotifierProvider<MoodState>.value(value: mood),
      ChangeNotifierProvider<BucketState>(create: (_) => _NoopBucketState()),
      ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
    ],
    child: MaterialApp(
      navigatorKey: ErrorHandler.navigatorKey,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('it'),
      home: const MainShell(),
    ),
  );
}

void _useLargeSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpFrames(WidgetTester tester, [int frames = 6]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 5),
  String? reason,
}) async {
  final stopwatch = Stopwatch()..start();
  while (!done() && stopwatch.elapsed < timeout) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue, reason: reason ?? 'Condition not met within $timeout');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
  });

  testWidgets(
      'opening the mood tab loads through the repository, not the cache',
      (tester) async {
    await StorageService.saveUserId(42);
    await StorageService.savePartner(77, 'Partner');

    // A DELIBERATELY DIFFERENT cache seed: the emojis the assertions look for
    // come from `fetchRecentCoupleEmojis`, so they cannot be satisfied by a
    // prefs fixture.
    await StorageService.saveRecentEmojis(['🤖']);

    final repo = FakeMoodRepository();
    final state = MoodState(repository: repo);

    // `TabIndexNotifier` defaults to index 0. `MoodScreen` is declared with
    // tabIndex 2, so `TabScreenMixin._tryLoadData` would never fire and
    // `loadData` would never run — the notifier is seeded to the screen's own
    // index so the screen is actually "active", as it is inside `MainShell`.
    final tabNotifier = TabIndexNotifier()..index = 2;

    await tester.pumpWidget(
      ChangeNotifierProvider<MoodState>.value(
        value: state,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('it'),
          home: MoodScreen(tabIndex: 2, tabNotifier: tabNotifier),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // The screen's own load path ran…
    expect(repo.hasNewMoodsCalls, 1,
        reason: 'the active tab must run its change-detection gate');
    expect(repo.fetchRecentCoupleEmojisCalls, 1);
    expect(repo.fetchTimelineCalls, 1);

    // …and the rendered data is the repository's, not the seeded cache.
    expect(find.text('🤖'), findsNothing);
    expect(find.text('😄'), findsWidgets);
    expect(find.text('🥰'), findsWidgets);
    expect(find.text('Mood'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();

    expect(find.text('Scegli il tuo Mood'), findsOneWidget);
    expect(repo.fetchRecentCoupleEmojisCalls, 1,
        reason: 'the screen loads the list and passes it to the picker');
    expect(find.text('🎉'), findsWidgets,
        reason: 'the screen recent emojis must be available in the picker');

    await tester.tap(find.text('😀').first);
    await tester.pumpAndSettle();

    // The pick must reach the repository AND be persisted, not just applied to
    // the in-memory field (which is set optimistically before the network call).
    expect(repo.updateMoodCalls, 1);
    expect(state.userMood, '😀');
    expect(await StorageService.getMood('me'), '😀');
  });

  testWidgets('tapping the already-selected emoji does not resubmit it',
      (tester) async {
    _useLargeSurface(tester);
    await StorageService.saveUserId(42);
    await StorageService.savePartner(77, 'Partner');

    final repo = FakeMoodRepository();
    final state = MoodState(repository: repo);
    final auth = AuthState();
    await auth.setLoginData(
      accessToken: 'access-token',
      user: User(id: 42, email: 'user@example.com', displayName: 'Me'),
    );
    await auth.setPartner(
        partnerId: 77, displayName: 'Partner', partnershipId: 5);

    PackageInfo.setMockInitialValues(
      appName: 'JustUS',
      packageName: 'com.fezze.justus',
      version: '2.0.0',
      buildNumber: '10',
      buildSignature: '',
    );

    expect(state.userMood, '😐');
    expect(repo.fetchMyMoodCalls, 0,
        reason: 'the test must not load the mood itself');

    await tester.pumpWidget(_shell(state, auth));

    // The app's own bootstrap (the homepage tab) loads the current mood
    // through `MoodState.initHome()`, so the duplicate guard compares against
    // a value production put there.
    await _pumpUntil(tester, () => repo.fetchMyMoodCalls == 1,
        reason: 'the app bootstrap must load the current mood');
    await _pumpUntil(tester, () => state.userMood == '😄',
        reason: 'the loaded mood must reach the state');

    await tester.tap(find.byTooltip('Mood'));
    await _pumpUntil(tester, () => repo.fetchRecentCoupleEmojisCalls == 1,
        reason: 'opening the tab must load its own data');

    await tester.tap(find.descendant(
        of: find.byType(MoodScreen), matching: find.byIcon(Icons.add)));
    await _pumpFrames(tester);

    // Precondition: the picker grid is really on screen and hit-testable,
    // otherwise "the tap did nothing" would be indistinguishable from "the
    // duplicate guard fired".
    expect(find.text('Scegli il tuo Mood'), findsOneWidget);
    final target = find.descendant(
        of: find.byType(EmojiPickerSheet), matching: find.text('😄'));
    expect(target, findsOneWidget, reason: 'the target emoji must be rendered');
    expect(
        tester.getCenter(target).dy,
        lessThan(
            tester.view.physicalSize.height / tester.view.devicePixelRatio));

    await tester.tap(target);
    await _pumpFrames(tester);

    expect(repo.updateMoodCalls, 0,
        reason: 're-picking the current mood must be a no-op, not a re-post');
    expect(state.userMood, '😄',
        reason: 'the mood must be unchanged by the rejected pick');
  });

  testWidgets('timeline dates follow the app locale', (tester) async {
    await StorageService.saveUserId(42);
    await StorageService.savePartner(77, 'Partner');

    final state = MoodState(repository: TimelineMoodRepository());

    Future<void> pump(Locale locale) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<MoodState>.value(
          value: state,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: locale,
            home: MoodScreen(
                tabIndex: 2, tabNotifier: TabIndexNotifier()..index = 2),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump(const Locale('en'));
    expect(find.text('4 November'), findsOneWidget);

    await pump(const Locale('it'));
    expect(find.text('4 novembre'), findsOneWidget);
  });
}
