import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';

import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/source_scan.dart';

class MockHttpClient extends Mock implements http.Client {}

class _FakeApkClient extends http.BaseClient {
  _FakeApkClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
      handler;
  final List<http.BaseRequest> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    requests.add(request);
    return handler(request);
  }
}

class _RecordingApkInstaller implements ApkInstaller {
  bool permitted = true;
  bool settingsOpened = true;
  Object? installError;
  final List<VerifiedApk> installed = [];
  int permissionChecks = 0;
  int permissionSettingsCalls = 0;

  @override
  Future<bool> hasInstallPermission() async {
    permissionChecks++;
    return permitted;
  }

  @override
  Future<void> openInstallPermissionSettings() async {
    permissionSettingsCalls++;
    if (!settingsOpened) {
      throw const ApkInstallException('SETTINGS_UNAVAILABLE');
    }
  }

  @override
  Future<void> install(VerifiedApk apk) async {
    final error = installError;
    if (error != null) throw error;
    installed.add(apk);
  }
}

/// Returns a canned result, so `UpdateService`'s own decision logic is
/// exercised without a network round trip.
class _FakeVersionRepository extends VersionRepository {
  _FakeVersionRepository(this._result);

  final ResultWrapper<AppVersionResponse> _result;

  int checkAppVersionCalls = 0;

  @override
  Future<ResultWrapper<AppVersionResponse>> checkAppVersion() async {
    checkAppVersionCalls++;
    return _result;
  }
}

class _QueuedVersionRepository extends VersionRepository {
  _QueuedVersionRepository(this._results);

  final List<ResultWrapper<AppVersionResponse>> _results;
  int checkAppVersionCalls = 0;

  @override
  Future<ResultWrapper<AppVersionResponse>> checkAppVersion() async {
    final index = checkAppVersionCalls < _results.length
        ? checkAppVersionCalls
        : _results.length - 1;
    checkAppVersionCalls++;
    return _results[index];
  }
}

class _GatedVersionRepository extends VersionRepository {
  final Completer<ResultWrapper<AppVersionResponse>> gate =
      Completer<ResultWrapper<AppVersionResponse>>();
  int checkAppVersionCalls = 0;

  @override
  Future<ResultWrapper<AppVersionResponse>> checkAppVersion() {
    checkAppVersionCalls++;
    return gate.future;
  }
}

class _FakePartnershipRepository extends PartnershipRepository {
  _FakePartnershipRepository(this.result);

  final ResultWrapper<PartnershipResponse> result;

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async => result;
}

class _FakeUserRepository extends UserRepository {
  _FakeUserRepository(this.result);

  final ResultWrapper<User> result;

  @override
  Future<ResultWrapper<User>> fetchProfile() async => result;
}

class _RoutingProfileState extends ProfileState {
  _RoutingProfileState({required this.result});

  final ResultWrapper<User> result;

  @override
  Future<ResultWrapper<User>> fetchProfileForRouting() async => result;
}

class _NoopInitAuthState extends AuthState {
  _NoopInitAuthState({
    super.partnershipRepo,
    super.userRepo,
  });

  @override
  Future<void> init() async {}
}

/// The dialog's own barrier. A modal route builds an `AnimatedModalBarrier`,
/// a `ModalBarrier` subclass, so `find.byType` (exact runtime type) misses it.
ModalBarrier _dialogBarrier(WidgetTester tester) => tester
    .widgetList<ModalBarrier>(
        find.byWidgetPredicate((widget) => widget is ModalBarrier))
    .last;

/// `PopScope` is created without an explicit type argument, so its runtime type
/// is `PopScope<dynamic>` and `find.byType(PopScope<void>)` misses it too.
PopScope<dynamic> _dialogPopScope(WidgetTester tester) => tester
    .widgetList<PopScope<dynamic>>(
        find.byWidgetPredicate((widget) => widget is PopScope))
    .last;

AppVersionResponse _version({
  required int build,
  required int minBuild,
  bool forceUpdate = false,
  String version = '2.0.0',
  String apkUrl = 'https://example.test/justus.apk',
  String changelog = 'Fixed the thing',
  String sha256 = _sha256,
}) {
  return AppVersionResponse(
    version: version,
    build: build,
    minBuild: minBuild,
    forceUpdate: forceUpdate,
    apkUrl: apkUrl,
    changelog: changelog,
    sha256: sha256,
  );
}

PartnershipResponse _partnership({
  int userA = 42,
  int userB = 77,
  bool accepted = true,
  DateTime? user1CompletedAt,
  DateTime? user2CompletedAt,
}) {
  if (!accepted) return PartnershipResponse(success: true);
  return PartnershipResponse(
    success: true,
    partnershipId: 9001,
    status: 'accepted',
    partner: User(id: userB, displayName: 'Partner'),
    userIdA: userA,
    userIdB: userB,
    coupleOnboardingUser1CompletedAt: user1CompletedAt,
    coupleOnboardingUser2CompletedAt: user2CompletedAt,
  );
}

Future<void> _pumpSplashApp(
  WidgetTester tester, {
  required UpdateService service,
  required AuthState auth,
  required PartnerState partner,
  required ProfileState profile,
}) {
  return tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<UpdateService>.value(value: service),
        ChangeNotifierProvider<AuthState>.value(value: auth),
        ChangeNotifierProvider<PartnerState>.value(value: partner),
        ChangeNotifierProvider<ProfileState>.value(value: profile),
      ],
      child: UpdateGateHost(
        child: MaterialApp(
          navigatorKey: ErrorHandler.navigatorKey,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          builder: (context, child) => UpdateGateOverlay(
            child: child ?? const SizedBox.shrink(),
          ),
          home: const SplashScreen(),
          routes: {
            AppRoutes.login: (_) => const Scaffold(body: Text('login-route')),
            AppRoutes.partner: (_) =>
                const Scaffold(body: Text('partner-route')),
            AppRoutes.onboardingProfile: (_) =>
                const Scaffold(body: Text('onboarding-profile-route')),
            AppRoutes.onboardingCouple: (_) =>
                const Scaffold(body: Text('onboarding-couple-route')),
            AppRoutes.mainShell: (_) =>
                const Scaffold(body: Text('main-shell-route')),
          },
        ),
      ),
    ),
  );
}

const String _sha256 =
    '039058c6f2c0cb492c533b0a4d14ef77cc0f78abccced5287d84a1a2011cfb81';
const String _sha2561024 =
    '70fed6959082234eebf9866d43ddc7c9b599c0cea24d1fbef8167e8b2ae3dfad';
const String _sha2561To8 =
    '66840dda154e8a113c31dd0ad32f7f3a366a80e8136979d8f5a101d3d29d6f72';
const String _sha256256Ones =
    '2661920f2409dd6c8adeb0c44972959f232b6429afa913845d0fd95e7e768234';
const String _sha25664Threes =
    '6aa56c4bcd208911792ad24c7681fefb93bed51903afc54860c9bd37e41e5a31';
