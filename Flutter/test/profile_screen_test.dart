import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/root_background.dart';
import 'test_helpers/test_png.dart';

class _FakePartnerRepository extends PartnershipRepository {
  _FakePartnerRepository({required this.requestResult});

  ResultWrapper<void> requestResult;
  int requests = 0;

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async {
    return Success(PartnershipResponse(success: true));
  }

  @override
  Future<ResultWrapper<PartnershipCancellation?>> getCancellation() async {
    return const Success<PartnershipCancellation?>(null);
  }

  @override
  Future<ResultWrapper<void>> requestCancellation(int partnershipId) async {
    requests += 1;
    return requestResult;
  }
}

class _FakeAuthState extends AuthState {
  _FakeAuthState({required this.hasPartnerValue});

  final bool hasPartnerValue;
  ResultWrapper<void>? notificationResult = const Success<void>(null);
  Completer<ResultWrapper<void>?>? notificationGate;
  int notificationSyncCalls = 0;

  @override
  bool get hasPartner => hasPartnerValue;

  @override
  int? get partnershipId => 5;

  @override
  Future<void> refreshPartnershipFromRealtime() async {}

  @override
  Future<ResultWrapper<void>?> syncNotificationPreference() async {
    notificationSyncCalls += 1;
    final gate = notificationGate;
    if (gate != null) return gate.future;
    return notificationResult;
  }
}

class _FakeProfileState extends ProfileState {
  String coupleEmojiValue = '❤️';
  bool uploading = false;
  final List<String> coupleEmojiUpdates = [];
  final List<String> photoUploads = [];
  Uint8List? uploadedBytes;

  @override
  User? get userProfile => User(id: 1, displayName: 'Me');

  @override
  String get coupleEmojis => coupleEmojiValue;

  @override
  bool get isUploading => uploading;

  @override
  Future<void> loadProfile({bool force = false}) async {}

  @override
  Future<void> updateCoupleEmojis(String emojis) async {
    coupleEmojiUpdates.add(emojis);
  }

  @override
  Future<bool> uploadProfilePhoto(String filePath) async {
    photoUploads.add(filePath);
    // Mirror the real upload reading the file before the caller cleans it up.
    uploadedBytes = File(filePath).readAsBytesSync();
    return true;
  }
}

