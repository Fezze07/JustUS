import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/mock_supabase_client.dart';

/// Production-state coverage for `ProfileScreen`: the real screen drives the
/// real `ProfileState`/`AuthState`/`PartnerState`, and the real
/// `RealtimeSyncScope` provides the `RealtimeSyncService` used by wipe/logout.
/// Only the external repositories, storage plugins and Supabase surface are
/// faked.
class _RecordingUserRepository extends UserRepository {
  int profileFetches = 0;
  int wipeCalls = 0;
  ResultWrapper<void> wipeResult = const Success<void>(null);

  @override
  Future<ResultWrapper<User>> fetchProfile() async {
    profileFetches += 1;
    return Success(
      User(id: 1, displayName: 'Me', partnershipCode: 'CODE12'),
    );
  }

  @override
  Future<ResultWrapper<void>> debugWipeData() async {
    wipeCalls += 1;
    return wipeResult;
  }
}

class _RecordingPartnershipRepository extends PartnershipRepository {
  int partnershipFetches = 0;
  int partnerProfileFetches = 0;
  int cancellationFetches = 0;

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async {
    partnershipFetches += 1;
    return Success(PartnershipResponse(success: true));
  }

  @override
  Future<ResultWrapper<User>> fetchPartnerProfile() async {
    partnerProfileFetches += 1;
    return Success(User(id: 7, displayName: 'Alex'));
  }

  @override
  Future<ResultWrapper<PartnershipCancellation?>> getCancellation() async {
    cancellationFetches += 1;
    return const Success<PartnershipCancellation?>(null);
  }
}

class _CountingProfileState extends ProfileState {
  _CountingProfileState({
    super.partnershipRepo,
    super.userRepo,
  });

  int loadProfileCalls = 0;
  int completedLoadCalls = 0;

  @override
  Future<void> loadProfile({bool force = false}) async {
    loadProfileCalls += 1;
    try {
      await super.loadProfile(force: force);
    } finally {
      completedLoadCalls += 1;
    }
  }
}

class _RecordingAuthRepository extends AuthRepository {
  final List<String> revokedInstallationIds = [];
  int signOutCalls = 0;

  @override
  Future<ResultWrapper<Map<String, dynamic>>> revokeInstallationId(
      String installationId) async {
    revokedInstallationIds.add(installationId);
    return const Success<Map<String, dynamic>>({'success': true});
  }

  @override
  Future<void> signOut() async {
    signOutCalls += 1;
  }
}

