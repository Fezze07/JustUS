import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'package:justus/all_imports.dart';

/// Facade over the Realtime synchronization stack.
///
/// Owns the feature states and coordinates the shared
/// [RealtimeSyncSession] (identity, dedup, row decoding), one
/// [RealtimeSyncConnection] (channel, lifecycle, reconnect, polling fallback),
/// and one per-feature handler that routes its table's payloads into the
/// corresponding state. The 9 `.onPostgresChanges` bindings are declared here
/// so the table -> handler wiring stays in one place.
class RealtimeSyncService {
  factory RealtimeSyncService({
    required AuthState authState,
    required MoodState moodState,
    required HomepageState homepageState,
    required PartnerState partnerState,
    required BucketState bucketState,
    required GameState gameState,
    required DriveState driveState,
    required ProfileState profileState,
    sb.SupabaseClient? client,
  }) =>
      RealtimeSyncService._(
        authState: authState,
        moodState: () => moodState,
        homepageState: () => homepageState,
        partnerState: partnerState,
        bucketState: () => bucketState,
        gameState: () => gameState,
        driveState: () => driveState,
        profileState: () => profileState,
        client: client,
      );

  factory RealtimeSyncService.lazy({
    required AuthState authState,
    required MoodState Function() moodState,
    required HomepageState Function() homepageState,
    required PartnerState partnerState,
    required BucketState Function() bucketState,
    required GameState Function() gameState,
    required DriveState Function() driveState,
    required ProfileState Function() profileState,
    sb.SupabaseClient? client,
  }) =>
      RealtimeSyncService._(
        authState: authState,
        moodState: moodState,
        homepageState: homepageState,
        partnerState: partnerState,
        bucketState: bucketState,
        gameState: gameState,
        driveState: driveState,
        profileState: profileState,
        client: client,
      );

  RealtimeSyncService._({
    required this._authState,
    required this._moodState,
    required this._homepageState,
    required this._partnerState,
    required this._bucketState,
    required this._gameState,
    required this._driveState,
    required this._profileState,
    sb.SupabaseClient? client,
  }) : _client = client ?? SupabaseService().client {
    _session = RealtimeSyncSession();
    final partnershipBinding = RealtimeTableBinding(
      table: 'partnerships',
      callback: (payload) => _partnershipHandler.handle(payload),
    );
    _unpairedBindings = List.unmodifiable([partnershipBinding]);
    _pairedBindings = List.unmodifiable([
      RealtimeTableBinding(
        table: 'moods',
        callback: (payload) => _moodHandler.handle(payload),
      ),
      partnershipBinding,
      RealtimeTableBinding(
        table: 'missyou',
        callback: (payload) => _missYouHandler.handle(payload),
      ),
      RealtimeTableBinding(
        table: 'bucket_items',
        callback: (payload) => _bucketHandler.handle(payload),
      ),
      RealtimeTableBinding(
        table: 'game_questions',
        callback: (payload) => _gameHandler.handle(payload),
      ),
      RealtimeTableBinding(
        table: 'game_answers',
        callback: (payload) => _gameHandler.handle(payload),
      ),
      RealtimeTableBinding(
        table: 'drive_items',
        callback: (payload) => _driveHandler.handle(payload),
      ),
      RealtimeTableBinding(
        table: 'drive_item_reactions',
        callback: (payload) => _driveHandler.handle(payload),
      ),
      RealtimeTableBinding(
        table: 'user_profiles',
        callback: (payload) => _userProfileHandler.handle(payload),
      ),
    ]);
    _connection = RealtimeSyncConnection(
      client: _client,
      session: _session,
      refreshAll: _refreshAll,
      syncDrive: _syncDrive,
      bindingsForMode: _bindingsForCurrentMode,
    );
  }

  final AuthState _authState;
  final PartnerState _partnerState;
  final MoodState Function() _moodState;
  final HomepageState Function() _homepageState;
  final BucketState Function() _bucketState;
  final GameState Function() _gameState;
  final DriveState Function() _driveState;
  final ProfileState Function() _profileState;
  final sb.SupabaseClient _client;

