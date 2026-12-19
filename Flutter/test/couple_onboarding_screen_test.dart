import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_secure_storage.dart';

typedef _CompletionCall = ({
  int partnershipId,
  String coupleEmojis,
  DateTime anniversaryDate,
});

class _FakePartnerRepository extends PartnershipRepository {
  _FakePartnerRepository({required this.partnershipResponse});

  PartnershipResponse partnershipResponse;
  ResultWrapper<void> completeResult = const Success<void>(null);
  PartnershipResponse? responseAfterComplete;
  final List<_CompletionCall> completeCalls = [];

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async {
    return Success(partnershipResponse);
  }

  @override
  Future<ResultWrapper<PartnershipCancellation?>> getCancellation() async {
    return const Success<PartnershipCancellation?>(null);
  }

  @override
  Future<ResultWrapper<void>> completeCoupleOnboarding({
    required int partnershipId,
    required String coupleEmojis,
    required DateTime anniversaryDate,
  }) async {
    completeCalls.add((
      partnershipId: partnershipId,
      coupleEmojis: coupleEmojis,
      anniversaryDate: anniversaryDate,
    ));
    final result = completeResult;
    if (result is Success<void> && responseAfterComplete != null) {
      partnershipResponse = responseAfterComplete!;
    }
    return result;
  }
}

class _FakeAuthState extends AuthState {
  _FakeAuthState({this.userIdValue, this.userNameValue, this.partnerNameValue});

  final int? userIdValue;
  final String? userNameValue;
  final String? partnerNameValue;

  @override
  int? get userId => userIdValue;

  @override
  String? get username => userNameValue;

  @override
  String? get partnerDisplayName => partnerNameValue;
}

class _FakeProfileState extends ProfileState {
  _FakeProfileState({this.profile, this.ownPhotoUrl});

  User? profile;
  String? ownPhotoUrl;

  @override
  User? get userProfile => profile;

  @override
  String? get versionedProfilePicUrl => ownPhotoUrl;
}

class _Harness {
  _Harness({
    required this.authState,
    required this.profileState,
    required this.partnerState,
    required this.repository,
  });

  final _FakeAuthState authState;
  final _FakeProfileState profileState;
  final PartnerState partnerState;
  final _FakePartnerRepository repository;
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 5),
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

PartnershipResponse _partnership({
  int? partnershipId = 42,
  int userIdA = 10,
  int userIdB = 20,
  int? partnerId,
  DateTime? user1CompletedAt,
  DateTime? user2CompletedAt,
  String coupleEmojis = '🐻',
  DateTime? anniversaryDate,
  String? partnerDisplayName = 'Federico',
  String? partnerPhotoUrl,
}) {
  return PartnershipResponse(
    success: true,
    partnershipId: partnershipId,
    status: 'accepted',
    partner: User(
      id: partnerId ?? userIdB,
      displayName: partnerDisplayName,
      profilePicUrl: partnerPhotoUrl,
    ),
    coupleEmojis: coupleEmojis,
    anniversaryDate: anniversaryDate,
    userIdA: userIdA,
    userIdB: userIdB,
    coupleOnboardingUser1CompletedAt: user1CompletedAt,
    coupleOnboardingUser2CompletedAt: user2CompletedAt,
  );
}

Future<_Harness> _pumpCoupleOnboarding(
  WidgetTester tester, {
  required PartnershipResponse partnership,
  int currentUserId = 10,
  String? username = 'Alex',
  String? ownDisplayName = 'Alex',
  String? ownPhotoUrl,
  String? authPartnerName,
  Locale locale = const Locale('it'),
}) async {
  await StorageService.saveUserId(currentUserId);
  final repository = _FakePartnerRepository(partnershipResponse: partnership);
  final partnerState = PartnerState(repository: repository);
  final authState = _FakeAuthState(
    userIdValue: currentUserId,
    userNameValue: username,
    partnerNameValue: authPartnerName,
  );
  final profileState = _FakeProfileState(
    profile: ownDisplayName == null
        ? null
        : User(id: currentUserId, displayName: ownDisplayName),
    ownPhotoUrl: ownPhotoUrl,
  );

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<PartnerState>.value(value: partnerState),
        ChangeNotifierProvider<ProfileState>.value(value: profileState),
        ChangeNotifierProvider<AuthState>.value(value: authState),
      ],
      child: MaterialApp(
        navigatorKey: ErrorHandler.navigatorKey,
        theme: AppTheme.dark,
        localizationsDelegates: LanguageHelper.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: locale,
        home: CoupleOnboardingScreen(partnership: partnership),
        onGenerateRoute: (settings) {
          if (settings.name == CoupleOnboardingScreen.successRoute) {
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => const Scaffold(body: Text('success-screen')),
            );
          }
          return null;
        },
      ),
    ),
  );
  await tester.pumpAndSettle();

  return _Harness(
    authState: authState,
    profileState: profileState,
    partnerState: partnerState,
    repository: repository,
  );
}

