import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';

import 'test_helpers/mock_secure_storage.dart';

class FakeGameRepository extends GameRepository {
  int reminderCalls = 0;
  int reminderCooldownCalls = 0;
  ResultWrapper<Map<String, dynamic>> reminderResult =
      const Success<Map<String, dynamic>>({});
  ResultWrapper<DateTime?> reminderCooldownResult =
      const Success<DateTime?>(null);

  @override
  Future<ResultWrapper<GameNewQuestionResponse>> fetchNewGameQuestion() async {
    return Success(
      GameNewQuestionResponse(
        id: 101,
        question: 'Chi dei due organizza meglio i test?',
        optionA: 'Fede',
        optionB: 'Claretta',
        userIdA: 42,
        userIdB: 77,
        status: 'pending',
      ),
    );
  }

  @override
  Future<ResultWrapper<GameNewQuestionResponse?>> fetchActiveQuestion() async =>
      const Success<GameNewQuestionResponse?>(null);

  @override
  Future<Map<String, dynamic>?> getActivePartnership() async => null;

  @override
  Future<ResultWrapper<List<GameHistoryItem>>> fetchGameHistory(
      {int limit = GameRepository.historyPageSize, int offset = 0}) async {
    return const Success<List<GameHistoryItem>>([]);
  }

  @override
  Future<ResultWrapper<void>> submitAnswer(
      int questionId, int selectedOption) async {
    return const Success<void>(null);
  }

  @override
  Future<ResultWrapper<Map<String, dynamic>>> sendAnswerReminder() async {
    reminderCalls++;

    return reminderResult;
  }

  @override
  Future<ResultWrapper<DateTime?>> fetchReminderCooldown() async {
    reminderCooldownCalls++;
    return reminderCooldownResult;
  }
}

class WaitingQuestionGameRepository extends FakeGameRepository {
  @override
  Future<ResultWrapper<GameNewQuestionResponse?>> fetchActiveQuestion() async =>
      Success<GameNewQuestionResponse?>(
        GameNewQuestionResponse(
          id: 101,
          question: 'Chi dei due organizza meglio i test?',
          optionA: 'Fede',
          optionB: 'Claretta',
          userIdA: 42,
          userIdB: 77,
          status: 'waiting',
          hasAnswered: true,
        ),
      );
}

class GatedCooldownGameRepository extends FakeGameRepository {
  final Completer<ResultWrapper<DateTime?>> cooldown =
      Completer<ResultWrapper<DateTime?>>();
  final Completer<void> started = Completer<void>();

  @override
  Future<ResultWrapper<DateTime?>> fetchReminderCooldown() {
    reminderCooldownCalls++;
    if (!started.isCompleted) started.complete();
    return cooldown.future;
  }
}

class GatedInitGameRepository extends FakeGameRepository {
  final Completer<void> historyStarted = Completer<void>();
  final Completer<void> activeStarted = Completer<void>();
  final Completer<void> historyGate = Completer<void>();
  final Completer<void> activeGate = Completer<void>();
  int historyCalls = 0;
  int activeCalls = 0;

  @override
  Future<ResultWrapper<List<GameHistoryItem>>> fetchGameHistory(
      {int limit = GameRepository.historyPageSize, int offset = 0}) async {
    historyCalls++;
    if (!historyStarted.isCompleted) historyStarted.complete();
    await historyGate.future;
    return const Success<List<GameHistoryItem>>([]);
  }

  @override
  Future<ResultWrapper<GameNewQuestionResponse?>> fetchActiveQuestion() async {
    activeCalls++;
    if (!activeStarted.isCompleted) activeStarted.complete();
    await activeGate.future;
    return const Success<GameNewQuestionResponse?>(null);
  }

  @override
  Future<ResultWrapper<GameQuestionAvailability>>
      checkQuestionAvailability() async =>
          const Success(GameQuestionAvailability.available);

  @override
  Future<ResultWrapper<DateTime?>> fetchReminderCooldown() async =>
      const Success<DateTime?>(null);
}

class GatedReminderGameRepository extends FakeGameRepository {
  int questionId = 101;
  final Completer<ResultWrapper<Map<String, dynamic>>> _reminder =
      Completer<ResultWrapper<Map<String, dynamic>>>();

  @override
  Future<ResultWrapper<GameNewQuestionResponse>> fetchNewGameQuestion() async {
    return Success(
      GameNewQuestionResponse(
        id: questionId,
        question: 'Question $questionId',
        optionA: 'Fede',
        optionB: 'Claretta',
        userIdA: 42,
        userIdB: 77,
        status: 'pending',
      ),
    );
  }

  @override
  Future<ResultWrapper<Map<String, dynamic>>> sendAnswerReminder() {
    reminderCalls++;
    return _reminder.future;
  }

  void completeReminder(ResultWrapper<Map<String, dynamic>> result) {
    _reminder.complete(result);
  }
}

class PagedHistoryGameRepository extends FakeGameRepository {
  final List<int> historyOffsets = [];

