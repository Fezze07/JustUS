import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

/// Shared notification switch state and apply/rollback flow used by the
/// profile settings screen and personal onboarding.
mixin NotificationToggleMixin<T extends StatefulWidget> on State<T> {
  bool? _notificationsEnabled;
  bool _isApplyingNotification = false;
  bool _isNotificationPreferenceApplied = false;
  bool _isNotificationToggleCoolingDown = false;
  bool _isNotificationRetryAfterActive = false;
  Timer? _notificationToggleCooldownTimer;
  Timer? _notificationRetryAfterTimer;

  bool? get notificationsEnabled => _notificationsEnabled;
  bool get isApplyingNotification => _isApplyingNotification;
  bool get isNotificationPreferenceApplied => _isNotificationPreferenceApplied;
  bool get notificationsSwitchDisabled =>
      _notificationsEnabled == null ||
      _isApplyingNotification ||
      _isNotificationToggleCoolingDown ||
      _isNotificationRetryAfterActive;

  @override
  void dispose() {
    _notificationToggleCooldownTimer?.cancel();
    _notificationRetryAfterTimer?.cancel();
    super.dispose();
  }

  Future<void> loadEffectiveNotificationPreference() async {
    final enabled = await NotificationService.effectivelyEnabled();
    if (mounted) setState(() => _notificationsEnabled = enabled);
  }

  Future<bool> loadStoredNotificationPreference() async {
    final enabled = await StorageService.getNotificationsEnabled();
    if (mounted) setState(() => _notificationsEnabled = enabled);
    return enabled;
  }

  Future<bool> applyNotificationPreference(
    bool enabled, {
    required bool showFeedback,
    bool acceptNullResult = false,
    Duration? cooldown,
  }) async {
    final previous = _notificationsEnabled;
    if (previous == null) return false;
    setState(() {
      _notificationsEnabled = enabled;
      _isApplyingNotification = true;
      if (cooldown != null) _isNotificationToggleCoolingDown = true;
    });
    if (cooldown != null) {
      _notificationToggleCooldownTimer?.cancel();
      _notificationToggleCooldownTimer = Timer(cooldown, () {
        if (!mounted) return;
        setState(() => _isNotificationToggleCoolingDown = false);
      });
    }

    final authState = context.read<AuthState>();
    try {
      final outcome = await NotificationService().applyNotificationToggle(
        enabled,
        syncPreference: authState.syncNotificationPreference,
      );
      if (!mounted) return false;
      if (!outcome.applied) {
        setState(() => _notificationsEnabled = false);
        if (showFeedback) {
          ErrorHandler.showSnackBar(
            context,
            context.loc.settings_notificationsDisabled,
          );
        }
        return true;
      }

      final result = outcome.result;
      if (result is Success<void> || (acceptNullResult && result == null)) {
        _isNotificationPreferenceApplied = true;
        if (showFeedback) {
          ErrorHandler.showSnackBar(
            context,
            enabled
                ? context.loc.settings_notificationsEnabled
                : context.loc.settings_notificationsDisabled,
          );
        }
        return true;
      }

      await _rollbackNotificationPreference(previous);
      if (cooldown != null && mounted) {
        _startNotificationRetryAfter(
          result is GenericError<void> ? result.retryAfter : null,
        );
      }
      if (result != null && mounted) {
        ErrorHandler.handle(result, context: context);
      }
      return false;
    } catch (e, st) {
      await _rollbackNotificationPreference(previous);
      if (mounted) {
        ErrorHandler.handle(e, context: context, stackTrace: st);
      }
      return false;
    } finally {
      if (mounted) {
        setState(() => _isApplyingNotification = false);
      }
    }
  }

  Future<void> _rollbackNotificationPreference(bool previous) async {
    try {
      await StorageService.setNotificationsEnabled(previous);
    } catch (e, st) {
      ErrorHandler.handle(e, stackTrace: st, showUI: false);
    }
    if (mounted) {
      setState(() => _notificationsEnabled = previous);
    }
  }

  void _startNotificationRetryAfter(Duration? retryAfter) {
    _notificationRetryAfterTimer?.cancel();
    if (retryAfter == null || retryAfter <= Duration.zero) {
      setState(() => _isNotificationRetryAfterActive = false);
      return;
    }
    setState(() => _isNotificationRetryAfterActive = true);
    _notificationRetryAfterTimer = Timer(retryAfter, () {
      if (!mounted) return;
      setState(() => _isNotificationRetryAfterActive = false);
    });
  }
}
