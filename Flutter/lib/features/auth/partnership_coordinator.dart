import 'dart:async';

import 'package:justus/all_imports.dart';

/// Owns the partnership data access that is not UI state: the pending
/// invitation lists, their overlap-safe refresh, and the invite/accept/reject
/// RPCs.
///
/// [AuthState] keeps the user-visible partner fields, the storage writes and the
/// messages, and remains the public facade.
class PartnershipCoordinator {
  PartnershipCoordinator({
    required PartnershipRepository repo,
    required bool Function() isLoggedIn,
    required bool Function() isLoggingOut,
    required void Function() onInvitationsChanged,
  })  : _repo = repo,
        _isLoggedIn = isLoggedIn,
        _isLoggingOut = isLoggingOut,
        _onInvitationsChanged = onInvitationsChanged;

  final PartnershipRepository _repo;
  final bool Function() _isLoggedIn;
  final bool Function() _isLoggingOut;
  final void Function() _onInvitationsChanged;

  List<PartnershipInvitation> _sentInvitations = [];
  List<PartnershipInvitation> _receivedInvitations = [];
  int _invitationsGeneration = 0;

  List<PartnershipInvitation> get sentInvitations => _sentInvitations;
  List<PartnershipInvitation> get receivedInvitations => _receivedInvitations;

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

  /// Drops the buffered invitations and invalidates any in-flight refresh so a
  /// response settling after logout cannot repopulate them.
  void reset() {
    _invitationsGeneration++;
    _sentInvitations = [];
    _receivedInvitations = [];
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

  /// Returns the active partnership, or `null` when the lookup failed or none
  /// exists. A failed lookup never clears the current partner because the
  /// caller applies `null` as "no change".
  Future<PartnershipResponse?> fetchPartnership() async {
    final result = await _repo.getPartnership();
    return result.valueOrNull;
  }
}