  @override
  Future<ResultWrapper<List<GameHistoryItem>>> fetchGameHistory(
      {int limit = GameRepository.historyPageSize, int offset = 0}) async {
    historyOffsets.add(offset);

    final all = List.generate(
      7,
      (i) => GameHistoryItem(
        questionId: i + 1,
        question: 'Question ${i + 1}',
        userOption: 42,
        partnerOption: 77,
        createdAt: '2026-05-0${i + 1}T00:00:00Z',
      ),
    );

    return Success(all.skip(offset).take(limit).toList());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
  });

  test('fetchNewQuestion caches the current question', () async {
    final state = GameState(repository: FakeGameRepository());

    await state.fetchNewQuestion();

    expect(state.currentQuestion?.id, 101);
    expect(await StorageService.getCachedGameQuestion(), isNotNull);
    expect((await StorageService.getCachedGameQuestion())?.question,
        'Chi dei due organizza meglio i test?');
  });

  test('a cold start starts in the no-question-available empty state', () {
    final state = GameState(repository: FakeGameRepository());

    expect(state.noQuestionAvailable, isTrue,
        reason: 'the first active-question fetch has not run yet');
  });

  test('init() with a cached question leaves the catalogue available',
      () async {
    await StorageService.saveGameQuestion(GameNewQuestionResponse(
        id: 500,
        question: 'Cached question',
        optionA: 'A',
        optionB: 'B',
        userIdA: 1,
        userIdB: 2,
        status: 'pending'));
    final state = GameState(repository: FakeGameRepository());
    expect(state.noQuestionAvailable, isTrue);

    await state.init();

    expect(state.currentQuestion?.id, 500);
    expect(state.noQuestionAvailable, isFalse);
  });

  test('clear() restores the initial no-question-available state', () async {
    final state = GameState(repository: FakeGameRepository());
    await state.fetchNewQuestion();
    expect(state.noQuestionAvailable, isFalse);

    state.clear();

    expect(state.currentQuestion, isNull);
    expect(state.noQuestionAvailable, isTrue);
  });

  test('completing a question during the session keeps the all-caught-up state',
      () async {
    final state = GameState(repository: PartnerAnsweredGameRepository());
    await state.fetchNewQuestion();
    expect(state.noQuestionAvailable, isFalse);

    await state.submitAnswer('A');

    expect(state.currentQuestion, isNull);
    expect(state.noQuestionAvailable, isFalse,
        reason: 'a just-completed question shows game_allCaughtUp, '
            'not the empty catalogue message');
  });

  test('availability: an unused question keeps the all-caught-up state',
      () async {
    await StorageService.saveUserId(42);
    final repo = AvailabilityGameRepository();
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.init();
    await _settled(repo.availabilityChecked);

    expect(repo.availabilityChecks, 1);
    expect(state.currentQuestion, isNull);
    expect(state.allQuestionsCompleted, isFalse);
    expect(state.noQuestionAvailable, isFalse,
        reason: 'unused questions remain, so the UI offers a new question');
  });

  test('availability: an exhausted catalogue shows the all-completed state',
      () async {
    await StorageService.saveUserId(42);
    final repo = AvailabilityGameRepository(
      availability: const Success(GameQuestionAvailability.allCompleted),
    );
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.init();
    await _settled(repo.availabilityChecked);

    expect(state.currentQuestion, isNull);
    expect(state.noQuestionAvailable, isFalse,
        reason: 'the catalogue is not empty, every code was played');
  });

  test('availability: an empty catalogue keeps the empty message', () async {
    await StorageService.saveUserId(42);
    final repo = AvailabilityGameRepository(
      availability: const Success(GameQuestionAvailability.emptyCatalogue),
    );
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.init();
    await _settled(repo.availabilityChecked);

    expect(state.allQuestionsCompleted, isFalse);
    expect(state.noQuestionAvailable, isTrue);
  });

  test('availability: a failed check does not mark the catalogue as exhausted',
      () async {
    await StorageService.saveUserId(42);
    final repo = AvailabilityGameRepository(
      availability: const NetworkError(),
    );
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.init();
    await _settled(repo.availabilityChecked);

    expect(state.allQuestionsCompleted, isFalse);
    expect(state.noQuestionAvailable, isTrue,
        reason: 'the last known empty state is kept on a failed check');
  });

  test(
      'availability: an unsuccessful new-question request checks the catalogue',
      () async {
    final repo = AvailabilityGameRepository(
      availability: const Success(GameQuestionAvailability.allCompleted),
    );
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.fetchNewQuestion();

    expect(repo.availabilityChecks, 1);
    expect(state.currentQuestion, isNull);
    expect(state.allQuestionsCompleted, isTrue);
    expect(state.noQuestionAvailable, isFalse);
  });

  test('availability: a newly created question clears the all-completed state',
      () async {
    final repo = AvailabilityGameRepository(
      availability: const Success(GameQuestionAvailability.allCompleted),
    );
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.fetchNewQuestion();
    expect(state.allQuestionsCompleted, isTrue);

    repo.newQuestion =
        Success<GameNewQuestionResponse?>(GameNewQuestionResponse(
      id: 303,
      question: 'A newly added question',
      optionA: 'Fede',
      optionB: 'Claretta',
      userIdA: 42,
      userIdB: 77,
      status: 'pending',
    ));

    await state.fetchNewQuestion();

    expect(state.currentQuestion?.id, 303);
    expect(state.allQuestionsCompleted, isFalse);
    expect(state.noQuestionAvailable, isFalse);
  });

  test(
      'availability: refreshing after new questions are added restores the flow',
      () async {
    await StorageService.saveUserId(42);
    final repo = AvailabilityGameRepository(
      availability: const Success(GameQuestionAvailability.allCompleted),
    );
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.fetchNewQuestion();
    expect(state.allQuestionsCompleted, isTrue);

    repo.active = Success<GameNewQuestionResponse?>(GameNewQuestionResponse(
      id: 404,
      question: 'A question added after the audit',
      optionA: 'Fede',
      optionB: 'Claretta',
      userIdA: 42,
      userIdB: 77,
      status: 'pending',
    ));

    await state.init();
    await _settled(repo.activeQuestionFetched);
    await _settled(repo.historyFetched);

    expect(state.allQuestionsCompleted, isFalse);
    expect(state.noQuestionAvailable, isFalse);
  });

  test('submitAnswer updates the local question state', () async {
    final state = GameState(repository: FakeGameRepository());
    await state.fetchNewQuestion();

    final loc = await AppLocalizations.delegate.load(
      Locale(await LanguageHelper.currentLocaleCode()),
    );

    await state.submitAnswer('A');

    expect(state.message, loc.game_answerSent);
    expect(state.currentQuestion?.status, 'waiting');
  });

  test('the reminder waits for the answer and follows the server cooldown',
      () async {
    await StorageService.saveUserId(42);
    final availableAt = DateTime.now().add(const Duration(minutes: 30));
    final repo = FakeGameRepository()
      ..reminderResult = Success<Map<String, dynamic>>({
        'queued': true,
        'reminderAvailableAt': availableAt.toIso8601String(),
      });
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.fetchNewQuestion();
    expect(state.canRemindPartner, isFalse,
        reason: 'the user has not answered yet');

    await state.submitAnswer('A');
    expect(state.canRemindPartner, isTrue);

    final loc = await AppLocalizations.delegate.load(
      Locale(await LanguageHelper.currentLocaleCode()),
    );

    await state.remindPartner();
    expect(repo.reminderCalls, 1);
    expect(repo.reminderCooldownCalls, 0,
        reason: 'the response already carries the new cooldown');
    expect(state.message, loc.game_reminderSent);
    expect(state.reminderAvailableAt, isNotNull);
    expect(state.canRemindPartner, isFalse,
        reason: 'the server-provided cooldown blocks the bell');

    await state.remindPartner();
    expect(repo.reminderCalls, 1, reason: 'the gate blocks a second send');

    await state.init();
    await pumpEventQueue();
    expect(repo.reminderCooldownCalls, 0,
        reason: 'the 202 response already synchronized the cooldown cache');
  });

  test('a cooldown rejection applies the server availableAt from the 429',
      () async {
    await StorageService.saveUserId(42);
    final availableAt = DateTime.now().add(const Duration(minutes: 12));
    final repo = FakeGameRepository()
      ..reminderResult = GenericError<Map<String, dynamic>>(
        code: 429,
        message: 'Too many requests',
        details: AppError(
          code: ErrorCodes.secBlock001,
          message: 'Too many requests',
          details: {
            'availableAt': availableAt.toIso8601String(),
            'retryAfterSeconds': 720,
          },
        ),
      );
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.fetchNewQuestion();
    await state.submitAnswer('A');
    await state.remindPartner();

    expect(state.reminderAvailableAt!.isAtSameMomentAs(availableAt), isTrue);
    expect(state.canRemindPartner, isFalse);
    expect(
        (await StorageService.getReminderAvailableAt(42))!
            .isAtSameMomentAs(availableAt),
        isTrue);

    await state.init();
    await pumpEventQueue();
    expect(repo.reminderCooldownCalls, 0,
        reason: 'the 429 response already synchronized the cooldown cache');
  });

  test('a failed reminder send leaves the cooldown cache unsynchronized',
      () async {
    await StorageService.saveUserId(42);
    final repo = FakeGameRepository()
      ..reminderResult = const NetworkError<Map<String, dynamic>>();
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.fetchNewQuestion();
    await state.submitAnswer('A');
    await state.remindPartner();

    await state.init();
    await pumpEventQueue();
    expect(repo.reminderCooldownCalls, 1);
  });

  test('an expired cooldown is cleared and never restored', () async {
    final expired = DateTime.now().subtract(const Duration(minutes: 1));
    await StorageService.saveUserId(42);
    await StorageService.saveReminderAvailableAt(42, expired);

    final state = GameState(repository: FakeGameRepository());
    addTearDown(state.dispose);

    await state.init();

    expect(state.reminderAvailableAt, isNull);
    expect(await StorageService.getReminderAvailableAt(42), isNull);
  });

  test('the server cooldown is cached per user and restored on restart',
      () async {
    await StorageService.saveUserId(42);
    final availableAt = DateTime.now().add(const Duration(minutes: 20));
    final repo = FakeGameRepository()
      ..reminderResult = Success<Map<String, dynamic>>({
        'reminderAvailableAt': availableAt.toIso8601String(),
      });
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.fetchNewQuestion();
    await state.submitAnswer('A');
    await state.remindPartner();

    final stored = await StorageService.getReminderAvailableAt(42);
    expect(stored, isNotNull);

    final restartRepo = FakeGameRepository()
      ..reminderCooldownResult = Success<DateTime?>(availableAt);
    final restarted = GameState(repository: restartRepo);
    addTearDown(restarted.dispose);
    await restarted.init();
    await pumpEventQueue();

    expect(restarted.reminderAvailableAt, isNotNull);
    expect(restarted.reminderAvailableAt!.isAtSameMomentAs(stored!), isTrue);
  });

  test('the countdown expires and re-enables the reminder automatically',
      () async {
    await StorageService.saveUserId(42);
    final availableAt = DateTime.now().add(const Duration(milliseconds: 400));
    final repo = FakeGameRepository()
      ..reminderResult = Success<Map<String, dynamic>>({
        'reminderAvailableAt': availableAt.toIso8601String(),
      });
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.fetchNewQuestion();
    await state.submitAnswer('A');
    await state.remindPartner();

    expect(state.reminderRemaining, isNotNull);
    expect(state.canRemindPartner, isFalse);

    await Future<void>.delayed(const Duration(milliseconds: 1300));

    expect(state.reminderRemaining, isNull);
    expect(state.reminderAvailableAt, isNull,
        reason: 'expiry clears the absolute expiration too');
    expect(state.canRemindPartner, isTrue);
    expect(await StorageService.getReminderAvailableAt(42), isNull);

    await state.init();
    await pumpEventQueue();
    expect(repo.reminderCooldownCalls, 0,
        reason: 'expiry keeps the cached cooldown synchronized');
  });

  test('init() synchronizes the reminder cooldown from the server', () async {
    await StorageService.saveUserId(42);
    final availableAt = DateTime.now().add(const Duration(minutes: 8));
    final repo = FakeGameRepository()
      ..reminderCooldownResult = Success<DateTime?>(availableAt);
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.init();
    await pumpEventQueue();

    expect(repo.reminderCooldownCalls, 1);
    expect(state.reminderAvailableAt!.isAtSameMomentAs(availableAt), isTrue);
    expect(await StorageService.getReminderAvailableAt(42), isNotNull);
  });

  test('repeated screen initialization fetches the cooldown only once',
      () async {
    await StorageService.saveUserId(42);
    final repo = FakeGameRepository();
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.init();
    await pumpEventQueue();
    await state.init();
    await state.init();
    await pumpEventQueue();

    expect(repo.reminderCooldownCalls, 1);
  });

  test('a fetched null cooldown is cached and not refetched', () async {
    await StorageService.saveUserId(42);
    final repo = FakeGameRepository()
      ..reminderCooldownResult = const Success<DateTime?>(null);
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.init();
    await pumpEventQueue();
    expect(repo.reminderCooldownCalls, 1);
    expect(state.reminderAvailableAt, isNull);

    await state.init();
    await pumpEventQueue();
    expect(repo.reminderCooldownCalls, 1,
        reason: 'a successful null response is still a cached result');
  });

  test('concurrent init calls share one cooldown request', () async {
    await StorageService.saveUserId(42);
    final availableAt = DateTime.now().add(const Duration(minutes: 5));
    final repo = GatedCooldownGameRepository();
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    final first = state.init();
    final second = state.init();
    await repo.started.future.timeout(const Duration(seconds: 5));
    await pumpEventQueue();
    expect(repo.reminderCooldownCalls, 1);

    repo.cooldown.complete(Success<DateTime?>(availableAt));
    await Future.wait([first, second]);
    await pumpEventQueue();

    expect(repo.reminderCooldownCalls, 1);
    expect(state.reminderAvailableAt!.isAtSameMomentAs(availableAt), isTrue);
  });

  test('concurrent init calls share one history and question fetch',
      () async {
    await StorageService.saveUserId(42);
    final repo = GatedInitGameRepository();
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    final first = state.init();
    final second = state.init();
    await Future.wait([
      repo.historyStarted.future.timeout(const Duration(seconds: 5)),
      repo.activeStarted.future.timeout(const Duration(seconds: 5)),
    ]);
    await Future.wait([first, second]).timeout(const Duration(seconds: 5));

    expect(repo.historyCalls, 1);
    expect(repo.activeCalls, 1);

    repo.historyGate.complete();
    repo.activeGate.complete();
    await pumpEventQueue();
    expect(state.noQuestionAvailable, isFalse);
  });

  test('a failed cooldown fetch is not cached and retries on next init',
      () async {
    await StorageService.saveUserId(42);
    final repo = FakeGameRepository()
      ..reminderCooldownResult = const NetworkError<DateTime?>();
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.init();
    await pumpEventQueue();
    expect(repo.reminderCooldownCalls, 1);

    final availableAt = DateTime.now().add(const Duration(minutes: 4));
    repo.reminderCooldownResult = Success<DateTime?>(availableAt);
    await state.init();
    await pumpEventQueue();

    expect(repo.reminderCooldownCalls, 2);
    expect(state.reminderAvailableAt!.isAtSameMomentAs(availableAt), isTrue);
  });

  test('changing the authenticated user resets the cooldown cache', () async {
    await StorageService.saveUserId(42);
    final first = DateTime.now().add(const Duration(minutes: 10));
    final second = DateTime.now().add(const Duration(minutes: 3));
    final repo = FakeGameRepository()
      ..reminderCooldownResult = Success<DateTime?>(first);
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.init();
    await pumpEventQueue();
    expect(repo.reminderCooldownCalls, 1);
    expect(state.reminderAvailableAt!.isAtSameMomentAs(first), isTrue);

    await StorageService.saveUserId(99);
    repo.reminderCooldownResult = Success<DateTime?>(second);
    await state.init();
    await pumpEventQueue();

    expect(repo.reminderCooldownCalls, 2);
    expect(state.reminderAvailableAt!.isAtSameMomentAs(second), isTrue);
    expect(await StorageService.getReminderAvailableAt(42), isNotNull);
    expect(
      (await StorageService.getReminderAvailableAt(99))!
          .isAtSameMomentAs(second),
      isTrue,
    );

    await StorageService.saveUserId(42);
    repo.reminderCooldownResult = Success<DateTime?>(first);
    await state.init();
    await pumpEventQueue();

    expect(repo.reminderCooldownCalls, 3,
        reason: 'switching back is a user change and re-synchronizes');
  });

  test('an ordinary realtime refresh does not fetch the reminder cooldown',
      () async {
    await StorageService.saveUserId(42);
    final repo = WaitingQuestionGameRepository();
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.refreshFromRealtime();

    expect(repo.reminderCooldownCalls, 0,
        reason: 'reconnects and polling fallback reuse the cached cooldown');
    expect(state.reminderAvailableAt, isNull);
  });

  test('a genuine foreground resume synchronizes the reminder cooldown',
      () async {
    await StorageService.saveUserId(42);
    final availableAt = DateTime.now().add(const Duration(minutes: 8));
    final repo = FakeGameRepository()
      ..reminderCooldownResult = Success<DateTime?>(availableAt);
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    final binding = TestWidgetsFlutterBinding.instance;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpEventQueue();

    expect(repo.reminderCooldownCalls, 0,
        reason: 'a system dialog reports inactive -> resumed only');

    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpEventQueue();

    expect(repo.reminderCooldownCalls, 1);
    expect(state.reminderAvailableAt!.isAtSameMomentAs(availableAt), isTrue);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpEventQueue();

    expect(repo.reminderCooldownCalls, 2,
        reason: 'foreground resume always re-synchronizes with the server');
  });

  test('the cached cooldown is isolated between user accounts', () async {
    final availableAt = DateTime.now().add(const Duration(minutes: 20));
    await StorageService.saveReminderAvailableAt(42, availableAt);

    expect(await StorageService.getReminderAvailableAt(42), isNotNull);
    expect(await StorageService.getReminderAvailableAt(99), isNull);

    await StorageService.saveUserId(99);
    final state = GameState(repository: FakeGameRepository());
    addTearDown(state.dispose);

    await state.init();

    expect(state.reminderAvailableAt, isNull);
  });

  test('a reminder response updates the cooldown after the question changes',
      () async {
    final repo = GatedReminderGameRepository();
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.fetchNewQuestion();
    await state.submitAnswer('A');

    final pending = state.remindPartner();

    // The active question changes before the reminder response lands.
    repo.questionId = 202;
    await state.fetchNewQuestion();

    final availableAt = DateTime.now().add(const Duration(minutes: 30));
    repo.completeReminder(Success<Map<String, dynamic>>({
      'reminderAvailableAt': availableAt.toIso8601String(),
    }));
    await pending;

    expect(state.reminderAvailableAt!.isAtSameMomentAs(availableAt), isTrue);

    await state.submitAnswer('A');
    expect(state.canRemindPartner, isFalse,
        reason: 'the cooldown belongs to the sender, not to a question');
  });

  test('history pages are fetched on demand and stop at the end', () async {
    final repo = PagedHistoryGameRepository();
    final state = GameState(repository: repo);
    addTearDown(state.dispose);

    await state.fetchHistory(epoch: CacheService.checkpointEpoch);

    expect(state.history, hasLength(GameRepository.historyPageSize));
    expect(state.hasMoreHistory, isTrue);
    expect(repo.historyOffsets, [0]);

    await state.loadMoreHistory();

    expect(state.history, hasLength(7));
    expect(state.hasMoreHistory, isFalse);
    expect(repo.historyOffsets, [0, 5],
        reason: 'the next offset is the number of games already loaded');

    await state.loadMoreHistory();
    expect(repo.historyOffsets, [0, 5],
        reason: 'no request once the history is complete');
  });

  test('fetchNewQuestion resets isLoading on NetworkError', () async {
    final state = GameState(
        repository: ConfigurableFakeGameRepository(
      fetchResult: const NetworkError(),
    ));

    await state.fetchNewQuestion();

    expect(state.isLoading, isFalse);
    // currentQuestion remains null since we didn't fetch one successfully
    expect(state.currentQuestion, isNull);
  });

  test('fetchNewQuestion clears current question when no question is available',
      () async {
    // If we have an existing question...
    final state = GameState(
        repository: ConfigurableFakeGameRepository(
      fetchResult: const Success<GameNewQuestionResponse?>(null),
    ));

    // Let's force a previous question to ensure it gets cleared.
    await StorageService.saveGameQuestion(GameNewQuestionResponse(
        id: 999,
        question: 'Old',
        optionA: 'A',
        optionB: 'B',
        userIdA: 1,
        userIdB: 2,
        status: 'pending'));
    await state.init(); // This will load the cached question
    expect(state.currentQuestion?.id, 999);

    // Now fetch, which reports an empty catalogue (no question available)
    await state.fetchNewQuestion();

    expect(state.currentQuestion, isNull);
    expect(state.noQuestionAvailable, isTrue);
    expect(state.isLoading, isFalse);
    expect(await StorageService.getCachedGameQuestion(), isNull);
  });

  test('submitAnswer with invalid option aborts and sets error message',
      () async {
    final state = GameState(repository: FakeGameRepository());
    await state.fetchNewQuestion(); // Sets currentQuestion to 101

    final loc = await AppLocalizations.delegate.load(
      Locale(await LanguageHelper.currentLocaleCode()),
    );

    // Pass an invalid option 'C'
    await state.submitAnswer('C');

    expect(state.message, loc.game_invalidOption);
    expect(state.isLoading, isFalse);
    expect(
        state.currentQuestion?.status, 'pending'); // Did not change to waiting
  });

  test(
      'setLocale defers the read-only question and history refresh until the '
      'Games tab init', () async {
    final languageProvider = LanguageProvider();
    await languageProvider.loadSavedLocale();
    final repo = LocaleRefreshGameRepository();
    final state =
        GameState(repository: repo, languageProvider: languageProvider);
    addTearDown(state.dispose);

    await StorageService.saveUserId(42);
    await StorageService.savePartner(77, 'Claretta');
    await StorageService.savePartnershipId(9001);

    // Cache an active question in the old language.
    await StorageService.saveGameQuestion(GameNewQuestionResponse(
        id: 101,
        question: 'Chi dei due organizza meglio i test?',
        optionA: 'Fede',
        optionB: 'Claretta',
        userIdA: 42,
        userIdB: 77,
        status: 'pending'));

    await state.init();
    expect(state.currentQuestion?.id, 101);
    expect(repo.activeQuestionFetches, 0);
    expect(repo.historyFetches, 0);

    // A language change only marks the refresh pending: no background calls.
    await languageProvider.setLocale(const Locale('en'));
    expect(repo.activeQuestionFetches, 0);
    expect(repo.historyFetches, 0);
    expect(repo.inserts, 0);

    // The next Games tab activation refreshes once in the new language.
    await state.init();
    await _settled(repo.historyStarted);
    await _settled(repo.gameQuestionsCheckpointFetched);
    await _settled(repo.gameAnswersCheckpointFetched);

    expect(repo.activeQuestionFetches, 1);
    expect(repo.inserts, 0);
    expect(state.currentQuestion?.id, 101);
    expect(state.currentQuestion?.question, _enQuestion);
    expect(
        (await StorageService.getCachedGameQuestion())?.question, _enQuestion);
    expect(state.history, hasLength(1));
    expect(state.history.single.question, _enQuestion);
    expect(repo.historyFetches, 1);
  });

  test('multiple language changes before opening Games coalesce into one refresh',
      () async {
    final languageProvider = LanguageProvider();
    await languageProvider.loadSavedLocale();
    final repo = LocaleRefreshGameRepository();
    final state =
        GameState(repository: repo, languageProvider: languageProvider);
    addTearDown(state.dispose);
    await StorageService.saveUserId(42);
    await StorageService.savePartner(77, 'Claretta');
    await StorageService.savePartnershipId(9001);

    await state.init();
    expect(repo.activeQuestionFetches, 0);
    expect(repo.historyFetches, 0);

    await languageProvider.setLocale(const Locale('en'));
    await languageProvider.setLocale(const Locale('it'));
    await languageProvider.setLocale(const Locale('en'));
    expect(repo.activeQuestionFetches, 0);
    expect(repo.historyFetches, 0);

    await state.init();
    await _settled(repo.historyStarted);
    await _settled(repo.gameQuestionsCheckpointFetched);
    await _settled(repo.gameAnswersCheckpointFetched);

    expect(repo.activeQuestionFetches, 1);
    expect(repo.historyFetches, 1);
    expect(state.currentQuestion?.question, _enQuestion);
  });

  test(
      'init() restores a partner-created active question from the server '
      '(B1, clean cache)', () async {
    await StorageService.saveUserId(42);
    await StorageService.savePartner(77, 'Claretta');
    await StorageService.savePartnershipId(9001);

    final repo = ColdStartGameRepository();
    final state = GameState(repository: repo);

    // init() fans the network fetch out async (loadWithChangeDetection). The
    // repository's game_questions checkpoint probe fires only after the
    // active-question cache write, so it gates every assertion below.
    await state.init();
    await _settled(repo.gameQuestionsCheckpointFetched);

    final cached = await StorageService.getCachedGameQuestion();

    // Read-only: the server question is fetched, never re-created.
    expect(repo.activeQuestionFetches, 1);
    expect(repo.inserts, 0);
    expect(state.currentQuestion?.id, 101);
    expect(state.currentQuestion?.question, _coldQuestion);
    expect(state.noQuestionAvailable, isFalse);
    expect(cached, isNotNull);
    expect(await CacheService.getCheckpoint(CacheService.kGameQuestions),
        isNotNull);
  });

  test(
      'init() drops a stale cached question when the server has none active '
      '(B1)', () async {
    await StorageService.saveGameQuestion(GameNewQuestionResponse(
      id: 999,
      question: 'Old',
      optionA: 'A',
      optionB: 'B',
      userIdA: 1,
      userIdB: 2,
      status: 'pending',
    ));
    await StorageService.saveUserId(42);
    await StorageService.savePartner(77, 'Claretta');
    await StorageService.savePartnershipId(9001);

    final repo = ColdStartGameRepository(
        active: const Success<GameNewQuestionResponse?>(null));
    final state = GameState(repository: repo);

    await state.init();
    await _settled(repo.gameQuestionsCheckpointFetched);

    expect(repo.inserts, 0);
    expect(repo.activeQuestionFetches, 1);
    expect(state.currentQuestion, isNull);
    expect(state.noQuestionAvailable, isTrue);
    expect(await StorageService.getCachedGameQuestion(), isNull);
  });

  test(
      'handleQuestionInsert ignores the echo of our own insert (same id) and '
      'still refetches a partner-created one (new id)', () async {
    final repo = CountingGameRepository();
    final state = GameState(repository: repo);

    await state.fetchNewQuestion();
    expect(state.currentQuestion?.id, 101);
    expect(repo.newQuestionFetches, 1);

    // Our own insert echoes back over Realtime with the same id: no second
    // active-question round trip and no second repaint.
    await state.handleQuestionInsert({'id': 101, 'partnership_id': 9001});
    expect(repo.newQuestionFetches, 1);
    expect(state.currentQuestion?.id, 101);

    // A partner-created question carries a new id: it must still be fetched.
    await state.handleQuestionInsert({'id': 202, 'partnership_id': 9001});
    expect(repo.newQuestionFetches, 2);
  });
}

