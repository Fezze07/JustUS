import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;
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
///
/// The backend answers the authenticated media request with a 302 to the signed
/// R2 URL. That redirect is followed here with a fresh request that carries no
/// backend authentication headers, so the Bearer token and device fingerprint
/// never reach R2.
class _R2FileService extends HttpFileService {
  _R2FileService() : this._(AppHttpClient.shared);

  _R2FileService._(http.Client client)
      : _client = client,
        super(httpClient: client);

  final http.Client _client;
  final _media = MediaService();

  static const int _redirect = 302;

  @override
  Future<FileServiceResponse> get(String url,
      {Map<String, String>? headers}) async {
    final backendUrl =
        _isBareKey(url) ? await _media.getDownloadUrl(url) : url;
    if (backendUrl == null || !_isBackendMediaUrl(backendUrl)) {
      // A directly signed R2 URL is already authorized and must not receive
      // the JustUS Bearer token or device fingerprint.
      return super.get(backendUrl ?? url);
    }

    final request = http.Request('GET', Uri.parse(backendUrl))
      ..followRedirects = false
      ..headers.addAll({...?headers, ...ApiService.authHeaders});
    final response = await _client.send(request);

    final location = response.headers['location'];
    if (response.statusCode != _redirect || location == null) {
      return HttpGetResponse(response, request.url);
    }

    // Drain the redirect body before reusing the connection.
    await response.stream.drain<void>();

    final signedRequest = http.Request('GET', request.url.resolve(location));
    final signedResponse = await _client.send(signedRequest);

    return HttpGetResponse(signedResponse, signedRequest.url);
  }

  bool _isBareKey(String url) {
    final prefixes = ['uploads/', 'profile/'];
    return !url.startsWith('http') &&
        prefixes.any((p) => url.startsWith(p)) &&
        url.length > 10;
  }

  bool _isBackendMediaUrl(String url) {
    final uri = Uri.tryParse(url);
    return uri != null && uri.path == ApiRoutes.mediaFile;
  }
}
