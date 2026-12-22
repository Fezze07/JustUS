import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'package:justus/all_imports.dart';

/// Owns the Realtime channel, auth listener, and all connection-level state
/// (lifecycle, reconnect backoff, polling fallback).
///
/// Created and torn down by [RealtimeSyncService]; feature handlers are wired
/// via [bindings] and a shared [RealtimeSyncSession] supplies the identity and
/// processing-suppression flags.
class RealtimeSyncConnection with WidgetsBindingObserver, TrailingEdgeDebounce {
  RealtimeSyncConnection({
    required this._client,
    required this._session,
    required this._bindingsForMode,
    required this._refreshAll,
    required this._syncDrive,
  });

  final sb.SupabaseClient _client;
  final RealtimeSyncSession _session;
  final List<RealtimeTableBinding> Function() _bindingsForMode;
  final Future<void> Function() _refreshAll;
  final Future<void> Function() _syncDrive;

  sb.RealtimeChannel? _channel;
  Future<void>? _inFlightUnsubscribe;
  StreamSubscription<dynamic>? _authSubscription;
  Timer? _reconnectTimer;
  Timer? _pollingFallbackTimer;

  bool _disposed = false;
  bool _foreground = true;
  bool _signedOut = false;

  /// Set by the background lifecycle states that tear the channel down, so
  /// `resumed` only reconnects after a real suspension (not after the
  /// `inactive -> resumed` round trip of a system picker).
  bool _suspended = false;
  int _externalActivityDepth = 0;
  bool _suspendedInExternalActivity = false;
  bool _driveSyncOnNextSubscribe = false;
  bool _subscribing = false;
  bool _resubscribePending = false;
  bool _pendingRefreshAfterSubscribe = false;
  bool _subscribedAfterSchedule = false;
  bool _usePollingFallback = false;
  int _generation = 0;
  int _reconnectAttempt = 0;
  int _consecutiveFailures = 0;

  bool get foreground => _foreground;
  bool get signedOut => _signedOut;
  bool get usePollingFallback => _usePollingFallback;

  /// Trailing-edge window before a resume triggers one reconnect attempt.
  @override
  Duration get debounce => const Duration(milliseconds: 300);

  /// Registers as a lifecycle observer and subscribes to auth events.
  void start() {
    if (_disposed) return;

    WidgetsBinding.instance.addObserver(this);
    _authSubscription = _client.auth.onAuthStateChange.listen((authState) {
      AnsiLogger.realtime(
          'auth state changed: event=${authState.event} foreground=$_foreground userId=${_session.userId}');

      // SupabaseClient already forwards the rotated JWT to the Realtime client;
      // skip the reconnect here so a refresh does not tear down the channel.
      if (authState.event == sb.AuthChangeEvent.tokenRefreshed) {
        return;
      }

      if (authState.event == sb.AuthChangeEvent.signedOut) {
        handleSignedOut();
        return;
      }

      if (_foreground && _session.userId != null) {
        scheduleReconnect();
      }
    });
  }

  /// Marks the start of an app-initiated system picker/camera round trip that
  /// may suspend the app without being a real background leave.
  void beginExternalActivity() {
    if (_disposed) return;
    _externalActivityDepth++;
  }

  /// Ends the active external-activity scope.
  void endExternalActivity() {
    if (_externalActivityDepth == 0) return;
    _externalActivityDepth--;
    if (_externalActivityDepth == 0) {
      _suspendedInExternalActivity = false;
    }
  }

  void resetExternalActivity() {
    _externalActivityDepth = 0;
    _suspendedInExternalActivity = false;
    _driveSyncOnNextSubscribe = false;
    _pendingRefreshAfterSubscribe = false;
  }

  /// Stops every Realtime activity as soon as the user signs out. The session
  /// still holds the old user id until `configure(userId: null)` runs, so the
  /// flag and the generation bump keep timers, subscriptions and polling from
  /// acting on that stale identity.
  void handleSignedOut() {
    if (_disposed || _signedOut) return;
    _signedOut = true;
    _resubscribePending = false;
    _pendingRefreshAfterSubscribe = false;
    _driveSyncOnNextSubscribe = false;
    _generation++;
    cancelPending();
    deactivatePollingFallback();
    unawaited(unsubscribe());
  }

  /// Re-enables Realtime work once an authenticated identity is configured.
  void handleSignedIn() {
    _signedOut = false;
  }

  /// Resets backoff/failure counters after a genuine identity change in
  /// `configure()`.
  void resetRetryCounters() {
    _reconnectAttempt = 0;
    _consecutiveFailures = 0;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;

    AnsiLogger.realtime(
        'lifecycle state=$state foreground=$_foreground userId=${_session.userId}');

    switch (state) {
      case AppLifecycleState.resumed:
        _foreground = true;
        final wasSuspended = _suspended;
        _suspended = false;
        // A picker/dialog only reports `inactive -> resumed`: the channel was
        // never torn down, so reconnecting and refreshing would be wasted work.
        if (wasSuspended && _session.userId != null) {
          if (_suspendedInExternalActivity) {
            _suspendedInExternalActivity = false;
            _driveSyncOnNextSubscribe = true;
          } else {
            _driveSyncOnNextSubscribe = false;
          }
          schedule();
        }
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        _foreground = false;
        _suspended = true;
        if (_externalActivityDepth > 0) {
          _suspendedInExternalActivity = true;
        }
        cancelPending();
        unawaited(unsubscribe());
      case AppLifecycleState.inactive:
        break;
    }
  }

