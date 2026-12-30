import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:justus/all_imports.dart';

/// Owns the sender-wide answer-reminder cooldown: the server-provided
/// expiration, its per-user cache, the cooldown sync at startup/foreground
/// resume, the UI countdown timer and the reminder send. [GameState] keeps the
/// reminder gate and delegates the timer/lifecycle/send plumbing here.
class GameReminderCooldown {
  GameReminderCooldown({
    required this._repo,
    required this._now,
    required this._onChanged,
    required this._onUserResolved,
  });

  final GameRepository _repo;
  final DateTime Function() _now;
  final void Function() _onChanged;
  final void Function(int uid) _onUserResolved;

  DateTime? _availableAt;
  int? _cooldownUserId;
  bool _cached = false;
  Future<void>? _sync;
  Timer? _countdownTimer;
  bool _sending = false;
  bool _suspended = false;

  DateTime? get availableAt => _availableAt;
  bool get isSending => _sending;

  /// Remaining cooldown, recomputed from the absolute server expiration so a
  /// suspended app resumes with the correct value. Null when inactive/expired.
  Duration? get remaining {
    final availableAt = _availableAt;
    if (availableAt == null) return null;
    final left = availableAt.difference(_now());
    return left > Duration.zero ? left : null;
  }

  bool get isCoolingDown {
    final availableAt = _availableAt;
    return availableAt != null && availableAt.isAfter(_now());
  }

  void dispose() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
  }

  void onLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _suspended = true;
      case AppLifecycleState.resumed:
        if (!_suspended) break;
        _suspended = false;
        unawaited(sync(force: true));
      case AppLifecycleState.inactive:
        break;
    }
  }

  /// Drops the in-memory cooldown cache when the authenticated user changes.
  void syncUser(int? uid) {
    if (uid == _cooldownUserId) return;
    _cooldownUserId = uid;
    _cached = false;
    _sync = null;
    _availableAt = null;
    _countdownTimer?.cancel();
    _countdownTimer = null;
  }

  /// Loads the persisted cooldown at startup, dropping (and erasing) an
  /// already-expired value.
  Future<void> restore(int? uid) async {
    if (uid == null) {
      _availableAt = null;
      _restartCountdown();
      return;
    }

    final cached = await StorageService.getReminderAvailableAt(uid);
    final active = cached != null && cached.isAfter(_now());
    _availableAt = active ? cached : null;
    _restartCountdown();
    if (cached != null && !active) {
      await StorageService.saveReminderAvailableAt(uid, null);
    }
  }

  Future<int?> _resolveCacheUser() async {
    final uid = await StorageService.getUserId();
    syncUser(uid);
    if (uid != null) _onUserResolved(uid);
    return uid;
  }

  /// Replaces the local cooldown with the server's authoritative value.
  /// Normal initialization fetches once per user; foreground resume forces a
  /// refresh so changes made on another device are picked up.
  Future<void> sync({bool force = false}) async {
    final uid = await _resolveCacheUser();
    if (uid == null) return;
    if (!force && _cached) return;

    final inFlight = _sync;
    if (inFlight != null) return inFlight;

    final future = _fetch(uid);
    _sync = future;
    try {
      await future;
    } finally {
      if (identical(_sync, future)) {
        _sync = null;
      }
    }
  }

  Future<void> _fetch(int uid) async {
    final result = await _repo.fetchReminderCooldown();
    if (_cooldownUserId != uid) return;
    if (result case Success<DateTime?>(:final value)) {
      await applyAvailableAt(value, markSynced: true, expectedUid: uid);
    }
  }

  /// Applies [availableAt] to the UI and the per-user cache. A missing or
  /// past value clears both, so an expired cooldown never survives a restart.
  Future<void> applyAvailableAt(DateTime? availableAt,
      {bool markSynced = false, int? expectedUid}) async {
    final uid = await _resolveCacheUser();
    if (expectedUid != null && uid != expectedUid) return;
    final active = availableAt != null && availableAt.isAfter(_now())
        ? availableAt
        : null;
    _availableAt = active;
    if (markSynced && uid != null) {
      _cached = true;
    }
    if (uid != null) {
      await StorageService.saveReminderAvailableAt(uid, active);
    }
    _restartCountdown();
    _onChanged();
  }

  /// Drives the UI countdown only; the server remains authoritative. Recreated
  /// from the absolute expiration, so suspension never stretches the window.
  void _restartCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (_availableAt == null) return;

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (remaining == null) {
        unawaited(applyAvailableAt(null));
      } else {
        _onChanged();
      }
    });
  }

  DateTime? _cooldownFromErrorDetails(dynamic details) {
    if (details is! AppError) return null;
    final data = details.details;
    if (data is! Map) return null;
    return DateTime.tryParse(data['availableAt']?.toString() ?? '');
  }

  /// Sends a nudge to the partner while their answer is still missing. The
  /// bell stays disabled until the server-provided cooldown expires; the
  /// backend owns the 30-minute window.
  Future<void> send({
    required bool Function() canSend,
    required void Function(String message) onMessage,
  }) async {
    if (!canSend()) return;

    _sending = true;
    _onChanged();

    final result = await _repo.sendAnswerReminder();
    _sending = false;

    switch (result) {
      case Success<Map<String, dynamic>>(:final value):
        final availableAt =
            DateTime.tryParse(value['reminderAvailableAt']?.toString() ?? '');
        if (availableAt != null) {
          await applyAvailableAt(availableAt, markSynced: true);
        }
        onMessage(LanguageHelper.appLoc.game_reminderSent);
      case GenericError<Map<String, dynamic>>(:final code, :final details):
        final availableAt =
            code == 429 ? _cooldownFromErrorDetails(details) : null;
        if (availableAt != null) {
          await applyAvailableAt(availableAt, markSynced: true);
        }
        ErrorHandler.handle(result);
      case NetworkError<Map<String, dynamic>>():
        ErrorHandler.handle(AppError.network());
    }
    _onChanged();
  }

  void clear() {
    _availableAt = null;
    _cooldownUserId = null;
    _cached = false;
    _sync = null;
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _sending = false;
  }
}
