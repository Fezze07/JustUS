import 'dart:async';

import 'package:justus/all_imports.dart';

/// Owns the partnership data access and the canonical partnership snapshot:
/// the pending invitation lists, their overlap-safe refresh, the partner
/// identity/persistence writes, and the serialized partnership RPCs.
///
/// [AuthState] and [PartnerState] share one coordinator in production: both
/// read the canonical identity/full response through it, only this class writes
/// partner identity to `StorageService`, and every partnership fetch,
/// transition and refresh runs through [serialize] so they cannot interleave.
class PartnershipCoordinator {
  PartnershipCoordinator({
    required this._repo,
    required this._isLoggedIn,
    required this._isLoggingOut,
    required this._onInvitationsChanged,
  });

  final PartnershipRepository _repo;
  final bool Function() _isLoggedIn;
  final bool Function() _isLoggingOut;
  final void Function() _onInvitationsChanged;

  List<PartnershipInvitation> _sentInvitations = [];
  List<PartnershipInvitation> _receivedInvitations = [];
  int _invitationsGeneration = 0;

  int? _partnerId;
  int? _partnershipId;
  String? _partnerDisplayName;
  PartnershipResponse? _partnershipInfo;
  bool _partnershipInfoFromServer = false;
  PartnershipCancellation? _cancellation;
  int _generation = 0;
  final Set<void Function()> _partnershipListeners = {};
  final Object _lockZoneKey = Object();
  Future<void>? _serializedTail;

  List<PartnershipInvitation> get sentInvitations => _sentInvitations;
  List<PartnershipInvitation> get receivedInvitations => _receivedInvitations;

  int? get partnerId => _partnerId;
  int? get partnershipId => _partnershipId;
  String? get partnerDisplayName => _partnerDisplayName;
  PartnershipResponse? get partnershipInfo => _partnershipInfo;
  PartnershipCancellation? get cancellation => _cancellation;
  int get generation => _generation;

  void addPartnershipListener(void Function() listener) {
    _partnershipListeners.add(listener);
  }

  void removePartnershipListener(void Function() listener) {
    _partnershipListeners.remove(listener);
  }

  void _notifyPartnershipChanged() {
    for (final listener in List.of(_partnershipListeners)) {
      listener();
    }
  }

  Future<T> serialize<T>(Future<T> Function() action) async {
    if (Zone.current[_lockZoneKey] == this) {
      return action();
    }
    final previous = _serializedTail;
    final done = Completer<void>();
    _serializedTail = done.future;
    if (previous != null) {
      await previous;
    }
    try {
      return await runZoned(
        action,
        zoneValues: {_lockZoneKey: this},
      );
    } finally {
      done.complete();
      if (identical(_serializedTail, done.future)) {
        _serializedTail = null;
      }
    }
  }

  void restoreIdentity({
    int? partnerId,
    int? partnershipId,
    String? partnerDisplayName,
  }) {
    _partnerId = partnerId;
    _partnershipId = partnershipId;
    _partnerDisplayName = partnerDisplayName;
  }

  Future<void> setPartner({
    required int partnerId,
    required String displayName,
    int? partnershipId,
  }) {
    return serialize(() async {
      final changed = _partnerId != partnerId ||
          _partnershipId != partnershipId ||
          _partnerDisplayName != displayName;
      _partnerId = partnerId;
      _partnerDisplayName = displayName;
      _partnershipId = partnershipId;
      final info = _partnershipInfo;
      final infoMatches = info != null &&
          info.status == 'accepted' &&
          info.partner?.id == partnerId &&
          info.partnershipId == partnershipId;
      if (!infoMatches) {
        _partnershipInfo = PartnershipResponse(
          success: true,
          status: 'accepted',
          partnershipId: partnershipId,
          partner: User(id: partnerId, displayName: displayName),
        );
        _partnershipInfoFromServer = false;
      } else if (info.partner!.username != displayName) {
        _partnershipInfo = info.copyWith(
          partner: info.partner!.copyWith(displayName: displayName),
        );
      }
      if (changed) {
        await StorageService.savePartner(partnerId, displayName);
        if (partnershipId != null && partnershipId > 0) {
          await StorageService.savePartnershipId(partnershipId);
        }
      }
      _notifyPartnershipChanged();
    });
  }

  Future<void> applyPartnership(
    PartnershipResponse value, {
    int? generation,
  }) {
    return serialize(() async {
      if (generation != null && generation != _generation) return;
      final previousPartner = _partnershipInfo?.partner;
      final previousFromServer = _partnershipInfoFromServer;
      final previousPartnershipId = _partnershipInfo?.partnershipId;
      final oldPartnerId = _partnerId;
      final oldPartnershipId = _partnershipId;
      final oldPartnerDisplayName = _partnerDisplayName;
      _partnershipInfo = value;
      _partnershipInfoFromServer = true;
      final accepted = value.status == 'accepted' && value.partner != null;
      final pid = value.partnershipId;
      final validPid = pid != null && pid > 0 ? pid : null;
      if (accepted) {
        _partnerId = value.partner!.id;
        _partnerDisplayName = value.partner!.username;
        _partnershipId = validPid;
      } else {
        _partnerId = null;
        _partnershipId = null;
        _partnerDisplayName = null;
      }
      final dissolved = previousFromServer &&
          previousPartner != null &&
          (value.partner == null ||
              (value.partnershipId != null &&
                  previousPartnershipId != null &&
                  value.partnershipId != previousPartnershipId));
      if (dissolved) {
        await MediaCacheService().clear();
      }
      if (accepted) {
        final changed = oldPartnerId != _partnerId ||
            oldPartnershipId != _partnershipId ||
            oldPartnerDisplayName != _partnerDisplayName;
        final lostPartnershipId =
            oldPartnershipId != null && _partnershipId == null;
        if (lostPartnershipId) {
          await clearPartnerStorage();
        }
        if (changed || lostPartnershipId) {
          await StorageService.savePartner(_partnerId!, _partnerDisplayName!);
          if (_partnershipId != null) {
            await StorageService.savePartnershipId(_partnershipId!);
          }
        }
      } else {
        final hadIdentity = oldPartnerId != null ||
            oldPartnershipId != null ||
            oldPartnerDisplayName != null;
        if (hadIdentity || await _hasStoredIdentity()) {
          await clearPartnerStorage();
        }
      }
      _notifyPartnershipChanged();
    });
  }

