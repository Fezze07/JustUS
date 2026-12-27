import 'dart:async';
import 'package:flutter/widgets.dart';

import 'package:justus/all_imports.dart';

class GameState extends BaseState with CheckpointMixin, WidgetsBindingObserver {
  GameState(
      {GameRepository? repository,
      LanguageProvider? languageProvider,
      DateTime Function()? now})
      : _repo = repository ?? GameRepository(),
        _languageProvider = languageProvider,
        _now = now ?? DateTime.now,
        _handledLanguageCode = languageProvider?.locale.languageCode {
    _languageProvider?.addListener(_onLanguageChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  final GameRepository _repo;
  final LanguageProvider? _languageProvider;
  final DateTime Function() _now;
  String? _handledLanguageCode;
  bool _localeRefreshPending = false;

  @override
  void dispose() {
    _reminderCountdownTimer?.cancel();
    _languageProvider?.removeListener(_onLanguageChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _suspended = true;
      case AppLifecycleState.resumed:
        if (!_suspended) break;
        _suspended = false;
        unawaited(_syncReminderCooldown(force: true));
      case AppLifecycleState.inactive:
        break;
    }
  }

  void _onLanguageChanged() {
    final code = _languageProvider?.locale.languageCode;
    if (code == null || code == _handledLanguageCode) return;
    _handledLanguageCode = code;
    _localeRefreshPending = true;
  }

  GameNewQuestionResponse? _currentQuestion;
  List<GameHistoryItem> _history = [];
  int _historyOffset = 0;
  bool _hasMoreHistory = false;
  bool _isLoadingMoreHistory = false;
  bool _isFetchingQuestion = false;
  bool _noQuestionAvailable = true;
  bool _allQuestionsCompleted = false;
  int? _currentUserId;
  DateTime? _reminderAvailableAt;
  int? _reminderCooldownUserId;
  bool _reminderCooldownCached = false;
  Future<void>? _reminderCooldownSync;
  Timer? _reminderCountdownTimer;
  bool _isSendingReminder = false;
  bool _suspended = false;

  int _checkpointToken = 0;
  final RequestGuard _historyRequests = RequestGuard();
  final RequestGuard _questionRequests = RequestGuard();
  final RequestGuard _availabilityRequests = RequestGuard();

  int _beginCheckpointToken() => ++_checkpointToken;

  GameNewQuestionResponse? get currentQuestion => _currentQuestion;
  List<GameHistoryItem> get history => _history;
  bool get hasMoreHistory => _hasMoreHistory;
  bool get isFetchingQuestion => _isFetchingQuestion;
  bool get noQuestionAvailable => _noQuestionAvailable;
  bool get allQuestionsCompleted => _allQuestionsCompleted;

  /// The server-provided end of the current reminder cooldown, or null when
  /// no cooldown is active. Authoritative: replaced by 202/429 responses and
  /// by the GET synchronization, never calculated from a fixed local duration.
  DateTime? get reminderAvailableAt => _reminderAvailableAt;

  /// Remaining cooldown, recomputed from the absolute server expiration so a
  /// suspended app resumes with the correct value. Null when inactive/expired.
  Duration? get reminderRemaining {
    final availableAt = _reminderAvailableAt;
    if (availableAt == null) return null;
    final left = availableAt.difference(_now());
    return left > Duration.zero ? left : null;
  }

  bool get _isReminderCoolingDown {
    final availableAt = _reminderAvailableAt;
    return availableAt != null && availableAt.isAfter(_now());
  }

  /// True only while the user is waiting for the partner's answer and no
  /// sender-wide reminder cooldown is active.
  bool get canRemindPartner {
    final question = _currentQuestion;

    return question != null &&
        question.hasAnswered &&
        !question.partnerAnswered &&
        !_isSendingReminder &&
        !_isReminderCoolingDown;
  }

  Future<void> init() async {
    final epoch = CacheService.checkpointEpoch;
    final localeRefresh = _localeRefreshPending;
    _localeRefreshPending = false;
    final uid = await StorageService.getUserId();
    _syncReminderCacheUser(uid);
    _currentUserId = uid;
    await _loadReminderCooldown();
    unawaited(_syncReminderCooldown());
    await loadWithChangeDetection(
      loadFromCache: _loadFromCache,
      hasChanges: () async => localeRefresh || await _hasGameChanges(),
      fetchFromNetwork: () => _fetchAllInBackground(epoch: epoch),
      requestKey: 'init',
    );
  }

  Future<void> _loadFromCache() async {
    _currentUserId ??= await StorageService.getUserId();
    final cached = await StorageService.getCachedGameQuestion();
    if (cached != null) {
      _currentQuestion = await _resolveCachedNames(cached);
      _noQuestionAvailable = false;
      _allQuestionsCompleted = false;
    } else {
      // The language change clears the question cache (G3): make sure the
      // in-memory question in the old language does not survive an empty
      // cache, otherwise the screen mixes locales.
      _currentQuestion = null;
    }
    // The cache may hold more than the first page; a cold start shows one page
    // and pages older entries back on demand, mirroring the Mood timeline.
    final cachedHistory = await StorageService.getGameHistory();
    _history = cachedHistory.take(GameRepository.historyPageSize).toList();
    _historyOffset = _history.length;
    _hasMoreHistory = cachedHistory.length >= GameRepository.historyPageSize;
    notifyListeners();
  }

  Future<GameNewQuestionResponse> _resolveCachedNames(
      GameNewQuestionResponse q) async {
    final uid = _currentUserId;
    if (uid == null) return q;

    final locale = await LanguageHelper.currentLocaleCode();
    final myName = await StorageService.getUsername();
    final partnershipData = await _repo.getActivePartnership();
    final loc = await AppLocalizations.delegate.load(Locale(locale));
    final partnerName = partnershipData?['partner_display_name'] as String?;

    String name(int userId) => resolvePlayerName(
          userId: userId,
          currentUserId: uid,
          myName: myName,
          partnerName: partnerName,
          youFallback: loc.common_youTitle,
          partnerFallback: loc.common_partner,
        );

    return q.copyWith(
      optionA: optionLabelFor(q.userIdA, loc.game_optionA, name),
      optionB: optionLabelFor(q.userIdB, loc.game_optionB, name),
    );
  }

  Future<bool> _hasGameChanges() async {
    final uid = await StorageService.getUserId();
    final partnerId = await StorageService.getPartnerId();
    if (uid == null) return false;
    if (partnerId == null) return true;

    final partnershipId = await StorageService.getPartnershipId();
    return _repo.hasNewGameActivity(uid, partnerId, partnershipId);
  }

  /// Loads the persisted cooldown at startup, dropping (and erasing) an
  /// already-expired value.
  Future<void> _loadReminderCooldown() async {
    final uid = _currentUserId;
    if (uid == null) {
      _reminderAvailableAt = null;
      _restartReminderCountdown();
      return;
    }

    final cached = await StorageService.getReminderAvailableAt(uid);
    final active = cached != null && cached.isAfter(_now());
    _reminderAvailableAt = active ? cached : null;
    _restartReminderCountdown();
    if (cached != null && !active) {
      await StorageService.saveReminderAvailableAt(uid, null);
    }
  }

  /// Drops the in-memory cooldown cache when the authenticated user changes.
  void _syncReminderCacheUser(int? uid) {
    if (uid == _reminderCooldownUserId) return;
    _reminderCooldownUserId = uid;
    _reminderCooldownCached = false;
    _reminderCooldownSync = null;
    _reminderAvailableAt = null;
    _reminderCountdownTimer?.cancel();
    _reminderCountdownTimer = null;
  }

  Future<int?> _resolveReminderCacheUser() async {
    final uid = await StorageService.getUserId();
    _syncReminderCacheUser(uid);
    if (uid != null) _currentUserId = uid;
    return uid;
  }

  /// Replaces the local cooldown with the server's authoritative value.
  /// Normal initialization fetches once per user; foreground resume forces a
  /// refresh so changes made on another device are picked up.
  Future<void> _syncReminderCooldown({bool force = false}) async {
    final uid = await _resolveReminderCacheUser();
    if (uid == null) return;
    if (!force && _reminderCooldownCached) return;

    final inFlight = _reminderCooldownSync;
    if (inFlight != null) return inFlight;

    final future = _fetchReminderCooldown(uid);
    _reminderCooldownSync = future;
    try {
      await future;
    } finally {
      if (identical(_reminderCooldownSync, future)) {
        _reminderCooldownSync = null;
      }
    }
  }

  Future<void> _fetchReminderCooldown(int uid) async {
    final result = await _repo.fetchReminderCooldown();
    if (_reminderCooldownUserId != uid) return;
    if (result case Success<DateTime?>(:final value)) {
      await _setReminderAvailableAt(value, markSynced: true, expectedUid: uid);
    }
  }

  /// Applies [availableAt] to the UI and the per-user cache. A missing or
  /// past value clears both, so an expired cooldown never survives a restart.
  Future<void> _setReminderAvailableAt(DateTime? availableAt,
      {bool markSynced = false, int? expectedUid}) async {
    final uid = await _resolveReminderCacheUser();
    if (expectedUid != null && uid != expectedUid) return;
    final active = availableAt != null && availableAt.isAfter(_now())
        ? availableAt
        : null;
    _reminderAvailableAt = active;
    if (markSynced && uid != null) {
      _reminderCooldownCached = true;
    }
    if (uid != null) {
      await StorageService.saveReminderAvailableAt(uid, active);
    }
    _restartReminderCountdown();
    notifyListeners();
  }

  /// Drives the UI countdown only; the server remains authoritative. Recreated
  /// from the absolute expiration, so suspension never stretches the window.
  void _restartReminderCountdown() {
    _reminderCountdownTimer?.cancel();
    _reminderCountdownTimer = null;
    if (_reminderAvailableAt == null) return;

    _reminderCountdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (reminderRemaining == null) {
        unawaited(_setReminderAvailableAt(null));
      } else {
        notifyListeners();
      }
    });
  }

