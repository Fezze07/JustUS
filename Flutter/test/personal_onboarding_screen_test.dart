import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/test_png.dart';

class _FakeUserRepository extends UserRepository {
  final String displayName = 'Alex';
  ResultWrapper<void> onboardingResult = const Success<void>(null);
  ResultWrapper<String> uploadResult =
      const Success<String>('profile/1/new-pic.jpg');
  final List<String> onboardingNames = [];
  int uploadCalls = 0;

  @override
  Future<ResultWrapper<User>> fetchProfile() async {
    return Success(User(id: 1, displayName: displayName));
  }

  @override
  Future<ResultWrapper<void>> completeProfileOnboarding(
      String displayName) async {
    onboardingNames.add(displayName);
    return onboardingResult;
  }

  @override
  Future<ResultWrapper<String>> uploadProfilePicture(File file) async {
    uploadCalls += 1;
    return uploadResult;
  }
}

class _FakePartnershipRepository extends PartnershipRepository {
  @override
  Future<ResultWrapper<User>> fetchPartnerProfile() async {
    return Success(User(id: 2, displayName: 'Sam'));
  }

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async {
    return Success(PartnershipResponse(success: true));
  }
}

class _FakeProfileState extends ProfileState {
  _FakeProfileState({this.profile});

  User? profile;
  bool uploadResult = true;
  bool completeResult = true;
  final List<String> uploadPaths = [];
  final List<String> completedNames = [];
  Uint8List? uploadedBytes;

  @override
  User? get userProfile => profile;

  @override
  String? get versionedProfilePicUrl =>
      profile?.profilePicUrl == null ? null : 'https://media.test/pic.jpg';

  @override
  Future<void> loadProfile({bool force = false}) async {}

  @override
  Future<bool> uploadProfilePhoto(String filePath) async {
    uploadPaths.add(filePath);
    if (!uploadResult) return false;
    uploadedBytes = File(filePath).readAsBytesSync();
    return true;
  }

  @override
  Future<bool> completeProfileOnboarding(String displayName) async {
    completedNames.add(displayName);
    if (!completeResult) return false;
    final current = profile;
    if (current != null) {
      profile = current.copyWith(
        displayName: displayName,
        profileOnboardingCompletedAt:
            current.profileOnboardingCompletedAt ?? DateTime.now(),
      );
    } else {
      profile = User(
        id: 1,
        displayName: displayName,
        profileOnboardingCompletedAt: DateTime.now(),
      );
    }
    return true;
  }

  @override
  void clearMessage() {}
}

class _TestRealProfileState extends ProfileState {
  _TestRealProfileState({
    required super.userRepo,
    required super.partnershipRepo,
  });

  @override
  Future<void> loadProfile({bool force = false}) async {}

  @override
  String? get versionedProfilePicUrl => null;
}

class _FakeAuthState extends AuthState {
  final String? userName = 'Alex';
  ResultWrapper<void>? notificationResult = const Success<void>(null);
  int notificationSyncCalls = 0;

  @override
  String? get username => userName;

  @override
  Future<ResultWrapper<void>?> syncNotificationPreference() async {
    notificationSyncCalls += 1;
    return notificationResult;
  }
}

class _FakeImagePickerPlatform extends ImagePickerPlatform {
  _FakeImagePickerPlatform(this.imagePath);

  final String imagePath;
  ImagePickerOptions? lastOptions;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    lastOptions = options;
    return XFile(imagePath);
  }
}

class _Harness {
  _Harness({
    required this.profileState,
    required this.authState,
    required this.languageProvider,
    required this.themeProvider,
  });

