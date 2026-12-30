import 'dart:async';
import 'package:flutter/widgets.dart';

import 'package:justus/all_imports.dart';

class GameState extends BaseState with WidgetsBindingObserver {
  GameState(
      {GameRepository? repository,
      LanguageProvider? languageProvider,
      DateTime Function()? now})
      : _repo = repository ?? GameRepository(),
        _now = now ?? DateTime.now {
    _locale = GameLocaleRefresh(languageProvider);
    _cache = GameCacheLoader(repo: _repo);
    _checkpoints = GameCheckpointWriter(
      repo: _repo,
      currentToken: () => _checkpointToken,
    );
    _availability = GameAvailabilityChecker(repo: _repo);
    _history = GameHistoryController(
      repo: _repo,
      beginToken: _beginCheckpointToken,
      onChanged: notifyListeners,
      updateCheckpoint: _checkpoints.saveGameAnswersCheckpoint,
    );
    _reminders = GameReminderCooldown(
      repo: _repo,
      now: _now,
      onChanged: notifyListeners,
      onUserResolved: (uid) => _currentUserId = uid,
    );
    WidgetsBinding.instance.addObserver(this);
  }

  final GameRepository _repo;
  final DateTime Function() _now;

  late final GameLocaleRefresh _locale;
  late final GameCacheLoader _cache;
  late final GameCheckpointWriter _checkpoints;
  late final GameAvailabilityChecker _availability;
  late final GameHistoryController _history;
  late final GameReminderCooldown _reminders;

  @override
  void dispose() {
    _reminders.dispose();
    _locale.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _reminders.onLifecycleState(state);
  }

  GameNewQuestionResponse? _currentQuestion;
  bool _isFetchingQuestion = false;
  bool _noQuestionAvailable = true;
  bool _allQuestionsCompleted = false;
  int? _currentUserId;

  int _checkpointToken = 0;
  final RequestGuard _questionRequests = RequestGuard();

  int _beginCheckpointToken() => ++_checkpointToken;

  GameNewQuestionResponse? get currentQuestion => _currentQuestion;
  List<GameHistoryItem> get history => _history.items;
  bool get hasMoreHistory => _history.hasMore;
  bool get isFetchingQuestion => _isFetchingQuestion;
  bool get noQuestionAvailable => _noQuestionAvailable;
  bool get allQuestionsCompleted => _allQuestionsCompleted;

  /// The server-provided end of the current reminder cooldown, or null when
  /// no cooldown is active. Authoritative: replaced by 202/429 responses and
  /// by the GET synchronization, never calculated from a fixed local duration.
  DateTime? get reminderAvailableAt => _reminders.availableAt;

  /// Remaining cooldown, recomputed from the absolute server expiration so a
  /// suspended app resumes with the correct value. Null when inactive/expired.
  Duration? get reminderRemaining => _reminders.remaining;

  /// True only while the user is waiting for the partner's answer and no
  /// sender-wide reminder cooldown is active.
  bool get canRemindPartner {
    final question = _currentQuestion;

    return question != null &&
        question.hasAnswered &&
        !question.partnerAnswered &&
        !_reminders.isSending &&
        !_reminders.isCoolingDown;
  }

  Future<void> init() async {
    final epoch = CacheService.checkpointEpoch;
    final localeRefresh = _locale.consumePending();
    final uid = await StorageService.getUserId();
    _reminders.syncUser(uid);
    _currentUserId = uid;
    await _reminders.restore(uid);
    unawaited(_reminders.sync());
    await loadWithChangeDetection(
      loadFromCache: _loadFromCache,
      hasChanges: () async => localeRefresh || await _cache.hasChanges(),
      fetchFromNetwork: () => _fetchAllInBackground(epoch: epoch),
      requestKey: 'init',
    );
  }

