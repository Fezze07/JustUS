import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_secure_storage.dart';
import 'test_helpers/root_background.dart';

class _NoopAuthRepository extends AuthRepository {
  @override
  Future<void> signOut() async {}
}

class _UpToDateVersionRepository extends VersionRepository {
  @override
  Future<ResultWrapper<AppVersionResponse>> checkAppVersion() async {
    return Success(
      AppVersionResponse(
        version: '1.0.0',
        build: 10,
        minBuild: 0,
        forceUpdate: false,
        apkUrl: 'https://example.test/justus.apk',
        changelog: '',
        sha256: '',
      ),
    );
  }
}

/// Blocks the auth flow so the splash stays on screen while the cached emoji
/// loads.
class _BlockingAuthState extends AuthState {
  final Completer<void> gate = Completer<void>();

  _BlockingAuthState() : super(authRepo: _NoopAuthRepository());

  @override
  Future<void> init() => gate.future;
}

Future<void> _pumpSplash(WidgetTester tester, AuthState auth,
    {ThemeData? theme}) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<AuthState>.value(
      value: auth,
      child: Provider<UpdateService>.value(
        value: UpdateService(repository: _UpToDateVersionRepository()),
        child: MaterialApp(
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('it'),
          home: const SplashScreen(),
          routes: {
            AppRoutes.login: (_) => const Scaffold(body: Text('login-route')),
          },
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    PackageInfo.setMockInitialValues(
      appName: 'JustUS',
      packageName: 'com.fezze.justus',
      version: '1.0.0',
      buildNumber: '10',
      buildSignature: '',
    );
  });

  testWidgets('the splash background is the canvas in both themes',
      (tester) async {
    for (final (theme, palette) in [
      (AppTheme.dark, AppPalette.dark),
      (AppTheme.light, AppPalette.light),
    ]) {
      await tester.pumpWidget(const SizedBox());
      final auth = _BlockingAuthState();
      await _pumpSplash(tester, auth, theme: theme);

      expect(rootScaffoldColor(tester), palette.canvas);

      auth.gate.complete();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('the splash shows the cached couple emoji', (tester) async {
    await tester.runAsync(() async {
      await StorageService.savePartnershipId(5);
      await StorageService.saveCoupleEmojis(5, '💜');
    });

    final auth = _BlockingAuthState();
    await _pumpSplash(tester, auth);

    expect(find.text('💜'), findsOneWidget);

    auth.gate.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('the splash falls back to ❤️ without a cached emoji',
      (tester) async {
    final auth = _BlockingAuthState();
    await _pumpSplash(tester, auth);

    expect(find.text('❤️'), findsOneWidget);

    auth.gate.complete();
    await tester.pumpAndSettle();
  });
}