  late final RealtimeSyncSession _session;
  MoodRealtimeHandler? _moodHandlerCache;
  RefetchRealtimeHandler? _partnershipHandlerCache;
  MissYouRealtimeHandler? _missYouHandlerCache;
  BucketRealtimeHandler? _bucketHandlerCache;
  GameRealtimeHandler? _gameHandlerCache;
  DriveRealtimeHandler? _driveHandlerCache;
  RefetchRealtimeHandler? _userProfileHandlerCache;
  late final List<RealtimeTableBinding> _unpairedBindings;
  late final List<RealtimeTableBinding> _pairedBindings;
  late final RealtimeSyncConnection _connection;

  MoodRealtimeHandler get _moodHandler => _moodHandlerCache ??=
      MoodRealtimeHandler(session: _session, moodState: _moodState());

  RefetchRealtimeHandler get _partnershipHandler =>
      _partnershipHandlerCache ??= RefetchRealtimeHandler(
        session: _session,
        isRelevant: _session.isRelevantPartnership,
        refetch: () async {
          BaseRepository.clearPartnershipCache();
          if (_session.mode == RealtimeSyncMode.unpaired) {
            await _authState.fetchInvitations();
          }
          await _partnerState.refreshFromRealtime();
          await _authState.refreshPartnershipFromRealtime();
          await _profileState().refreshFromRealtime();
        },
      );

  MissYouRealtimeHandler get _missYouHandler =>
      _missYouHandlerCache ??= MissYouRealtimeHandler(
        session: _session,
        homepageState: _homepageState(),
      );

  BucketRealtimeHandler get _bucketHandler =>
      _bucketHandlerCache ??= BucketRealtimeHandler(
        session: _session,
        bucketState: _bucketState(),
      );

  GameRealtimeHandler get _gameHandler =>
      _gameHandlerCache ??= GameRealtimeHandler(
        session: _session,
        gameState: _gameState(),
      );

  DriveRealtimeHandler get _driveHandler =>
      _driveHandlerCache ??= DriveRealtimeHandler(
        session: _session,
        driveState: _driveState(),
      );

  RefetchRealtimeHandler get _userProfileHandler =>
      _userProfileHandlerCache ??= RefetchRealtimeHandler(
        session: _session,
        isRelevant: (payload) =>
            payload.eventType.name == 'update' &&
            _session.isRelevantUserProfile(payload),
        refetch: () async {
          BaseRepository.clearPartnershipCache();
          await _profileState().loadProfile(force: true);
          await _partnerState.refreshFromRealtime();
          await _authState.refreshPartnershipFromRealtime();
        },
      );

  List<RealtimeTableBinding> _bindingsForCurrentMode() {
    switch (_session.mode) {
      case RealtimeSyncMode.unauthenticated:
        return const [];
      case RealtimeSyncMode.unpaired:
        return _unpairedBindings;
      case RealtimeSyncMode.paired:
        return _pairedBindings;
    }
  }

  bool _started = false;
  bool _disposed = false;

  void suppress() {
    AnsiLogger.realtime('suppress() - pausing event processing');
    _session.suppressProcessing = true;
    _gameHandlerCache?.clear();
    _moodHandlerCache?.clear();
    _driveHandlerCache?.clear();
  }

  void resume({bool refresh = true}) {
    _session.suppressProcessing = false;
    AnsiLogger.realtime(
        'resume() - resumed event processing, refresh=$refresh');
    if (refresh) {
      unawaited(_refreshAll());
    }
  }

  void beginExternalActivity() => _connection.beginExternalActivity();

  void endExternalActivity() => _connection.endExternalActivity();

  Future<void> refreshChannel() async {
    AnsiLogger.realtime(
        'refreshChannel() - replacing channel to drop stale events');
    await _connection.unsubscribe();
    if (!_disposed && _connection.foreground && _session.userId != null) {
      await _connection.subscribe(refreshAfterSubscribe: true);
    }
  }

