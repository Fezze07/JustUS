import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';

// Regression test for 25.2: logout navigation must not depend on the
// lifecycle of the BuildContext that started the teardown.
class _GatedAuthRepository extends AuthRepository {
  final Completer<void> signOutStarted = Completer<void>();
  final Completer<void> signOutGate = Completer<void>();
  final List<String> revokedInstallationIds = [];
  bool signedOut = false;

  @override
  Future<ResultWrapper<Map<String, dynamic>>> revokeInstallationId(
      String installationId) async {
    revokedInstallationIds.add(installationId);
    return const Success<Map<String, dynamic>>({'success': true});
  }

  @override
  Future<void> signOut() async {
    signedOut = true;
    signOutStarted.complete();
    await signOutGate.future;
  }
}

Widget _app(AuthState auth) {
  return ChangeNotifierProvider<AuthState>.value(
    value: auth,
    child: MaterialApp(
      navigatorKey: ErrorHandler.navigatorKey,
      initialRoute: '/caller',
      routes: {
        '/caller': (_) => const Scaffold(body: Text('caller-route')),
        '/other': (_) => const Scaffold(body: Text('other-route')),
        AppRoutes.login: (_) => const Scaffold(body: Text('login-route')),
      },
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    installMockPathProvider();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    PartnershipRepository.clearPartnershipCache();
    InstallationIdService.installationIdOverride = () async => 'install-id';
  });

  tearDown(() {
    InstallationIdService.installationIdOverride = null;
  });

  testWidgets(
      'logout reaches Login when the calling screen is disposed mid-teardown',
      (tester) async {
    final repo = _GatedAuthRepository();
    final auth = AuthState(authRepo: repo);
    await auth.setLoginData(
      accessToken: 'access-token',
      user: User(id: 42, displayName: 'Fede'),
    );
    await auth.setPartner(
      partnerId: 77,
      displayName: 'Claretta',
      partnershipId: 9001,
    );

    await tester.pumpWidget(_app(auth));

    final navigator = ErrorHandler.navigatorKey.currentState!;
    final callerContext = tester.element(find.text('caller-route'));

    // Start the production teardown inside the real async zone so its file and
    // platform I/O can progress while the sign-out gate is closed.
    late Future<void> logout;
    await tester.runAsync(() async {
      logout = LogoutUtils.performLogout(callerContext);
    });
    await tester.pump();
    expect(repo.revokedInstallationIds, ['install-id']);
    expect(repo.signOutStarted.isCompleted, isTrue);
    // The real teardown is blocked at the sign-out boundary: the session and
    // identity must not be cleared before it completes.
    expect(auth.isLoggedIn, isTrue);
    expect(auth.hasPartner, isTrue);

    // Replace the calling route while the teardown is still pending, so the
    // original BuildContext is unmounted before navigation happens.
    navigator.pushReplacementNamed('/other');
    await tester.pumpAndSettle();
    expect(find.text('caller-route'), findsNothing);
    expect(callerContext.mounted, isFalse);

    repo.signOutGate.complete();
    await tester.runAsync(() => logout);
    await tester.pumpAndSettle();

    expect(find.text('login-route'), findsOneWidget);
    expect(find.text('other-route'), findsNothing);
    expect(repo.signedOut, isTrue);
    expect(auth.isLoggedIn, isFalse);
    expect(auth.hasPartner, isFalse);
    expect(await tester.runAsync(StorageService.getUserId), isNull);
  });
}
