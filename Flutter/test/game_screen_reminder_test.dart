import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';

import 'test_helpers/mock_secure_storage.dart';

class _ReminderGameRepository extends GameRepository {
  _ReminderGameRepository(this.availableAt);

  final DateTime? availableAt;

  @override
  Future<bool> hasNewGameActivity(
          int uid, int partnerId, int? partnershipId) async =>
      false;

  @override
  Future<Map<String, dynamic>?> getActivePartnership() async => null;

  @override
  Future<ResultWrapper<GameNewQuestionResponse?>> fetchActiveQuestion() async =>
      Success<GameNewQuestionResponse?>(
        GameNewQuestionResponse(
          id: 101,
          question: 'Who is better at tests?',
          optionA: 'Me',
          optionB: 'Partner',
          userIdA: 42,
          userIdB: 77,
          status: 'waiting',
          hasAnswered: true,
        ),
      );

  @override
  Future<ResultWrapper<List<GameHistoryItem>>> fetchGameHistory(
          {int limit = GameRepository.historyPageSize, int offset = 0}) async =>
      const Success<List<GameHistoryItem>>([]);

  @override
  Future<ResultWrapper<DateTime?>> fetchReminderCooldown() async =>
      Success<DateTime?>(availableAt);

  @override
  Future<String?> fetchMaxTimestamp({
    required String table,
    required String field,
    String? filterColumn,
    List<Object> filterValues = const [],
  }) async =>
      null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
  });

  testWidgets('the bell shows a localized countdown and re-enables on expiry',
      (tester) async {
    await StorageService.saveUserId(42);

    final availableAt = DateTime.now().add(const Duration(seconds: 2));
    final state = GameState(repository: _ReminderGameRepository(availableAt));

    // Load before the first frame; real async needs runAsync.
    await tester.runAsync(() async {
      await state.init();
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
    await tester.pump();

    final countdown = find.byWidgetPredicate(
      (widget) =>
          widget is Text && RegExp(r'^\d{2}:\d{2}$').hasMatch(widget.data ?? ''),
    );
    expect(countdown, findsOneWidget);
    expect(
      tester
          .widget<IconButton>(find.ancestor(
            of: find.byIcon(Icons.notifications),
            matching: find.byType(IconButton),
          ))
          .onPressed,
      isNull,
      reason: 'the cooldown disables the bell',
    );

    // Let the real periodic timer reach the absolute expiration.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2500)),
    );
    await tester.pump();

    expect(countdown, findsNothing);
    expect(
      tester
          .widget<IconButton>(find.ancestor(
            of: find.byIcon(Icons.notifications),
            matching: find.byType(IconButton),
          ))
          .onPressed,
      isNotNull,
    );

    state.dispose();
  });
}
