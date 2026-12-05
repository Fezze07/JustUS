import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:justus/all_imports.dart';

/// Custom CacheManager for R2 media files.
/// Intercepts the R2 filename path (e.g. "uploads/42/image/uuid.jpg"),
/// fetches a fresh signed URL via the backend, then downloads
/// and caches the file locally.
///
/// Every protected media type (images, thumbnails, and the future video/audio
/// consumers) shares this one policy. `flutter_cache_manager` enforces it:
/// entries unused for [stalePeriod] are deleted and, above [maxObjects], the
/// least-recently-used files are evicted first.
class MediaCacheManager extends CacheManager with ImageCacheManager {
  static const key = 'justus_media_cache';

  /// Retention window for the shared protected-media cache.
  static const Duration stalePeriod = Duration(days: 30);

  /// Upper bound on cached media objects (LRU eviction above this).
  static const int maxObjects = 300;

  /// Cache keys held by a consumer; cleanup must not evict them.
  static final Map<String, int> pinnedKeys = <String, int>{};

  static final MediaCacheManager _instance = MediaCacheManager._();
  factory MediaCacheManager() => _instance;

  MediaCacheManager._()
      : super(Config(
          key,
          stalePeriod: stalePeriod,
          maxNrOfCacheObjects: maxObjects,
          repo: _MediaCacheInfoRepository(),
          fileService: _R2FileService(),
        ));
}

/// Excludes pinned entries from the LRU and stale-period cleanup that
/// `flutter_cache_manager` performs on its own.
class _MediaCacheInfoRepository extends JsonCacheInfoRepository {
  _MediaCacheInfoRepository() : super(databaseName: MediaCacheManager.key);

  bool _isPinned(CacheObject object) =>
      MediaCacheManager.pinnedKeys.containsKey(object.key);

  @override
  Future<List<CacheObject>> getObjectsOverCapacity(int capacity) async =>
      (await super.getObjectsOverCapacity(capacity))
          .where((object) => !_isPinned(object))
          .toList();

  @override
  Future<List<CacheObject>> getOldObjects(Duration maxAge) async =>
      (await super.getOldObjects(maxAge))
          .where((object) => !_isPinned(object))
          .toList();
}

/// Custom FileService: if the "URL" is an R2 filename (starts with "uploads/"),
/// exchange it for a fresh signed URL before downloading.
class _R2FileService extends HttpFileService {
  final _media = MediaService();

  @override
  Future<FileServiceResponse> get(String url,
      {Map<String, String>? headers}) async {
    // Path validation: Must be a bare R2 key (uploads/ | profile/)
    // with a minimum length to be a valid R2 path (e.g., "uploads/1/a.jpg" = 14 chars)
    final prefixes = ['uploads/', 'profile/'];
    final isBareKey = !url.startsWith('http') &&
        prefixes.any((p) => url.startsWith(p)) &&
        url.length > 10;
    if (isBareKey) {
      final signedUrl = await _media.getDownloadUrl(url);
      if (signedUrl != null) {
        return super
            .get(signedUrl, headers: {...?headers, ...ApiService.authHeaders});
      }
    }

    return super.get(url, headers: headers);
  }
}
