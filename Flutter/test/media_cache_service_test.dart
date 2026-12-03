import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_path_provider.dart';

final Uint8List _bytes = Uint8List.fromList(List<int>.generate(64, (i) => i));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    installMockPathProvider();
    await MediaCacheService().clear();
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

  test('invalidate also drops an entry cached under the resolved URL',
      () async {
    final service = MediaCacheService();
    final resolved = ApiService.resolveProtectedMediaUrl('uploads/1/a.jpg')!;
    await service.manager.putFile(resolved, _bytes);

    await service.invalidate('uploads/1/a.jpg');

    expect(await service.getCachedFile('uploads/1/a.jpg'), isNull);
  });

  test('clear empties the protected media cache', () async {
    final service = MediaCacheService();
    await service.manager.putFile('uploads/1/a.jpg', _bytes);

    await service.clear();

    expect(await service.getCachedFile('uploads/1/a.jpg'), isNull);
  });
}