const _enQuestion = 'Which one plans dates better?';

const _coldQuestion = 'Chi dei due organizza meglio i test?';

/// Waits for a repository operation to report completion, then drains the
/// state's continuation microtasks (its cache write is already awaited by the
/// time the completion signal fires). No fixed wall-clock delays.
Future<void> _settled(Completer<void> signal) async {
  await signal.future.timeout(const Duration(seconds: 5));
  await pumpEventQueue();
}

class ColdStartGameRepository extends GameRepository {
  ColdStartGameRepository({
    ResultWrapper<GameNewQuestionResponse?>? active,
  }) : activeResult =
            active ?? Success<GameNewQuestionResponse?>(_coldActiveQuestion);

  final ResultWrapper<GameNewQuestionResponse?> activeResult;

  int activeQuestionFetches = 0;
  int inserts = 0;

  final Completer<void> gameQuestionsCheckpointFetched = Completer<void>();

  static final _coldActiveQuestion = GameNewQuestionResponse(
    id: 101,
    question: _coldQuestion,
    optionA: 'Fede',
    optionB: 'Claretta',
    userIdA: 42,
    userIdB: 77,
    status: 'pending',
  );

  @override
  Future<bool> hasNewGameActivity(
      int uid, int partnerId, int? partnershipId) async {
    return true;
  }