/// Yields to the real async event loop, then drains the fake zone and advances
/// animations.
///
/// `StorageService` persists through `compute()` and `MediaCacheService` touches
/// real disk, so production actions started inside the fake-async zone only
/// progress while the real event loop runs.
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final stopwatch = Stopwatch()..start();
  while (!done() && stopwatch.elapsed < timeout) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(done(), isTrue, reason: 'condition not met within $timeout');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(registerRealtimeFallbacks);

  late RealtimeTestClient supabase;
  late _RecordingUserRepository userRepo;
  late _RecordingPartnershipRepository partnershipRepo;
  late _RecordingAuthRepository authRepo;
  late AuthState auth;
  late ProfileState profile;
  late PartnerState partner;
  late MoodState mood;
  late HomepageState homepage;
  late BucketState bucket;
  late GameState game;
  late DriveState drive;

  setUp(() async {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    PartnershipRepository.clearPartnershipCache();
    // Create the process-wide media cache in a real async zone before any
    // widget test touches it; otherwise its internal queues bind to the
    // fake-async zone and a later test can hang (see test-writing §3).
    await MediaCacheService().clear();
    PackageInfo.setMockInitialValues(
      appName: 'JustUS',
      packageName: 'com.fezze.justus',
      version: '2.0.0',
      buildNumber: '10',
      buildSignature: '',
    );
    InstallationIdService.installationIdOverride = () async => 'install-id';

    supabase = RealtimeTestClient();
    userRepo = _RecordingUserRepository();
    partnershipRepo = _RecordingPartnershipRepository();
    authRepo = _RecordingAuthRepository();
    auth = AuthState(
      authRepo: authRepo,
      partnershipRepo: partnershipRepo,
      userRepo: userRepo,
    );
    profile = ProfileState(
      partnershipRepo: partnershipRepo,
      userRepo: userRepo,
    );
    partner = PartnerState(repository: partnershipRepo);
    mood = MoodState();
    homepage = HomepageState();
    bucket = BucketState();
    game = GameState();
    drive = DriveState();

    await auth.setLoginData(
      accessToken: 'access-token',
      user: User(id: 1, displayName: 'Me'),
    );
  });

  tearDown(() async {
    InstallationIdService.installationIdOverride = null;
    await supabase.dispose();
  });

  Widget app({ProfileState? profileOverride, TabIndexNotifier? tabNotifier}) =>
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthState>.value(value: auth),
          ChangeNotifierProvider<MoodState>.value(value: mood),
          ChangeNotifierProvider<HomepageState>.value(value: homepage),
          ChangeNotifierProvider<PartnerState>.value(value: partner),
          ChangeNotifierProvider<BucketState>.value(value: bucket),
          ChangeNotifierProvider<GameState>.value(value: game),
          ChangeNotifierProvider<DriveState>.value(value: drive),
          ChangeNotifierProvider<ProfileState>.value(
              value: profileOverride ?? profile),
          Provider<UpdateService>(create: (_) => UpdateService()),
          ChangeNotifierProvider<ThemeProvider>.value(value: ThemeProvider()),
        ],
        child: RealtimeSyncScope(
          client: supabase.client,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('it'),
            navigatorKey: ErrorHandler.navigatorKey,
            home: ProfileScreen(
              tabIndex: 6,
              tabNotifier: tabNotifier ?? (TabIndexNotifier()..index = 6),
            ),
            routes: {
              AppRoutes.login: (_) => const Scaffold(body: Text('login-route')),
              AppRoutes.partner: (_) =>
                  const Scaffold(body: Text('partner-route')),
            },
          ),
        ),
      );

  Future<void> mountAndWait(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await _pumpUntil(
      tester,
      () =>
          profile.userProfile?.id == 1 &&
          !profile.isLoading &&
          find.text('Profilo e impostazioni').evaluate().isNotEmpty,
    );
  }

  Future<void> waitForRealtimeChannel(WidgetTester tester) async {
    await _pumpUntil(
      tester,
      () => supabase.tableCallbacks.containsKey('partnerships'),
    );
  }

  Future<void> openWipeAndConfirm(WidgetTester tester) async {
    final wipeButton = find.text('Cancella dati app');
    await tester.scrollUntilVisible(
      wipeButton,
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(wipeButton);
    await tester.pumpAndSettle();

    await tester.runAsync(
        () => tester.tap(find.widgetWithText(FilledButton, 'CANCELLA TUTTO')));
    await tester.pump();
  }

  Future<void> addBucketItem() async {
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
  }

  testWidgets('mounting the screen runs the real profile startup load',
      (tester) async {
    await mountAndWait(tester);

    expect(userRepo.profileFetches, 1,
        reason: 'the screen initState is the only profile-load caller');
    expect(partnershipRepo.partnerProfileFetches, 1);
    expect(partnershipRepo.partnershipFetches, 1);
    expect(find.text('Profilo e impostazioni'), findsOneWidget);
    expect(find.text('Versione JustUS v2.0.0'), findsOneWidget);
  });

  testWidgets(
      'switching back to Profile reloads within the throttle without a duplicate startup load',
      (tester) async {
    final counting = _CountingProfileState(
      partnershipRepo: partnershipRepo,
      userRepo: userRepo,
    );
    final tabNotifier = TabIndexNotifier()..index = 6;

    await tester.pumpWidget(
      app(profileOverride: counting, tabNotifier: tabNotifier),
    );
    await _pumpUntil(
      tester,
      () =>
          counting.completedLoadCalls == 1 &&
          counting.userProfile?.id == 1 &&
          !counting.isLoading,
    );

    expect(counting.loadProfileCalls, 1,
        reason: 'initial activation must run loadProfile once, not duplicate');
    expect(userRepo.profileFetches, 1);

    tabNotifier.index = 0;
    await tester.pump();
    expect(counting.loadProfileCalls, 1,
        reason: 'leaving the Profile tab must not reload');
    expect(userRepo.profileFetches, 1);

    tabNotifier.index = 6;
    await tester.pump();
    await _pumpUntil(
      tester,
      () => counting.completedLoadCalls == 2 && !counting.isLoading,
    );

    expect(counting.loadProfileCalls, 2,
        reason: 'switch-back must call ProfileState.loadProfile');
    expect(userRepo.profileFetches, 1,
        reason: 'the 1-minute throttle must skip the server refetch');
    expect(find.text('Profilo e impostazioni'), findsOneWidget);
  });

  testWidgets('a confirmed wipe runs the real state and clears feature data',
      (tester) async {
    await mountAndWait(tester);
    await waitForRealtimeChannel(tester);
    await addBucketItem();

    await openWipeAndConfirm(tester);

    await _pumpUntil(
      tester,
      () =>
          userRepo.wipeCalls == 1 &&
          !profile.isLoading &&
          bucket.items.isEmpty &&
          profile.userProfile?.id == 1 &&
          supabase.removedChannels.isNotEmpty &&
          find
              .text('Dati cancellati. Sincronizzazione...')
              .evaluate()
              .isNotEmpty,
    );

    expect(userRepo.wipeCalls, 1);
    expect(bucket.items, isEmpty,
        reason: 'the production wipe must clear the real feature states');
    expect(profile.userProfile?.id, 1,
        reason: 'wipeAppData reloads the profile through the real state');
    expect(supabase.removedChannels, contains(supabase.channel),
        reason: 'a successful wipe must replace the realtime channel');
    expect(find.text('Dati cancellati. Sincronizzazione...'), findsOneWidget);

    // Let the snackbar timer expire so the test leaves no pending timers.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a failed wipe resumes the real scope without clearing data',
      (tester) async {
    userRepo.wipeResult = const GenericError<void>(
      details: AppError(
        code: ErrorCodes.apiValidation013,
        message: 'Wipe failed',
      ),
    );
    await mountAndWait(tester);
    await waitForRealtimeChannel(tester);
    await addBucketItem();

    final removalsBefore = supabase.removedChannels.length;
    await openWipeAndConfirm(tester);

    await _pumpUntil(
      tester,
      () => userRepo.wipeCalls == 1 && !profile.isLoading,
    );
    // Give a channel replacement, if the failure path wrongly scheduled one,
    // the chance to land before asserting.
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    expect(userRepo.wipeCalls, 1);
    expect(bucket.items, hasLength(1),
        reason: 'a failed wipe must not clear the real feature states');
    expect(profile.userProfile?.id, 1,
        reason: 'a failed wipe must keep the loaded profile');
    expect(supabase.removedChannels.length, removalsBefore,
        reason:
            'a failed wipe resumes processing without replacing the channel');

    // Let the error snackbar timer expire so the test leaves no pending timers.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a confirmed logout runs the real auth teardown and navigates',
      (tester) async {
    await mountAndWait(tester);
    await waitForRealtimeChannel(tester);

    final logoutLabel = find.text('DISCONNETTI SESSIONE');
    await tester.scrollUntilVisible(
      logoutLabel,
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(logoutLabel);
    await tester.pumpAndSettle();

    await tester.runAsync(() => tester.tap(find.text('Disconnetti')));
    await tester.pump();

    await _pumpUntil(
      tester,
      () =>
          !auth.isLoggedIn &&
          find.text('login-route').evaluate().isNotEmpty &&
          find.byType(ProfileScreen).evaluate().isEmpty,
    );

    expect(authRepo.revokedInstallationIds, ['install-id']);
    expect(authRepo.signOutCalls, 1);
    expect(profile.userProfile, isNull,
        reason: 'the real scope must clear the feature states on logout');
    expect(find.text('login-route'), findsOneWidget);
    expect(find.byType(ProfileScreen), findsNothing);
  });
}
