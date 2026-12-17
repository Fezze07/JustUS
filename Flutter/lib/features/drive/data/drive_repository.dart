import 'dart:async';
import 'dart:io' as dart_io;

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
          .from('v_drive_active_items')
          .select()
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .range(offset, offset + limit - 1)
          .toList();

      return data.map((d) => DriveItem.fromJson(d)).toList();
    });
  }

  Future<ResultWrapper<List<int>>> fetchActiveDriveItemIds({
    int limit = drivePageSize,
    int offset = 0,
  }) async {
    return tryCall(() async {
      final data = await sbClient
          .from('v_drive_active_items')
          .select('id')
          .order('id', ascending: true)
          .range(offset, offset + limit - 1)
          .toList();

      return data.map((d) => (d['id'] as num).toInt()).toList();
    });
  }

  Future<ResultWrapper<List<DriveItem>>> fetchDriveItemsIncremental({
    int limit = drivePageSize,
    int offset = 0,
  }) async {
    return tryCall(() async {
      final lastSyncTimestamp =
          await CacheService.getCheckpoint(CacheService.kDriveItems);
      var query = sbClient.from('v_drive_active_items').select();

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

  /// Soft-deleted Drive items changed since the shared checkpoint, read from
  /// `v_drive_deleted_items` in `updated_at`/`id` order. Reuses
  /// [CacheService.kDriveItems]: no checkpoint (or [CacheService.kCheckpointEmpty])
  /// returns an empty page without querying, and an unparseable checkpoint is an
  /// error rather than an unfiltered history download. Read-only: advancing the
  /// checkpoint stays with the sync coordinator.
  Future<ResultWrapper<List<DriveItemTombstone>>> fetchDeletedDriveItemsIncremental({
    int limit = drivePageSize,
    int offset = 0,
  }) async {
    return tryCall(() async {
      final checkpoint =
          await CacheService.getCheckpoint(CacheService.kDriveItems);

      if (checkpoint == null ||
          checkpoint.isEmpty ||
          checkpoint == CacheService.kCheckpointEmpty) {
        return <DriveItemTombstone>[];
      }

      if (DateTime.tryParse(checkpoint) == null) {
        throw const AppError(
          code: ErrorCodes.apiFail001,
          message: 'Invalid drive checkpoint',
        );
      }

      final data = await sbClient
          .from('v_drive_deleted_items')
          .select('id, name, metadata, updated_at, deleted_at')
          .gte('updated_at', checkpoint)
          .order('updated_at', ascending: true)
          .order('id', ascending: true)
          .range(offset, offset + limit - 1)
          .toList();

      return data.map((d) => DriveItemTombstone.fromJson(d)).toList();
    });
  }

  Future<ResultWrapper<List<DriveItem>>> fetchFavoriteDriveItems({
    int limit = drivePageSize,
    int offset = 0,
  }) async {
    return tryCall(() async {
      final data = await sbClient
          .from('v_drive_active_items')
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
  Future<ResultWrapper<DriveChangeProbe>> fetchChangeProbe() {
    return tryCall(() async {
      final data = await sbClient.rpc('drive_change_probe');
      final row = (data as List<dynamic>).first as Map<String, dynamic>;

      return DriveChangeProbe(
        maxUpdatedAt: row['max_updated_at']?.toString(),
        itemCount: (row['item_count'] as num?)?.toInt(),
      );
    });
  }

  Future<ResultWrapper<DriveChangeProbe>> fetchFavoriteChangeProbe() {
    return tryCall(() async {
      final data = await sbClient.rpc('favorites_change_probe');
      final row = (data as List<dynamic>).first as Map<String, dynamic>;

      return DriveChangeProbe(
        maxUpdatedAt: row['max_updated_at']?.toString(),
        itemCount: (row['item_count'] as num?)?.toInt(),
      );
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