const String _sha256999 =
    'e740a6faf2db65f5853148d75d9a335d7c4b94ab106fe5f237bc34fdcfc74584';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const urlLauncherChannel = MethodChannel('plugins.flutter.io/url_launcher');
  final launchedUrls = <String>[];

  late _FakeVersionRepository repo;
  late UpdateService service;
  late _RecordingApkInstaller installer;
  late BuildContext checkContext;
  late Directory tempDir;

  setUpAll(() {
    registerFallbackValue(Uri());
  });

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    ApiService.clearHeadersCache();
    launchedUrls.clear();
    tempDir = Directory.systemTemp.createTempSync('justus_update_apk_');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(urlLauncherChannel, (call) async {
      if (call.method == 'canLaunch' || call.method == 'supportsMode') {
        return true;
      }
      if (call.method == 'launch') {
        launchedUrls.add((call.arguments as Map)['url'] as String);
        return true;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(urlLauncherChannel, null);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  /// Pumps an app whose only action runs the real `UpdateService.checkVersion`
  /// against a real `BuildContext` — what both call sites do.
  Future<void> pumpCheck(
    WidgetTester tester, {
    required ResultWrapper<AppVersionResponse> result,
    required String localBuild,
    String localVersion = '1.0.0',
    bool showNoUpdateToast = false,
    ApkDownloader? downloader,
    UpdateService? serviceOverride,
  }) async {
    PackageInfo.setMockInitialValues(
      appName: 'JustUS',
      packageName: 'com.fezze.justus',
      version: localVersion,
      buildNumber: localBuild,
      buildSignature: '',
    );

    repo = _FakeVersionRepository(result);
    installer = _RecordingApkInstaller();
    service = serviceOverride ??
        UpdateService(
            repository: repo,
            installer: installer,
            downloader: downloader ??
                ApkDownloader(
                  client: _FakeApkClient(
                    (_) async => http.StreamedResponse(
                      Stream.value(const [1, 2, 3]),
                      200,
                      contentLength: 3,
                    ),
                  ),
                  getTemporaryDirectory: () async => tempDir,
                ));

    await tester.pumpWidget(
      Provider<UpdateService>.value(
        value: service,
        child: UpdateGateHost(
          child: MaterialApp(
            navigatorKey: ErrorHandler.navigatorKey,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            builder: (context, child) => UpdateGateOverlay(
              child: child ?? const SizedBox.shrink(),
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  checkContext = context;
                  return TextButton(
                    onPressed: () => service.checkVersion(
                      context,
                      showNoUpdateToast: showNoUpdateToast,
                    ),
                    child: const Text('check'),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> runCheck(WidgetTester tester) async {
    await tester.tap(find.text('check'));
    await tester.pumpAndSettle();
  }

  Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 100; i++) {
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
      if (finder.evaluate().isNotEmpty) return;
    }
    fail('Timed out waiting for $finder');
  }

  File targetFile() => File(
      '${tempDir.path}${Platform.pathSeparator}apk_downloads'
      '${Platform.pathSeparator}justus.apk');

  File partialFile() => File('${targetFile().path}.part');

  /// The non-error toast schedules its own 4s auto-removal, which
  /// `testWidgets` fails on if it is still pending at teardown. Advancing the
  /// clock also pins that auto-dismiss.
  Future<void> expireToast(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  group('AppVersionResponse.fromJson', () {
    test('parses every field of the backend payload', () {
      final parsed = AppVersionResponse.fromJson({
        'version': '2.0.0',
        'build': 20,
        'min_build': 5,
        'force_update': true,
        'apk_url': 'https://example.test/justus.apk',
        'changelog': 'Fixed the thing',
        'sha256': _sha256,
      });

      expect(parsed.version, '2.0.0');
      expect(parsed.build, 20);
      expect(parsed.minBuild, 5);
      expect(parsed.forceUpdate, isTrue);
      expect(parsed.apkUrl, 'https://example.test/justus.apk');
      expect(parsed.changelog, 'Fixed the thing');
      expect(parsed.sha256, _sha256);
      expect(parsed.hasValidSha256, isTrue);
    });

    test('validates the sha256 format', () {
      for (final hash in [
        _sha256,
        '',
        'abc',
        _sha256.toUpperCase(),
        '${_sha256.substring(0, 63)}g',
      ]) {
        expect(
          AppVersionResponse.fromJson({'sha256': hash}).hasValidSha256,
          hash == _sha256,
          reason: hash,
        );
      }
    });

    test('absent fields fall back to the documented defaults', () {
      final parsed = AppVersionResponse.fromJson({});

      expect(parsed.version, isEmpty);
      expect(parsed.build, 0);
      expect(parsed.minBuild, 0);
      expect(parsed.forceUpdate, isFalse);
      expect(parsed.apkUrl, isEmpty);
      expect(parsed.changelog, isEmpty);
      expect(parsed.sha256, isEmpty);
    });

    test('a non-string sha256 is rejected instead of silently becoming empty',
        () {
      expect(
        () => AppVersionResponse.fromJson({'sha256': 123}),
        throwsA(isA<TypeError>()),
      );
    });

    test('build and min_build are truncated from a JSON double', () {
      final parsed = AppVersionResponse.fromJson({
        'build': 20.9,
        'min_build': 5.4,
      });

      expect(parsed.build, 20);
      expect(parsed.minBuild, 5);
    });

    test('only a real boolean true arms force_update, mirroring the backend',
        () {
      // `versionService.js` normalizes with `parsed.force_update === true`
      // before the payload leaves the server, so `'true'` and `1` cannot arrive
      // as truthy values. Pinning `== true` here keeps both sides on one rule.
      expect(
        AppVersionResponse.fromJson({'force_update': 'true'}).forceUpdate,
        isFalse,
      );
      expect(
        AppVersionResponse.fromJson({'force_update': 1}).forceUpdate,
        isFalse,
      );
      expect(
        AppVersionResponse.fromJson({'force_update': true}).forceUpdate,
        isTrue,
      );
    });

    test('a non-numeric build is rejected instead of silently becoming 0', () {
      // The backend refuses to serve a non-number build
      // (`typeof parsed.build !== "number"`), so this shape never arrives from
      // `versionService`. What matters is that the client does not degrade it
      // to "build 0", which would read as ancient and re-prompt forever.
      expect(
        () => AppVersionResponse.fromJson({'build': '20'}),
        throwsA(isA<TypeError>()),
      );
    });
  });

  group('VersionRepository -> ApiService', () {
    late MockHttpClient mockClient;

    setUp(() {
      mockClient = MockHttpClient();
    });

    test(
        'checkAppVersion hits the versioned route and returns the parsed '
        'model', () async {
      when(() => mockClient.get(any(), headers: any(named: 'headers')))
          .thenAnswer((_) async => http.Response(
                jsonEncode({
                  'version': '2.0.0',
                  'build': 20,
                  'min_build': 5,
                  'force_update': false,
                  'apk_url': 'https://example.test/justus.apk',
                  'changelog': 'Fixed the thing',
                  'sha256': _sha256,
                }),
                200,
              ));

      final versionRepository =
          VersionRepository(api: ApiService(client: mockClient));
      final result = await versionRepository.checkAppVersion();

      final capturedUri = verify(
        () => mockClient.get(captureAny(), headers: any(named: 'headers')),
      ).captured.last as Uri;

      expect(capturedUri.path, '/api/v1/app-version');
      final value = result.valueOrNull;
      expect(value, isNotNull);
      expect(value!.build, 20);
      expect(value.minBuild, 5);
      expect(value.apkUrl, 'https://example.test/justus.apk');
      expect(value.changelog, 'Fixed the thing');
      expect(value.sha256, _sha256);
    });

    test('a transport failure surfaces as a result with no value', () async {
      when(() => mockClient.get(any(), headers: any(named: 'headers')))
          .thenThrow(const SocketException('No internet'));

      final versionRepository =
          VersionRepository(api: ApiService(client: mockClient));
      final result = await versionRepository.checkAppVersion();

      expect(result, isA<NetworkError<AppVersionResponse>>());
      expect(result.valueOrNull, isNull);
    });

    test('invalid metadata JSON becomes a failed result, not a throw',
        () async {
      for (final body in ['not json', '{"build":"20","min_build":5}']) {
        when(() => mockClient.get(any(), headers: any(named: 'headers')))
            .thenAnswer((_) async => http.Response(body, 200));

        final versionRepository =
            VersionRepository(api: ApiService(client: mockClient));
        final result = await versionRepository.checkAppVersion();

        expect(result, isA<GenericError<AppVersionResponse>>(), reason: body);
        expect(result.valueOrNull, isNull, reason: body);
      }
    });
  });

  group('ApkDownloader', () {
    ApkDownloader downloaderFor(
      http.Client client, {
      Duration connectTimeout = const Duration(seconds: 15),
      Duration chunkTimeout = const Duration(seconds: 30),
    }) {
      return ApkDownloader(
        client: client,
        getTemporaryDirectory: () async => tempDir,
        connectTimeout: connectTimeout,
        chunkTimeout: chunkTimeout,
      );
    }

    test('rejects malformed and non-HTTPS URLs without a request', () async {
      final client = _FakeApkClient(
        (_) async => http.StreamedResponse(const Stream.empty(), 200),
      );

      for (final url in [
        '',
        'not a url',
        'http://example.test/justus.apk',
        'ftp://example.test/justus.apk',
        'https://',
      ]) {
        await expectLater(
          downloaderFor(client).download(url),
          throwsA(isA<ApkDownloadException>()),
          reason: url,
        );
      }
      expect(client.requests, isEmpty);
    });

    test('streams chunks into the temp APK and reports progress', () async {
      final client = _FakeApkClient(
        (_) async => http.StreamedResponse(
          Stream.fromIterable(const [
            [1, 2],
            [3, 4, 5],
          ]),
          200,
          contentLength: 5,
        ),
      );
      final progress = <(int, int?)>[];

      final file = await downloaderFor(client).download(
        'https://example.test/justus.apk',
        onProgress: (received, total) => progress.add((received, total)),
      );

      expect(client.requests, hasLength(1));
      expect(client.requests.single.method, 'GET');
      expect(client.requests.single.url.toString(),
          'https://example.test/justus.apk');
      expect(progress, [(0, 5), (2, 5), (5, 5)]);
      expect(file.path, targetFile().path);
      expect(file.readAsBytesSync(), [1, 2, 3, 4, 5]);
      expect(partialFile().existsSync(), isFalse);
    });

    test('reports null total when content length is unknown', () async {
      final client = _FakeApkClient(
        (_) async => http.StreamedResponse(
          Stream.value(const [1, 2, 3]),
          200,
        ),
      );
      final progress = <(int, int?)>[];

      final file = await downloaderFor(client).download(
        'https://example.test/justus.apk',
        onProgress: (received, total) => progress.add((received, total)),
      );

      expect(progress, [(0, null), (3, null)]);
      expect(file.readAsBytesSync(), [1, 2, 3]);
    });

    test('HTTP errors fail and leave no partial file', () async {
      final client = _FakeApkClient(
        (_) async => http.StreamedResponse(
          Stream.value(const [1, 2]),
          503,
          contentLength: 10,
        ),
      );

      await expectLater(
        downloaderFor(client).download('https://example.test/justus.apk'),
        throwsA(isA<ApkDownloadException>()),
      );
      expect(partialFile().existsSync(), isFalse);
      expect(targetFile().existsSync(), isFalse);
    });

    test('a broken stream deletes the partial download', () async {
      Stream<List<int>> broken() async* {
        yield const [1, 2, 3];
        throw const SocketException('dropped');
      }

      final client = _FakeApkClient(
        (_) async => http.StreamedResponse(
          broken(),
          200,
          contentLength: 10,
        ),
      );

      await expectLater(
        downloaderFor(client).download('https://example.test/justus.apk'),
        throwsA(isA<SocketException>()),
      );
      expect(partialFile().existsSync(), isFalse);
      expect(targetFile().existsSync(), isFalse);
    });

    test('times out a stalled response and cleans up', () async {
      final client = _FakeApkClient(
        (_) => Completer<http.StreamedResponse>().future,
      );

      await expectLater(
        downloaderFor(
          client,
          connectTimeout: const Duration(milliseconds: 10),
        ).download('https://example.test/justus.apk'),
        throwsA(isA<TimeoutException>()),
      );
      expect(partialFile().existsSync(), isFalse);
      expect(targetFile().existsSync(), isFalse);
    });

    test('times out a stalled chunk stream and deletes the partial file',
        () async {
      final chunks = StreamController<List<int>>();
      final client = _FakeApkClient(
        (_) async => http.StreamedResponse(
          chunks.stream,
          200,
          contentLength: 10,
        ),
      );
      chunks.add(const [1, 2]);

      await expectLater(
        downloaderFor(
          client,
          chunkTimeout: const Duration(milliseconds: 20),
        ).download('https://example.test/justus.apk'),
        throwsA(isA<TimeoutException>()),
      );
      await chunks.close();
      expect(partialFile().existsSync(), isFalse);
      expect(targetFile().existsSync(), isFalse);
    });

    test('cancellation aborts the download and deletes the partial file',
        () async {
      final chunks = StreamController<List<int>>();
      final started = Completer<void>();
      final client = _FakeApkClient(
        (_) async => http.StreamedResponse(
          chunks.stream,
          200,
          contentLength: 10,
        ),
      );
      final cancellation = ApkDownloadCancellation();
      final future = downloaderFor(client).download(
        'https://example.test/justus.apk',
        cancellation: cancellation,
        onProgress: (received, total) {
          if (received == 0 && !started.isCompleted) started.complete();
        },
      );
      chunks.add(const [1, 2]);
      await started.future;
      cancellation.cancel();

      await expectLater(future, throwsA(isA<ApkDownloadException>()));
      await chunks.close();
      expect(partialFile().existsSync(), isFalse);
      expect(targetFile().existsSync(), isFalse);
    });

    test('cancellation aborts a pending connection without a partial file',
        () async {
      final cancellation = ApkDownloadCancellation();
      final pendingResponse = Completer<http.StreamedResponse>();
      final client = _FakeApkClient((_) => pendingResponse.future);
      final future = downloaderFor(client).download(
        'https://example.test/justus.apk',
        cancellation: cancellation,
      );
      while (client.requests.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      cancellation.cancel();

      await expectLater(future, throwsA(isA<ApkDownloadException>()));
      expect(partialFile().existsSync(), isFalse);
      expect(targetFile().existsSync(), isFalse);
    });
  });

  group('ApkVerifier', () {
    test('accepts matching chunked SHA-256 and returns the verified file',
        () async {
      final file = File('${tempDir.path}${Platform.pathSeparator}large.apk');
      file.writeAsBytesSync(List.filled(200000, 0));

      final verified = await const ApkVerifier().verify(
        file,
        '4cbbd9be0cba685835755f827758705db5a413c5494c34262cd25946a73e7582',
      );

      expect(verified.file.path, file.path);
    });

    test('rejects a mismatched SHA-256', () async {
      final file = File('${tempDir.path}${Platform.pathSeparator}mismatch.apk');
      file.writeAsBytesSync(const [1, 2, 3]);

      await expectLater(
        const ApkVerifier().verify(file, _sha256999),
        throwsA(isA<ApkVerificationException>()),
      );
    });

    test('rejects missing or malformed metadata before reading the file',
        () async {
      for (final hash in ['', 'abc', _sha256.toUpperCase()]) {
        await expectLater(
          const ApkVerifier()
              .verify(File('${tempDir.path}/missing.apk'), hash),
          throwsA(isA<ApkVerificationException>()),
          reason: hash,
        );
      }
    });
  });

  group('AndroidApkInstaller platform channel', () {
    const channel = MethodChannel('com.fezze.justus/apk_installer');
    const installer = AndroidApkInstaller();
    final calls = <MethodCall>[];
    late bool permissionGranted;
    late bool settingsOpened;
    late bool installStarted;
    PlatformException? channelError;

    setUp(() {
      calls.clear();
      permissionGranted = false;
      settingsOpened = true;
      installStarted = true;
      channelError = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        final error = channelError;
        if (error != null) throw error;
        return switch (call.method) {
          'hasInstallPermission' => permissionGranted,
          'openInstallPermissionSettings' => settingsOpened,
          'installApk' => installStarted,
          _ => null,
        };
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    Future<VerifiedApk> verifiedApk() async {
      final file = File('${tempDir.path}${Platform.pathSeparator}verified.apk');
      file.writeAsBytesSync(const [1, 2, 3]);
      return const ApkVerifier().verify(file, _sha256);
    }

    test('reports permission granted and denied from the platform channel',
        () async {
      expect(await installer.hasInstallPermission(), isFalse);
      permissionGranted = true;
      expect(await installer.hasInstallPermission(), isTrue);
      expect(calls.map((call) => call.method),
          ['hasInstallPermission', 'hasInstallPermission']);
    });

    test('opens settings and reports when settings are unavailable', () async {
      await installer.openInstallPermissionSettings();
      expect(calls.single.method, 'openInstallPermissionSettings');

      settingsOpened = false;
      await expectLater(
        installer.openInstallPermissionSettings(),
        throwsA(isA<ApkInstallException>()
            .having((e) => e.code, 'code', 'SETTINGS_UNAVAILABLE')),
      );
    });

    test('passes the verified path to the installer and reports launch failure',
        () async {
      final verified = await verifiedApk();
      await installer.install(verified);
      expect(calls.single.method, 'installApk');
      expect(calls.single.arguments, {'path': verified.file.path});

      installStarted = false;
      await expectLater(
        installer.install(verified),
        throwsA(isA<ApkInstallException>()
            .having((e) => e.code, 'code', 'INSTALL_FAILED')),
      );
    });

    test('maps PlatformException codes to ApkInstallException', () async {
      channelError =
          PlatformException(code: 'INVALID_APK', message: 'bad apk');
      await expectLater(
        installer.hasInstallPermission(),
        throwsA(isA<ApkInstallException>()
            .having((e) => e.code, 'code', 'INVALID_APK')
            .having((e) => e.message, 'message', 'bad apk')),
      );
    });

    test('maps a missing platform implementation to UNAVAILABLE', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await expectLater(
        installer.hasInstallPermission(),
        throwsA(isA<ApkInstallException>()
            .having((e) => e.code, 'code', 'UNAVAILABLE')),
      );
    });

    test('manifest and FileProvider expose only the APK download cache',
        () {
      final manifest = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      expect(manifest, contains('android.permission.REQUEST_INSTALL_PACKAGES'));
      expect(manifest,
          contains('android:name="androidx.core.content.FileProvider"'));
      expect(manifest,
          contains(r'android:authorities="${applicationId}.fileprovider"'));
      expect(manifest, contains('android:exported="false"'));
      expect(manifest, contains('android:resource="@xml/apk_file_paths"'));

      final paths = File('android/app/src/main/res/xml/apk_file_paths.xml')
          .readAsStringSync();
      expect(paths,
          contains('<cache-path name="apk_downloads" path="apk_downloads/" />'));
      expect(
        RegExp(
          r'<(root|files|external|external-files|external-cache)-path',
        ).hasMatch(paths),
        isFalse,
      );
    });
  });

  group('checkVersion: up-to-date branch', () {
    testWidgets(
        'a local build equal to the server build shows no dialog and '
        'answers a manual check with the up-to-date toast', (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 10, minBuild: 5)),
        localBuild: '10',
        showNoUpdateToast: true,
      );
      await runCheck(tester);

      expect(repo.checkAppVersionCalls, 1);
      expect(find.byType(VPDialog), findsNothing);
      expect(find.text('App is up to date!'), findsOneWidget);

      await expireToast(tester);
      expect(find.text('App is up to date!'), findsNothing,
          reason: 'a non-error toast removes itself after 4 seconds');
    });

    testWidgets('a local build ahead of the server is not a downgrade prompt',
        (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 10, minBuild: 5)),
        localBuild: '11',
        showNoUpdateToast: true,
      );
      await runCheck(tester);

      expect(repo.checkAppVersionCalls, 1);
      expect(find.byType(VPDialog), findsNothing);
      expect(find.text('App is up to date!'), findsOneWidget,
          reason: 'localBuild >= serverBuild takes the up-to-date branch');

      await expireToast(tester);
    });

    testWidgets(
        'a newer build is detected when the local version string is equal '
        'or greater', (tester) async {
      for (final localVersion in ['2.0.0', '9.9.9']) {
        await pumpCheck(
          tester,
          result: Success(_version(build: 20, minBuild: 5)),
          localBuild: '10',
          localVersion: localVersion,
        );
        await runCheck(tester);

        expect(find.byType(VPDialog), findsOneWidget,
            reason: 'localVersion $localVersion');
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    });

    testWidgets('the automatic check stays silent when up to date',
        (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 10, minBuild: 5)),
        localBuild: '10',
      );
      await runCheck(tester);

      expect(find.byType(VPDialog), findsNothing);
      expect(find.text('App is up to date!'), findsNothing);
    });

    testWidgets(
        'an unparseable local build number reads as 0, which is '
        'mandatory against any positive min_build', (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 10, minBuild: 5)),
        localBuild: 'not-a-number',
        showNoUpdateToast: true,
      );
      await runCheck(tester);

      expect(find.byType(VPDialog), findsOneWidget);
      expect(find.text('Update now'), findsOneWidget);
      expect(find.text('Later'), findsNothing,
          reason: 'localBuild 0 < minBuild 5, so the floor is enforced');
    });
  });

  group(
      'checkVersion: force-update truth table '
      '(mandatory = forceUpdate || localBuild < minBuild)', () {
    final cases = <({
      String name,
      int local,
      int server,
      int min,
      bool force,
      bool mandatory,
    })>[
      (
        name: 'below min_build with force_update false is still mandatory',
        local: 10,
        server: 20,
        min: 15,
        force: false,
        mandatory: true,
      ),
      (
        name: 'above min_build with force_update true is still mandatory',
        local: 10,
        server: 20,
        min: 5,
        force: true,
        mandatory: true,
      ),
      (
        name: 'both disjuncts true is mandatory',
        local: 10,
        server: 20,
        min: 15,
        force: true,
        mandatory: true,
      ),
      (
        name: 'neither disjunct true leaves the update optional',
        local: 10,
        server: 20,
        min: 5,
        force: false,
        mandatory: false,
      ),
      (
        name: 'localBuild == minBuild is allowed (the comparison is strict)',
        local: 15,
        server: 20,
        min: 15,
        force: false,
        mandatory: false,
      ),
      (
        name: 'one build below minBuild is mandatory',
        local: 14,
        server: 20,
        min: 15,
        force: false,
        mandatory: true,
      ),
    ];

    for (final row in cases) {
      testWidgets(row.name, (tester) async {
        await pumpCheck(
          tester,
          result: Success(
            _version(
              build: row.server,
              minBuild: row.min,
              forceUpdate: row.force,
            ),
          ),
          localBuild: '${row.local}',
        );
        await runCheck(tester);

        expect(find.byType(VPDialog), findsOneWidget);
        expect(find.text('Update now'), findsOneWidget);
        expect(
            find.text('Later'), row.mandatory ? findsNothing : findsOneWidget,
            reason: 'the dismiss action exists only for an optional update');
      });
    }
  });

  group('checkVersion: the update dialog', () {
    testWidgets('a mandatory update survives a barrier tap and a back gesture',
        (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 20, minBuild: 15)),
        localBuild: '10',
      );
      await runCheck(tester);

      expect(find.text('Update available!'), findsOneWidget);
      expect(find.text('Later'), findsNothing);

      // The barrier's own flag is pinned as well as the resulting behavior:
      // a barrier tap pops through `Navigator.maybePop`, which `PopScope`
      // also blocks, so behaviour alone cannot tell the two apart.
      expect(
        _dialogBarrier(tester).dismissible,
        isFalse,
        reason: 'showDialog must be called with barrierDismissible: false',
      );
      expect(
        _dialogPopScope(tester).canPop,
        isFalse,
        reason: 'the dialog body must be wrapped in PopScope(canPop: false)',
      );

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(VPDialog), findsOneWidget,
          reason: 'barrierDismissible must be false for a mandatory update');

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(VPDialog), findsOneWidget,
          reason: 'canPop must be false for a mandatory update');

      await tester.tap(find.text('Update now'));
      await tester.pump();
      await pumpUntil(tester, find.text('Update downloaded'));
      expect(find.byType(VPDialog), findsOneWidget);
    });

    testWidgets(
        'an optional update is dismissed by the barrier, by "Later" '
        'and by a back gesture', (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 20, minBuild: 5)),
        localBuild: '10',
      );
      await runCheck(tester);

      expect(find.text('Later'), findsOneWidget);
      expect(
        _dialogBarrier(tester).dismissible,
        isTrue,
        reason: 'showDialog must be called with barrierDismissible: true',
      );
      expect(
        _dialogPopScope(tester).canPop,
        isTrue,
        reason: 'the dialog body must be wrapped in PopScope(canPop: true)',
      );

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(VPDialog), findsNothing,
          reason: 'barrierDismissible must be true for an optional update');

      await runCheck(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(VPDialog), findsNothing,
          reason: 'canPop must be true for an optional update');

      await runCheck(tester);
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(find.byType(VPDialog), findsNothing);
      expect(repo.checkAppVersionCalls, 3);
    });

    testWidgets(
        '"Update now" downloads the APK in-app with percent and byte '
        'progress and keeps the dialog up', (tester) async {
      final chunks = StreamController<List<int>>();
      final client = _FakeApkClient(
        (_) async => http.StreamedResponse(
          chunks.stream,
          200,
          contentLength: 1024,
        ),
      );
      await pumpCheck(
        tester,
        result: Success(
            _version(build: 20, minBuild: 5, sha256: _sha2561024)),
        localBuild: '10',
        downloader: ApkDownloader(
          client: client,
          getTemporaryDirectory: () async => tempDir,
        ),
      );
      await runCheck(tester);

      await tester.tap(find.text('Update now'));
      await tester.pump();
      expect(client.requests, hasLength(1));
      expect(client.requests.single.method, 'GET');
      expect(client.requests.single.url.toString(),
          'https://example.test/justus.apk');

      chunks.add(List.filled(512, 7));
      await pumpUntil(tester, find.textContaining('50%'));
      expect(find.textContaining('512 / 1024 bytes'), findsOneWidget);
      expect(find.byType(VPDialog), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Update now'))
            .onPressed,
        isNull,
        reason: 'duplicate taps are disabled while downloading',
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Later'))
            .onPressed,
        isNull,
        reason: 'the optional dialog stays alive during the download',
      );
      expect(_dialogPopScope(tester).canPop, isFalse);
      await tester.tap(find.text('Update now'), warnIfMissed: false);
      await tester.pump();
      expect(client.requests, hasLength(1));

      chunks.add(List.filled(512, 9));
      unawaited(chunks.close());
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await pumpUntil(tester, find.text('Update downloaded'));

      expect(find.byType(VPDialog), findsOneWidget);
      final bytes = await tester.runAsync(targetFile().readAsBytes);
      expect(bytes, hasLength(1024));
      expect(bytes!.take(512), everyElement(7));
      expect(bytes.skip(512), everyElement(9));
      expect(File('${targetFile().path}.part').existsSync(), isFalse);
      expect(installer.installed, hasLength(1));
      expect(installer.installed.single.file.path, targetFile().path);
      expect(launchedUrls, isEmpty);
    });

    testWidgets(
        '"Update now" downloads in-app and keeps a mandatory dialog up',
        (tester) async {
      final chunks = StreamController<List<int>>();
      final client = _FakeApkClient(
        (_) async => http.StreamedResponse(
          chunks.stream,
          200,
          contentLength: 8,
        ),
      );
      await pumpCheck(
        tester,
        result: Success(
            _version(build: 20, minBuild: 15, sha256: _sha2561To8)),
        localBuild: '10',
        downloader: ApkDownloader(
          client: client,
          getTemporaryDirectory: () async => tempDir,
        ),
      );
      await runCheck(tester);

      await tester.tap(find.text('Update now'));
      await tester.pump();
      expect(client.requests, hasLength(1));
      expect(find.byType(VPDialog), findsOneWidget);
      expect(find.text('Later'), findsNothing);

      chunks.add(const [1, 2, 3, 4]);
      await pumpUntil(tester, find.textContaining('50%'));
      expect(_dialogPopScope(tester).canPop, isFalse);
      expect(find.byType(VPDialog), findsOneWidget);

      chunks.add(const [5, 6, 7, 8]);
      unawaited(chunks.close());
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await pumpUntil(tester, find.text('Update downloaded'));

      expect(find.byType(VPDialog), findsOneWidget);
      expect(find.text('Update now'), findsNothing);
      expect(targetFile().lengthSync(), 8);
      expect(installer.installed, hasLength(1));
      expect(installer.installed.single.file.path, targetFile().path);
      expect(launchedUrls, isEmpty);
    });

    testWidgets(
        'an unknown content length shows indeterminate progress and bytes',
        (tester) async {
      final chunks = StreamController<List<int>>();
      final client = _FakeApkClient(
        (_) async => http.StreamedResponse(chunks.stream, 200),
      );
      await pumpCheck(
        tester,
        result: Success(
            _version(build: 20, minBuild: 5, sha256: _sha256256Ones)),
        localBuild: '10',
        downloader: ApkDownloader(
          client: client,
          getTemporaryDirectory: () async => tempDir,
        ),
      );
      await runCheck(tester);

      await tester.tap(find.text('Update now'));
      await tester.pump();
      chunks.add(List.filled(256, 1));
      await pumpUntil(tester, find.text('256 bytes downloaded'));

      expect(
        tester
            .widget<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator))
            .value,
        isNull,
      );
      expect(find.textContaining('%'), findsNothing);

      unawaited(chunks.close());
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await pumpUntil(tester, find.text('Update downloaded'));
      expect(targetFile().lengthSync(), 256);
      expect(installer.installed, hasLength(1));
      expect(launchedUrls, isEmpty);
    });

    testWidgets(
        'a failed download shows a localized Retry that succeeds on retry',
        (tester) async {
      var attempts = 0;
      final client = _FakeApkClient((request) async {
        attempts++;
        if (attempts == 1) throw const SocketException('offline');
        return http.StreamedResponse(
          Stream.value(List.filled(64, 3)),
          200,
          contentLength: 64,
        );
      });
      await pumpCheck(
        tester,
        result: Success(
            _version(build: 20, minBuild: 5, sha256: _sha25664Threes)),
        localBuild: '10',
        downloader: ApkDownloader(
          client: client,
          getTemporaryDirectory: () async => tempDir,
        ),
      );
      await runCheck(tester);

      await tester.tap(find.text('Update now'));
      await pumpUntil(tester, find.text('Retry'));

      expect(
        find.text('Download failed. Check your connection and try again.'),
        findsOneWidget,
      );
      expect(find.byType(VPDialog), findsOneWidget);
      expect(client.requests, hasLength(1));
      expect(targetFile().existsSync(), isFalse);
      expect(File('${targetFile().path}.part').existsSync(), isFalse);
      expect(launchedUrls, isEmpty);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(client.requests, hasLength(2));
      await pumpUntil(tester, find.text('Update downloaded'));

      expect(find.byType(VPDialog), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(targetFile().lengthSync(), 64);
      expect(installer.installed, hasLength(1));
      expect(launchedUrls, isEmpty);
    });

    testWidgets(
        'a hash mismatch deletes the file, never installs, and Retry succeeds',
        (tester) async {
      var attempts = 0;
      final client = _FakeApkClient((_) async {
        attempts++;
        return http.StreamedResponse(
          Stream.value(attempts == 1 ? const [9, 9, 9] : const [1, 2, 3]),
          200,
          contentLength: 3,
        );
      });
      await pumpCheck(
        tester,
        result: Success(_version(build: 20, minBuild: 5)),
        localBuild: '10',
        downloader: ApkDownloader(
          client: client,
          getTemporaryDirectory: () async => tempDir,
        ),
      );
      await runCheck(tester);

      await tester.tap(find.text('Update now'));
      await pumpUntil(tester, find.text('Retry'));

      expect(
        find.text('Download verification failed. Please try again.'),
        findsOneWidget,
      );
      expect(installer.installed, isEmpty);
      expect(targetFile().existsSync(), isFalse);
      expect(partialFile().existsSync(), isFalse);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      await pumpUntil(tester, find.text('Update downloaded'));

      expect(client.requests, hasLength(2));
      expect(targetFile().readAsBytesSync(), [1, 2, 3]);
      expect(installer.installed, hasLength(1));
      expect(installer.installed.single.file.path, targetFile().path);
      expect(launchedUrls, isEmpty);
    });

    for (final badHash in <String, String>{
      'missing': '',
      'malformed': 'abc',
      'uppercase': _sha256.toUpperCase(),
    }.entries) {
      testWidgets(
          'metadata with a ${badHash.key} hash fails closed before download',
          (tester) async {
        final client = _FakeApkClient(
          (_) async => http.StreamedResponse(
            Stream.value(const [1, 2, 3]),
            200,
            contentLength: 3,
          ),
        );
        await pumpCheck(
          tester,
          result: Success(
              _version(build: 20, minBuild: 5, sha256: badHash.value)),
          localBuild: '10',
          downloader: ApkDownloader(
            client: client,
            getTemporaryDirectory: () async => tempDir,
          ),
        );
        await runCheck(tester);

        await tester.tap(find.text('Update now'));
        await pumpUntil(tester, find.text('Retry'));

        expect(
          find.text('Download verification failed. Please try again.'),
          findsOneWidget,
        );
        expect(client.requests, isEmpty);
        expect(installer.installed, isEmpty);
        expect(targetFile().existsSync(), isFalse);
        expect(partialFile().existsSync(), isFalse);
      });
    }

    testWidgets(
        'missing install permission explains and opens settings, then installs '
        'after permission is granted on resume', (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 20, minBuild: 5)),
        localBuild: '10',
      );
      installer.permitted = false;
      await runCheck(tester);

      await tester.tap(find.text('Update now'));
      await pumpUntil(
        tester,
        find.text(AppLocalizationsEn().update_permissionNeeded),
      );

      expect(find.text(AppLocalizationsEn().update_installing), findsOneWidget);
      expect(installer.permissionChecks, 1);
      expect(installer.permissionSettingsCalls, 1);
      expect(installer.installed, isEmpty);
      expect(targetFile().existsSync(), isTrue);

      installer.permitted = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await pumpUntil(
        tester,
        find.text(AppLocalizationsEn().update_downloadComplete),
      );

      expect(installer.permissionChecks, 2);
      expect(installer.installed, hasLength(1));
      expect(installer.installed.single.file.path, targetFile().path);
      expect(targetFile().existsSync(), isTrue);
    });

    testWidgets(
        'permission still denied on resume shows a retryable localized error',
        (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 20, minBuild: 5)),
        localBuild: '10',
      );
      installer.permitted = false;
      await runCheck(tester);
      await tester.tap(find.text('Update now'));
      await pumpUntil(
        tester,
        find.text(AppLocalizationsEn().update_permissionNeeded),
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await pumpUntil(
        tester,
        find.text(AppLocalizationsEn().update_permissionRequired),
      );

      expect(installer.permissionChecks, 2);
      expect(installer.installed, isEmpty);
      expect(targetFile().existsSync(), isFalse);
      expect(find.text(AppLocalizationsEn().update_retry), findsOneWidget);

      installer.permitted = true;
      await tester.tap(find.text(AppLocalizationsEn().update_retry));
      await tester.pump();
      await pumpUntil(
        tester,
        find.text(AppLocalizationsEn().update_downloadComplete),
      );

      expect(installer.permissionChecks, 3);
      expect(installer.installed, hasLength(1));
      expect(installer.installed.single.file.path, targetFile().path);
    });

    testWidgets(
        'unable to open install settings shows a retryable localized error',
        (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 20, minBuild: 5)),
        localBuild: '10',
      );
      installer.permitted = false;
      installer.settingsOpened = false;
      await runCheck(tester);

      await tester.tap(find.text('Update now'));
      await pumpUntil(tester, find.text(AppLocalizationsEn().update_retry));

      expect(
        find.text(AppLocalizationsEn().update_permissionRequired),
        findsOneWidget,
      );
      expect(installer.permissionSettingsCalls, 1);
      expect(installer.installed, isEmpty);
      expect(targetFile().existsSync(), isFalse);
    });

    testWidgets(
        'installer failure shows a localized error and Retry succeeds',
        (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 20, minBuild: 5)),
        localBuild: '10',
      );
      installer.installError = const ApkInstallException(
        'NO_INSTALLER',
        'No package installer available',
      );
      await runCheck(tester);

      await tester.tap(find.text('Update now'));
      await pumpUntil(tester, find.text(AppLocalizationsEn().update_retry));

      expect(
        find.text(AppLocalizationsEn().update_installFailed),
        findsOneWidget,
      );
      expect(installer.installed, isEmpty);
      expect(targetFile().existsSync(), isFalse);

      installer.installError = null;
      await tester.tap(find.text(AppLocalizationsEn().update_retry));
      await tester.pump();
      await pumpUntil(
        tester,
        find.text(AppLocalizationsEn().update_downloadComplete),
      );

      expect(installer.installed, hasLength(1));
      expect(installer.installed.single.file.path, targetFile().path);
    });

    testWidgets(
        'PERMISSION_REQUIRED from the installer maps to the permission error',
        (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 20, minBuild: 5)),
        localBuild: '10',
      );
      installer.installError =
          const ApkInstallException('PERMISSION_REQUIRED');
      await runCheck(tester);

      await tester.tap(find.text('Update now'));
      await pumpUntil(tester, find.text(AppLocalizationsEn().update_retry));

      expect(
        find.text(AppLocalizationsEn().update_permissionRequired),
        findsOneWidget,
      );
      expect(installer.installed, isEmpty);
    });

    testWidgets('an empty changelog hides the changelog section',
        (tester) async {
      await pumpCheck(
        tester,
        result: Success(
          AppVersionResponse(
            version: '2.0.0',
            build: 20,
            minBuild: 5,
            forceUpdate: false,
            apkUrl: 'https://example.test/justus.apk',
            changelog: '',
            sha256: _sha256,
          ),
        ),
        localBuild: '10',
      );
      await runCheck(tester);

      expect(find.byType(VPDialog), findsOneWidget);
      expect(
          find.text('A new version of JustUS is available.'), findsOneWidget);
      expect(find.text('What\u2019s new:'), findsNothing);
    });

    testWidgets('a non-empty changelog is rendered under its header',
        (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 20, minBuild: 5)),
        localBuild: '10',
      );
      await runCheck(tester);

      expect(find.text('What\u2019s new:'), findsOneWidget);
      expect(find.text('Fixed the thing'), findsOneWidget);
    });

    testWidgets('a second check while a mandatory dialog is up is suppressed',
        (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 20, minBuild: 15)),
        localBuild: '10',
      );
      await runCheck(tester);
      expect(repo.checkAppVersionCalls, 1);

      await service.checkVersion(checkContext);
      await tester.pumpAndSettle();

      expect(repo.checkAppVersionCalls, 1,
          reason: '_isDialogShowing must gate a re-entrant check');
      expect(find.byType(VPDialog), findsOneWidget);
    });

    testWidgets(
        'a dismissed optional dialog clears the guard so the next '
        'check runs', (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 20, minBuild: 5)),
        localBuild: '10',
      );
      await runCheck(tester);
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();

      await runCheck(tester);

      expect(repo.checkAppVersionCalls, 2);
      expect(find.byType(VPDialog), findsOneWidget);
    });
  });

  group('checkVersion: failure feedback', () {
    testWidgets('a failed manual check reports the network error',
        (tester) async {
      await pumpCheck(
        tester,
        result: const NetworkError<AppVersionResponse>(message: 'No internet'),
        localBuild: '10',
        showNoUpdateToast: true,
      );
      await runCheck(tester);

      expect(find.byType(VPDialog), findsNothing);
      expect(find.textContaining('[LOCAL-NET-001]'), findsOneWidget);

      await tester.tap(find.text('CLOSE'));
      await tester.pumpAndSettle();
      expect(find.textContaining('[LOCAL-NET-001]'), findsNothing,
          reason: 'an error toast stays until it is dismissed explicitly');
    });

    testWidgets('a failed automatic check stays silent', (tester) async {
      await pumpCheck(
        tester,
        result: const NetworkError<AppVersionResponse>(message: 'No internet'),
        localBuild: '10',
      );
      await runCheck(tester);

      expect(find.byType(VPDialog), findsNothing);
      expect(find.textContaining('[LOCAL-NET-001]'), findsNothing);
    });
  });

  group('startup check', () {
    testWidgets('cold start checks once before navigating to every destination',
        (tester) async {
      PackageInfo.setMockInitialValues(
        appName: 'JustUS',
        packageName: 'com.fezze.justus',
        version: '1.0.0',
        buildNumber: '10',
        buildSignature: '',
      );
      final scenarios = <({
        String label,
        String marker,
        bool loggedIn,
        ResultWrapper<PartnershipResponse>? partnership,
        ResultWrapper<User>? profile,
      })>[
        (
          label: 'login',
          marker: 'login-route',
          loggedIn: false,
          partnership: null,
          profile: null,
        ),
        (
          label: 'partner',
          marker: 'partner-route',
          loggedIn: true,
          partnership: Success(_partnership(accepted: false)),
          profile: null,
        ),
        (
          label: 'personal onboarding',
          marker: 'onboarding-profile-route',
          loggedIn: true,
          partnership: Success(_partnership()),
          profile: Success(User(id: 42)),
        ),
        (
          label: 'couple onboarding',
          marker: 'onboarding-couple-route',
          loggedIn: true,
          partnership: Success(_partnership()),
          profile: Success(
            User(id: 42, profileOnboardingCompletedAt: DateTime.utc(2026)),
          ),
        ),
        (
          label: 'main shell',
          marker: 'main-shell-route',
          loggedIn: true,
          partnership: Success(
            _partnership(
              user1CompletedAt: DateTime.utc(2026),
              user2CompletedAt: DateTime.utc(2026),
            ),
          ),
          profile: Success(
            User(id: 42, profileOnboardingCompletedAt: DateTime.utc(2026)),
          ),
        ),
      ];

      for (final scenario in scenarios) {
        installMockSecureStorage();
        SharedPreferences.setMockInitialValues({});
        StorageService.resetForTest();
        PartnershipRepository.clearPartnershipCache();

        final repo =
            _FakeVersionRepository(Success(_version(build: 10, minBuild: 5)));
        final service = UpdateService(repository: repo);
        final partnershipRepo = _FakePartnershipRepository(
          scenario.partnership ?? Success(PartnershipResponse(success: true)),
        );
        final userRepo = _FakeUserRepository(
          scenario.profile ?? Success(User(id: 42)),
        );
        final auth = _NoopInitAuthState(
          partnershipRepo: partnershipRepo,
          userRepo: userRepo,
        );
        if (scenario.loggedIn) {
          await auth.setLoginData(
            accessToken: 'jwt-token',
            user: User(id: 42, displayName: 'Fede'),
          );
        }
        final partner = PartnerState(repository: partnershipRepo);
        final profile = _RoutingProfileState(
          result: scenario.profile ?? Success(User(id: 42)),
        );

        await _pumpSplashApp(
          tester,
          service: service,
          auth: auth,
          partner: partner,
          profile: profile,
        );
        await tester.pumpAndSettle();

        expect(repo.checkAppVersionCalls, 1, reason: scenario.label);
        expect(find.text(scenario.marker), findsOneWidget,
            reason: scenario.label);
        expect(find.byType(SplashScreen), findsNothing,
            reason: scenario.label);
        expect(find.byType(VPDialog), findsNothing, reason: scenario.label);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    });

    testWidgets('startup waits for the check before navigating',
        (tester) async {
      PackageInfo.setMockInitialValues(
        appName: 'JustUS',
        packageName: 'com.fezze.justus',
        version: '1.0.0',
        buildNumber: '10',
        buildSignature: '',
      );
      final repo = _GatedVersionRepository();
      final service = UpdateService(repository: repo);
      final partnershipRepo =
          _FakePartnershipRepository(Success(PartnershipResponse(success: true)));
      final userRepo = _FakeUserRepository(Success(User(id: 42)));
      final auth = _NoopInitAuthState(
        partnershipRepo: partnershipRepo,
        userRepo: userRepo,
      );

      await _pumpSplashApp(
        tester,
        service: service,
        auth: auth,
        partner: PartnerState(repository: partnershipRepo),
        profile: ProfileState(
          partnershipRepo: partnershipRepo,
          userRepo: userRepo,
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(repo.checkAppVersionCalls, 1);
      expect(find.byType(SplashScreen), findsOneWidget);
      expect(find.text('login-route'), findsNothing);

      repo.gate.complete(Success(_version(build: 10, minBuild: 5)));
      await tester.pumpAndSettle();

      expect(find.text('login-route'), findsOneWidget);
    });

    testWidgets('a hanging startup check times out and continues silently',
        (tester) async {
      PackageInfo.setMockInitialValues(
        appName: 'JustUS',
        packageName: 'com.fezze.justus',
        version: '1.0.0',
        buildNumber: '10',
        buildSignature: '',
      );
      final repo = _GatedVersionRepository();
      final service = UpdateService(repository: repo);
      final partnershipRepo =
          _FakePartnershipRepository(Success(PartnershipResponse(success: true)));
      final userRepo = _FakeUserRepository(Success(User(id: 42)));
      final auth = _NoopInitAuthState(
        partnershipRepo: partnershipRepo,
        userRepo: userRepo,
      );

      await _pumpSplashApp(
        tester,
        service: service,
        auth: auth,
        partner: PartnerState(repository: partnershipRepo),
        profile: ProfileState(
          partnershipRepo: partnershipRepo,
          userRepo: userRepo,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(repo.checkAppVersionCalls, 1);

      await tester.pump(const Duration(seconds: 4));
      expect(find.byType(SplashScreen), findsOneWidget);
      expect(find.text('login-route'), findsNothing);

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(find.text('login-route'), findsOneWidget);
      expect(find.byType(VPDialog), findsNothing);
      expect(find.textContaining('[LOCAL-NET-001]'), findsNothing);
    });

    for (final entry in <String, ResultWrapper<AppVersionResponse>>{
      'network error': const NetworkError<AppVersionResponse>(
        message: 'No internet',
      ),
      'server error': const GenericError<AppVersionResponse>(
        code: 500,
        message: 'Server error',
      ),
      'invalid metadata': const GenericError<AppVersionResponse>(
        message: 'Invalid metadata',
      ),
    }.entries) {
      testWidgets('${entry.key} on startup stays silent and navigates',
          (tester) async {
        PackageInfo.setMockInitialValues(
          appName: 'JustUS',
          packageName: 'com.fezze.justus',
          version: '1.0.0',
          buildNumber: '10',
          buildSignature: '',
        );
        final repo = _FakeVersionRepository(entry.value);
        final service = UpdateService(repository: repo);
        final partnershipRepo = _FakePartnershipRepository(
          Success(PartnershipResponse(success: true)),
        );
        final userRepo = _FakeUserRepository(Success(User(id: 42)));
        final auth = _NoopInitAuthState(
          partnershipRepo: partnershipRepo,
          userRepo: userRepo,
        );

        await _pumpSplashApp(
          tester,
          service: service,
          auth: auth,
          partner: PartnerState(repository: partnershipRepo),
          profile: ProfileState(
            partnershipRepo: partnershipRepo,
            userRepo: userRepo,
          ),
        );
        await tester.pumpAndSettle();

        expect(repo.checkAppVersionCalls, 1, reason: entry.key);
        expect(find.text('login-route'), findsOneWidget, reason: entry.key);
        expect(find.byType(VPDialog), findsNothing, reason: entry.key);
        expect(find.textContaining('[LOCAL-NET-001]'), findsNothing,
            reason: entry.key);
      });
    }

    testWidgets('a newer build on startup shows the dialog before navigating',
        (tester) async {
      PackageInfo.setMockInitialValues(
        appName: 'JustUS',
        packageName: 'com.fezze.justus',
        version: '9.9.9',
        buildNumber: '10',
        buildSignature: '',
      );
      final repo =
          _FakeVersionRepository(Success(_version(build: 20, minBuild: 5)));
      final service = UpdateService(repository: repo);
      final partnershipRepo =
          _FakePartnershipRepository(Success(PartnershipResponse(success: true)));
      final userRepo = _FakeUserRepository(Success(User(id: 42)));
      final auth = _NoopInitAuthState(
        partnershipRepo: partnershipRepo,
        userRepo: userRepo,
      );

      await _pumpSplashApp(
        tester,
        service: service,
        auth: auth,
        partner: PartnerState(repository: partnershipRepo),
        profile: ProfileState(
          partnershipRepo: partnershipRepo,
          userRepo: userRepo,
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(repo.checkAppVersionCalls, 1);
      expect(find.byType(SplashScreen), findsOneWidget);
      expect(find.text('login-route'), findsNothing);
      expect(find.byType(VPDialog), findsOneWidget);

      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();

      expect(find.byType(VPDialog), findsNothing);
      expect(find.text('login-route'), findsOneWidget);
    });

    testWidgets(
        'startup and manual checks share one in-flight request and one dialog',
        (tester) async {
      final gatedRepo = _GatedVersionRepository();
      final gatedService = UpdateService(repository: gatedRepo);
      await pumpCheck(
        tester,
        result: Success(_version(build: 20, minBuild: 5)),
        localBuild: '10',
        serviceOverride: gatedService,
      );

      final startup = gatedService.checkVersionOnStartup(checkContext);
      final manual = gatedService.checkVersion(
        checkContext,
        showNoUpdateToast: true,
      );
      await tester.pump();
      expect(gatedRepo.checkAppVersionCalls, 1);

      gatedRepo.gate.complete(Success(_version(build: 20, minBuild: 5)));
      await tester.pumpAndSettle();

      expect(find.byType(VPDialog), findsOneWidget);
      expect(gatedRepo.checkAppVersionCalls, 1);

      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      await startup;
      await manual;

      expect(find.byType(VPDialog), findsNothing);
      expect(gatedRepo.checkAppVersionCalls, 1);
    });

    testWidgets('a mandatory startup gate blocks routes, back and barrier',
        (tester) async {
      PackageInfo.setMockInitialValues(
        appName: 'JustUS',
        packageName: 'com.fezze.justus',
        version: '1.0.0',
        buildNumber: '10',
        buildSignature: '',
      );
      final repo = _FakeVersionRepository(
        Success(_version(build: 20, minBuild: 15)),
      );
      final service = UpdateService(repository: repo);
      final partnershipRepo =
          _FakePartnershipRepository(Success(PartnershipResponse(success: true)));
      final userRepo = _FakeUserRepository(Success(User(id: 42)));
      final auth = _NoopInitAuthState(
        partnershipRepo: partnershipRepo,
        userRepo: userRepo,
      );

      await _pumpSplashApp(
        tester,
        service: service,
        auth: auth,
        partner: PartnerState(repository: partnershipRepo),
        profile: ProfileState(
          partnershipRepo: partnershipRepo,
          userRepo: userRepo,
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(VPDialog), findsOneWidget);
      expect(find.text('Later'), findsNothing);
      expect(find.byType(SplashScreen), findsOneWidget);
      expect(find.text('login-route'), findsNothing);

      await tester.tapAt(const Offset(10, 10));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(VPDialog), findsOneWidget);
      expect(find.byType(SplashScreen), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(VPDialog), findsOneWidget);
      expect(find.byType(SplashScreen), findsOneWidget);

      final navigator = Navigator.of(tester.element(find.byType(SplashScreen)));
      for (final route in [
        AppRoutes.login,
        AppRoutes.partner,
        AppRoutes.onboardingProfile,
        AppRoutes.onboardingCouple,
        AppRoutes.mainShell,
      ]) {
        unawaited(navigator.pushReplacementNamed(route));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(VPDialog), findsOneWidget, reason: route);
        expect(find.text('Later'), findsNothing, reason: route);

        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(VPDialog), findsOneWidget, reason: route);
      }
    });

    testWidgets('repeated startup calls share one in-flight check',
        (tester) async {
      await pumpCheck(
        tester,
        result: Success(_version(build: 10, minBuild: 5)),
        localBuild: '10',
      );
      final first = service.checkVersionOnStartup(checkContext);
      final second = service.checkVersionOnStartup(checkContext);
      expect(identical(first, second), isTrue);
      await tester.pumpAndSettle();

      await service.checkVersionOnStartup(checkContext);
      expect(repo.checkAppVersionCalls, 1);

      final newRepo = _FakeVersionRepository(
        Success(_version(build: 10, minBuild: 5)),
      );
      unawaited(
        UpdateService(repository: newRepo).checkVersionOnStartup(checkContext),
      );
      await tester.pumpAndSettle();
      expect(newRepo.checkAppVersionCalls, 1,
          reason: 'a new app launch checks again');
    });

    testWidgets(
        'a network failure on startup is retried by a later startup request',
        (tester) async {
      final queuedRepo = _QueuedVersionRepository([
        const NetworkError<AppVersionResponse>(message: 'No internet'),
        Success(_version(build: 10, minBuild: 5)),
      ]);
      final queuedService = UpdateService(repository: queuedRepo);
      await pumpCheck(
        tester,
        result: const NetworkError<AppVersionResponse>(message: 'No internet'),
        localBuild: '10',
        serviceOverride: queuedService,
      );

      final first = queuedService.checkVersionOnStartup(checkContext);
      final duplicate = queuedService.checkVersionOnStartup(checkContext);
      expect(identical(first, duplicate), isTrue);
      await tester.pumpAndSettle();
      expect(queuedRepo.checkAppVersionCalls, 1);

      final retry = queuedService.checkVersionOnStartup(checkContext);
      expect(identical(first, retry), isFalse);
      await tester.pumpAndSettle();
      expect(queuedRepo.checkAppVersionCalls, 2);

      await queuedService.checkVersionOnStartup(checkContext);
      await tester.pumpAndSettle();
      expect(queuedRepo.checkAppVersionCalls, 2,
          reason: 'the successful startup retry stays cached');
    });

    testWidgets(
        'a timed-out startup check is retried by a later startup request',
        (tester) async {
      final gatedRepo = _GatedVersionRepository();
      final gatedService = UpdateService(repository: gatedRepo);
      await pumpCheck(
        tester,
        result: Success(_version(build: 10, minBuild: 5)),
        localBuild: '10',
        serviceOverride: gatedService,
      );

      final first = gatedService.checkVersionOnStartup(checkContext);
      final duplicate = gatedService.checkVersionOnStartup(checkContext);
      expect(identical(first, duplicate), isTrue);
      await tester.pump();
      expect(gatedRepo.checkAppVersionCalls, 1);

      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      await first;

      final retry = gatedService.checkVersionOnStartup(checkContext);
      expect(identical(first, retry), isFalse);
      await tester.pump();
      expect(gatedRepo.checkAppVersionCalls, 2);

      gatedRepo.gate.complete(Success(_version(build: 10, minBuild: 5)));
      await tester.pumpAndSettle();
    });

    testWidgets('a failed startup check retries on foreground resume',
        (tester) async {
      PackageInfo.setMockInitialValues(
        appName: 'JustUS',
        packageName: 'com.fezze.justus',
        version: '1.0.0',
        buildNumber: '10',
        buildSignature: '',
      );
      final queuedRepo = _QueuedVersionRepository([
        const NetworkError<AppVersionResponse>(message: 'No internet'),
        Success(_version(build: 10, minBuild: 5)),
      ]);
      final queuedService = UpdateService(repository: queuedRepo);
      final partnershipRepo = _FakePartnershipRepository(
        Success(PartnershipResponse(success: true)),
      );
      final userRepo = _FakeUserRepository(Success(User(id: 42)));
      final auth = _NoopInitAuthState(
        partnershipRepo: partnershipRepo,
        userRepo: userRepo,
      );

      await _pumpSplashApp(
        tester,
        service: queuedService,
        auth: auth,
        partner: PartnerState(repository: partnershipRepo),
        profile: ProfileState(
          partnershipRepo: partnershipRepo,
          userRepo: userRepo,
        ),
      );
      await tester.pumpAndSettle();

      expect(queuedRepo.checkAppVersionCalls, 1);
      expect(find.text('login-route'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(queuedRepo.checkAppVersionCalls, 2);
      expect(find.text('login-route'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(queuedRepo.checkAppVersionCalls, 2,
          reason: 'a successful retry stays cached across later resumes');
    });

    testWidgets('a foreground startup retry can surface an optional update',
        (tester) async {
      PackageInfo.setMockInitialValues(
        appName: 'JustUS',
        packageName: 'com.fezze.justus',
        version: '1.0.0',
        buildNumber: '10',
        buildSignature: '',
      );
      final queuedRepo = _QueuedVersionRepository([
        const NetworkError<AppVersionResponse>(message: 'No internet'),
        Success(_version(build: 20, minBuild: 5)),
      ]);
      final queuedService = UpdateService(repository: queuedRepo);
      final partnershipRepo = _FakePartnershipRepository(
        Success(PartnershipResponse(success: true)),
      );
      final userRepo = _FakeUserRepository(Success(User(id: 42)));
      final auth = _NoopInitAuthState(
        partnershipRepo: partnershipRepo,
        userRepo: userRepo,
      );

      await _pumpSplashApp(
        tester,
        service: queuedService,
        auth: auth,
        partner: PartnerState(repository: partnershipRepo),
        profile: ProfileState(
          partnershipRepo: partnershipRepo,
          userRepo: userRepo,
        ),
      );
      await tester.pumpAndSettle();

      expect(queuedRepo.checkAppVersionCalls, 1);
      expect(find.byType(VPDialog), findsNothing);
      expect(find.text('login-route'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(queuedRepo.checkAppVersionCalls, 2);
      expect(find.byType(VPDialog), findsOneWidget);

      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(find.byType(VPDialog), findsNothing);
      expect(find.text('login-route'), findsOneWidget);
    });
  });

  group('call sites', () {
    test('splash runs the startup check before post-auth navigation', () {
      final file = File('lib/features/auth/screens/splash_screen.dart');
      expect(file.existsSync(), isTrue);

      final source = stripComments(file.readAsStringSync());
      final check = source.indexOf(
          'await context.read<UpdateService>().checkVersionOnStartup(context);');
      final resolve = source.indexOf(
          'await AuthNavigationUtils.determinePostAuthRouteName(context);');
      final navigate = source
          .indexOf('Navigator.pushReplacementNamed(context, routeName)');

      expect(check, greaterThanOrEqualTo(0));
      expect(resolve, greaterThan(check));
      expect(navigate, greaterThan(resolve));
      expect(source.contains('showNoUpdateToast'), isFalse,
          reason: 'the automatic check is not a manual request');
    });

    test('home no longer runs an automatic update check', () {
      final file = File('lib/features/home/screens/homepage_screen.dart');
      expect(file.existsSync(), isTrue);

      final source = stripComments(file.readAsStringSync());

      expect(source.contains('UpdateService'), isFalse);
      expect(source.contains('checkVersion'), isFalse);
    });

    test('the app root provides one shared update coordinator', () {
      final file = File('lib/main.dart');
      expect(file.existsSync(), isTrue);

      final source = stripComments(file.readAsStringSync());

      expect(
        source.contains(
            'Provider<UpdateService>(create: (_) => UpdateService())'),
        isTrue,
      );
      expect(source.contains('UpdateGateHost('), isTrue);
      expect(source.contains('UpdateGateOverlay('), isTrue);
    });

    test('the profile manual check uses the shared coordinator with feedback',
        () {
      String readSource(String path) {
        final file = File(path);
        expect(file.existsSync(), isTrue, reason: path);
        return stripComments(file.readAsStringSync());
      }

      final screen =
          readSource('lib/features/settings/screens/profile_screen.dart');
      final preferences = readSource(
          'lib/features/settings/widgets/profile_preferences_section.dart');
      final footer = readSource(
          'lib/features/settings/widgets/profile_version_footer.dart');

      expect(
        screen.contains('.checkVersion(') &&
            screen.contains('showNoUpdateToast: true'),
        isTrue,
        reason: 'the manual check must set showNoUpdateToast: true',
      );
      expect(screen.contains('UpdateService()'), isFalse,
          reason: 'the profile must use the shared coordinator');
      expect(
        preferences.contains('onTap: onCheckUpdate') &&
            screen.contains('onCheckUpdate: _checkUpdate') &&
            footer.contains('onTap: onTap') &&
            screen.contains('onTap: _checkUpdate'),
        isTrue,
        reason: 'the manual check is reachable from the setting tiles and the '
            'version row',
      );
    });

    test('APK download path never launches an external browser or app', () {
      for (final path in const [
        'lib/core/version/update_service.dart',
        'lib/core/version/update_dialog.dart',
        'lib/core/version/apk_downloader.dart',
      ]) {
        final file = File(path);
        expect(file.existsSync(), isTrue, reason: path);
        final source = stripComments(file.readAsStringSync());
        expect(source.contains('url_launcher'), isFalse, reason: path);
        expect(source.contains('launchUrl'), isFalse, reason: path);
        expect(source.contains('externalApplication'), isFalse,
            reason: path);
      }
    });
  });

  group('localized update download strings', () {
    test('exist in English and Italian', () {
      expect(AppLocalizationsEn().update_downloading,
          'Downloading update…');
      expect(AppLocalizationsEn().update_retry, 'Retry');
      expect(AppLocalizationsEn().update_downloadComplete,
          'Update downloaded');
      expect(AppLocalizationsEn().update_downloadProgress('50', '5', '10'),
          '50% · 5 / 10 bytes');
      expect(AppLocalizationsEn().update_downloadProgressUnknown('5'),
          '5 bytes downloaded');
      expect(AppLocalizationsEn().update_downloadFailed,
          'Download failed. Check your connection and try again.');
      expect(AppLocalizationsEn().update_verificationFailed,
          'Download verification failed. Please try again.');
      expect(AppLocalizationsEn().update_installing,
          'Installing update\u2026');
      expect(
          AppLocalizationsEn().update_permissionNeeded,
          'JustUS needs permission to install unknown apps. Enable it in '
          'settings, then return to the app.');
      expect(
          AppLocalizationsEn().update_permissionRequired,
          'Install permission is required to update JustUS. Tap Retry to open '
          'settings.');
      expect(AppLocalizationsEn().update_installFailed,
          'The update could not be installed. Please try again.');

      expect(AppLocalizationsIt().update_downloading,
          'Download aggiornamento…');
      expect(AppLocalizationsIt().update_retry, 'Riprova');
      expect(AppLocalizationsIt().update_downloadComplete,
          'Aggiornamento scaricato');
      expect(AppLocalizationsIt().update_downloadProgress('50', '5', '10'),
          '50% · 5 / 10 byte');
      expect(AppLocalizationsIt().update_downloadProgressUnknown('5'),
          '5 byte scaricati');
      expect(AppLocalizationsIt().update_downloadFailed,
          'Download non riuscito. Controlla la connessione e riprova.');
      expect(AppLocalizationsIt().update_verificationFailed,
          'Verifica del download non riuscita. Riprova.');
      expect(AppLocalizationsIt().update_installing,
          'Installazione aggiornamento\u2026');
      expect(
          AppLocalizationsIt().update_permissionNeeded,
          'JustUS necessita del permesso di installare app sconosciute. '
          'Abilitalo nelle impostazioni e torna nell\u2019app.');
      expect(
          AppLocalizationsIt().update_permissionRequired,
          'Il permesso di installazione \u00e8 necessario per aggiornare '
          'JustUS. Tocca Riprova per aprire le impostazioni.');
      expect(AppLocalizationsIt().update_installFailed,
          'Impossibile installare l\u2019aggiornamento. Riprova.');
    });
  });
}
