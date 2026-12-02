import 'dart:async';
import 'dart:io' as dart_io;

import 'package:supabase_flutter/supabase_flutter.dart' hide User;

import 'package:justus/all_imports.dart';

class DriveRepository extends BaseRepository {
  static const int drivePageSize = 30;

  final MediaService _mediaService;

  DriveRepository({super.sbClient, MediaService? mediaService})
      : _mediaService = mediaService ?? MediaService();

  Future<ResultWrapper<List<DriveItem>>> fetchDriveItems({
    int limit = drivePageSize,
    int offset = 0,
  }) async {
    return tryCall(() async {
      final data = await sbClient
          .from('v_drive_dashboard')
          .select()
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .range(offset, offset + limit - 1)
          .toList();

      return data.map((d) => DriveItem.fromJson(d)).toList();
    });
  }

  Future<ResultWrapper<List<DriveItem>>> fetchDriveItemsIncremental({
    int limit = drivePageSize,
    int offset = 0,
  }) async {
    return tryCall(() async {
      final lastSyncTimestamp =
          await CacheService.getCheckpoint(CacheService.kDriveItems);
      var query = sbClient.from('v_drive_dashboard').select();

      if (lastSyncTimestamp != null &&
          lastSyncTimestamp.isNotEmpty &&
          lastSyncTimestamp != CacheService.kCheckpointEmpty) {
        query = query.gte('updated_at', lastSyncTimestamp);
      }

      final data = await query
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .range(offset, offset + limit - 1)
          .toList();

      return data.map((d) => DriveItem.fromJson(d)).toList();
    });
  }

  Future<ResultWrapper<List<DriveItem>>> fetchFavoriteDriveItems({
    int limit = drivePageSize,
    int offset = 0,
  }) async {
    return tryCall(() async {
      final data = await sbClient
          .from('v_drive_dashboard')
          .select()
          .eq('is_favorite', true)
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .range(offset, offset + limit - 1)
          .toList();

      return data.map((d) => DriveItem.fromJson(d)).toList();
    });
  }

  /// One round trip for the whole revalidation gate: newest `updated_at` +
  /// server row count (see `public.drive_change_probe()` and [DriveChangeProbe]).
  ///
  /// Falls back to the historical two-request probe (`select(updated_at) … limit
  /// 1` + `count()` on the view) when the function is missing on the server, so
  /// a not-yet-migrated database degrades to "two requests" instead of "the
  /// drive list never revalidates". The fallback self-disables once the function
  /// exists and can be deleted after the migration is deployed everywhere.
  Future<ResultWrapper<DriveChangeProbe>> fetchChangeProbe() {
    return tryCall(() async {
      try {
        final data = await sbClient.rpc('drive_change_probe');
        final row = (data as List<dynamic>).first as Map<String, dynamic>;

        return DriveChangeProbe(
          maxUpdatedAt: row['max_updated_at']?.toString(),
          itemCount: (row['item_count'] as num?)?.toInt(),
        );
      } on PostgrestException catch (e) {
        if (!_isMissingProbeFunction(e)) rethrow;

        AnsiLogger.error(
          'drive_change_probe unavailable, falling back to the view probe',
          tag: 'DriveRepository',
        );

        final maxUpdatedAt = await fetchMaxTimestamp(
          table: 'v_drive_dashboard',
          field: 'updated_at',
        );
        final itemCount = await sbClient.from('v_drive_dashboard').count();

        return DriveChangeProbe(
            maxUpdatedAt: maxUpdatedAt, itemCount: itemCount);
      }
    });
  }

  /// PostgREST answers a call to an unknown RPC with `PGRST202`
  /// ("Could not find the function …"); anything else is a real failure.
  static bool _isMissingProbeFunction(
    PostgrestException e, [
    String functionName = 'drive_change_probe',
  ]) {
    final haystack = [e.code, e.message, e.details]
        .whereType<Object>()
        .map((part) => part.toString())
        .join(' ')
        .toLowerCase();

    return haystack.contains('pgrst202') ||
        haystack.contains('could not find the function') ||
        haystack.contains(functionName);
  }

  Future<ResultWrapper<DriveChangeProbe>> fetchFavoriteChangeProbe() {
    return tryCall(() async {
      try {
        final data = await sbClient.rpc('favorites_change_probe');
        final row = (data as List<dynamic>).first as Map<String, dynamic>;

        return DriveChangeProbe(
          maxUpdatedAt: row['max_updated_at']?.toString(),
          itemCount: (row['item_count'] as num?)?.toInt(),
        );
      } on PostgrestException catch (e) {
        if (!_isMissingProbeFunction(e, 'favorites_change_probe')) rethrow;

        AnsiLogger.error(
          'favorites_change_probe unavailable, falling back to direct probe',
          tag: 'DriveRepository',
        );

        final maxCreatedAt = await fetchMaxTimestamp(
          table: 'favorites',
          field: 'created_at',
        );
        final favoriteCount = await sbClient.from('favorites').count();

        return DriveChangeProbe(
          maxUpdatedAt: maxCreatedAt,
          itemCount: favoriteCount,
        );
      }
    });
  }

  Future<ResultWrapper<DriveItem>> uploadDriveItemToR2({
    required String filePath,
    required MediaType type,
    String? mimeType,
  }) async {
    return withCouple((uid, partnerId) async {
      final file = dart_io.File(filePath);
      final result = await _mediaService.uploadMedia(
        file: file,
        type: type,
        userId: uid,
        partnerId: partnerId,
        mimeType: mimeType,
      );

      if (result == null) {
        throw const AppError(
          code: ErrorCodes.apiFail001,
          message: 'Upload failed',
        );
      }

      unawaited(notifyPartnerOnce(
        notificationKey: 'driveItemAdded',
        params: {'partnerName': await StorageService.getUsername() ?? ''},
      ));

      return DriveItem.fromJson(result);
    });
  }

  Future<ResultWrapper<void>> deleteDriveItem(int id) async {
    final api = ApiService();
    final result = await api.deleteMediaItem(id);

    return switch (result) {
      Success() => const Success(null),
      GenericError(:final message, :final code, :final details) =>
        _isAlreadyDeleted(details)
            ? const Success(null)
            : GenericError(message: message, code: code, details: details),
      NetworkError(:final message) => NetworkError(message: message),
    };
  }

  bool _isAlreadyDeleted(dynamic details) =>
      details is AppError && details.code == ErrorCodes.dbNotFound001;

  Future<ResultWrapper<void>> toggleFavorite(
      int driveItemId, bool isFavorite) async {
    return withUser((uid) async {
      if (isFavorite) {
        await sbClient.from('favorites').insert({
          'user_id': uid,
          'item_id': driveItemId,
        });
      } else {
        await sbClient
            .from('favorites')
            .delete()
            .match({'user_id': uid, 'item_id': driveItemId});
      }
    });
  }

  Future<ResultWrapper<void>> addReaction(
      int driveItemId, String emojiChar) async {
    return withUser((uid) async {
      final emojiId = await sbClient.rpc('emoji_get_or_create', params: {
        'p_emoji_char': emojiChar,
      });

      await sbClient.from('drive_item_reactions').upsert({
        'item_id': driveItemId,
        'user_id': uid,
        'emoji_id': emojiId,
      }, onConflict: 'user_id,item_id');

      unawaited(notifyPartnerOnce(
        notificationKey: 'reactionAdded',
        params: {
          'partnerName': await StorageService.getUsername() ?? '',
          'emojiChar': emojiChar,
        },
      ));
    });
  }
}