  void start() {
    if (_started || _disposed) return;

    _started = true;
    AnsiLogger.realtime('start() - service started, userId=${_session.userId}');
    _connection.start();
  }

  void configure({
    required int? userId,
    required int? partnerId,
    required int? partnershipId,
  }) {
    if (_disposed) return;

    final wasSignedOut = _connection.signedOut;
    final previousMode = _session.mode;
    final previousPartnerId = _session.partnerId;
    final previousPartnershipId = _session.partnershipId;
    final changed = (wasSignedOut && userId != null) ||
        _session.userId != userId ||
        _session.partnerId != partnerId ||
        _session.partnershipId != partnershipId;
    if (!changed) return;

    _connection.resetRetryCounters();
    _connection.resetExternalActivity();
    _session.userId = userId;
    _session.partnerId = partnerId;
    _session.partnershipId = partnershipId;
    if (userId != null) {
      _connection.handleSignedIn();
    }

    _session.configGeneration++;
    _gameHandlerCache?.clear();
    _moodHandlerCache?.clear();
    _partnershipHandlerCache?.clear();
    _driveHandlerCache?.clear();
    _userProfileHandlerCache?.clear();

    AnsiLogger.realtime(
        'configure() - CHANGE: userId=$userId partnerId=$partnerId partnershipId=$partnershipId mode=${_session.mode} foreground=${_connection.foreground}');

    if (_connection.usePollingFallback) {
      _connection.deactivatePollingFallback();
    }

    if (userId == null) {
      AnsiLogger.realtime('configure() - no user, disconnecting');
      _connection.handleSignedOut();
      _profileState().clearPartnerProfile();
      return;
    }

    final modeChanged = previousMode != _session.mode;
    if (_session.mode == RealtimeSyncMode.unpaired) {
      _profileState().clearPartnerProfile();
    } else if (previousPartnerId != partnerId ||
        previousPartnershipId != partnershipId) {
      unawaited(_profileState().loadProfile(force: true));
    }

    if (modeChanged) {
      unawaited(_connection.unsubscribe());
    }

    if (_connection.foreground) {
      _connection.scheduleReconnect(refreshAfterSubscribe: modeChanged);
    }
  }

  Future<void> _refreshAll() async {
    final mode = _session.mode;
    if (mode == RealtimeSyncMode.unauthenticated) return;

    if (mode == RealtimeSyncMode.unpaired) {
      AnsiLogger.realtime('_refreshAll() - refreshing unpaired states');
      await Future.wait([
        _authState.fetchInvitations(),
        _partnerState.refreshFromRealtime(),
        _authState.refreshPartnershipFromRealtime(),
      ]);
      AnsiLogger.realtime('_refreshAll() - done (unpaired)');
      return;
    }

    AnsiLogger.realtime('_refreshAll() - refreshing all states');
    BaseRepository.clearPartnershipCache();
    await Future.wait([
      _moodState().refreshFromRealtime(),
      _homepageState().refreshFromRealtime(),
      _partnerState.refreshFromRealtime(),
      _authState.refreshPartnershipFromRealtime(),
      _bucketState().refreshFromRealtime(),
      _gameState().refreshFromRealtime(),
      _driveState().refreshFromRealtime(),
      _profileState().refreshFromRealtime(),
    ]);
    AnsiLogger.realtime('_refreshAll() - done');
  }

  Future<void> _syncDrive() async {
    if (_session.mode != RealtimeSyncMode.paired) {
      await _refreshAll();
      return;
    }
    AnsiLogger.realtime('_syncDrive() - refreshing drive after external activity');
    await _driveState().refreshFromRealtime();
  }

  Future<void> dispose() async {
    if (_disposed) return;

    _disposed = true;
    _gameHandlerCache?.clear();
    _moodHandlerCache?.clear();
    _partnershipHandlerCache?.dispose();
    _driveHandlerCache?.dispose();
    _userProfileHandlerCache?.dispose();
    await _connection.dispose();
  }
}