  Future<void> _loadFromCache() async {
    _currentUserId ??= await StorageService.getUserId();
    final cached = await _cache.loadQuestion(_currentUserId);
    if (cached != null) {
      _currentQuestion = cached;
      _noQuestionAvailable = false;
      _allQuestionsCompleted = false;
    } else {
      // The language change clears the question cache (G3): make sure the
      // in-memory question in the old language does not survive an empty
      // cache, otherwise the screen mixes locales.
      _currentQuestion = null;
    }
    await _history.restoreCached();
    notifyListeners();
  }

  Future<void> _fetchAllInBackground({required int epoch}) async {
    final token = _beginCheckpointToken();
    await Future.wait([
      fetchHistory(epoch: epoch, token: token),
      _fetchActiveQuestion(epoch: epoch, token: token),
    ]);
    if (_currentQuestion == null && token == _checkpointToken) {
      await _checkQuestionAvailability();
    }
  }

  /// Read-only fetch of the server's active question.
  ///
  /// Runs inside the background sync because a partner-created question is
  /// invisible from a warm cache while no `game_answers` activity exists yet;
  /// Realtime only delivers live events and never replays a question that was
  /// created while this device was offline. Never inserts and never notifies
  /// the partner.
  Future<void> _fetchActiveQuestion({required int epoch, int? token}) async {
    final requestToken = _questionRequests.begin();
    final result = await _repo.fetchActiveQuestion();
    if (!_questionRequests.isCurrent(requestToken)) return;

    await result.handleAsync(
      onSuccess: (value) async {
        if (!_questionRequests.isCurrent(requestToken)) return;
        if (value != null) {
          _currentQuestion = value;
          _noQuestionAvailable = false;
          _allQuestionsCompleted = false;
          await StorageService.saveGameQuestion(value);
        } else {
          _currentQuestion = null;
          _noQuestionAvailable = true;
          await StorageService.clearCachedGameQuestion();
        }
        if (!_questionRequests.isCurrent(requestToken)) return;
        await _checkpoints.saveQuestionCheckpoint(epoch: epoch, token: token);
        if (!_questionRequests.isCurrent(requestToken)) return;
        notifyListeners();
      },
    );
  }

  /// Refines the empty state by asking the server whether an unused question
  /// remains, whether the whole catalogue was played, or whether it is empty.
  /// A failed request leaves the current state untouched.
  Future<void> _checkQuestionAvailability() async {
    final availability = await _availability.check(
      hasActiveQuestion: () => _currentQuestion != null,
    );
    if (availability == null) return;
    _allQuestionsCompleted =
        availability == GameQuestionAvailability.allCompleted;
    _noQuestionAvailable =
        availability == GameQuestionAvailability.emptyCatalogue;
    notifyListeners();
  }

  Future<void> fetchNewQuestion({bool showLoading = true}) async {
    if (_isFetchingQuestion) return;
    _isFetchingQuestion = true;
    final requestToken = _questionRequests.begin();
    _availability.invalidate();
    if (showLoading) {
      setLoading(true);
    }
    notifyListeners();

    final result = await _repo.fetchNewGameQuestion();
    final isCurrent = _questionRequests.isCurrent(requestToken);

    var noQuestionAvailable = false;

    if (isCurrent) {
      await result.handleAsync(
        onSuccess: (value) async {
          if (!_questionRequests.isCurrent(requestToken)) return;
          if (value == null) {
            noQuestionAvailable = true;
            return;
          }
          _noQuestionAvailable = false;
          _allQuestionsCompleted = false;
          // Don't save if question text is empty
          if (value.question.isNotEmpty) {
            _currentQuestion = value;
            await StorageService.saveGameQuestion(value);
          } else {
            noQuestionAvailable = true;
            _currentQuestion = null;
            await StorageService.clearCachedGameQuestion();
          }
        },
      );
    }

    // A terminal "there is no question" answer must clear the PERSISTED
    // question too. Nulling only `_currentQuestion` left the stale row in the
    // cache, so the next cold start resurrected a question the server had
    // already retired (every other terminal path here clears the cache).
    if (noQuestionAvailable && _questionRequests.isCurrent(requestToken)) {
      _currentQuestion = null;
      _noQuestionAvailable = true;
      await StorageService.clearCachedGameQuestion();
    }

    if (showLoading) {
      setLoading(false);
    }
    _isFetchingQuestion = false;
    notifyListeners();

    if (noQuestionAvailable && _questionRequests.isCurrent(requestToken)) {
      await _checkQuestionAvailability();
    }
  }