  @override
  Future<ResultWrapper<GameNewQuestionResponse?>> fetchActiveQuestion() async {
    activeQuestionFetches++;
    return activeResult;
  }

  @override
  Future<ResultWrapper<GameNewQuestionResponse?>> fetchNewGameQuestion() async {
    inserts++;
    return const Success<GameNewQuestionResponse?>(null);
  }

  @override
  Future<ResultWrapper<List<GameHistoryItem>>> fetchGameHistory(
      {int limit = GameRepository.historyPageSize, int offset = 0}) async {
    return const Success<List<GameHistoryItem>>([]);
  }

  @override
  Future<ResultWrapper<DateTime?>> fetchReminderCooldown() async =>
      const Success<DateTime?>(null);

  @override
  Future<String?> fetchMaxTimestamp({
    required String table,
    required String field,
    String? filterColumn,
    List<Object> filterValues = const [],
  }) async {
    if (table == 'game_questions' &&
        !gameQuestionsCheckpointFetched.isCompleted) {
      gameQuestionsCheckpointFetched.complete();
    }
    return '2026-10-08T00:00:00.000Z';
  }
}

class LocaleRefreshGameRepository extends GameRepository {
  int activeQuestionFetches = 0;
  int inserts = 0;
  int historyFetches = 0;

