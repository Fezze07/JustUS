import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import 'package:justus/all_imports.dart';

/// Application-wide entry point for protected media stored on disk.
///
/// Cache keys are stable R2 storage keys (or resolved media URLs); an optional
/// [version] gives updated content its own entry. The underlying
/// [MediaCacheManager] turns bare R2 keys into signed URLs before downloading.
class MediaCacheService {
  static final MediaCacheService _instance = MediaCacheService._();

  factory MediaCacheService() => _instance;

  final BaseCacheManager _cache = MediaCacheManager();

  /// Legacy `DefaultCacheManager` store: protected media no longer writes here
  /// (todo 37.2), but older app versions did, so logout/wipe still empties it.
  final BaseCacheManager _legacyDefaultCache = DefaultCacheManager();

  MediaCacheService._();

  /// Manager used by `CachedNetworkImage` for protected media.
  BaseCacheManager get manager => _cache;

  /// Stable cache identifier for [url], which may be a bare R2 key or an
  /// already-resolved media URL. Resolved URLs are reduced to their R2 key so
  /// every consumer of the same media shares one cache entry.
  String cacheKeyFor(String url, {int? version}) {
    var key = url;
    final uri = Uri.tryParse(url);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      final filename = uri.queryParameters['filename'];
      if (filename != null && filename.isNotEmpty) {
        key = filename;
        version ??= int.tryParse(uri.queryParameters['v'] ?? '');
      }
    }
    return _cacheKey(key, version);
  }

  /// Local [File] for [key], downloading it on a cache miss.
  Future<File> getFile(String key, {int? version}) => _cache.getSingleFile(
        key,
        key: cacheKeyFor(key, version: version),
        headers: ApiService.authHeaders,
      );

  /// Already-cached [File] for [key], or `null` on a miss.
  Future<File?> getCachedFile(String key, {int? version}) async {
    final info =
        await _cache.getFileFromCache(cacheKeyFor(key, version: version));
    return info?.file;
  }

  /// Drops [key] from the cache, including the unversioned entry and the
  /// resolved/versioned URL keys used by older widget code paths.
  Future<void> invalidate(String? key, {int? version}) async {
    if (key == null || key.isEmpty) return;
    final keys = {
      cacheKeyFor(key, version: version),
      cacheKeyFor(key),
      ApiService.resolveProtectedMediaUrl(key),
      ApiService.versionedMediaUrl(key, version),
    };
    for (final cacheKey in keys) {
      if (cacheKey == null) continue;
      try {
        await _cache.removeFile(cacheKey);
      } catch (e) {
        AnsiLogger.error('media cache invalidation failed: $e',
            tag: 'MediaCache');
      }
    }
  }

  /// Empties every on-disk media cache used by the app. Best-effort.
  Future<void> clear() async {
    try {
      await _cache.emptyCache();
    } catch (e) {
      AnsiLogger.error('R2 media cache empty failed: $e', tag: 'MediaCache');
    }
    try {
      await _legacyDefaultCache.emptyCache();
    } catch (e) {
      AnsiLogger.error('default media cache empty failed: $e',
          tag: 'MediaCache');
    }
  }

  static String _cacheKey(String key, int? version) =>
      version == null ? key : '$key#v=$version';
}
