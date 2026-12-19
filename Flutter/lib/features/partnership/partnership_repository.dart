import 'dart:async';

import 'package:justus/all_imports.dart';

class PartnershipRepository extends BaseRepository {
  final ApiService _api;

  // Cache for the active partnership to avoid duplicate parallel DB calls
  static Future<Map<String, dynamic>?>? _activePartnershipFuture;
  static int? _activePartnershipUserId;

  static void clearPartnershipCache() {
    _activePartnershipFuture = null;
    _activePartnershipUserId = null;
  }

  @override
  Future<Map<String, dynamic>?> getActivePartnership() async {
    final currentUid = await getUserId();

    if (_activePartnershipFuture != null &&
        _activePartnershipUserId == currentUid) {
      return _activePartnershipFuture;
    }

    clearPartnershipCache();
    _activePartnershipUserId = currentUid;

    final future = () async {
      try {
        return await sbClient
            .from('v_active_partnership')
            .select()
            .maybeSingle();
      } catch (e) {
        _activePartnershipFuture = null;
        rethrow;
      }
    }();

    _activePartnershipFuture = future;
    return future;
  }

  PartnershipRepository({super.sbClient, ApiService? api})
      : _api = api ?? ApiService();

  Future<ResultWrapper<Map<String, dynamic>>> inviteUser(
      String email, String partnershipCode) async {
    return _api.inviteUser({
      'email': email,
      'partnershipCode': partnershipCode,
    });
  }

  Future<ResultWrapper<PartnershipResponse>> getPartnership() async {
    return tryCall(() async {
      final data = await getActivePartnership();

      if (data == null) {
        return PartnershipResponse(success: true);
      }

      return PartnershipResponse.fromJson(data);
    });
  }

  Future<ResultWrapper<User>> fetchPartnerProfile() async {
    final result = await getPartnership();
    switch (result) {
      case Success<PartnershipResponse>(:final value):
        final partner = value.partner;
        if (partner == null) {
          return const GenericError(
            details: AppError(
              code: ErrorCodes.localPartnerNotFound,
              message: 'No partner',
            ),
          );
        }

        return Success(partner);
      case GenericError<PartnershipResponse>(
          :final code,
          :final message,
          :final details
        ):
        return GenericError<User>(
          code: code,
          message: message,
          details: details,
        );
      case NetworkError<PartnershipResponse>(:final message):
        return NetworkError<User>(message: message);
    }
  }

  Future<ResultWrapper<void>> inviteUnregisteredPartner(String email) async {
    final result = await _api.inviteUnregisteredPartner({
      'email': email.trim(),
    });
    return result.map((_) {});
  }

  Future<ResultWrapper<void>> acceptPartnerRequest(int partnershipId) async {
    BaseRepository.clearPartnershipCache();
    return tryCall(() async {
      await sbClient.rpc('partnership_accept', params: {
        'p_partnership_id': partnershipId,
      });

      unawaited(notifyPartnerOnce(
        notificationKey: 'requestAccepted',
        params: {'partnerName': await StorageService.getUsername() ?? ''},
      ));
    });
  }

  Future<ResultWrapper<void>> rejectPartnerRequest(int partnershipId) async {
    BaseRepository.clearPartnershipCache();
    return tryCall(() async {
      await sbClient.rpc('partnership_reject', params: {
        'p_partnership_id': partnershipId,
      });
    });
  }

  Future<ResultWrapper<void>> updateAnniversaryDate(DateTime date) async {
    BaseRepository.clearPartnershipCache();
    final partnershipResult = await getPartnership();
    if (partnershipResult is! Success<PartnershipResponse>) {
      return const GenericError(
        details: AppError(
          code: ErrorCodes.apiValidation007,
          message: 'No active partnership',
        ),
      );
    }
    final partnershipId = partnershipResult.value.partnershipId;
    if (partnershipId == null) {
      return const GenericError(
        details: AppError(
          code: ErrorCodes.dbNotFound001,
          message: 'Partnership ID not found',
        ),
      );
    }

    return tryCall(() async {
      await sbClient.rpc('partnership_update_anniversary_date', params: {
        'p_partnership_id': partnershipId,
        'p_anniversary_date': AppDateUtils.formatToYMD(date),
      });
      BaseRepository.clearPartnershipCache();
    });
  }

  Future<ResultWrapper<void>> updateCoupleEmojis(String emojis) async {
    BaseRepository.clearPartnershipCache();
    return withPartnership((partnershipId) async {
      await sbClient.rpc('partnership_update_couple_emojis', params: {
        'p_partnership_id': partnershipId,
        'p_couple_emojis': emojis,
      });
      BaseRepository.clearPartnershipCache();
    });
  }

  Future<ResultWrapper<void>> completeCoupleOnboarding({
    required int partnershipId,
    required String coupleEmojis,
    required DateTime anniversaryDate,
  }) async {
    BaseRepository.clearPartnershipCache();
    return tryCall(() async {
      await sbClient.rpc('partnership_complete_onboarding', params: {
        'p_partnership_id': partnershipId,
        'p_couple_emojis': coupleEmojis,
        'p_anniversary_date': AppDateUtils.formatToYMD(anniversaryDate),
      });
      BaseRepository.clearPartnershipCache();
    });
  }

  Future<ResultWrapper<List<PartnershipInvitation>>>
      getPendingInvitations() async {
    return tryCall(() async {
      final data = await sbClient.rpc('partnership_get_pending_invitations');
      final rows = (data as List<dynamic>).cast<Map<String, dynamic>>();

      return rows.map(PartnershipInvitation.fromJson).toList();
    });
  }

  Future<ResultWrapper<void>> requestCancellation(int partnershipId) async {
    BaseRepository.clearPartnershipCache();
    return tryCall(() async {
      await sbClient.rpc('partnership_request_cancel', params: {
        'p_partnership_id': partnershipId,
      });

      unawaited(notifyPartnerOnce(
        notificationKey: 'cancellationRequested',
        params: {'partnerName': await StorageService.getUsername() ?? ''},
      ));
    });
  }

  Future<ResultWrapper<void>> revertCancellation(int partnershipId) async {
    BaseRepository.clearPartnershipCache();
    return tryCall(() async {
      await sbClient.rpc('partnership_cancel_revert', params: {
        'p_partnership_id': partnershipId,
      });

      unawaited(notifyPartnerOnce(
        notificationKey: 'cancellationDeclined',
        params: {'partnerName': await StorageService.getUsername() ?? ''},
      ));
    });
  }

  Future<ResultWrapper<Map<String, dynamic>>> acceptCancellation(
      int partnershipId) async {
    BaseRepository.clearPartnershipCache();
    return _api.acceptPartnershipCancellation(partnershipId: partnershipId);
  }

  Future<ResultWrapper<PartnershipCancellation?>> getCancellation() async {
    return tryCall(() async {
      final data = await sbClient.rpc('partnership_get_cancellation');
      if (data == null) {
        return null;
      }
      final rows = data as List<dynamic>;
      if (rows.isEmpty) {
        return null;
      }
      final row = rows.first as Map<String, dynamic>;
      return PartnershipCancellation.fromJson(row);
    });
  }
}