  final Completer<void> historyStarted = Completer<void>();
  final Completer<void> gameQuestionsCheckpointFetched = Completer<void>();
  final Completer<void> gameAnswersCheckpointFetched = Completer<void>();

  @override
  Future<bool> hasNewGameActivity(
          int uid, int partnerId, int? partnershipId) async =>
      false;

  @override
  Future<Map<String, dynamic>?> getActivePartnership() async {
    return {
      'partnership_id': 9001,
      'partner_id': 77,
      'partner_display_name': 'Claretta',
    };
  }

  @override
  Future<ResultWrapper<GameNewQuestionResponse?>> fetchActiveQuestion() async {
    activeQuestionFetches++;
    return Success<GameNewQuestionResponse?>(
      GameNewQuestionResponse(
        id: 101,
        question: _enQuestion,
        optionA: 'Fede',
        optionB: 'Claretta',
        userIdA: 42,
        userIdB: 77,
        status: 'pending',
      ),
    );
  }

  @override
  Future<ResultWrapper<GameNewQuestionResponse?>> fetchNewGameQuestion() async {
    inserts++;
    return Success<GameNewQuestionResponse?>(
      GameNewQuestionResponse(
        id: 101,
        question: _enQuestion,
        optionA: 'Fede',
        optionB: 'Claretta',
        userIdA: 42,
        userIdB: 77,
        status: 'pending',
      ),
    );
  }

