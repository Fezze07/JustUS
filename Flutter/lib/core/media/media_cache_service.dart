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
  final Map<String, int> _invalidations = <String, int>{};
  final Set<String> _pendingRemovals = <String>{};
  int _clearGeneration = 0;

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
  Future<File> getFile(String key, {int? version}) async {
    final cacheKey = cacheKeyFor(key, version: version);
    while (true) {
      final invalidation = _invalidations[cacheKey] ?? 0;
      final clearGeneration = _clearGeneration;
      final file = await _cache.getSingleFile(
        key,
        key: cacheKey,
        headers: ApiService.authHeaders,
      );
      // A clear (logout, wipe, partnership change) must not be undone by a
      // download that was already running: drop its late write and fail
      // rather than re-fetch the previous account's media.
      if (_clearGeneration != clearGeneration) {
        await _remove(cacheKey);
        throw StateError('media cache cleared while downloading $cacheKey');
      }
      if ((_invalidations[cacheKey] ?? 0) == invalidation ||
          MediaCacheManager.pinnedKeys.containsKey(cacheKey)) {
        return file;
      }
      await _remove(cacheKey);
    }
  }

  /// Marks [key] as in use so cleanup and [invalidate] cannot delete it.
  /// Returns the cache key to pass to [release] when the consumer is done.
  String acquire(String key, {int? version}) {
    final cacheKey = cacheKeyFor(key, version: version);
    MediaCacheManager.pinnedKeys.update(
      cacheKey,
      (refs) => refs + 1,
      ifAbsent: () => 1,
    );
    return cacheKey;
  }

  /// Drops one [acquire] hold and removes the entry if it was invalidated
  /// while pinned.
  Future<void> release(String cacheKey) async {
    final refs = (MediaCacheManager.pinnedKeys[cacheKey] ?? 0) - 1;
    if (refs > 0) {
      MediaCacheManager.pinnedKeys[cacheKey] = refs;
      return;
    }
    MediaCacheManager.pinnedKeys.remove(cacheKey);
    if (_pendingRemovals.remove(cacheKey)) await _remove(cacheKey);
  }

  /// Already-cached [File] for [key], or `null` on a miss.
  Future<File?> getCachedFile(String key, {int? version}) async {
    final info =
        await _cache.getFileFromCache(cacheKeyFor(key, version: version));
    return info?.file;
  }

  /// Drops [key] from the cache, including the unversioned entry.
  Future<void> invalidate(String? key, {int? version}) async {
    if (key == null || key.isEmpty) return;
    final keys = {
      cacheKeyFor(key, version: version),
      cacheKeyFor(key),
    };
    for (final cacheKey in keys) {
      _invalidations[cacheKey] = (_invalidations[cacheKey] ?? 0) + 1;
      if (MediaCacheManager.pinnedKeys.containsKey(cacheKey)) {
        _pendingRemovals.add(cacheKey);
      } else {
        await _remove(cacheKey);
      }
    }
  }

  Future<void> _remove(String cacheKey) async {
    try {
      await _cache.removeFile(cacheKey);
    } catch (e) {
      AnsiLogger.error('media cache invalidation failed: $e',
          tag: 'MediaCache');
    }
  }

  /// Empties the protected-media file cache. Best-effort.
  Future<void> clear() async {
    _clearGeneration++;
    try {
      await _cache.emptyCache();
    } catch (e) {
      AnsiLogger.error('R2 media cache empty failed: $e', tag: 'MediaCache');
    }
  }

  static String _cacheKey(String key, int? version) =>
      version == null ? key : '$key#v=$version';
}
