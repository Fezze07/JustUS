// =============================================================================
// BaseState - Common state management logic for JustUS
// =============================================================================

import 'dart:async';
import 'package:justus/all_imports.dart';

import 'package:flutter/widgets.dart';

class RequestGuard {
  int _current = 0;

  int begin() => ++_current;

  bool isCurrent(int token) => token == _current;

  void invalidate() => _current++;
}

abstract class BaseState extends ChangeNotifier {
  bool _isLoading = false;
  String? _message;
  bool _pendingNotify = false;
  final Map<String, Completer<void>> _activeLoads = {};

  bool get isLoading => _isLoading;
  String? get message => _message;

  /// Coalesces this state's notifications into one delivery at the end of the
  /// next frame, and requests that frame so an idle UI still receives it.
  @override
  void notifyListeners() {
    if (_pendingNotify) return;
    _pendingNotify = true;
    WidgetsBinding.instance.scheduleFrame();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingNotify = false;
      if (hasListeners) super.notifyListeners();
    });
  }

  void setLoading(bool value) {
    _isLoading = value;
    notifyListeners();
  }

  void setMessage(String? value) {
    _message = value;
    notifyListeners();
  }

  void clearMessage() {
    _message = null;
    notifyListeners();
  }

  /// Whether a signed-in identity is still stored. Feature loads check it
  /// before starting and again after each await, so a session that ends
  /// mid-request neither starts nor applies private reads.
  Future<bool> hasActiveSession() async =>
      (await StorageService.getUserId()) != null;

  Future<void> loadWithChangeDetection({
    required Future<void> Function() loadFromCache,
    required Future<bool> Function() hasChanges,
    required Future<void> Function() fetchFromNetwork,
    String? requestKey,
  }) async {
    if (requestKey != null && _activeLoads.containsKey(requestKey)) return;
    final done = requestKey == null ? null : Completer<void>();
    if (done != null) _activeLoads[requestKey!] = done;
    var handedOff = false;
    try {
      await loadFromCache();
      bool changed = true;
      try {
        changed = await hasChanges();
      } catch (e, st) {
        ErrorHandler.handle(e, stackTrace: st);
        changed = true;
      }

      if (changed) {
        final fetch = fetchFromNetwork();
        handedOff = true;
        final handled = fetch.then<void>((_) {}, onError: (Object e, StackTrace st) {
          ErrorHandler.handle(e, stackTrace: st);
        });
        if (done == null) {
          unawaited(handled);
        } else {
          unawaited(handled.whenComplete(() {
            if (identical(_activeLoads[requestKey!], done)) {
              _activeLoads.remove(requestKey);
            }
            if (!done.isCompleted) done.complete();
          }));
        }
      }
    } finally {
      if (!handedOff && done != null) {
        if (identical(_activeLoads[requestKey!], done)) {
          _activeLoads.remove(requestKey);
        }
        if (!done.isCompleted) done.complete();
      }
    }
  }

  /// Centralized handling of Result patterns to reduce duplication across states.
  Future<void> handleResult<T>(ResultWrapper<T> result,
      {FutureOr<void> Function(T value)? onSuccess,
      bool notifyOnSuccess = false}) async {
    switch (result) {
      case Success<T>(:final value):
        if (onSuccess != null) await onSuccess(value);
        if (notifyOnSuccess) notifyListeners();
      case GenericError<T>():
        _message = null;
        ErrorHandler.handle(result);
        notifyListeners();
      case NetworkError<T>():
        _message = null;
        ErrorHandler.handle(AppError.network());
        notifyListeners();
    }
  }

  /// Runs an async action safely with automatic loading state and error handling.
  Future<bool> runSafe(Future<void> Function() action,
      {bool showLoading = true}) async {
    if (showLoading) setLoading(true);
    _message = null;
    try {
      await action();

      return true;
    } catch (e, st) {
      ErrorHandler.handle(e, stackTrace: st);

      return false;
    } finally {
      if (showLoading) {
        setLoading(false);
      } else {
        notifyListeners();
      }
    }
  }
}

/// Shows a [BaseState.message] as a snackbar and clears it — the behaviour
/// `GameScreen` applies to `GameState`, shared by every screen that owns a
/// state with messages.
///
/// The state is resolved once, after the first frame, and cached: calling
/// `context.read` from `dispose()` throws because the element is deactivated.
///
/// Usage: `with StateMessageListener<ProfileState, ProfileScreen>` and override
/// [messageSource] with the provider read, e.g. `context.read<ProfileState>()`.
mixin StateMessageListener<T extends BaseState, W extends StatefulWidget>
    on State<W> {
  T get messageSource;

  T? _messageSource;

  void _handleStateMessage() {
    final state = _messageSource;
    if (state == null) return;
    final msg = state.message;
    if (msg != null && msg.isNotEmpty && mounted) {
      ErrorHandler.showSnackBar(context, msg);
      state.clearMessage();
    }
  }

  /// Shows and clears the message currently held by [messageSource].
  ///
  /// `setMessage` delivers on the next frame, so a screen that pops right after
  /// an action (e.g. after a delete) must call this before the pop — otherwise
  /// the listener is disposed first and the message is lost.
  void showPendingMessage() => _handleStateMessage();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _messageSource = messageSource;
      _messageSource!.addListener(_handleStateMessage);
      _handleStateMessage();
    });
  }

  @override
  void dispose() {
    _messageSource?.removeListener(_handleStateMessage);
    super.dispose();
  }
}
