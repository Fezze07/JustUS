import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';
import 'test_helpers/mock_secure_storage.dart';

final Uint8List _bytes = Uint8List.fromList(List<int>.generate(64, (i) => i));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The cache manager creates its HttpClient once, so allow the real loopback
  // request used by the in-flight invalidate test before any test touches it.
  HttpOverrides.global = null;

  setUp(() async {
    installMockPathProvider();
    installMockSecureStorage();
    ApiService.clearHeadersCache();
    ApiService.readAccessTokenForTest = () => null;
    await MediaCacheService().clear();
  });

  tearDown(() {
    ApiService.readAccessTokenForTest = null;
  });

  test('getFile returns a cached file without a network request', () async {
    final service = MediaCacheService();
    await service.manager.putFile('uploads/1/a.jpg', _bytes);

    final file = await service.getFile('uploads/1/a.jpg');

    expect(await file.readAsBytes(), _bytes);
  });

  test('versioned entries are cached separately from the base key', () async {
    final service = MediaCacheService();
    await service.manager
        .putFile('uploads/1/a.jpg', _bytes, key: 'uploads/1/a.jpg#v=2');

    expect(
        await service.getCachedFile('uploads/1/a.jpg', version: 2), isNotNull);
    expect(await service.getCachedFile('uploads/1/a.jpg'), isNull);
  });

  test('invalidate removes both versioned and unversioned entries', () async {
    final service = MediaCacheService();
    await service.manager.putFile('uploads/1/a.jpg', _bytes);
    await service.manager
        .putFile('uploads/1/a.jpg', _bytes, key: 'uploads/1/a.jpg#v=2');

    await service.invalidate('uploads/1/a.jpg', version: 2);

    expect(await service.getCachedFile('uploads/1/a.jpg'), isNull);
    expect(await service.getCachedFile('uploads/1/a.jpg', version: 2), isNull);
  });

  test('getFile downloads once and serves later reads from the cache', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    var requestCount = 0;
    server.listen((request) async {
      requestCount++;
      request.response.add(_bytes);
      await request.response.close();
    });

    final service = MediaCacheService();
    final url = 'http://127.0.0.1:${server.port}/document.pdf';

    final first = await service.getFile(url);
    final second = await service.getFile(url);

    expect(await second.readAsBytes(), _bytes);
    expect(second.path, first.path, reason: 'both reads use the same file');
    expect(requestCount, 1,
        reason: 'a valid cache entry must not be downloaded again');
  });

  test('an in-flight download cannot restore an invalidated entry', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    final firstRequest = Completer<void>();
    final releaseFirst = Completer<void>();
    var requestCount = 0;
    server.listen((request) async {
      requestCount++;
      if (requestCount == 1) {
        firstRequest.complete();
        await releaseFirst.future;
      }
      request.response.add(_bytes);
      await request.response.close();
    });

    final service = MediaCacheService();
    final url = 'http://127.0.0.1:${server.port}/slow.jpg';

    final download = service.getFile(url);
    await firstRequest.future;
    await service.invalidate(url);
    releaseFirst.complete();

    final file = await download;
    expect(await file.readAsBytes(), _bytes);
    expect(requestCount, 2,
        reason: 'the invalidated download must be repeated, not restored');
    expect(await service.getCachedFile(url), isNotNull);
  });

  test('an in-flight download is discarded when the cache is cleared',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    final firstRequest = Completer<void>();
    final releaseFirst = Completer<void>();
    var requestCount = 0;
    server.listen((request) async {
      requestCount++;
      if (requestCount == 1) {
        firstRequest.complete();
        await releaseFirst.future;
      }
      request.response.add(_bytes);
      await request.response.close();
    });

    final service = MediaCacheService();
    final url = 'http://127.0.0.1:${server.port}/cleared.jpg';

    final download = service.getFile(url);
    await firstRequest.future;
    await service.clear();
    releaseFirst.complete();

    await expectLater(download, throwsStateError);
    expect(await service.getCachedFile(url), isNull,
        reason: 'the late write must not survive the clear');
    expect(requestCount, 1,
        reason: 'a cleared download must not re-fetch the previous media');
  });

  test('the signed-download redirect does not forward auth headers to R2',
      () async {
    final backend = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final r2 = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      await backend.close(force: true);
      await r2.close(force: true);
    });

    Map<String, String>? backendHeaders;
    Map<String, String>? r2Headers;

    backend.listen((request) async {
      final captured = <String, String>{};
      request.headers.forEach((name, values) {
        captured[name] = values.join(',');
      });
      backendHeaders = captured;
      request.response.statusCode = HttpStatus.movedTemporarily;
      request.response.headers.set(HttpHeaders.locationHeader,
          'http://127.0.0.1:${r2.port}/signed/a.jpg');
      await request.response.close();
    });
    r2.listen((request) async {
      final captured = <String, String>{};
      request.headers.forEach((name, values) {
        captured[name] = values.join(',');
      });
      r2Headers = captured;
      request.response.add(_bytes);
      await request.response.close();
    });

    ApiService.readAccessTokenForTest = () => 'test-token';
    await ApiService.primeDeviceFingerprint();

    final url = 'http://127.0.0.1:${backend.port}${ApiRoutes.mediaFile}'
        '?filename=uploads%2F1%2Fa.jpg';
    final file = await MediaCacheService().getFile(url);

    expect(await file.readAsBytes(), _bytes);
    expect(backendHeaders?['authorization'], 'Bearer test-token');
    expect(backendHeaders?['x-device-fingerprint'], isNotEmpty);
    expect(r2Headers, isNotNull);
    expect(r2Headers?.containsKey('authorization'), isFalse);
    expect(r2Headers?.containsKey('x-device-fingerprint'), isFalse);
  });

  test('the protected media policy is centralized and bounded', () {
    final config = MediaCacheManager().config;

    expect(config.stalePeriod, MediaCacheManager.stalePeriod);
    expect(config.maxNrOfCacheObjects, MediaCacheManager.maxObjects);
  });

  test('cacheKeyFor normalizes bare keys, resolved URLs and versions', () {
    final service = MediaCacheService();
    final resolved = ApiService.resolveProtectedMediaUrl('uploads/1/a.jpg')!;
    final versioned = ApiService.versionedMediaUrl('uploads/1/a.jpg', 7)!;

    expect(service.cacheKeyFor('uploads/1/a.jpg'), 'uploads/1/a.jpg');
    expect(service.cacheKeyFor(resolved), 'uploads/1/a.jpg');
    expect(service.cacheKeyFor(versioned), 'uploads/1/a.jpg#v=7');
    expect(service.cacheKeyFor('uploads/1/a.jpg', version: 7),
        'uploads/1/a.jpg#v=7');
  });

  test('clear empties the protected media cache', () async {
    final service = MediaCacheService();
    await service.manager.putFile('uploads/1/a.jpg', _bytes);

    await service.clear();

    expect(await service.getCachedFile('uploads/1/a.jpg'), isNull);
  });

  test('an in-use entry survives invalidation until it is released', () async {
    final service = MediaCacheService();
    await service.manager.putFile('uploads/1/a.jpg', _bytes);

    final key = service.acquire('uploads/1/a.jpg');
    await service.invalidate('uploads/1/a.jpg');

    expect(await service.getCachedFile('uploads/1/a.jpg'), isNotNull,
        reason: 'in-use media stays readable');

    await service.release(key);

    expect(await service.getCachedFile('uploads/1/a.jpg'), isNull,
        reason: 'the deferred invalidation runs once nobody holds the file');
  });

  test('in-use entries are excluded from LRU and stale cleanup', () async {
    final service = MediaCacheService();
    await service.manager.putFile('uploads/1/a.jpg', _bytes);

    final key = service.acquire('uploads/1/a.jpg');
    final repo = MediaCacheManager().config.repo;

    expect((await repo.getObjectsOverCapacity(0)).map((object) => object.key),
        isNot(contains(key)));
    expect(
        (await repo.getOldObjects(Duration.zero)).map((object) => object.key),
        isNot(contains(key)));

    await service.release(key);

    expect((await repo.getObjectsOverCapacity(0)).map((object) => object.key),
        contains(key),
        reason: 'releasing the file puts it back into eviction range');
  });
}
