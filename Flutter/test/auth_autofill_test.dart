import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class _FakeAuthState extends AuthState {
  _FakeAuthState({this.loginResult = false});

  bool loginResult;

  @override
  Future<bool> login(String email, String password) async => loginResult;

  @override
  Future<bool> register(String email, String password, String name) async =>
      true;

  @override
  Future<bool> updatePasswordNew(String newPassword) async => true;

  @override
  Future<ChangePasswordResult> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async =>
      ChangePasswordResult.success;
}

Future<_FakeAuthState> _pumpAuthScreen(
  WidgetTester tester,
  Widget home, {
  _FakeAuthState? auth,
}) async {
  final state = auth ?? _FakeAuthState();
  tester.testTextInput.log.clear();
  await tester.pumpWidget(
    ChangeNotifierProvider<AuthState>.value(
      value: state,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('it'),
        navigatorKey: ErrorHandler.navigatorKey,
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('route')),
        ),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

List<TextField> _fields(WidgetTester tester) =>
    tester.widgetList<TextField>(find.byType(TextField)).toList();

void _expectAutofillGroup(WidgetTester tester) {
  final group = find.byType(AutofillGroup);
  expect(group, findsOneWidget);
  expect(
    tester.widget<AutofillGroup>(group).onDisposeAction,
    AutofillContextAction.cancel,
  );
  for (final field in find.byType(TextField).evaluate()) {
    expect(
      find.ancestor(
        of: find.byWidget(field.widget),
        matching: group,
      ),
      findsOneWidget,
    );
  }
}

bool _committedAutofill(WidgetTester tester) {
  return tester.testTextInput.log.any(
    (call) =>
        call.method == 'TextInput.finishAutofillContext' && call.arguments == true,
  );
}

void main() {
  testWidgets('login declares email and password autofill hints in a group',
      (tester) async {
    await _pumpAuthScreen(tester, const LoginScreen());

    final fields = _fields(tester);
    expect(fields, hasLength(2));
    expect(fields[0].autofillHints, [AutofillHints.email]);
    expect(fields[0].keyboardType, TextInputType.emailAddress);
    expect(fields[1].autofillHints, [AutofillHints.password]);
    _expectAutofillGroup(tester);
  });

  testWidgets('register declares email and new-password autofill hints in a group',
      (tester) async {
    await _pumpAuthScreen(tester, const RegisterScreen());

    final fields = _fields(tester);
    expect(fields, hasLength(4));
    expect(fields[1].autofillHints, [AutofillHints.email]);
    expect(fields[2].autofillHints, [AutofillHints.newPassword]);
    expect(fields[3].autofillHints, [AutofillHints.newPassword]);
    _expectAutofillGroup(tester);
  });

  testWidgets('reset password declares new-password hints in a group',
      (tester) async {
    await _pumpAuthScreen(tester, const ResetPasswordScreen());

    final fields = _fields(tester);
    expect(fields, hasLength(2));
    expect(fields[0].autofillHints, [AutofillHints.newPassword]);
    expect(fields[1].autofillHints, [AutofillHints.newPassword]);
    _expectAutofillGroup(tester);
  });

  testWidgets('change password declares current and new-password hints in a group',
      (tester) async {
    await _pumpAuthScreen(tester, const ChangePasswordScreen());

    final fields = _fields(tester);
    expect(fields, hasLength(3));
    expect(fields[0].autofillHints, [AutofillHints.password]);
    expect(fields[1].autofillHints, [AutofillHints.newPassword]);
    expect(fields[2].autofillHints, [AutofillHints.newPassword]);
    _expectAutofillGroup(tester);
  });

  testWidgets('successful login commits the autofill context', (tester) async {
    await _pumpAuthScreen(
      tester,
      const LoginScreen(),
      auth: _FakeAuthState(loginResult: true),
    );

    await tester.enterText(find.byType(TextField).at(0), 'user@example.com');
    await tester.enterText(find.byType(TextField).at(1), 'Password1!');
    await tester.ensureVisible(find.byType(VPButton));
    await tester.tap(find.byType(VPButton));
    await tester.pumpAndSettle();

    expect(_committedAutofill(tester), isTrue);
  });

  testWidgets('failed login does not commit the autofill context',
      (tester) async {
    await _pumpAuthScreen(tester, const LoginScreen());

    await tester.enterText(find.byType(TextField).at(0), 'user@example.com');
    await tester.enterText(find.byType(TextField).at(1), 'Password1!');
    await tester.ensureVisible(find.byType(VPButton));
    await tester.tap(find.byType(VPButton));
    await tester.pumpAndSettle();

    expect(_committedAutofill(tester), isFalse);
  });

  testWidgets('successful registration commits the autofill context',
      (tester) async {
    await _pumpAuthScreen(tester, const RegisterScreen());

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Mario');
    await tester.enterText(fields.at(1), 'mario@example.com');
    await tester.enterText(fields.at(2), 'Password1!');
    await tester.enterText(fields.at(3), 'Password1!');
    await tester.ensureVisible(find.byType(VPButton));
    await tester.tap(find.byType(VPButton));
    await tester.pumpAndSettle();

    expect(_committedAutofill(tester), isTrue);
  });

  testWidgets('successful password reset commits the autofill context',
      (tester) async {
    await _pumpAuthScreen(tester, const ResetPasswordScreen());

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Password1!');
    await tester.enterText(fields.at(1), 'Password1!');
    await tester.ensureVisible(find.byType(VPButton));
    await tester.tap(find.byType(VPButton));
    await tester.pumpAndSettle();

    expect(_committedAutofill(tester), isTrue);
  });

  testWidgets('successful password change commits the autofill context',
      (tester) async {
    await _pumpAuthScreen(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const ChangePasswordScreen(),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'OldPass1!');
    await tester.enterText(fields.at(1), 'Password1!');
    await tester.enterText(fields.at(2), 'Password1!');
    await tester.ensureVisible(find.byType(VPButton));
    await tester.tap(find.byType(VPButton));
    await tester.pumpAndSettle();

    expect(_committedAutofill(tester), isTrue);
  });
}
