import 'package:justus/all_imports.dart';

/// Owns the local game history list, paging cursor and next-page loading flag
/// for [GameState]. Persists every change to [StorageService] and runs the
/// game-answers checkpoint callback after a full refresh.
class GameHistoryController {
  GameHistoryController({
    required this._repo,
    required this._beginToken,
    required this._onChanged,
    required this._updateCheckpoint,
  });

  final GameRepository _repo;
  final int Function() _beginToken;
  final void Function() _onChanged;
  final Future<void> Function({required int epoch, int? token})
      _updateCheckpoint;
  final RequestGuard _requests = RequestGuard();

  List<GameHistoryItem> _items = [];
  int _offset = 0;
  bool _hasMore = false;
  bool _isLoadingMore = false;

  List<GameHistoryItem> get items => _items;
  bool get hasMore => _hasMore;

  bool contains(int gameId) => _items.any((item) => item.questionId == gameId);

  void invalidateRequests() => _requests.invalidate();

  Future<void> restoreCached() async {
    // The cache may hold more than the first page; a cold start shows one page
    // and pages older entries back on demand, mirroring the Mood timeline.
    final cachedHistory = await StorageService.getGameHistory();
    _items = cachedHistory.take(GameRepository.historyPageSize).toList();
    _offset = _items.length;
    _hasMore = cachedHistory.length >= GameRepository.historyPageSize;
  }

  Future<void> fetch({
    required int epoch,
    int? token,
    void Function()? onSuccess,
  }) async {
    final writeToken = token ?? _beginToken();
    final requestToken = _requests.begin();
    final result = await _repo.fetchGameHistory();
    if (!_requests.isCurrent(requestToken)) return;

    await result.handleAsync(
      onSuccess: (value) async {
        if (!_requests.isCurrent(requestToken)) return;
        _items = value;
        _offset = value.length;
        _hasMore = value.length >= GameRepository.historyPageSize;
        await StorageService.saveGameHistory(value);
        if (!_requests.isCurrent(requestToken)) return;
        await _updateCheckpoint(epoch: epoch, token: writeToken);
        if (!_requests.isCurrent(requestToken)) return;
        onSuccess?.call();
      },
    );
    if (!_requests.isCurrent(requestToken)) return;
    _onChanged();
  }

  /// Loads the next history page. The offset counts games already in memory,
  /// so a locally inserted or deleted entry cannot make the next page skip one.
  Future<void> loadMore() async {
    if (_isLoadingMore || !_hasMore) return;

    _isLoadingMore = true;
    final requestToken = _requests.begin();

    try {
      final result = await _repo.fetchGameHistory(offset: _offset);
      if (!_requests.isCurrent(requestToken)) return;

      await result.handleAsync(
        onSuccess: (value) async {
          if (!_requests.isCurrent(requestToken)) return;
          final knownIds = _items.map((item) => item.questionId).toSet();
          _items = [
            ..._items,
            ...value.where((item) => !knownIds.contains(item.questionId)),
          ];
          _offset = _items.length;
          _hasMore = value.length >= GameRepository.historyPageSize;
          _onChanged();
          await StorageService.saveGameHistory(_items);
        },
      );
    } finally {
      _isLoadingMore = false;
    }
  }

  Future<void> applyAnswer({
    required int gameId,
    int? userOption,
    int? partnerOption,
    bool updateExistingOnly = false,
    bool deleteUserOption = false,
    bool deletePartnerOption = false,
    String? questionText,
  }) async {
    var found = false;
    final newHistory = <GameHistoryItem>[];

    for (final item in _items) {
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
          question: questionText ?? '',
          userOption: userOption,
          partnerOption: partnerOption,
          createdAt: DateTime.now().toIso8601String(),
        ),
      );
    }

    _items = newHistory;
    _offset = _items.length;
    await StorageService.saveGameHistory(_items);
  }

  Future<void> removeQuestion(int id) async {
    _items.removeWhere((item) => item.questionId == id);
    _offset = _items.length;
    await StorageService.saveGameHistory(_items);
  }

  void clear() {
    _items = [];
    _offset = 0;
    _hasMore = false;
    _isLoadingMore = false;
  }
}