  @override
  Future<ResultWrapper<List<GameHistoryItem>>> fetchGameHistory(
      {int limit = GameRepository.historyPageSize, int offset = 0}) async {
    historyFetches++;
    if (!historyStarted.isCompleted) historyStarted.complete();
    // The server serves question texts in the CURRENT app locale, so switch
    // between the two variants to reproduce the stale-history-not-refetched
    // bug (B2): before setLocale the history is Italian.
    final locale = await LanguageHelper.currentLocaleCode();
    return Success<List<GameHistoryItem>>([
      GameHistoryItem(
        questionId: 101,
        question: locale == 'en' ? _enQuestion : _coldQuestion,
        userOption: 1,
        partnerOption: 2,
        createdAt: '2026-01-01T00:00:00Z',
      ),
    ]);
  }

  @override
  Future<ResultWrapper<DateTime?>> fetchReminderCooldown() async =>
      const Success<DateTime?>(null);

  @override
  Future<String?> fetchMaxTimestamp({
    required String table,
    required String field,
    String? filterColumn,
    List<Object> filterValues = const [],
  }) async {
    if (table == 'game_questions' &&
        !gameQuestionsCheckpointFetched.isCompleted) {
      gameQuestionsCheckpointFetched.complete();
    }
    if (table == 'game_answers' && !gameAnswersCheckpointFetched.isCompleted) {
      gameAnswersCheckpointFetched.complete();
    }
    return DateTime.now().toUtc().toIso8601String();
  }
}