/// Returns a real PNG path for the crop step without touching a platform picker.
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
    PackageInfo.setMockInitialValues(
      appName: 'JustUS',
      packageName: 'com.fezze.justus',
      version: '2.0.0',
      buildNumber: '10',
      buildSignature: '',
    );
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    NotificationService().resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(messagingChannel, null);
  });

  Future<(_FakePartnerRepository, PartnerState)> pumpProfile(
    WidgetTester tester, {
    required bool hasPartner,
    ResultWrapper<void>? requestResult,
    _FakeProfileState? profileState,
    _FakeAuthState? authState,
    ThemeData? theme,
    bool settle = true,
  }) async {
    final repository = _FakePartnerRepository(
      requestResult: requestResult ?? const Success<void>(null),
    );
    final partnerState = PartnerState(repository: repository);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ProfileState>.value(
              value: profileState ?? _FakeProfileState()),
          ChangeNotifierProvider<AuthState>.value(
              value: authState ?? _FakeAuthState(hasPartnerValue: hasPartner)),
          ChangeNotifierProvider<PartnerState>.value(value: partnerState),
          Provider<UpdateService>(create: (_) => UpdateService()),
          ChangeNotifierProvider<ThemeProvider>.value(value: ThemeProvider()),
          ChangeNotifierProvider<GameState>.value(value: GameState()),
          ChangeNotifierProvider<BucketState>.value(value: BucketState()),
          ChangeNotifierProvider<DriveState>.value(value: DriveState()),
          ChangeNotifierProvider<MoodState>.value(value: MoodState()),
          ChangeNotifierProvider<HomepageState>.value(value: HomepageState()),
        ],
        child: MaterialApp(
          theme: theme,
          localizationsDelegates: LanguageHelper.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('it'),
          navigatorKey: ErrorHandler.navigatorKey,
          home: ProfileScreen(
            tabIndex: 6,
            tabNotifier: TabIndexNotifier()..index = 6,
          ),
          routes: {
            AppRoutes.partner: (_) =>
                const Scaffold(body: Text('partner-route')),
          },
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }

    return (repository, partnerState);
  }

  Future<Finder> notificationSwitchFinder(WidgetTester tester) async {
    final tile = find.ancestor(
      of: find.byIcon(Icons.notifications_active),
      matching: find.byType(VPSettingTile),
    );
    await tester.scrollUntilVisible(tile, 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump();
    return find.descendant(of: tile, matching: find.byType(Switch));
  }

  Future<void> tapCancellationButton(WidgetTester tester) async {
    final button = find.text('RICHIEDI LA CANCELLAZIONE DELLA PARTNERSHIP');
    await tester.scrollUntilVisible(button, 400,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  /// Yields to the real event loop (image decode, rasterization, file IO).
  Future<void> pumpUntil(
    WidgetTester tester,
    bool Function() done, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final stopwatch = Stopwatch()..start();
    while (!done() && stopwatch.elapsed < timeout) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump();
    }
    expect(done(), isTrue, reason: 'Condition not met within $timeout');
  }

  Future<File> writeSourceImage(WidgetTester tester) async {
    final dir = Directory.systemTemp.createTempSync('justus_profile_source');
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

  Future<void> openProfilePhotoPicker(WidgetTester tester) async {
    final tile = find.text('Foto profilo');
    await tester.scrollUntilVisible(tile, 400,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(tile);
    await tester.pumpAndSettle();
  }

  Future<void> openCropFromPicker(
      WidgetTester tester, _FakeImagePickerPlatform picker) async {
    final original = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = picker;
    addTearDown(() => ImagePickerPlatform.instance = original);

    await openProfilePhotoPicker(tester);
    await tester.tap(find.text('Dalla galleria'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('the profile background is the canvas in both themes',
      (tester) async {
    for (final (theme, palette) in [
      (AppTheme.dark, AppPalette.dark),
      (AppTheme.light, AppPalette.light),
    ]) {
      await pumpProfile(tester, hasPartner: false, theme: theme);
      expect(rootScaffoldColor(tester), palette.canvas);
    }
  });

  testWidgets('the displayed version is read fresh, not from the cache',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_version': 'v1.0.0'});
    StorageService.resetForTest();

    await pumpProfile(tester, hasPartner: true);

    expect(find.text('Versione JustUS v2.0.0'), findsOneWidget);
    expect(find.text('Versione JustUS v1.0.0'), findsNothing);
  });

  testWidgets('the profile photo picker offers only camera and gallery',
      (tester) async {
    await pumpProfile(tester, hasPartner: true);

    await openProfilePhotoPicker(tester);

    expect(find.text('Scatta foto'), findsOneWidget);
    expect(find.text('Dalla galleria'), findsOneWidget);
    expect(find.text('Audio'), findsNothing);
    expect(find.text('Documento (PDF)'), findsNothing);
  });

  testWidgets(
      'the profile photo tile shows a loading indicator while uploading',
      (tester) async {
    final profile = _FakeProfileState()..uploading = true;
    await pumpProfile(tester,
        hasPartner: true, profileState: profile, settle: false);

    final tile = find.text('Foto profilo');
    await tester.scrollUntilVisible(tile, 400,
        scrollable: find.byType(Scrollable).first);

    final row = find.ancestor(of: tile, matching: find.byType(VPSettingTile));
    expect(
      find.descendant(
        of: row,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a picked photo is cropped before the cropped file is uploaded',
      (tester) async {
    final source = await writeSourceImage(tester);
    final picker = _FakeImagePickerPlatform(source.path);
    final profile = _FakeProfileState();
    await pumpProfile(tester, hasPartner: true, profileState: profile);

    await openCropFromPicker(tester, picker);

    expect(find.byType(PhotoCropScreen), findsOneWidget);
    expect(profile.photoUploads, isEmpty,
        reason: 'nothing is uploaded before the crop is confirmed');
    expect(picker.lastOptions?.maxWidth, isNull,
        reason: 'the picker must not downscale before cropping');

    await pumpUntil(
        tester,
        () =>
            tester
                .widget<FilledButton>(
                    find.widgetWithText(FilledButton, 'Usa foto'))
                .onPressed !=
            null);
    await tester.tap(find.widgetWithText(FilledButton, 'Usa foto'));
    await pumpUntil(
        tester,
        () =>
            profile.photoUploads.isNotEmpty &&
            !File(profile.photoUploads.single).existsSync());

    expect(profile.photoUploads.single, isNot(source.path));

    final decoded = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(profile.uploadedBytes!);
      return (await codec.getNextFrame()).image;
    });
    expect(decoded!.width, 512);
    expect(decoded.height, 512);
    decoded.dispose();
  });

  testWidgets('cancelling the crop never starts an upload', (tester) async {
    final source = await writeSourceImage(tester);
    final picker = _FakeImagePickerPlatform(source.path);
    final profile = _FakeProfileState();
    await pumpProfile(tester, hasPartner: true, profileState: profile);

    await openCropFromPicker(tester, picker);
    expect(find.byType(PhotoCropScreen), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Annulla'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(PhotoCropScreen), findsNothing);
    expect(profile.photoUploads, isEmpty);
  });

  testWidgets('the couple emoji setting opens the shared picker and saves',
      (tester) async {
    final profile = _FakeProfileState();
    await pumpProfile(tester, hasPartner: true, profileState: profile);

    final tile = find.text('Emoji della coppia');
    await tester.scrollUntilVisible(tile, 400,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(find.byType(EmojiPickerSheet), findsOneWidget);

    await tester.tap(find.text('😀').first);
    await tester.pumpAndSettle();

    expect(profile.coupleEmojiUpdates, ['😀']);
  });

  testWidgets('the couple emoji setting shows the shared couple emoji',
      (tester) async {
    final profile = _FakeProfileState()..coupleEmojiValue = '💜';
    await pumpProfile(tester, hasPartner: true, profileState: profile);

    expect(find.text('💜'), findsOneWidget);
  });

  testWidgets('the cancellation button is hidden without a partner',
      (tester) async {
    await pumpProfile(tester, hasPartner: false);

    expect(
        find.text('RICHIEDI LA CANCELLAZIONE DELLA PARTNERSHIP'), findsNothing);
  });

  testWidgets('the button opens a simple confirmation dialog', (tester) async {
    await pumpProfile(tester, hasPartner: true);

    await tapCancellationButton(tester);

    expect(find.text('Richiedi la cancellazione della partnership'),
        findsOneWidget);
    expect(
      find.text(
          'Il tuo partner deve approvare. L\'app resterà in pausa fino ad allora.'),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'Richiedi cancellazione'),
        findsOneWidget);
  });

  testWidgets(
      'the cancellation button wraps and remains tappable on narrow screens',
      (tester) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await pumpProfile(tester, hasPartner: true);

    final button = find.text('RICHIEDI LA CANCELLAZIONE DELLA PARTNERSHIP');
    await tester.scrollUntilVisible(
      button,
      400,
      scrollable: find.byType(Scrollable).first,
    );

    expect(tester.takeException(), isNull);
    expect(tester.getRect(button).left, greaterThanOrEqualTo(0));
    expect(tester.getRect(button).right, lessThanOrEqualTo(420));

    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(find.text('Richiedi la cancellazione della partnership'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the logout button wraps and remains tappable at 320px',
      (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await pumpProfile(tester, hasPartner: true);

    final label = find.text('DISCONNETTI SESSIONE');
    final button = find
        .ancestor(
          of: label,
          matching: find.byType(InkWell),
        )
        .first;
    await tester.scrollUntilVisible(
      label,
      400,
      scrollable: find.byType(Scrollable).first,
    );

    expect(tester.takeException(), isNull);
    expect(tester.getRect(button).left, greaterThanOrEqualTo(0));
    expect(tester.getRect(button).right, lessThanOrEqualTo(320));

    await tester.tap(label);
    await tester.pumpAndSettle();

    expect(find.byType(VPDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a confirmed request lands on PartnerScreen', (tester) async {
    final (repository, _) = await pumpProfile(tester, hasPartner: true);

    await tapCancellationButton(tester);
    await tester
        .tap(find.widgetWithText(FilledButton, 'Richiedi cancellazione'));
    await tester.pumpAndSettle();

    expect(repository.requests, 1);
    expect(find.text('partner-route'), findsOneWidget);
    expect(find.text('Cancellazione richiesta'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a cooldown failure stays on Profile and shows the error',
      (tester) async {
    final (repository, _) = await pumpProfile(
      tester,
      hasPartner: true,
      requestResult: const GenericError<void>(
        details: AppError(
          code: ErrorCodes.apiValidation013,
          message: 'Cooldown',
        ),
      ),
    );

    await tapCancellationButton(tester);
    await tester
        .tap(find.widgetWithText(FilledButton, 'Richiedi cancellazione'));
    await tester.pumpAndSettle();

    expect(repository.requests, 1);
    expect(find.text('partner-route'), findsNothing);
    expect(find.textContaining('API-VALIDATION-013'), findsOneWidget);
  });

  testWidgets(
      'notification toggle ignores unchanged values, confirms after persistence and enforces the 5s cooldown',
      (tester) async {
    SharedPreferences.setMockInitialValues({'notifications_enabled': true});
    StorageService.resetForTest();
    final auth = _FakeAuthState(hasPartnerValue: false);
    await pumpProfile(tester, hasPartner: false, authState: auth);
    final switchFinder = await notificationSwitchFinder(tester);

    var toggle = tester.widget<Switch>(switchFinder);
    expect(toggle.value, isTrue);
    expect(toggle.onChanged, isNotNull);

    // Same value as the current preference: no request, no cooldown.
    toggle.onChanged!(true);
    await tester.pump();
    expect(auth.notificationSyncCalls, 0);
    expect(tester.widget<Switch>(switchFinder).onChanged, isNotNull);

    await tester.tap(switchFinder);
    await tester.pump();
    expect(auth.notificationSyncCalls, 1);
    expect(await StorageService.getNotificationsEnabled(), isFalse);
    expect(find.text('Notifiche disattivate'), findsOneWidget);
    expect(find.text('Notifiche attivate'), findsNothing);
    expect(tester.widget<Switch>(switchFinder).value, isFalse);
    expect(tester.widget<Switch>(switchFinder).onChanged, isNull);

    // Taps during the cooldown neither toggle the value nor send a request.
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(switchFinder);
    await tester.pump();
    expect(auth.notificationSyncCalls, 1);
    expect(tester.widget<Switch>(switchFinder).value, isFalse);
    expect(tester.widget<Switch>(switchFinder).onChanged, isNull);

    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<Switch>(switchFinder).onChanged, isNotNull);

    await tester.tap(switchFinder);
    await tester.pump();
    for (var i = 0; i < 20 && auth.notificationSyncCalls < 2; i++) {
      await tester.pump();
    }
    expect(auth.notificationSyncCalls, 2);
    expect(await StorageService.getNotificationsEnabled(), isTrue);
    expect(find.text('Notifiche attivate'), findsOneWidget);
    expect(tester.widget<Switch>(switchFinder).value, isTrue);
    expect(tester.widget<Switch>(switchFinder).onChanged, isNull);

    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
      'pending notification sync keeps the switch disabled past 5s and blocks duplicate requests',
      (tester) async {
    SharedPreferences.setMockInitialValues({'notifications_enabled': true});
    StorageService.resetForTest();
    final auth = _FakeAuthState(hasPartnerValue: false)
      ..notificationGate = Completer<ResultWrapper<void>?>();
    await pumpProfile(tester, hasPartner: false, authState: auth);
    final switchFinder = await notificationSwitchFinder(tester);

    await tester.tap(switchFinder);
    await tester.pump();
    expect(auth.notificationSyncCalls, 1);
    expect(tester.widget<Switch>(switchFinder).value, isFalse);
    expect(tester.widget<Switch>(switchFinder).onChanged, isNull);

    await tester.pump(const Duration(seconds: 6));
    expect(tester.widget<Switch>(switchFinder).onChanged, isNull);
    await tester.tap(switchFinder);
    await tester.pump();
    expect(auth.notificationSyncCalls, 1);

    auth.notificationGate!.complete(const Success<void>(null));
    await tester.pump();
    await tester.pump();
    expect(find.text('Notifiche disattivate'), findsOneWidget);
    expect(auth.notificationSyncCalls, 1);
    expect(tester.widget<Switch>(switchFinder).onChanged, isNotNull);

    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
      'failed notification sync rolls back the preference and shows the error, never success',
      (tester) async {
    SharedPreferences.setMockInitialValues({'notifications_enabled': true});
    StorageService.resetForTest();
    final auth = _FakeAuthState(hasPartnerValue: false)
      ..notificationResult = const GenericError<void>(
        code: 500,
        message: 'write failed',
        details: AppError(code: ErrorCodes.dbWrite001, message: 'write failed'),
      );
    await pumpProfile(tester, hasPartner: false, authState: auth);
    final switchFinder = await notificationSwitchFinder(tester);

    await tester.tap(switchFinder);
    await tester.pump();
    await tester.pump();

    expect(find.text('Notifiche disattivate'), findsNothing);
    expect(find.textContaining('DB-WRITE-001'), findsOneWidget);
    expect(await StorageService.getNotificationsEnabled(), isTrue);
    expect(tester.widget<Switch>(switchFinder).value, isTrue);
    expect(tester.widget<Switch>(switchFinder).onChanged, isNull);

    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
      'HTTP 429 rolls back, shows the error and keeps the switch disabled until Retry-After expires',
      (tester) async {
    SharedPreferences.setMockInitialValues({'notifications_enabled': true});
    StorageService.resetForTest();
    final auth = _FakeAuthState(hasPartnerValue: false)
      ..notificationResult = const GenericError<void>(
        code: 429,
        message: 'Too many requests',
        details: AppError(
          code: ErrorCodes.secBlock001,
          message: 'Too many requests',
        ),
        retryAfter: Duration(seconds: 12),
      );
    await pumpProfile(tester, hasPartner: false, authState: auth);
    final switchFinder = await notificationSwitchFinder(tester);

    await tester.tap(switchFinder);
    await tester.pump();
    await tester.pump();

    expect(find.text('Notifiche disattivate'), findsNothing);
    expect(find.textContaining('SEC-BLOCK-001'), findsWidgets);
    expect(tester.widget<Switch>(switchFinder).value, isTrue);
    expect(tester.widget<Switch>(switchFinder).onChanged, isNull);

    await tester.tap(find.text('Chiudi'));
    await tester.pumpAndSettle();
    expect(await StorageService.getNotificationsEnabled(), isTrue);

    // Cooldown ends at 5s but Retry-After still blocks further requests.
    await tester.pump(const Duration(seconds: 5));
    expect(tester.widget<Switch>(switchFinder).onChanged, isNull);
    await tester.tap(switchFinder);
    await tester.pump();
    expect(auth.notificationSyncCalls, 1);

    await tester.pump(const Duration(seconds: 4));
    expect(tester.widget<Switch>(switchFinder).onChanged, isNull);

    await tester.pump(const Duration(seconds: 4));
    expect(tester.widget<Switch>(switchFinder).onChanged, isNotNull);

    auth.notificationResult = const Success<void>(null);
    await tester.tap(switchFinder);
    await tester.pump();
    expect(auth.notificationSyncCalls, 2);
    expect(find.text('Notifiche disattivate'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
      'enabling notifications requests OS permission, persists ON and syncs; repeat toggle reuses granted permission',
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
        () => messenger.setMockMethodCallHandler(messagingChannel, null));

    final auth = _FakeAuthState(hasPartnerValue: false);
    await pumpProfile(tester, hasPartner: false, authState: auth);
    final switchFinder = await notificationSwitchFinder(tester);
    expect(tester.widget<Switch>(switchFinder).value, isFalse);

    await tester.tap(switchFinder);
    await tester.pump();
    for (var i = 0; i < 20 && auth.notificationSyncCalls < 1; i++) {
      await tester.pump();
    }
    await tester.pump();

    expect(settingsCalls, 1);
    expect(permissionRequests, 1);
    expect(await StorageService.getNotificationsEnabled(), isTrue);
    expect(auth.notificationSyncCalls, 1);
    expect(tester.widget<Switch>(switchFinder).value, isTrue);
    expect(find.text('Notifiche attivate'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.tap(switchFinder);
    await tester.pump();
    for (var i = 0; i < 20 && auth.notificationSyncCalls < 2; i++) {
      await tester.pump();
    }
    await tester.pump();

    expect(permissionRequests, 1);
    expect(await StorageService.getNotificationsEnabled(), isFalse);
    expect(auth.notificationSyncCalls, 2);
    expect(tester.widget<Switch>(switchFinder).value, isFalse);

    await tester.pump(const Duration(seconds: 5));
    await tester.tap(switchFinder);
    await tester.pump();
    for (var i = 0; i < 20 && auth.notificationSyncCalls < 3; i++) {
      await tester.pump();
    }
    await tester.pump();

    expect(settingsCalls, 2);
    expect(permissionRequests, 1);
    expect(await StorageService.getNotificationsEnabled(), isTrue);
    expect(auth.notificationSyncCalls, 3);
    expect(tester.widget<Switch>(switchFinder).value, isTrue);

    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
      'denied OS notification permission keeps storage and toggle OFF and skips backend sync',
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
        () => messenger.setMockMethodCallHandler(messagingChannel, null));

    final auth = _FakeAuthState(hasPartnerValue: false);
    await pumpProfile(tester, hasPartner: false, authState: auth);
    final switchFinder = await notificationSwitchFinder(tester);
    expect(tester.widget<Switch>(switchFinder).value, isFalse);

    await tester.tap(switchFinder);
    await tester.pump();
    for (var i = 0; i < 20 && tester.widget<Switch>(switchFinder).value; i++) {
      await tester.pump();
    }

    expect(settingsCalls, 2);
    expect(permissionRequests, 1);
    expect(await StorageService.getNotificationsEnabled(), isFalse);
    expect(auth.notificationSyncCalls, 0);
    expect(tester.widget<Switch>(switchFinder).value, isFalse);
    expect(find.text('Notifiche disattivate'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
      'profile toggle starts OFF when stored ON but OS permission is not granted',
      (tester) async {
    SharedPreferences.setMockInitialValues({'notifications_enabled': true});
    StorageService.resetForTest();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var permissionRequests = 0;
    messenger.setMockMethodCallHandler(messagingChannel, (call) async {
      switch (call.method) {
        case 'Messaging#getNotificationSettings':
          return <String, int>{'authorizationStatus': 0};
        case 'Messaging#requestPermission':
          permissionRequests += 1;
          return <String, int>{'authorizationStatus': 0};
        default:
          return null;
      }
    });
    addTearDown(
        () => messenger.setMockMethodCallHandler(messagingChannel, null));

    await pumpProfile(tester, hasPartner: false);

    final switchFinder = await notificationSwitchFinder(tester);
    expect(tester.widget<Switch>(switchFinder).value, isFalse);
    expect(permissionRequests, 0,
        reason: 'loading the profile must not prompt for permission');
    expect(await StorageService.getNotificationsEnabled(), isTrue);
  });

  testWidgets(
      'profile notification toggle shows no default value until the real state loads',
      (tester) async {
    SharedPreferences.setMockInitialValues({'notifications_enabled': true});
    StorageService.resetForTest();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final gate = Completer<Map<String, int>>();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(messagingChannel, (call) async {
      if (call.method == 'Messaging#getNotificationSettings') {
        return gate.future;
      }
      return null;
    });
    addTearDown(
        () => messenger.setMockMethodCallHandler(messagingChannel, null));

    await pumpProfile(tester, hasPartner: false, settle: false);

    final tile = find.ancestor(
      of: find.byIcon(Icons.notifications_active),
      matching: find.byType(VPSettingTile),
    );
    expect(find.descendant(of: tile, matching: find.byType(Switch)),
        findsNothing);
    expect(
      find.descendant(
          of: tile, matching: find.byType(CircularProgressIndicator)),
      findsOneWidget,
    );

    gate.complete(<String, int>{'authorizationStatus': 1});
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Switch>(
              find.descendant(of: tile, matching: find.byType(Switch)))
          .value,
      isTrue,
    );
  });
}
