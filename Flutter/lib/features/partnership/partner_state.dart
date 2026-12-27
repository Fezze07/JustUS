// =============================================================================
// PartnerState - Partner management screen state
// =============================================================================

import 'package:justus/all_imports.dart';

class PartnerState extends BaseState {
  PartnerState({
    PartnershipRepository? repository,
    PartnershipCoordinator? coordinator,
  }) : _coordinator =
            coordinator ??
            PartnershipCoordinator(
              repo: repository ?? PartnershipRepository(),
              isLoggedIn: () => true,
              isLoggingOut: () => false,
              onInvitationsChanged: () {},
            ) {
    _coordinator.addPartnershipListener(_handlePartnershipChanged);
  }

  final PartnershipCoordinator _coordinator;

  void _handlePartnershipChanged() => notifyListeners();

  PartnershipResponse? get partnershipInfo => _coordinator.partnershipInfo;
  PartnershipCancellation? get cancellation => _coordinator.cancellation;

  User? get partner => _coordinator.partnershipInfo?.partner;

  void clear() {
    _coordinator.clearPartnership();
  }

  Future<void> fetchPartnership() async {
    if (!await hasActiveSession()) return;
    final generation = _coordinator.generation;
    await runSafe(() async {
      final hadCancellation = _coordinator.cancellation != null;
      await _coordinator.serialize(() async {
        if (generation != _coordinator.generation ||
            !await hasActiveSession()) {
          return;
        }
        final result = await _coordinator.fetchPartnershipResult();
        if (generation != _coordinator.generation ||
            !await hasActiveSession()) {
          return;
        }
        await handleResult(
          result,
          onSuccess: (value) => _coordinator.applyPartnership(
            value,
            generation: generation,
          ),
        );
        if (result is! Success<PartnershipResponse>) return;
        await fetchCancellation();
        if (generation != _coordinator.generation ||
            !await hasActiveSession()) {
          return;
        }
        _teleportIfEnded(hadCancellation);
      });
    });
  }

  Future<ResultWrapper<PartnershipResponse>> fetchPartnershipForRouting() async {
    if (!await hasActiveSession()) {
      return const GenericError<PartnershipResponse>(
        details: AppError(
          code: ErrorCodes.authFail002,
          message: 'User not logged in',
        ),
      );
    }
    final generation = _coordinator.generation;
    return _coordinator.serialize(() async {
      if (generation != _coordinator.generation ||
          !await hasActiveSession()) {
        return const GenericError<PartnershipResponse>(
          details: AppError(
            code: ErrorCodes.authFail002,
            message: 'Session ended during partnership lookup',
          ),
        );
      }
      final result = await _coordinator.fetchPartnershipResult();
      if (generation != _coordinator.generation ||
          !await hasActiveSession()) {
        return const GenericError<PartnershipResponse>(
          details: AppError(
            code: ErrorCodes.authFail002,
            message: 'Session ended during partnership lookup',
          ),
        );
      }
      if (result is Success<PartnershipResponse>) {
        await _coordinator.applyPartnership(
          result.value,
          generation: generation,
        );
        notifyListeners();
      }
      return result;
    });
  }

  Future<void> refreshFromRealtime() async {
    if (!await hasActiveSession()) return;
    final generation = _coordinator.generation;
    await runSafe(() async {
      final hadCancellation = _coordinator.cancellation != null;
      await _coordinator.serialize(() async {
        if (generation != _coordinator.generation ||
            !await hasActiveSession()) {
          return;
        }
        final result = await _coordinator.fetchPartnershipResult();
        if (generation != _coordinator.generation ||
            !await hasActiveSession()) {
          return;
        }
        await handleResult(
          result,
          onSuccess: (value) => _coordinator.applyPartnership(
            value,
            generation: generation,
          ),
        );
        if (result is! Success<PartnershipResponse>) return;
        await fetchCancellation(showLoading: false);
        if (generation != _coordinator.generation ||
            !await hasActiveSession()) {
          return;
        }
        _teleportIfEnded(hadCancellation);
      });
    }, showLoading: false);
  }

  Future<void> fetchCancellation({bool showLoading = true}) async {
    if (!await hasActiveSession()) return;
    final generation = _coordinator.generation;
    await runSafe(() async {
      await _coordinator.serialize(() async {
        if (generation != _coordinator.generation ||
            !await hasActiveSession()) {
          return;
        }
        final result = await _coordinator.fetchCancellationResult();
        if (generation != _coordinator.generation ||
            !await hasActiveSession()) {
          return;
        }
        await handleResult(
          result,
          onSuccess: (value) async {
            _coordinator.applyCancellation(value, generation: generation);
          },
        );
      });
    }, showLoading: showLoading);
  }

  Future<ResultWrapper<void>> requestCancellation(int partnershipId) {
    return _coordinator.serialize(() async {
      PartnershipRepository.clearPartnershipCache();
      final result = await _coordinator.requestCancellation(partnershipId);
      if (result is Success<void>) {
        await fetchPartnership();
      }
      return result;
    });
  }

  Future<ResultWrapper<void>> completeCoupleOnboarding({
    required int partnershipId,
    required String coupleEmojis,
    required DateTime anniversaryDate,
  }) {
    return _coordinator.serialize(() async {
      PartnershipRepository.clearPartnershipCache();
      final result = await _coordinator.completeCoupleOnboarding(
        partnershipId: partnershipId,
        coupleEmojis: coupleEmojis,
        anniversaryDate: anniversaryDate,
      );
      if (result is Success<void>) {
        await fetchPartnership();
      }
      return result;
    });
  }

  Future<ResultWrapper<void>> revertCancellation(int partnershipId) {
    return _coordinator.serialize(() async {
      PartnershipRepository.clearPartnershipCache();
      final result = await _coordinator.revertCancellation(partnershipId);
      if (result is Success<void>) {
        await fetchPartnership();
      }
      return result;
    });
  }

  Future<ResultWrapper<Map<String, dynamic>>> acceptCancellation(
    int partnershipId,
  ) {
    return _coordinator.serialize(() async {
      PartnershipRepository.clearPartnershipCache();
      final result = await _coordinator.acceptCancellation(partnershipId);
      if (result is Success<Map<String, dynamic>>) {
        await fetchPartnership();
        return result;
      }
      // Lost response reconciliation: the request is gone only when the
      // partnership row is gone too (an expired request reverts to accepted).
      await fetchCancellation(showLoading: false);
      await fetchPartnership();
      if (_coordinator.cancellation == null &&
          _coordinator.partnershipInfo?.partner == null) {
        return const Success<Map<String, dynamic>>(<String, dynamic>{
          'ended': true,
        });
      }
      return result;
    });
  }

  /// A cancellation that was known and is now gone with no accepted partner
  /// means the partner accepted: leave any pushed route for PartnerScreen.
  void _teleportIfEnded(bool hadCancellation) {
    if (!hadCancellation ||
        _coordinator.cancellation != null ||
        _coordinator.partnershipInfo?.partner != null) {
      return;
    }
    final nav = ErrorHandler.navigatorKey.currentState;
    if (nav != null && nav.mounted) {
      nav.pushNamedAndRemoveUntil(AppRoutes.partner, (route) => false);
    }
  }

  @override
  void dispose() {
    _coordinator.removePartnershipListener(_handlePartnershipChanged);
    super.dispose();
  }
}