class ConfigurableFakeGameRepository extends GameRepository {
  final ResultWrapper<GameNewQuestionResponse?>? fetchResult;

  ConfigurableFakeGameRepository({this.fetchResult});

  @override
  Future<ResultWrapper<GameNewQuestionResponse?>> fetchNewGameQuestion() async {
    return fetchResult ?? const NetworkError<GameNewQuestionResponse?>();
  }

  @override
  Future<ResultWrapper<List<GameHistoryItem>>> fetchGameHistory(
      {int limit = GameRepository.historyPageSize, int offset = 0}) async {
    return const Success<List<GameHistoryItem>>([]);
  }
}

class PartnerAnsweredGameRepository extends FakeGameRepository {
  @override
  Future<ResultWrapper<GameNewQuestionResponse>> fetchNewGameQuestion() async {
    return Success(
      GameNewQuestionResponse(
        id: 202,
        question: 'Chi dei due arriva sempre in ritardo?',
        optionA: 'Fede',
        optionB: 'Claretta',
        userIdA: 42,
        userIdB: 77,
        status: 'waiting',
        partnerAnswered: true,
      ),
    );
  }
}

class AvailabilityGameRepository extends GameRepository {
  AvailabilityGameRepository({
    this.active = const Success<GameNewQuestionResponse?>(null),
    this.newQuestion = const Success<GameNewQuestionResponse?>(null),
    this.availability = const Success(GameQuestionAvailability.available),
  });