  final ProfileState profileState;
  final _FakeAuthState authState;
  final LanguageProvider languageProvider;
  final ThemeProvider themeProvider;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const messagingChannel =
      MethodChannel('plugins.flutter.io/firebase_messaging');

  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  setUp(() {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    NotificationService().resetForTest();
    LanguageHelper.setAppLocale(LanguageHelper.fallbackLocale);
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(messagingChannel, (call) async {
      switch (call.method) {
        case 'Messaging#getNotificationSettings':
        case 'Messaging#requestPermission':
          return <String, int>{'authorizationStatus': 1};
        default:
          return null;
      }
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    NotificationService().resetForTest();
    LanguageHelper.setAppLocale(LanguageHelper.fallbackLocale);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(messagingChannel, null);
  });

  Future<_Harness> pumpOnboarding(
    WidgetTester tester, {
    ProfileState? profileState,
    _FakeAuthState? authState,
  }) async {
    final profile = profileState ??
        (_FakeProfileState(
          profile: User(id: 1, displayName: 'Alex'),
        ));
    final auth = authState ?? _FakeAuthState();
    final languageProvider = LanguageProvider();
    await languageProvider.loadSavedLocale();
    final themeProvider = ThemeProvider();
    await themeProvider.loadSavedMode();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ProfileState>.value(value: profile),
          ChangeNotifierProvider<AuthState>.value(value: auth),
          ChangeNotifierProvider<LanguageProvider>.value(
            value: languageProvider,
          ),
          ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
        ],
        child: Consumer2<LanguageProvider, ThemeProvider>(
          builder: (context, watchedLanguage, watchedTheme, _) => MaterialApp(
            navigatorKey: ErrorHandler.navigatorKey,
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: watchedTheme.mode,
            localizationsDelegates: LanguageHelper.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: watchedLanguage.locale,
            home: const PersonalOnboardingScreen(),
            onGenerateRoute: (settings) {
              if (settings.name ==
                  PersonalOnboardingScreen.coupleOnboardingRoute) {
                return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => const Scaffold(
                    body: Text('couple-onboarding'),
                  ),
                );
              }
              return null;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return _Harness(
      profileState: profile,
      authState: auth,
      languageProvider: languageProvider,
      themeProvider: themeProvider,
    );
  }

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }

  Future<void> tapContinue(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Continua'));
  }

  Future<Finder> notificationSwitch(WidgetTester tester) async {
    final switchFinder =
        find.byKey(const ValueKey('onboarding-notifications-switch'));
    await scrollTo(tester, switchFinder);
    return switchFinder;
  }

  Future<void> pumpUntil(
    WidgetTester tester,
    bool Function() done, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final stopwatch = Stopwatch()..start();
    while (!done() && stopwatch.elapsed < timeout) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue, reason: 'Condition not met within $timeout');
  }

  Future<File> writeSourceImage(WidgetTester tester) async {
    final dir = Directory.systemTemp.createTempSync('justus_onboarding_source');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (e) {
        if (e is! FileSystemException) rethrow;
      }
    });
    final bytes = await tester.runAsync(createQuadrantPng);
    final file = File('${dir.path}/source.png');
    await tester.runAsync(() => file.writeAsBytes(bytes!));
    return file;
  }

  Future<void> selectPhoto(
    WidgetTester tester,
    File source,
    _FakeImagePickerPlatform picker,
  ) async {
    final original = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = picker;
    addTearDown(() => ImagePickerPlatform.instance = original);

    await tester.tap(find.text('Aggiungi una foto (facoltativa)'));
    await tester.pumpAndSettle();
    expect(find.text('Dalla galleria'), findsOneWidget);
    await tester.runAsync(() => tester.tap(find.text('Dalla galleria')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(PhotoCropScreen), findsOneWidget);
    await pumpUntil(
      tester,
      () => tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Usa foto'),
              )
              .onPressed !=
          null,
    );
    await tester.runAsync(
      () => tester.tap(find.widgetWithText(FilledButton, 'Usa foto')),
    );
    await pumpUntil(
      tester,
      () => find.byType(PhotoCropScreen).evaluate().isEmpty,
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets(
      'prefills the display name, shows an empty optional avatar, defaults notifications ON and prompts no permission on mount',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var settingsCalls = 0;
    var permissionRequests = 0;
    messenger.setMockMethodCallHandler(messagingChannel, (call) async {
      switch (call.method) {
        case 'Messaging#getNotificationSettings':
          settingsCalls += 1;
          return <String, int>{'authorizationStatus': 0};
        case 'Messaging#requestPermission':
          permissionRequests += 1;
          return <String, int>{'authorizationStatus': 0};
        default:
          return null;
      }
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(messagingChannel, null),
    );

    await pumpOnboarding(tester);

    expect(find.text('Benvenuto in JustUS'), findsOneWidget);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'Alex');
    expect(find.byIcon(Icons.person), findsOneWidget);
    expect(find.text('Aggiungi una foto (facoltativa)'), findsOneWidget);
    final switchFinder = await notificationSwitch(tester);
    expect(tester.widget<Switch>(switchFinder).value, isTrue);
    expect(settingsCalls, 0);
    expect(permissionRequests, 0);
  });

  testWidgets(
      'tapping language and theme applies and persists immediately before Continue',
      (tester) async {
    final harness = await pumpOnboarding(tester);

    final english = find.byKey(const ValueKey('onboarding-language-en'));
    await scrollTo(tester, english);
    await tester.tap(english);
    await tester.pumpAndSettle();

    expect(harness.languageProvider.locale.languageCode, 'en');
    expect(find.text('Welcome to JustUS'), findsOneWidget);
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(LanguageHelper.storageKey), 'en');

    final light = find.byKey(const ValueKey('onboarding-theme-light'));
    await scrollTo(tester, light);
    await tester.tap(light);
    await tester.pumpAndSettle();

    expect(harness.themeProvider.mode, ThemeMode.light);
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(ThemeProvider.storageKey), 'light');
    final screenContext = tester.element(find.byType(VPScaffold));
    expect(Theme.of(screenContext).brightness, Brightness.light);
  });

  testWidgets(
      'Continue saves editable name, language and theme, then advances to couple onboarding without a photo',
      (tester) async {
    final harness = await pumpOnboarding(tester);
    final profile = harness.profileState as _FakeProfileState;

    await tester.enterText(find.byType(TextField), 'Alexis');

    final english = find.byKey(const ValueKey('onboarding-language-en'));
    await scrollTo(tester, english);
    await tester.tap(english);
    await tester.pump();

    final light = find.byKey(const ValueKey('onboarding-theme-light'));
    await scrollTo(tester, light);
    await tester.tap(light);
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
    await tester.pumpAndSettle();

    expect(profile.completedNames, ['Alexis']);
    expect(profile.uploadPaths, isEmpty);
    expect(profile.userProfile?.profileOnboardingCompletedAt, isNotNull);
    expect(harness.languageProvider.locale.languageCode, 'en');
    expect(harness.themeProvider.mode, ThemeMode.light);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(LanguageHelper.storageKey), 'en');
    expect(prefs.getString(ThemeProvider.storageKey), 'light');
    expect(find.text('couple-onboarding'), findsOneWidget);
    expect(find.byType(PersonalOnboardingScreen), findsNothing);
  });

  testWidgets('Continue rejects an empty display name and stays on the screen',
      (tester) async {
    final harness = await pumpOnboarding(tester);
    final profile = harness.profileState as _FakeProfileState;

    await tester.enterText(find.byType(TextField), '   ');
    await tapContinue(tester);
    await tester.pump();

    expect(find.text('Il nome non può essere vuoto'), findsOneWidget);
    expect(profile.completedNames, isEmpty);
    expect(profile.userProfile?.profileOnboardingCompletedAt, isNull);
    expect(find.byType(PersonalOnboardingScreen), findsOneWidget);
    expect(find.text('couple-onboarding'), findsNothing);
  });

  testWidgets(
      'Continue crops and uploads the optional photo before completing onboarding',
      (tester) async {
    final source = await writeSourceImage(tester);
    final picker = _FakeImagePickerPlatform(source.path);
    final harness = await pumpOnboarding(tester);
    final profile = harness.profileState as _FakeProfileState;

    await selectPhoto(tester, source, picker);

    expect(find.byType(PhotoCropScreen), findsNothing);
    expect(profile.uploadPaths, isEmpty,
        reason: 'photo upload is deferred until Continue');
    expect(picker.lastOptions?.maxWidth, isNull);

    await tapContinue(tester);
    await pumpUntil(tester, () => profile.completedNames.isNotEmpty);
    await tester.pump(const Duration(milliseconds: 500));

    expect(profile.uploadPaths, hasLength(1));
    expect(profile.uploadPaths.single, isNot(source.path));
    expect(File(profile.uploadPaths.single).existsSync(), isFalse,
        reason: 'the generated crop is removed after upload');
    expect(profile.uploadedBytes, isNotNull);

    final decoded = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(profile.uploadedBytes!);
      return (await codec.getNextFrame()).image;
    });
    expect(decoded!.width, 512);
    expect(decoded.height, 512);
    decoded.dispose();

    expect(profile.completedNames, ['Alex']);
    expect(find.text('couple-onboarding'), findsOneWidget);
  });

  testWidgets(
      'a failed personal onboarding save stays on the screen, shows the error and leaves completion unset',
      (tester) async {
    final repo = _FakeUserRepository()
      ..onboardingResult = const GenericError<void>(
        code: 500,
        message: 'DB error',
        details: AppError(
          code: ErrorCodes.dbRead001,
          message: 'DB error',
        ),
      );
    final state = _TestRealProfileState(
      userRepo: repo,
      partnershipRepo: _FakePartnershipRepository(),
    );
    await pumpOnboarding(tester, profileState: state);

    await tapContinue(tester);
    for (var i = 0;
        i < 20 && find.textContaining('DB-READ-001').evaluate().isEmpty;
        i++) {
      await tester.pump();
    }

    expect(repo.onboardingNames, ['Alex']);
    expect(find.textContaining('DB-READ-001'), findsOneWidget);
    expect(find.byType(PersonalOnboardingScreen), findsOneWidget);
    expect(find.text('couple-onboarding'), findsNothing);
    expect(state.userProfile?.profileOnboardingCompletedAt, isNull);
  });

  testWidgets(
      'a failed photo upload stops before completing personal onboarding',
      (tester) async {
    final source = await writeSourceImage(tester);
    final picker = _FakeImagePickerPlatform(source.path);
    final harness = await pumpOnboarding(tester);
    final profile = harness.profileState as _FakeProfileState
      ..uploadResult = false;

    await selectPhoto(tester, source, picker);
    await tapContinue(tester);
    for (var i = 0; i < 20 && profile.uploadPaths.isEmpty; i++) {
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 200));

    expect(profile.uploadPaths, hasLength(1));
    expect(profile.completedNames, isEmpty);
    expect(profile.userProfile?.profileOnboardingCompletedAt, isNull);
    expect(find.byType(PersonalOnboardingScreen), findsOneWidget);
    expect(find.text('couple-onboarding'), findsNothing);
  });

  testWidgets(
      'denied OS notification permission keeps the toggle and storage OFF and skips backend sync',
      (tester) async {
    SharedPreferences.setMockInitialValues({'notifications_enabled': false});
    StorageService.resetForTest();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var settingsCalls = 0;
    var permissionRequests = 0;
    messenger.setMockMethodCallHandler(messagingChannel, (call) async {
      switch (call.method) {
        case 'Messaging#getNotificationSettings':
          settingsCalls += 1;
          return <String, int>{'authorizationStatus': 0};
        case 'Messaging#requestPermission':
          permissionRequests += 1;
          return <String, int>{'authorizationStatus': 0};
        default:
          return null;
      }
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(messagingChannel, null),
    );

    final harness = await pumpOnboarding(tester);
    final switchFinder = await notificationSwitch(tester);
    expect(settingsCalls, 0);
    expect(permissionRequests, 0);
    expect(tester.widget<Switch>(switchFinder).value, isFalse);

    await tester.tap(switchFinder);
    for (var i = 0; i < 20 && permissionRequests == 0; i++) {
      await tester.pump();
    }
    await tester.pump();
    await tester.pump();

    expect(settingsCalls, 1);
    expect(permissionRequests, 1);
    expect(await StorageService.getNotificationsEnabled(), isFalse);
    expect(harness.authState.notificationSyncCalls, 0);
    expect(tester.widget<Switch>(switchFinder).value, isFalse);
    expect(find.text('Notifiche disattivate'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
      'enabling notifications with granted OS permission persists ON, syncs and Continue completes without a second prompt',
      (tester) async {
    SharedPreferences.setMockInitialValues({'notifications_enabled': false});
    StorageService.resetForTest();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var settingsCalls = 0;
    var permissionRequests = 0;
    var authorizationStatus = 0;
    messenger.setMockMethodCallHandler(messagingChannel, (call) async {
      switch (call.method) {
        case 'Messaging#getNotificationSettings':
          settingsCalls += 1;
          return <String, int>{'authorizationStatus': authorizationStatus};
        case 'Messaging#requestPermission':
          permissionRequests += 1;
          authorizationStatus = 1;
          return <String, int>{'authorizationStatus': authorizationStatus};
        default:
          return null;
      }
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(messagingChannel, null),
    );

    final harness = await pumpOnboarding(tester);
    final profile = harness.profileState as _FakeProfileState;
    final switchFinder = await notificationSwitch(tester);

    await tester.tap(switchFinder);
    for (var i = 0;
        i < 20 && harness.authState.notificationSyncCalls == 0;
        i++) {
      await tester.pump();
    }
    await tester.pump();
    await tester.pump();

    expect(settingsCalls, 1);
    expect(permissionRequests, 1);
    expect(harness.authState.notificationSyncCalls, 1);
    expect(await StorageService.getNotificationsEnabled(), isTrue);
    expect(tester.widget<Switch>(switchFinder).value, isTrue);
    expect(find.text('Notifiche attivate'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));

    await tapContinue(tester);
    await tester.pumpAndSettle();

    expect(permissionRequests, 1);
    expect(harness.authState.notificationSyncCalls, 1);
    expect(await StorageService.getNotificationsEnabled(), isTrue);
    expect(profile.completedNames, ['Alex']);
    expect(find.text('couple-onboarding'), findsOneWidget);
  });

  testWidgets(
      'Continue with default notifications ON requests permission, persists ON, syncs and completes',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var settingsCalls = 0;
    var permissionRequests = 0;
    var authorizationStatus = 0;
    messenger.setMockMethodCallHandler(messagingChannel, (call) async {
      switch (call.method) {
        case 'Messaging#getNotificationSettings':
          settingsCalls += 1;
          return <String, int>{'authorizationStatus': authorizationStatus};
        case 'Messaging#requestPermission':
          permissionRequests += 1;
          authorizationStatus = 1;
          return <String, int>{'authorizationStatus': authorizationStatus};
        default:
          return null;
      }
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(messagingChannel, null),
    );

    final harness = await pumpOnboarding(tester);
    final profile = harness.profileState as _FakeProfileState;
    final switchFinder = await notificationSwitch(tester);
    expect(tester.widget<Switch>(switchFinder).value, isTrue);
    expect(settingsCalls, 0);
    expect(permissionRequests, 0);

    await tapContinue(tester);
    await tester.pumpAndSettle();

    expect(settingsCalls, 1);
    expect(permissionRequests, 1);
    expect(harness.authState.notificationSyncCalls, 1);
    expect(await StorageService.getNotificationsEnabled(), isTrue);
    expect(profile.completedNames, ['Alex']);
    expect(find.text('couple-onboarding'), findsOneWidget);
  });

  testWidgets(
      'Continue with default notifications ON and denied permission leaves notifications OFF, skips sync and completes',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var settingsCalls = 0;
    var permissionRequests = 0;
    messenger.setMockMethodCallHandler(messagingChannel, (call) async {
      switch (call.method) {
        case 'Messaging#getNotificationSettings':
          settingsCalls += 1;
          return <String, int>{'authorizationStatus': 0};
        case 'Messaging#requestPermission':
          permissionRequests += 1;
          return <String, int>{'authorizationStatus': 0};
        default:
          return null;
      }
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(messagingChannel, null),
    );

    final harness = await pumpOnboarding(tester);
    final profile = harness.profileState as _FakeProfileState;
    final switchFinder = await notificationSwitch(tester);
    expect(tester.widget<Switch>(switchFinder).value, isTrue);

    await tapContinue(tester);
    await tester.pumpAndSettle();

    expect(settingsCalls, 1);
    expect(permissionRequests, 1);
    expect(harness.authState.notificationSyncCalls, 0);
    expect(await StorageService.getNotificationsEnabled(), isFalse);
    expect(profile.completedNames, ['Alex']);
    expect(find.text('couple-onboarding'), findsOneWidget);
  });
}
