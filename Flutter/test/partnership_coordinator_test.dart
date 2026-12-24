import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';

/// Focused tests for the partnership coordinator extracted from AuthState
/// (34.6): invitation splitting, stale-response protection, reset on logout and
/// RPC delegation.
class _FakePartnershipRepository extends PartnershipRepository {
  ResultWrapper<List<PartnershipInvitation>>? pendingResult;
  Future<ResultWrapper<List<PartnershipInvitation>>> Function()? pending;
  ResultWrapper<PartnershipResponse>? partnershipResult;

  final List<String> invited = [];
  final List<String> invitedEmails = [];
  final List<int> accepted = [];
  final List<int> rejected = [];

  @override
  Future<ResultWrapper<List<PartnershipInvitation>>>
      getPendingInvitations() async {
    final pendingHandler = pending;
    if (pendingHandler != null) return pendingHandler();
    return pendingResult ?? const Success(<PartnershipInvitation>[]);
  }

  @override
  Future<ResultWrapper<PartnershipResponse>> getPartnership() async =>
      partnershipResult ?? Success(PartnershipResponse(success: true));

  @override
  Future<ResultWrapper<Map<String, dynamic>>> inviteUser(
      String email, String partnershipCode) async {
    invited.add('$email|$partnershipCode');
    return const Success(<String, dynamic>{});
  }

  @override
  Future<ResultWrapper<void>> inviteUnregisteredPartner(String email) async {
    invitedEmails.add(email);
    return const Success(null);
  }

  @override
  Future<ResultWrapper<void>> acceptPartnerRequest(int partnershipId) async {
    accepted.add(partnershipId);
    return const Success(null);
  }

  @override
  Future<ResultWrapper<void>> rejectPartnerRequest(int partnershipId) async {
    rejected.add(partnershipId);
    return const Success(null);
  }
}

PartnershipInvitation _invitation(int id, {required bool received}) =>
    PartnershipInvitation(
      id: id,
      status: 'pending',
      createdAt: DateTime.utc(2026),
      partnerId: id + 100,
      partnerDisplayName: 'partner-$id',
      isReceived: received,
    );

PartnershipCoordinator _coordinator(
  _FakePartnershipRepository repo, {
  void Function()? onChanged,
  bool Function()? isLoggedIn,
  bool Function()? isLoggingOut,
}) =>
    PartnershipCoordinator(
      repo: repo,
      isLoggedIn: isLoggedIn ?? () => true,
      isLoggingOut: isLoggingOut ?? () => false,
      onInvitationsChanged: onChanged ?? () {},
    );

void main() {
  test('fetchInvitations splits sent and received and notifies once',
      () async {
    final repo = _FakePartnershipRepository()
      ..pendingResult = Success([
        _invitation(1, received: true),
        _invitation(2, received: false),
        _invitation(3, received: true),
      ]);
    var notifications = 0;

    final coordinator =
        _coordinator(repo, onChanged: () => notifications++);
    await coordinator.fetchInvitations();

    expect(coordinator.receivedInvitations.map((i) => i.id), [1, 3]);
    expect(coordinator.sentInvitations.map((i) => i.id), [2]);
    expect(notifications, 1);
  });

  test('fetchInvitations does nothing without a session', () async {
    final repo = _FakePartnershipRepository()
      ..pendingResult = Success([_invitation(1, received: true)]);

    final coordinator = _coordinator(repo, isLoggedIn: () => false);
    await coordinator.fetchInvitations();

    expect(coordinator.receivedInvitations, isEmpty);
    expect(coordinator.sentInvitations, isEmpty);
  });

  test('a stale overlapping response cannot overwrite a newer one', () async {
    final first = Completer<ResultWrapper<List<PartnershipInvitation>>>();
    final second = Completer<ResultWrapper<List<PartnershipInvitation>>>();
    var calls = 0;
    final repo = _FakePartnershipRepository()
      ..pending = () {
        calls += 1;
        return calls == 1 ? first.future : second.future;
      };
    final coordinator = _coordinator(repo);

    final firstFuture = coordinator.fetchInvitations();
    final secondFuture = coordinator.fetchInvitations();

    second.complete(Success([_invitation(2, received: true)]));
    await secondFuture;

    first.complete(Success([_invitation(1, received: true)]));
    await firstFuture;

    expect(coordinator.receivedInvitations.map((i) => i.id), [2]);
  });

  test('reset clears the lists and drops an in-flight response', () async {
    final gate = Completer<ResultWrapper<List<PartnershipInvitation>>>();
    final repo = _FakePartnershipRepository()..pending = () => gate.future;
    final coordinator = _coordinator(repo);

    final pendingFetch = coordinator.fetchInvitations();
    coordinator.reset();
    gate.complete(Success([_invitation(1, received: true)]));
    await pendingFetch;

    expect(coordinator.receivedInvitations, isEmpty);
    expect(coordinator.sentInvitations, isEmpty);
  });

  test('fetchPartnership returns the payload and propagates failures', () async {
    final repo = _FakePartnershipRepository()
      ..partnershipResult = const GenericError(message: 'offline');
    final coordinator = _coordinator(repo);

    expect(
      () => coordinator.fetchPartnership(),
      throwsA(isA<GenericError<PartnershipResponse>>()),
    );

    repo.partnershipResult = Success(
      PartnershipResponse(
        success: true,
        status: 'accepted',
        partnershipId: 42,
        partner: User(id: 7, displayName: 'Kim'),
      ),
    );

    final partnership = await coordinator.fetchPartnership();
    expect(partnership.partnershipId, 42);
    expect(partnership.partner?.displayName, 'Kim');
  });

  test('invite, accept and reject delegate to the repository', () async {
    final repo = _FakePartnershipRepository();
    final coordinator = _coordinator(repo);

    expect(await coordinator.inviteUser('a@b.c', 'CODE'),
        isA<Success<Map<String, dynamic>>>());
    expect(await coordinator.inviteUnregistered('c@d.e'), isA<Success<void>>());
    expect(await coordinator.accept(7), isA<Success<void>>());
    expect(await coordinator.reject(8), isA<Success<void>>());

    expect(repo.invited, ['a@b.c|CODE']);
    expect(repo.invitedEmails, ['c@d.e']);
    expect(repo.accepted, [7]);
    expect(repo.rejected, [8]);
  });
}