  void applyCancellation(
    PartnershipCancellation? value, {
    int? generation,
  }) {
    if (generation != null && generation != _generation) return;
    _cancellation = value;
    _notifyPartnershipChanged();
  }

  static Future<void> clearPartnerStorage() => StorageService.clearPartner();

  Future<void> clearPartnerStorageForProfile() => serialize(() async {
        if (_partnershipInfoFromServer &&
            (_partnerId != null || _partnershipId != null)) {
          return;
        }
        if (await _hasStoredIdentity()) {
          await clearPartnerStorage();
        }
      });

  Future<bool> _hasStoredIdentity() async {
    if (await StorageService.getPartnerId() != null) return true;
    if (await StorageService.getPartnershipId() != null) return true;
    return await StorageService.getPartnerDisplayName() != null;
  }

  void clearPartnership() {
    _generation++;
    _partnerId = null;
    _partnershipId = null;
    _partnerDisplayName = null;
    _partnershipInfo = null;
    _partnershipInfoFromServer = false;
    _cancellation = null;
    _notifyPartnershipChanged();
  }

  /// Fetches the pending invitations in one RPC and splits them into the sent
  /// and received lists. Responses that arrive after a newer request started,
  /// or after logout, are dropped so an older snapshot cannot overwrite a newer
  /// one.
  Future<void> fetchInvitations() async {
    final generation = ++_invitationsGeneration;
    try {
      if (!_isLoggedIn() || _isLoggingOut()) return;

      final result = await _repo.getPendingInvitations();
      if (generation != _invitationsGeneration ||
          !_isLoggedIn() ||
          _isLoggingOut()) {
        return;
      }
      final invitations = result.valueOrNull;
      if (invitations != null) {
        final sent = <PartnershipInvitation>[];
        final received = <PartnershipInvitation>[];
        for (final inv in invitations) {
          if (inv.isReceived) {
            received.add(inv);
          } else {
            sent.add(inv);
          }
        }
        _sentInvitations = sent;
        _receivedInvitations = received;
        _onInvitationsChanged();
      }
    } catch (e) {
      AnsiLogger.error('fetchInvitations error: $e', tag: 'AuthState');
    }
  }

  /// Drops the buffered invitations and partnership state and invalidates any
  /// in-flight refresh so a response settling after logout cannot repopulate
  /// them.
  void reset() {
    _invitationsGeneration++;
    _sentInvitations = [];
    _receivedInvitations = [];
    clearPartnership();
  }

  Future<ResultWrapper<Map<String, dynamic>>> inviteUser(
          String email, String partnershipCode) =>
      _repo.inviteUser(email, partnershipCode);

  Future<ResultWrapper<void>> inviteUnregistered(String email) =>
      _repo.inviteUnregisteredPartner(email);

  Future<ResultWrapper<void>> accept(int invitationId) =>
      _repo.acceptPartnerRequest(invitationId);

  Future<ResultWrapper<void>> reject(int invitationId) =>
      _repo.rejectPartnerRequest(invitationId);

  Future<ResultWrapper<PartnershipResponse>> fetchPartnershipResult() =>
      _repo.getPartnership();

  Future<ResultWrapper<PartnershipCancellation?>> fetchCancellationResult() =>
      _repo.getCancellation();

  Future<ResultWrapper<void>> requestCancellation(int partnershipId) =>
      _repo.requestCancellation(partnershipId);

  Future<ResultWrapper<void>> revertCancellation(int partnershipId) =>
      _repo.revertCancellation(partnershipId);

  Future<ResultWrapper<Map<String, dynamic>>> acceptCancellation(
          int partnershipId) =>
      _repo.acceptCancellation(partnershipId);

  Future<ResultWrapper<void>> completeCoupleOnboarding({
    required int partnershipId,
    required String coupleEmojis,
    required DateTime anniversaryDate,
  }) =>
      _repo.completeCoupleOnboarding(
        partnershipId: partnershipId,
        coupleEmojis: coupleEmojis,
        anniversaryDate: anniversaryDate,
      );

  /// Returns the active partnership, or throws the repository failure so
  /// callers can log/report it instead of treating it as "no partner".
  Future<PartnershipResponse> fetchPartnership() async {
    final result = await _repo.getPartnership();
    if (result is Success<PartnershipResponse>) return result.value;
    throw result;
  }
}
