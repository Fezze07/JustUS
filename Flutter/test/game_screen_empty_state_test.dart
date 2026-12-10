import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';

import 'test_helpers/mock_secure_storage.dart';

class _EmptyStateGameRepository extends GameRepository {
  _EmptyStateGameRepository(this.availability);

  final GameQuestionAvailability availability;

  int availabilityChecks = 0;

  @override
  Future<bool> hasNewGameActivity(
          int uid, int partnerId, int? partnershipId) async =>
      true;

  @override
  Future<Map<String, dynamic>?> getActivePartnership() async => {
        'partnership_id': 9001,
        'partner_id': 77,
        'partner_display_name': 'Partner',
      };

  @override
  Future<ResultWrapper<GameNewQuestionResponse?>> fetchActiveQuestion() async =>
      const Success<GameNewQuestionResponse?>(null);

  @override
  Future<ResultWrapper<GameQuestionAvailability>>
      checkQuestionAvailability() async {
    availabilityChecks++;
    return Success(availability);
  }

  @override
  Future<ResultWrapper<List<GameHistoryItem>>> fetchGameHistory(
          {int limit = GameRepository.historyPageSize, int offset = 0}) async =>
      const Success<List<GameHistoryItem>>([]);

  @override
  Future<ResultWrapper<DateTime?>> fetchReminderCooldown() async =>
      const Success<DateTime?>(null);

  @override
  Future<String?> fetchMaxTimestamp({
    required String table,
    required String field,
    String? filterColumn,
    List<Object> filterValues = const [],
  }) async =>
      '2026-10-08T00:00:00.000Z';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
  });

  Future<void> pumpGame(
      WidgetTester tester, GameQuestionAvailability availability) async {
    await StorageService.saveUserId(42);

    final repo = _EmptyStateGameRepository(availability);
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    // Load before the first frame so the widget renders the settled empty
    // state instead of racing the screen's own unawaited init(). The load
    // runs real async, so it needs runAsync rather than the fake test clock.
    await tester.runAsync(() async {
      await state.init();
      for (var i = 0; i < 100 && repo.availabilityChecks == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<GameState>.value(value: state),
          ChangeNotifierProvider<ProfileState>(create: (_) => ProfileState()),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: GameScreen(
            tabIndex: 1,
            tabNotifier: TabIndexNotifier()..index = 1,
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
  }

  testWidgets(
      'an exhausted catalogue shows the completion message and no action',
      (tester) async {
    await pumpGame(tester, GameQuestionAvailability.allCompleted);

    expect(
      find.text("You've completed all the questions, wait for new updates."),
      findsOneWidget,
    );
    expect(find.text('New question'), findsNothing,
        reason: 'the catalogue is exhausted, so the action is hidden');
  });

  testWidgets('an empty catalogue keeps the retry action', (tester) async {
    await pumpGame(tester, GameQuestionAvailability.emptyCatalogue);

    expect(find.text('No question available'), findsOneWidget);
    expect(find.text('New question'), findsOneWidget);
  });

  testWidgets('unused questions keep the all-caught-up action', (tester) async {
    await pumpGame(tester, GameQuestionAvailability.available);

    expect(find.text('Ready for a new question?'), findsOneWidget);
    expect(find.text('New question'), findsOneWidget);
  });
}
