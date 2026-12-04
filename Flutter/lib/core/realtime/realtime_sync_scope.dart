import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'package:justus/all_imports.dart';

typedef RealtimeSyncIdentity = ({
  int? userId,
  int? partnerId,
  int? partnershipId
});

/// Merges `AuthState` and `PartnerState` into the identity `configure()` needs.
///
/// A pending cancellation is invisible to `v_active_partnership` (the view
/// keeps only `accepted` rows), so both states lose the pair while the request
/// is still reversible. Falling back to `PartnerState.cancellation` keeps the
/// Realtime subscription bound to that partnership until the requester
/// restores it or the partner accepts it (28.6).
RealtimeSyncIdentity resolveRealtimeIdentity(
    AuthState authState, PartnerState partnerState) {
  final info = partnerState.partnershipInfo;
  final hasAcceptedInfo = info != null &&
      info.status == 'accepted' &&
      info.partnershipId != null &&
      info.partnershipId! > 0 &&
      info.partner != null;
  final hasAuthPartnership = authState.partnerId != null &&
      authState.partnershipId != null &&
      authState.partnershipId! > 0;

  var resolvedPartnershipId = info != null
      ? (hasAcceptedInfo ? info.partnershipId : null)
      : (hasAuthPartnership ? authState.partnershipId : null);
  var resolvedPartnerId = info != null
      ? (hasAcceptedInfo ? info.partner!.id : null)
      : (resolvedPartnershipId != null ? authState.partnerId : null);

  final cancellation = partnerState.cancellation;
  if (resolvedPartnershipId == null &&
      cancellation != null &&
      cancellation.partnershipId > 0) {
    resolvedPartnershipId = cancellation.partnershipId;
    resolvedPartnerId = cancellation.partnerId;
  }

  return (
    userId: authState.userId,
    partnerId: resolvedPartnerId,
    partnershipId: resolvedPartnershipId,
  );
}

class RealtimeSyncScope extends StatefulWidget {
  const RealtimeSyncScope({super.key, required this.child, this.client});

  final Widget child;
  final sb.SupabaseClient? client;

  @override
  State<RealtimeSyncScope> createState() => _RealtimeSyncScopeState();
}

class _RealtimeSyncScopeState extends State<RealtimeSyncScope> {
  RealtimeSyncService? _service;
  bool _configureScheduled = false;
  RealtimeSyncIdentity _configuredIdentity =
      (userId: null, partnerId: null, partnershipId: null);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_service != null) return;

    final authState = context.read<AuthState>();
    final moodState = context.read<MoodState>();
    final homepageState = context.read<HomepageState>();
    final partnerState = context.read<PartnerState>();
    final bucketState = context.read<BucketState>();
    final gameState = context.read<GameState>();
    final driveState = context.read<DriveState>();
    final profileState = context.read<ProfileState>();

    _service = RealtimeSyncService(
      authState: authState,
      moodState: moodState,
      homepageState: homepageState,
      partnerState: partnerState,
      bucketState: bucketState,
      gameState: gameState,
      driveState: driveState,
      profileState: profileState,
      client: widget.client,
    )..start();

    authState.onClearFeatureStates = () {
      partnerState.clear();
      moodState.clear();
      homepageState.clear();
      bucketState.clear();
      gameState.clear();
      driveState.clear();
      profileState.clear();
    };
    AnsiLogger.realtime('RealtimeSyncScope created');
  }

  @override
  Widget build(BuildContext context) {
    return Consumer2<AuthState, PartnerState>(
      builder: (context, authState, partnerState, child) {
        final identity = resolveRealtimeIdentity(authState, partnerState);
        if (!_configureScheduled && identity != _configuredIdentity) {
          _configureScheduled = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _configureScheduled = false;
            if (!mounted) return;

            final latest = resolveRealtimeIdentity(authState, partnerState);
            if (latest == _configuredIdentity) return;

            _configuredIdentity = latest;
            AnsiLogger.realtime(
                'configure called - userId=${latest.userId} partnerId=${latest.partnerId} partnershipId=${latest.partnershipId}');
            _service?.configure(
              userId: latest.userId,
              partnerId: latest.partnerId,
              partnershipId: latest.partnershipId,
            );
          });
        }

        return Provider<RealtimeSyncService>.value(
          value: _service!,
          child: child,
        );
      },
      child: widget.child,
    );
  }

  @override
  void dispose() {
    final service = _service;
    _service = null;
    if (service != null) {
      unawaited(service.dispose());
    }
    super.dispose();
  }
}
