import 'package:justus/all_imports.dart';

/// Runs the read-only question availability probe with stale-request guarding.
class GameAvailabilityChecker {
  GameAvailabilityChecker({required this._repo});

  final GameRepository _repo;
  final RequestGuard _requests = RequestGuard();

  void invalidate() => _requests.invalidate();

  Future<GameQuestionAvailability?> check({
    required bool Function() hasActiveQuestion,
  }) async {
    final token = _requests.begin();
    final result = await _repo.checkQuestionAvailability();
    if (!_requests.isCurrent(token) || hasActiveQuestion()) return null;
    return result.valueOrNull;
  }
}