  ResultWrapper<GameNewQuestionResponse?> active;
  ResultWrapper<GameNewQuestionResponse?> newQuestion;
  ResultWrapper<GameQuestionAvailability> availability;

  int availabilityChecks = 0;

  final Completer<void> activeQuestionFetched = Completer<void>();
  final Completer<void> historyFetched = Completer<void>();
  final Completer<void> availabilityChecked = Completer<void>();

  @override
  Future<bool> hasNewGameActivity(
          int uid, int partnerId, int? partnershipId) async =>
      true;

  @override
  Future<Map<String, dynamic>?> getActivePartnership() async => {
        'partnership_id': 9001,
        'partner_id': 77,
        'partner_display_name': 'Claretta',
      };

  @override
  Future<ResultWrapper<GameNewQuestionResponse?>> fetchActiveQuestion() async {
    if (!activeQuestionFetched.isCompleted) activeQuestionFetched.complete();
    return active;
  }

  @override
  Future<ResultWrapper<GameNewQuestionResponse?>>
      fetchNewGameQuestion() async => newQuestion;

  @override
  Future<ResultWrapper<GameQuestionAvailability>>
      checkQuestionAvailability() async {
    availabilityChecks++;
    if (!availabilityChecked.isCompleted) availabilityChecked.complete();
    return availability;
  }

  @override
  Future<ResultWrapper<List<GameHistoryItem>>> fetchGameHistory(
      {int limit = GameRepository.historyPageSize, int offset = 0}) async {
    if (!historyFetched.isCompleted) historyFetched.complete();
    return const Success<List<GameHistoryItem>>([]);
  }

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

class CountingGameRepository extends GameRepository {
  int newQuestionFetches = 0;

  @override
  Future<ResultWrapper<GameNewQuestionResponse?>> fetchNewGameQuestion() async {
    newQuestionFetches++;
    return Success<GameNewQuestionResponse?>(
      GameNewQuestionResponse(
        id: 101,
        question: 'Chi dei due organizza meglio i test?',
        optionA: 'Fede',
        optionB: 'Claretta',
        userIdA: 42,
        userIdB: 77,
        status: 'pending',
      ),
    );
  }

  @override
  Future<ResultWrapper<List<GameHistoryItem>>> fetchGameHistory(
      {int limit = GameRepository.historyPageSize, int offset = 0}) async {
    return const Success<List<GameHistoryItem>>([]);
  }
}