  DateTime? _cooldownFromErrorDetails(dynamic details) {
    if (details is! AppError) return null;
    final data = details.details;
    if (data is! Map) return null;
    return DateTime.tryParse(data['availableAt']?.toString() ?? '');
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
        await _updateQuestionCheckpoint(epoch: epoch, token: token);
        if (!_questionRequests.isCurrent(requestToken)) return;
        notifyListeners();
      },
    );
  }

  /// Refines the empty state by asking the server whether an unused question
  /// remains, whether the whole catalogue was played, or whether it is empty.
  /// A failed request leaves the current state untouched.
  Future<void> _checkQuestionAvailability() async {
    final token = _availabilityRequests.begin();
    final result = await _repo.checkQuestionAvailability();
    if (!_availabilityRequests.isCurrent(token) || _currentQuestion != null) {
      return;
    }

    switch (result) {
      case Success<GameQuestionAvailability>(:final value):
        switch (value) {
          case GameQuestionAvailability.available:
            _allQuestionsCompleted = false;
            _noQuestionAvailable = false;
          case GameQuestionAvailability.allCompleted:
            _allQuestionsCompleted = true;
            _noQuestionAvailable = false;
          case GameQuestionAvailability.emptyCatalogue:
            _allQuestionsCompleted = false;
            _noQuestionAvailable = true;
        }
        notifyListeners();
      case GenericError<GameQuestionAvailability>() ||
            NetworkError<GameQuestionAvailability>():
        break;
    }
  }

  Future<void> _updateQuestionCheckpoint(
      {required int epoch, int? token}) async {
    final partnershipId = await StorageService.getPartnershipId();
    if (partnershipId == null) return;

    await saveMaxTimestampCheckpoint(
      checkpointKey: CacheService.kGameQuestions,
      timestamps: [
        await _repo.fetchMaxTimestamp(
          table: 'game_questions',
          field: 'created_at',
          filterColumn: 'partnership_id',
          filterValues: [partnershipId],
        ),
      ],
      epoch: epoch,
      writerToken: token,
      currentToken: token == null ? null : _checkpointToken,
    );
  }

  Future<void> _updateGameCheckpoint({required int epoch, int? token}) async {
    final uid = await StorageService.getUserId();
    final partnerId = await StorageService.getPartnerId();
    if (uid == null || partnerId == null) return;

    await saveMaxTimestampCheckpoint(
      checkpointKey: CacheService.kGameAnswers,
      timestamps: [
        await _repo.fetchMaxTimestamp(
          table: 'game_answers',
          field: 'updated_at',
          filterColumn: 'user_id',
          filterValues: [uid, partnerId],
        ),
      ],
      epoch: epoch,
      writerToken: token,
      currentToken: token == null ? null : _checkpointToken,
    );
  }

  Future<void> fetchNewQuestion({bool showLoading = true}) async {
    if (_isFetchingQuestion) return;
    _isFetchingQuestion = true;
    final requestToken = _questionRequests.begin();
    _availabilityRequests.invalidate();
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

  List<GameHistoryItem> _historyWithAnswer({
    required int gameId,
    int? userOption,
    int? partnerOption,
    bool updateExistingOnly = false,
    bool deleteUserOption = false,
    bool deletePartnerOption = false,
    String? questionText,
  }) {
    var found = false;
    final newHistory = <GameHistoryItem>[];

    for (final item in _history) {
      if (item.questionId == gameId) {
        found = true;
        final newUser =
            deleteUserOption ? null : (userOption ?? item.userOption);
        final newPartner =
            deletePartnerOption ? null : (partnerOption ?? item.partnerOption);

        if (newUser == null && newPartner == null) continue;

        newHistory.add(GameHistoryItem(
          questionId: item.questionId,
          question: item.question,
          userOption: newUser,
          partnerOption: newPartner,
          createdAt: item.createdAt,
        ));
      } else {
        newHistory.add(item);
      }
    }

    if (!found &&
        !updateExistingOnly &&
        (userOption != null || partnerOption != null)) {
      newHistory.insert(
        0,
        GameHistoryItem(
          questionId: gameId,
          question: questionText ?? _currentQuestion?.question ?? '',
          userOption: userOption,
          partnerOption: partnerOption,
          createdAt: DateTime.now().toIso8601String(),
        ),
      );
    }

    return newHistory;
  }

  Future<void> submitAnswer(String votedFor) async {
    final epoch = CacheService.checkpointEpoch;
    final token = _beginCheckpointToken();
    if (_currentQuestion == null) return;

    setLoading(true);
    int? option;
    if (votedFor == 'A') {
      option = _currentQuestion!.userIdA;
    } else if (votedFor == 'B') {
      option = _currentQuestion!.userIdB;
    }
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

        _history = _historyWithAnswer(
          gameId: _currentQuestion!.id,
          userOption: option,
          questionText: _currentQuestion!.question,
        );
        _historyOffset = _history.length;
        await StorageService.saveGameHistory(_history);

        if (!wasPending) {
          _currentQuestion = null;
          await StorageService.clearCachedGameQuestion();
        }
        await _updateGameCheckpoint(epoch: epoch, token: token);
      },
    );

    setLoading(false);
    notifyListeners();
  }

  /// Sends a nudge to the partner while their answer is still missing. The
  /// bell stays disabled until the server-provided cooldown expires; the
  /// backend owns the 30-minute window.
  Future<void> remindPartner() async {
    if (!canRemindPartner) return;

    _isSendingReminder = true;
    notifyListeners();

    final result = await _repo.sendAnswerReminder();
    _isSendingReminder = false;

    switch (result) {
      case Success<Map<String, dynamic>>(:final value):
        final availableAt =
            DateTime.tryParse(value['reminderAvailableAt']?.toString() ?? '');
        if (availableAt != null) {
          await _setReminderAvailableAt(availableAt, markSynced: true);
        }
        setMessage(LanguageHelper.appLoc.game_reminderSent);
      case GenericError<Map<String, dynamic>>(:final code, :final details):
        final availableAt =
            code == 429 ? _cooldownFromErrorDetails(details) : null;
        if (availableAt != null) {
          await _setReminderAvailableAt(availableAt, markSynced: true);
        }
        ErrorHandler.handle(result);
      case NetworkError<Map<String, dynamic>>():
        ErrorHandler.handle(AppError.network());
    }
    notifyListeners();
  }

  Future<void> fetchHistory(
      {required int epoch, int? token, void Function()? onSuccess}) async {
    final writeToken = token ?? _beginCheckpointToken();
    final requestToken = _historyRequests.begin();
    final result = await _repo.fetchGameHistory();
    if (!_historyRequests.isCurrent(requestToken)) return;

    await result.handleAsync(
      onSuccess: (value) async {
        if (!_historyRequests.isCurrent(requestToken)) return;
        _history = value;
        _historyOffset = value.length;
        _hasMoreHistory = value.length >= GameRepository.historyPageSize;
        await StorageService.saveGameHistory(value);
        if (!_historyRequests.isCurrent(requestToken)) return;
        await _updateGameCheckpoint(epoch: epoch, token: writeToken);
        if (!_historyRequests.isCurrent(requestToken)) return;
        onSuccess?.call();
      },
    );
    if (!_historyRequests.isCurrent(requestToken)) return;
    notifyListeners();
  }

  /// Loads the next history page. The offset counts games already in memory,
  /// so a locally inserted or deleted entry cannot make the next page skip one.
  Future<void> loadMoreHistory() async {
    if (_isLoadingMoreHistory || !_hasMoreHistory) return;

    _isLoadingMoreHistory = true;
    final requestToken = _historyRequests.begin();

    try {
      final result = await _repo.fetchGameHistory(offset: _historyOffset);
      if (!_historyRequests.isCurrent(requestToken)) return;

      await result.handleAsync(
        onSuccess: (value) async {
          if (!_historyRequests.isCurrent(requestToken)) return;
          final knownIds = _history.map((item) => item.questionId).toSet();
          _history = [
            ..._history,
            ...value.where((item) => !knownIds.contains(item.questionId)),
          ];
          _historyOffset = _history.length;
          _hasMoreHistory = value.length >= GameRepository.historyPageSize;
          notifyListeners();
          await StorageService.saveGameHistory(_history);
        },
      );
    } finally {
      _isLoadingMoreHistory = false;
    }
  }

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
      _history = _historyWithAnswer(
        gameId: gameId,
        deleteUserOption: userId == _currentUserId,
        deletePartnerOption: userId != _currentUserId,
        updateExistingOnly: true,
      );
      _historyOffset = _history.length;
      await StorageService.saveGameHistory(_history);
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

    _history.removeWhere((h) => h.questionId == id);
    _historyOffset = _history.length;
    await StorageService.saveGameHistory(_history);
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

    final exists = _history.any((item) => item.questionId == gameId);

    if (exists) {
      _history = _historyWithAnswer(
        gameId: gameId,
        userOption: isUser ? selectedOption : null,
        partnerOption: isPartner ? selectedOption : null,
      );
      _historyOffset = _history.length;
      await StorageService.saveGameHistory(_history);
    } else {
      if (_currentQuestion != null && _currentQuestion!.id == gameId) {
        _history = _historyWithAnswer(
          gameId: gameId,
          userOption: isUser ? selectedOption : null,
          partnerOption: isPartner ? selectedOption : null,
          questionText: _currentQuestion!.question,
        );
        _historyOffset = _history.length;
        await StorageService.saveGameHistory(_history);
      } else {
        await fetchHistory(epoch: epoch, token: token);
      }
    }

    await _updateGameCheckpoint(epoch: epoch, token: token);
  }

  Future<void> handleAnswerUpdate(Map<String, dynamic> newRecord) async {
    final gameId = rowInt(newRecord, 'game_id');

    if (gameId == null) return;

    _currentUserId ??= await StorageService.getUserId();

    if (_currentUserId == null ||
        (_currentQuestion?.id != gameId &&
            _history.every((h) => h.questionId != gameId))) {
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

        _history = _historyWithAnswer(
          gameId: gameId,
          userOption: value.userOption,
          partnerOption: value.partnerOption,
        );
        _historyOffset = _history.length;
        await StorageService.saveGameHistory(_history);
        notifyListeners();
      },
    );
  }

  void _invalidateGameFetches() {
    _questionRequests.invalidate();
    _historyRequests.invalidate();
    _availabilityRequests.invalidate();
  }

  void clear() {
    _invalidateGameFetches();
    _checkpointToken++;
    _currentQuestion = null;
    _history = [];
    _historyOffset = 0;
    _hasMoreHistory = false;
    _isLoadingMoreHistory = false;
    _currentUserId = null;
    _isFetchingQuestion = false;
    _noQuestionAvailable = true;
    _allQuestionsCompleted = false;
    _reminderAvailableAt = null;
    _reminderCooldownUserId = null;
    _reminderCooldownCached = false;
    _reminderCooldownSync = null;
    _reminderCountdownTimer?.cancel();
    _reminderCountdownTimer = null;
    _isSendingReminder = false;
    _localeRefreshPending = false;
    notifyListeners();
  }
}