  Future<void> submitAnswer(String votedFor) async {
    final epoch = CacheService.checkpointEpoch;
    final token = _beginCheckpointToken();
    if (_currentQuestion == null) return;

    setLoading(true);
    final option = switch (votedFor) {
      'A' => _currentQuestion!.userIdA,
      'B' => _currentQuestion!.userIdB,
      _ => null,
    };
    if (option == null) {
      setMessage(LanguageHelper.appLoc.game_invalidOption);
      setLoading(false);
      notifyListeners();

      return;
    }

    _invalidateGameFetches();
    final result = await _repo.submitAnswer(_currentQuestion!.id, option);

    await result.handleAsync(
      onSuccess: (value) async {
        _invalidateGameFetches();
        final wasPending = !_currentQuestion!.partnerAnswered;
        setMessage(LanguageHelper.appLoc.game_answerSent);
        _currentQuestion = _currentQuestion!.copyWith(
          status: 'waiting',
          hasAnswered: true,
        );
        await StorageService.saveGameQuestion(_currentQuestion!);

        await _history.applyAnswer(
          gameId: _currentQuestion!.id,
          userOption: option,
          questionText: _currentQuestion!.question,
        );

        if (!wasPending) {
          _currentQuestion = null;
          await StorageService.clearCachedGameQuestion();
        }
        await _checkpoints.saveGameAnswersCheckpoint(
            epoch: epoch, token: token);
      },
    );

    setLoading(false);
    notifyListeners();
  }

  Future<void> remindPartner() => _reminders.send(
        canSend: () => canRemindPartner,
        onMessage: setMessage,
      );

  Future<void> fetchHistory(
      {required int epoch, int? token, void Function()? onSuccess}) {
    return _history.fetch(epoch: epoch, token: token, onSuccess: onSuccess);
  }

  Future<void> loadMoreHistory() => _history.loadMore();

  Future<void> refreshFromRealtime() async {
    await _fetchAllInBackground(epoch: CacheService.checkpointEpoch);
  }

  Future<void> handleAnswerDelete(Map<String, dynamic> oldRecord) async {
    final gameId = rowInt(oldRecord, 'game_id');
    final userId = rowInt(oldRecord, 'user_id');

    if (gameId == null || userId == null) return;

    _invalidateGameFetches();
    _currentUserId ??= await StorageService.getUserId();

    if (_currentUserId != null &&
        _currentQuestion != null &&
        _currentQuestion!.id == gameId) {
      if (userId == _currentUserId) {
        _currentQuestion = _currentQuestion!.copyWith(hasAnswered: false);
      } else {
        _currentQuestion = _currentQuestion!.copyWith(partnerAnswered: false);
      }
      await StorageService.saveGameQuestion(_currentQuestion!);
    }

    if (_currentUserId != null) {
      await _history.applyAnswer(
        gameId: gameId,
        deleteUserOption: userId == _currentUserId,
        deletePartnerOption: userId != _currentUserId,
        updateExistingOnly: true,
        questionText: _currentQuestion?.question,
      );
    }
    notifyListeners();
  }

  Future<void> handleQuestionInsert(Map<String, dynamic> newRecord) async {
    final id = rowInt(newRecord, 'id');
    // The client's own insert echoes back over Realtime; that question is
    // already `_currentQuestion`, so refetching would issue a duplicate
    // active-question round trip and repaint the same question (UI flicker).
    if (id != null && _currentQuestion?.id == id) return;

    await fetchNewQuestion(showLoading: false);
  }

  Future<void> handleQuestionDelete(Map<String, dynamic> oldRecord) async {
    final id = rowInt(oldRecord, 'id');
    if (id == null) return;

    _invalidateGameFetches();
    if (_currentQuestion != null && _currentQuestion!.id == id) {
      _currentQuestion = null;
      await StorageService.clearCachedGameQuestion();
    }

    await _history.removeQuestion(id);
    notifyListeners();
  }