  @override
  Future<void> flush() async {
    _reconnectAttempt = 0;
    scheduleReconnect(refreshAfterSubscribe: true);
  }

  void scheduleReconnect(
      {bool refreshAfterSubscribe = false, sb.RealtimeCloseEvent? closeEvent}) {
    if (_disposed || !_foreground || _signedOut || _session.userId == null) {
      return;
    }

    if (refreshAfterSubscribe) {
      _pendingRefreshAfterSubscribe = true;
    }

    _subscribedAfterSchedule = false;
    _reconnectAttempt++;
    _consecutiveFailures++;

    if (_consecutiveFailures >= 3 && !_usePollingFallback) {
      activatePollingFallback();
    }

    if (_reconnectAttempt > 20) {
      if (_usePollingFallback) {
        // Polling fallback keeps data fresh, so never give up permanently
        // (F-RT7): retry on a slow, flat cadence until the channel recovers.
        const slowDelayMs = 60000;
        final slowJitter = (slowDelayMs * 0.25).round();
        final slowFinal = slowDelayMs +
            (DateTime.now().microsecondsSinceEpoch % (slowJitter * 2 + 1) -
                slowJitter);
        AnsiLogger.realtime(
            '_scheduleReconnect() - max fast retries (20) reached; slow retry in ${slowFinal}ms while polling fallback active (F-RT7)');
        _reconnectTimer?.cancel();
        _reconnectTimer = Timer(Duration(milliseconds: slowFinal), () {
          _reconnectTimer = null;
          if (_subscribedAfterSchedule) {
            AnsiLogger.realtime(
                '_scheduleReconnect() - slow retry fired but the channel is already subscribed; skipping');
            return;
          }
          unawaited(subscribe(refreshAfterSubscribe: false));
        });
      } else {
        AnsiLogger.realtime(
            '_scheduleReconnect() - max retries (20) reached, giving up (will reset on next configure)');
        _reconnectAttempt = 0;
      }
      return;
    }

    final shift = (_reconnectAttempt - 1).clamp(0, 7);

    var baseDelayMs = 1000;
    if (closeEvent != null && closeEvent.code == 1002) {
      baseDelayMs = 3000;
    }

    final delayMs = (baseDelayMs * (1 << shift)).clamp(1000, 60000);

    final jitter = (delayMs * 0.25).round();
    final finalDelay = delayMs +
        (DateTime.now().microsecondsSinceEpoch % (jitter * 2 + 1) - jitter);

    AnsiLogger.realtime(
        '_scheduleReconnect() - attempt=$_reconnectAttempt delay=${finalDelay}ms refreshAfterSubscribe=$refreshAfterSubscribe');
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(milliseconds: finalDelay), () {
      _reconnectTimer = null;
      if (_subscribedAfterSchedule) {
        AnsiLogger.realtime(
            '_scheduleReconnect() - timer fired but the channel is already subscribed; skipping');
        return;
      }
      AnsiLogger.realtime(
          '_scheduleReconnect() - timer fired, calling _subscribe');
      unawaited(subscribe(refreshAfterSubscribe: refreshAfterSubscribe));
    });
  }

  void activatePollingFallback() {
    if (_usePollingFallback || _disposed || _signedOut) return;
    _usePollingFallback = true;
    AnsiLogger.realtime(
        '_activatePollingFallback() - Realtime unstable, switching to polling');
    _pollingFallbackTimer?.cancel();
    _pollingFallbackTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) {
        if (_disposed || !_foreground || _signedOut) {
          _pollingFallbackTimer?.cancel();
          return;
        }
        AnsiLogger.realtime('polling fallback: _refreshAll()');
        unawaited(_refreshAll());
      },
    );
    unawaited(_refreshAll());
  }

  void deactivatePollingFallback() {
    if (!_usePollingFallback) return;
    _usePollingFallback = false;
    _pollingFallbackTimer?.cancel();
    _pollingFallbackTimer = null;
    AnsiLogger.realtime(
        '_deactivatePollingFallback() - Realtime recovered, polling stopped');
  }

  Future<void> subscribe({required bool refreshAfterSubscribe}) async {
    if (_disposed || !_foreground || _signedOut || _session.userId == null) {
      AnsiLogger.realtime(
          '_subscribe() - SKIP: disposed=$_disposed subscribing=$_subscribing foreground=$_foreground signedOut=$_signedOut userId=${_session.userId}');
      return;
    }

    if (refreshAfterSubscribe) {
      _pendingRefreshAfterSubscribe = true;
    }

    if (_subscribing) {
      _resubscribePending = true;
      _generation += 1;
      AnsiLogger.realtime(
          '_subscribe() - queued behind active subscribe (gen=$_generation)');
      return;
    }

    cancelPending();

    _subscribing = true;
    _session.suppressProcessing = false;
    try {
      _generation += 1;
      final myGen = _generation;
      AnsiLogger.realtime(
          '_subscribe() - subscribing generation=$myGen userId=${_session.userId} refreshAfterSubscribe=$refreshAfterSubscribe');
      await unsubscribe();
      if (_disposed ||
          !_foreground ||
          _signedOut ||
          _session.userId == null ||
          myGen != _generation) {
        return;
      }

      final bindings = _bindingsForMode();
      if (bindings.isEmpty) {
        AnsiLogger.realtime(
            '_subscribe() - SKIP: no bindings for mode=${_session.mode}');
        return;
      }

      var channel = _client.channel('justus-sync-${_session.userId}-$myGen');
      for (final binding in bindings) {
        channel = channel.onPostgresChanges(
          event: sb.PostgresChangeEvent.all,
          schema: 'public',
          table: binding.table,
          callback: binding.callback,
        );
      }

      _channel = channel;
      final int subscribedGeneration = myGen;
      try {
        channel.subscribe((status, error) {
          if (_disposed) return;

          if (subscribedGeneration != _generation) {
            AnsiLogger.realtime(
                'channel status=$status (stale gen=$subscribedGeneration, current=$_generation) - ignoring');
            return;
          }

          AnsiLogger.realtime(
              'channel status=$status${error != null ? ' error=$error' : ''}');

          if (status == sb.RealtimeSubscribeStatus.subscribed) {
            _subscribedAfterSchedule = true;
            _reconnectTimer?.cancel();
            _reconnectTimer = null;
            _reconnectAttempt = 0;
            _consecutiveFailures = 0;
            if (_usePollingFallback) {
              deactivatePollingFallback();
            }
            final shouldRefresh = _pendingRefreshAfterSubscribe;
            final driveOnly = _driveSyncOnNextSubscribe;
            _pendingRefreshAfterSubscribe = false;
            _driveSyncOnNextSubscribe = false;
            if (shouldRefresh) {
              if (driveOnly) {
                unawaited(_syncDrive());
              } else {
                unawaited(_refreshAll());
              }
            }
            return;
          }

          if (status == sb.RealtimeSubscribeStatus.channelError &&
              error is sb.RealtimeCloseEvent) {
            AnsiLogger.error(
                'channel status $status: code=${error.code} reason=${error.reason}',
                tag: 'RealtimeSync');
            scheduleReconnect(closeEvent: error);
          } else if (status == sb.RealtimeSubscribeStatus.closed ||
              status == sb.RealtimeSubscribeStatus.channelError ||
              status == sb.RealtimeSubscribeStatus.timedOut) {
            if (error != null) {
              AnsiLogger.error('channel status $status: $error',
                  tag: 'RealtimeSync');
            }
            scheduleReconnect();
          }
        });
      } catch (e) {
        AnsiLogger.error('channel.subscribe() threw: $e', tag: 'RealtimeSync');
        if (!_disposed && _foreground) {
          scheduleReconnect();
        }
      }
    } catch (e) {
      AnsiLogger.error('_subscribe() failed: $e', tag: 'RealtimeSync');
      if (!_disposed && _foreground) {
        scheduleReconnect();
      }
    } finally {
      _subscribing = false;
      if (_resubscribePending &&
          !_disposed &&
          _foreground &&
          !_signedOut &&
          _session.userId != null) {
        _resubscribePending = false;
        final nextRefresh = _pendingRefreshAfterSubscribe;
        unawaited(subscribe(refreshAfterSubscribe: nextRefresh));
      } else {
        _resubscribePending = false;
      }
    }
  }

  Future<void> unsubscribe() async {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final channel = _channel;
    _channel = null;
    if (channel == null) {
      final pending = _inFlightUnsubscribe;
      if (pending != null) {
        await pending;
        return;
      }
      AnsiLogger.realtime('_unsubscribe() - no active channel');
      return;
    }

    AnsiLogger.realtime('_unsubscribe() - removing channel');
    final op = _client.removeChannel(channel).then((_) {
      AnsiLogger.realtime('_unsubscribe() - channel removed');
    }).catchError((Object e) {
      AnsiLogger.error('removeChannel failed: $e', tag: 'RealtimeSync');
    });
    _inFlightUnsubscribe = op;
    try {
      await op;
    } finally {
      if (identical(_inFlightUnsubscribe, op)) {
        _inFlightUnsubscribe = null;
      }
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;

    _disposed = true;
    resetExternalActivity();
    WidgetsBinding.instance.removeObserver(this);
    cancelPending();
    _reconnectTimer?.cancel();
    _pollingFallbackTimer?.cancel();
    await _authSubscription?.cancel();
    await unsubscribe();
  }
}