Future<void> _tapConfirm(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('couple-onboarding-confirm')));
  await tester.pump();
}

void main() {
  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
    PartnershipRepository.clearPartnershipCache();
    LanguageHelper.setAppLocale(LanguageHelper.fallbackLocale);
  });

  group('resolveTimestamps', () {
    final user1CompletedAt = DateTime.utc(2026, 12, 19, 10);
    final user2CompletedAt = DateTime.utc(2026, 12, 19, 11);
    final response = _partnership(
      user1CompletedAt: user1CompletedAt,
      user2CompletedAt: user2CompletedAt,
    );

    test('selects user_1 timestamps when the current user is user_id_a', () {
      final resolved = CoupleOnboardingScreen.resolveTimestamps(
        partnership: response,
        userId: 10,
      );

      expect(resolved.own, user1CompletedAt);
      expect(resolved.partner, user2CompletedAt);
    });

    test('selects user_2 timestamps when the current user is user_id_b', () {
      final resolved = CoupleOnboardingScreen.resolveTimestamps(
        partnership: response,
        userId: 20,
      );

      expect(resolved.own, user2CompletedAt);
      expect(resolved.partner, user1CompletedAt);
    });

    test('returns null timestamps when the current user is unknown', () {
      final resolved = CoupleOnboardingScreen.resolveTimestamps(
        partnership: response,
        userId: 99,
      );

      expect(resolved.own, isNull);
      expect(resolved.partner, isNull);
    });
  });

  testWidgets(
    'shows both names, empty avatars and prefilled values without the partner message when the partner has not completed',
    (tester) async {
      final response = _partnership(anniversaryDate: DateTime(2022, 5, 9));
      await _pumpCoupleOnboarding(tester, partnership: response);

      expect(find.text('I vostri dettagli'), findsOneWidget);
      expect(find.text('Alex'), findsOneWidget);
      expect(find.text('Federico'), findsOneWidget);

      final ownAvatar = tester.widget<VPAvatar>(
        find.byKey(const ValueKey('couple-onboarding-own-avatar')),
      );
      final partnerAvatar = tester.widget<VPAvatar>(
        find.byKey(const ValueKey('couple-onboarding-partner-avatar')),
      );
      expect(ownAvatar.imageUrl, isNull);
      expect(partnerAvatar.imageUrl, isNull);
      expect(find.byIcon(Icons.person), findsNWidgets(2));

      expect(find.text('🐻'), findsOneWidget);
      expect(find.text('9/5/2022'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('couple-onboarding-partner-completed')),
        findsNothing,
      );
      expect(find.textContaining('ha già inserito'), findsNothing);
    },
  );

  testWidgets(
    'recovers saved values and shows the dynamic partner message when user_2 has not completed and user_1 has',
    (tester) async {
      final response = _partnership(
        partnerId: 10,
        user1CompletedAt: DateTime.utc(2026, 12, 18, 9),
        anniversaryDate: DateTime(2021, 6, 14),
        coupleEmojis: '🐼',
      );
      await _pumpCoupleOnboarding(
        tester,
        partnership: response,
        currentUserId: 20,
      );

      expect(find.text('🐼'), findsOneWidget);
      expect(find.text('14/6/2021'), findsOneWidget);
      expect(
        find.text(
          'Federico ha già inserito questi valori. Procedi se sono corretti.',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('couple-onboarding-partner-completed')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'shows the dynamic partner message for user_1 when user_2 has completed',
    (tester) async {
      final response = _partnership(
        user2CompletedAt: DateTime.utc(2026, 12, 18, 9),
        anniversaryDate: DateTime(2021, 6, 14),
      );
      await _pumpCoupleOnboarding(tester, partnership: response);

      expect(
        find.text(
          'Federico ha già inserito questi valori. Procedi se sono corretti.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'realtime refresh overwrites unsaved edits and shows the partner-completed message',
    (tester) async {
      final harness = await _pumpCoupleOnboarding(
        tester,
        partnership: _partnership(anniversaryDate: DateTime(2022, 5, 9)),
      );

      await tester.tap(find.byKey(const ValueKey('couple-onboarding-emoji')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(EmojiPickerSheet),
          matching: find.byType(TextField),
        ),
        '🥳',
      );
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      expect(find.text('🥳'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('couple-onboarding-anniversary')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('15'));
      await tester.pump();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('15/5/2022'), findsOneWidget);

      harness.repository.partnershipResponse = _partnership(
        coupleEmojis: '🐼',
        anniversaryDate: DateTime(2023, 1, 2),
      );
      await harness.partnerState.refreshFromRealtime();
      await tester.pumpAndSettle();

      expect(find.text('🐼'), findsOneWidget);
      expect(find.text('2/1/2023'), findsOneWidget);
      expect(find.text('🥳'), findsNothing);
      expect(find.text('15/5/2022'), findsNothing);
      expect(
        find.byKey(const ValueKey('couple-onboarding-partner-completed')),
        findsNothing,
      );

      final partnerCompletedAt = DateTime.utc(2026, 12, 19, 9);
      harness.repository.partnershipResponse = _partnership(
        coupleEmojis: '🦊',
        anniversaryDate: DateTime(2023, 4, 3),
        user2CompletedAt: partnerCompletedAt,
      );
      await harness.partnerState.refreshFromRealtime();
      await tester.pumpAndSettle();

      expect(find.text('🦊'), findsOneWidget);
      expect(find.text('3/4/2023'), findsOneWidget);
      expect(
        harness.partnerState.partnershipInfo?.coupleOnboardingUser2CompletedAt,
        partnerCompletedAt,
      );
      expect(
        find.text(
          'Federico ha già inserito questi valori. Procedi se sono corretti.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'confirm without edits completes onboarding and navigates to success',
    (tester) async {
      final savedPartnerCompletedAt = DateTime.utc(2026, 12, 18, 9);
      final initial = _partnership(
        user2CompletedAt: savedPartnerCompletedAt,
        anniversaryDate: DateTime(2022, 5, 9),
      );
      final harness = await _pumpCoupleOnboarding(tester, partnership: initial);
      final completedAt = DateTime.utc(2026, 12, 19, 15);
      harness.repository.responseAfterComplete = _partnership(
        user1CompletedAt: completedAt,
        user2CompletedAt: savedPartnerCompletedAt,
        anniversaryDate: DateTime(2022, 5, 9),
      );

      await _tapConfirm(tester);
      await _pumpUntil(
        tester,
        () => find.text('success-screen').evaluate().isNotEmpty,
      );

      expect(harness.repository.completeCalls, hasLength(1));
      final call = harness.repository.completeCalls.single;
      expect(call.partnershipId, 42);
      expect(call.coupleEmojis, '🐻');
      expect(call.anniversaryDate, DateTime(2022, 5, 9));
      expect(
        harness.partnerState.partnershipInfo?.coupleOnboardingUser1CompletedAt,
        completedAt,
      );
      expect(
        harness.partnerState.partnershipInfo?.coupleOnboardingUser2CompletedAt,
        savedPartnerCompletedAt,
      );
      await tester.pumpAndSettle();
      expect(find.text('success-screen'), findsOneWidget);
      expect(find.byType(CoupleOnboardingScreen), findsNothing);
    },
  );

  testWidgets('confirm with edits sends the selected emoji and anniversary', (
    tester,
  ) async {
    final harness = await _pumpCoupleOnboarding(
      tester,
      partnership: _partnership(anniversaryDate: DateTime(2022, 5, 9)),
    );

    await tester.tap(find.byKey(const ValueKey('couple-onboarding-emoji')));
    await tester.pumpAndSettle();
    expect(find.byType(EmojiPickerSheet), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byType(EmojiPickerSheet),
        matching: find.byType(TextField),
      ),
      '🥳',
    );
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(find.text('🥳'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('couple-onboarding-anniversary')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('15'));
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('15/5/2022'), findsOneWidget);

    await _tapConfirm(tester);
    await _pumpUntil(
      tester,
      () => find.text('success-screen').evaluate().isNotEmpty,
    );

    expect(harness.repository.completeCalls, hasLength(1));
    final call = harness.repository.completeCalls.single;
    expect(call.coupleEmojis, '🥳');
    expect(call.anniversaryDate, DateTime(2022, 5, 15));
  });

  testWidgets(
    'confirm requires an anniversary date when none was saved and stays on the screen',
    (tester) async {
      final harness = await _pumpCoupleOnboarding(
        tester,
        partnership: _partnership(),
      );

      await _tapConfirm(tester);
      await tester.pump();

      expect(find.text("Seleziona la data dell'anniversario"), findsOneWidget);
      expect(harness.repository.completeCalls, isEmpty);
      expect(find.byType(CoupleOnboardingScreen), findsOneWidget);
    },
  );

  testWidgets(
    'a failed completion stays on the screen, shows the error and does not navigate',
    (tester) async {
      final harness = await _pumpCoupleOnboarding(
        tester,
        partnership: _partnership(anniversaryDate: DateTime(2022, 5, 9)),
      );
      harness.repository.completeResult = const GenericError<void>(
        code: 500,
        message: 'DB error',
        details: AppError(code: ErrorCodes.dbRead001, message: 'DB error'),
      );

      await _tapConfirm(tester);
      await _pumpUntil(
        tester,
        () => find.textContaining('DB-READ-001').evaluate().isNotEmpty,
      );

      expect(harness.repository.completeCalls, hasLength(1));
      expect(find.textContaining('DB-READ-001'), findsOneWidget);
      expect(find.byType(CoupleOnboardingScreen), findsOneWidget);
      expect(find.text('success-screen'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    },
  );
}