  Future<void> handleQuestionUpdate(Map<String, dynamic> newRecord) async {
    final id = rowInt(newRecord, 'id');
    if (id == null || _currentQuestion == null || _currentQuestion!.id != id) {
      return;
    }

    final status = newRecord['status'] as String?;
    if (status == null) return;

    _questionRequests.invalidate();
    _currentQuestion = _currentQuestion!.copyWith(
      status: status,
    );

    await StorageService.saveGameQuestion(_currentQuestion!);
    notifyListeners();

    if (status == 'both_answered') {
      _currentQuestion = null;
      await StorageService.clearCachedGameQuestion();
      notifyListeners();
    }
  }

  Future<void> handleAnswerInsert(Map<String, dynamic> newRecord) async {
    final epoch = CacheService.checkpointEpoch;
    final token = _beginCheckpointToken();
    final gameId = rowInt(newRecord, 'game_id');
    final userId = rowInt(newRecord, 'user_id');
    final selectedOption = rowInt(newRecord, 'selected_option');

    if (gameId == null || userId == null || selectedOption == null) return;

    _currentUserId ??= await StorageService.getUserId();

    final isOwnInsert = _currentUserId != null &&
        userId == _currentUserId &&
        _currentQuestion != null &&
        _currentQuestion!.id == gameId;
    if (isOwnInsert) return;

    _invalidateGameFetches();
    if (_currentQuestion != null && _currentQuestion!.id == gameId) {
      _currentQuestion = _currentQuestion!.copyWith(partnerAnswered: true);
      await StorageService.saveGameQuestion(_currentQuestion!);
      notifyListeners();
    }

    final isUser = _currentUserId != null && userId == _currentUserId;
    final isPartner = _currentUserId != null && userId != _currentUserId;

    final exists = _history.contains(gameId);

    if (exists || (_currentQuestion != null && _currentQuestion!.id == gameId)) {
      await _history.applyAnswer(
        gameId: gameId,
        userOption: isUser ? selectedOption : null,
        partnerOption: isPartner ? selectedOption : null,
        questionText: _currentQuestion?.question,
      );
    } else {
      await fetchHistory(epoch: epoch, token: token);
    }

    await _checkpoints.saveGameAnswersCheckpoint(epoch: epoch, token: token);
  }

  Future<void> handleAnswerUpdate(Map<String, dynamic> newRecord) async {
    final gameId = rowInt(newRecord, 'game_id');

    if (gameId == null) return;

    _currentUserId ??= await StorageService.getUserId();

    if (_currentUserId == null ||
        (_currentQuestion?.id != gameId && !_history.contains(gameId))) {
      return;
    }

    final result = await _repo.fetchAnswerStatus(gameId);
    result.handle(
      onSuccess: (value) async {
        _invalidateGameFetches();
        if (_currentQuestion != null && _currentQuestion!.id == gameId) {
          _currentQuestion = _currentQuestion!.copyWith(
            hasAnswered: value.hasAnswered,
            partnerAnswered: value.partnerAnswered,
          );
          await StorageService.saveGameQuestion(_currentQuestion!);
        }

        await _history.applyAnswer(
          gameId: gameId,
          userOption: value.userOption,
          partnerOption: value.partnerOption,
          questionText: _currentQuestion?.question,
        );
        notifyListeners();
      },
    );
  }

  void _invalidateGameFetches() {
    _questionRequests.invalidate();
    _history.invalidateRequests();
    _availability.invalidate();
  }

  void clear() {
    _invalidateGameFetches();
    _checkpointToken++;
    _currentQuestion = null;
    _history.clear();
    _currentUserId = null;
    _isFetchingQuestion = false;
    _noQuestionAvailable = true;
    _allQuestionsCompleted = false;
    _reminders.clear();
    _locale.resetPending();
    notifyListeners();
  }
}
