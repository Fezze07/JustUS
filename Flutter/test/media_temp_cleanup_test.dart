import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:justus/all_imports.dart';

import 'test_helpers/mock_path_provider.dart';

/// Captures what [AnsiLogger] prints (debug-only `print`) during [body].
Future<List<String>> _captureLogs(Future<void> Function() body) async {
  final lines = <String>[];
  await runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      print: (_, _, _, line) => lines.add(line),
    ),
  );
  return lines;
}

/// Stands in for the native compressor: writes a real file at the requested
/// target path and records it, so the test can prove cleanup happened.
class _FakeImageCompress extends UnsupportedFlutterImageCompress {
  _FakeImageCompress({
    this.failThumbnail = false,
    this.emptyThumbnail = false,
    this.compressedSize = 1024,
  });

  final bool failThumbnail;
  final bool emptyThumbnail;
  final int compressedSize;
  final List<String> generated = [];

  @override
  Future<XFile?> compressAndGetFile(
    String path,
    String targetPath, {
    int minWidth = 1920,
    int minHeight = 1080,
    int inSampleSize = 1,
    int quality = 95,
    int rotate = 0,
    bool autoCorrectionAngle = true,
    CompressFormat format = CompressFormat.jpeg,
    bool keepExif = false,
    int numberOfRetries = 5,
  }) async {
    final target = File(targetPath);
    if (minWidth == 320) {
      if (failThumbnail) {
        throw Exception('thumbnail compression failed');
      }
      await target
          .writeAsBytes(emptyThumbnail ? const [] : List<int>.filled(1024, 0));
      generated.add(target.path);
      return XFile(target.path);
    }

    await target.writeAsBytes(List<int>.filled(compressedSize, 0));
    generated.add(target.path);
    return XFile(target.path);
  }
}

class _FakeApi extends ApiService {
  _FakeApi(this.uploadUrl, {this.resultBuilder});

  final String uploadUrl;
  final Map<String, dynamic> Function(Map<String, dynamic> upload, int call)?
      resultBuilder;
  int presignCalls = 0;
  Map<String, dynamic>? lastPresignBody;
  Map<String, dynamic>? lastCompleteBody;

  @override
  Future<ResultWrapper<Map<String, dynamic>>> createMediaUploadUrls(
      Map<String, dynamic> body) async {
    presignCalls++;
    lastPresignBody = body;
    final uploads = (body['uploads'] as List).cast<Map<String, dynamic>>();
    return Success<Map<String, dynamic>>({
      'results': [
        for (final upload in uploads)
          resultBuilder?.call(upload, presignCalls) ??
              {
                'id': upload['id'],
                'success': true,
                'uploadUrl': '$uploadUrl/${upload['id']}',
                'filename': 'uploads/1/image/${upload['id']}-$presignCalls.jpg',
              }
      ],
    });
  }

  @override
  Future<ResultWrapper<Map<String, dynamic>>> completeMediaUpload(
      Map<String, dynamic> body) async {
    lastCompleteBody = body;
    return Success<Map<String, dynamic>>({
      'item': {'id': 1, 'name': body['filename']},
      'filename': body['filename'],
      'notification_enqueued': true,
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(installMockPathProvider);

  tearDown(() {
    FlutterImageCompressPlatform.instance = UnsupportedFlutterImageCompress();
  });

  test('uploadMedia deletes compressed files and thumbnails, keeps original',
      () async {
    final compressor = _FakeImageCompress();
    FlutterImageCompressPlatform.instance = compressor;
    final api = _FakeApi('https://r2.test/upload');

    final tempDir = Directory.systemTemp.createTempSync('justus_upload_source');
    addTearDown(() => tempDir.delete(recursive: true));
    final original = File('${tempDir.path}/original.jpg');
    await original.writeAsBytes(List<int>.filled(10 * 1024 * 1024, 7));

    final result = await MediaService(
      api: api,
      httpClient: MockClient((_) async => http.Response('', 200)),
    ).uploadMedia(
      file: original,
      type: MediaType.image,
      userId: 1,
    );

    expect(result, isNotNull);
    expect(original.existsSync(), isTrue);
    expect(compressor.generated, hasLength(2));
    for (final path in compressor.generated) {
      expect(File(path).existsSync(), isFalse, reason: path);
    }
  });

  test('uploadMedia presigns original and thumbnail in one batch request',
      () async {
    FlutterImageCompressPlatform.instance = _FakeImageCompress();
    final api = _FakeApi('https://r2.test/upload');
    var puts = 0;

    final tempDir = Directory.systemTemp.createTempSync('justus_batch_upload');
    addTearDown(() => tempDir.delete(recursive: true));
    final original = File('${tempDir.path}/original.jpg');
    await original.writeAsBytes(List<int>.filled(1024, 7));

    final result = await MediaService(
      api: api,
      httpClient: MockClient((_) async {
        puts++;
        return http.Response('', 200);
      }),
    ).uploadMedia(file: original, type: MediaType.image, userId: 1);

    expect(result, isNotNull);
    expect(api.presignCalls, 1);
    final uploads =
        (api.lastPresignBody!['uploads'] as List).cast<Map<String, dynamic>>();
    expect(uploads.map((upload) => upload['id']), ['original', 'thumbnail']);
    expect(puts, 2);
    expect(api.lastCompleteBody!['metadata']['thumbnail'],
        'uploads/1/image/thumbnail-1.jpg');
  });

  test('a failed thumbnail descriptor still completes the original', () async {
    FlutterImageCompressPlatform.instance = _FakeImageCompress();
    final api = _FakeApi(
      'https://r2.test/upload',
      resultBuilder: (upload, call) => upload['id'] == 'thumbnail'
          ? {
              'id': 'thumbnail',
              'success': false,
              'error': {'code': 'API-VALIDATION-001', 'message': 'nope'},
            }
          : {
              'id': upload['id'],
              'success': true,
              'uploadUrl': 'https://r2.test/upload',
              'filename': 'uploads/1/image/${upload['id']}-$call.jpg',
            },
    );
    var puts = 0;

    final tempDir = Directory.systemTemp.createTempSync('justus_thumb_fail');
    addTearDown(() => tempDir.delete(recursive: true));
    final original = File('${tempDir.path}/original.jpg');
    await original.writeAsBytes(List<int>.filled(1024, 7));

    final result = await MediaService(
      api: api,
      httpClient: MockClient((_) async {
        puts++;
        return http.Response('', 200);
      }),
    ).uploadMedia(file: original, type: MediaType.image, userId: 1);

    expect(result, isNotNull);
    expect(puts, 1);
    expect(api.lastCompleteBody!['metadata'].containsKey('thumbnail'), isFalse);
  });

  test('a failed thumbnail generation still completes the original', () async {
    FlutterImageCompressPlatform.instance =
        _FakeImageCompress(failThumbnail: true);
    final api = _FakeApi('https://r2.test/upload');
    var puts = 0;

    final tempDir = Directory.systemTemp.createTempSync('justus_thumb_gen_fail');
    addTearDown(() => tempDir.delete(recursive: true));
    final original = File('${tempDir.path}/original.jpg');
    await original.writeAsBytes(List<int>.filled(1024, 7));

    final result = await MediaService(
      api: api,
      httpClient: MockClient((_) async {
        puts++;
        return http.Response('', 200);
      }),
    ).uploadMedia(file: original, type: MediaType.image, userId: 1);

    expect(result, isNotNull);
    expect(puts, 1);
    final uploads =
        (api.lastPresignBody!['uploads'] as List).cast<Map<String, dynamic>>();
    expect(uploads.map((upload) => upload['id']), ['original']);
    expect(api.lastCompleteBody!['metadata'].containsKey('thumbnail'), isFalse);
  });

  test('an empty thumbnail is skipped so it cannot fail the batch', () async {
    FlutterImageCompressPlatform.instance =
        _FakeImageCompress(emptyThumbnail: true);
    final api = _FakeApi('https://r2.test/upload');
    var puts = 0;

    final tempDir = Directory.systemTemp.createTempSync('justus_thumb_empty');
    addTearDown(() => tempDir.delete(recursive: true));
    final original = File('${tempDir.path}/original.jpg');
    await original.writeAsBytes(List<int>.filled(1024, 7));

    final result = await MediaService(
      api: api,
      httpClient: MockClient((_) async {
        puts++;
        return http.Response('', 200);
      }),
    ).uploadMedia(file: original, type: MediaType.image, userId: 1);

    expect(result, isNotNull);
    expect(puts, 1);
    final uploads =
        (api.lastPresignBody!['uploads'] as List).cast<Map<String, dynamic>>();
    expect(uploads.map((upload) => upload['id']), ['original']);
    expect(api.lastCompleteBody!['metadata'].containsKey('thumbnail'), isFalse);
  });

  test('a failed thumbnail PUT still completes the original', () async {
    FlutterImageCompressPlatform.instance = _FakeImageCompress();
    final api = _FakeApi('https://r2.test/upload');
    var puts = 0;

    final tempDir = Directory.systemTemp.createTempSync('justus_thumb_put_fail');
    addTearDown(() => tempDir.delete(recursive: true));
    final original = File('${tempDir.path}/original.jpg');
    await original.writeAsBytes(List<int>.filled(1024, 7));

    final result = await MediaService(
      api: api,
      httpClient: MockClient((request) async {
        puts++;
        return http.Response(
            '', request.url.path.endsWith('/thumbnail') ? 500 : 200);
      }),
    ).uploadMedia(file: original, type: MediaType.image, userId: 1);

    expect(result, isNotNull);
    expect(puts, 2);
    expect(api.lastCompleteBody!['metadata'].containsKey('thumbnail'), isFalse);
  });

  test('a failed original descriptor aborts before upload and completion',
      () async {
    FlutterImageCompressPlatform.instance = _FakeImageCompress();
    final api = _FakeApi(
      'https://r2.test/upload',
      resultBuilder: (upload, call) => {
        'id': upload['id'],
        'success': upload['id'] != 'original',
        if (upload['id'] == 'original')
          'error': {'code': 'API-FAIL-001', 'message': 'nope'},
        if (upload['id'] != 'original') 'uploadUrl': 'https://r2.test/upload',
        if (upload['id'] != 'original')
          'filename': 'uploads/1/image/${upload['id']}-$call.jpg',
      },
    );
    var puts = 0;

    final tempDir = Directory.systemTemp.createTempSync('justus_orig_fail');
    addTearDown(() => tempDir.delete(recursive: true));
    final original = File('${tempDir.path}/original.jpg');
    await original.writeAsBytes(List<int>.filled(1024, 7));

    await expectLater(
      MediaService(
        api: api,
        httpClient: MockClient((_) async {
          puts++;
          return http.Response('', 200);
        }),
      ).uploadMedia(file: original, type: MediaType.image, userId: 1),
      throwsA(isA<AppError>()),
    );

    expect(puts, 0);
    expect(api.lastCompleteBody, isNull);
  });

  test('profile uploads presign only the original under profile', () async {
    FlutterImageCompressPlatform.instance = _FakeImageCompress();
    final api = _FakeApi('https://r2.test/upload');

    final tempDir =
        Directory.systemTemp.createTempSync('justus_profile_upload');
    addTearDown(() => tempDir.delete(recursive: true));
    final original = File('${tempDir.path}/avatar.jpg');
    await original.writeAsBytes(List<int>.filled(1024, 7));

    final result = await MediaService(
      api: api,
      httpClient: MockClient((_) async => http.Response('', 200)),
    ).uploadMedia(
      file: original,
      type: MediaType.image,
      userId: 1,
      customFolder: 'profile',
      skipRegistration: true,
    );

    expect(result, isNotNull);
    expect(api.lastPresignBody!['folder'], 'profile');
    final uploads =
        (api.lastPresignBody!['uploads'] as List).cast<Map<String, dynamic>>();
    expect(uploads, hasLength(1));
    expect(uploads.single['id'], 'original');
  });

  test('profile uploads reject unsupported image sources before presigning',
      () async {
    final api = _FakeApi('https://r2.test/upload');

    final tempDir =
        Directory.systemTemp.createTempSync('justus_profile_invalid');
    addTearDown(() => tempDir.delete(recursive: true));

    for (final name in ['notes.pdf', 'avatar.heic']) {
      final file = File('${tempDir.path}/$name');
      await file.writeAsBytes(List<int>.filled(1024, 7));

      await expectLater(
        MediaService(
          api: api,
          httpClient: MockClient((_) async => http.Response('', 200)),
        ).uploadProfilePicture(file, 1),
        throwsA(isA<AppError>()),
        reason: name,
      );
    }

    expect(api.presignCalls, 0);
    expect(api.lastCompleteBody, isNull);
  });

  test('profile uploads reject non-image media types before presigning',
      () async {
    final api = _FakeApi('https://r2.test/upload');

    final tempDir =
        Directory.systemTemp.createTempSync('justus_profile_type');
    addTearDown(() => tempDir.delete(recursive: true));
    final video = File('${tempDir.path}/clip.mp4');
    await video.writeAsBytes(List<int>.filled(1024, 7));

    await expectLater(
      MediaService(
        api: api,
        httpClient: MockClient((_) async => http.Response('', 200)),
      ).uploadMedia(
        file: video,
        type: MediaType.video,
        userId: 1,
        customFolder: 'profile',
        skipRegistration: true,
      ),
      throwsA(isA<AppError>()),
    );

    expect(api.presignCalls, 0);
    expect(api.lastCompleteBody, isNull);
  });

  test('uploadMedia logs every stage under one uploadId', () async {
    FlutterImageCompressPlatform.instance = _FakeImageCompress();
    final api = _FakeApi('https://r2.test/upload');

    final tempDir = Directory.systemTemp.createTempSync('justus_upload_logs');
    addTearDown(() => tempDir.delete(recursive: true));
    final original = File('${tempDir.path}/original.jpg');
    await original.writeAsBytes(List<int>.filled(2048, 7));

    Map<String, dynamic>? result;
    final lines = await _captureLogs(() async {
      result = await MediaService(
        api: api,
        httpClient: MockClient((_) async => http.Response('', 200)),
      ).uploadMedia(file: original, type: MediaType.image, userId: 1);
    });

    expect(result, isNotNull);
    final ids = lines
        .map((line) => RegExp(r'uploadId=(\S+)').firstMatch(line)?.group(1))
        .whereType<String>()
        .toSet();
    expect(ids, hasLength(1));
    expect(api.lastCompleteBody!['uploadId'], ids.single);

    for (final stage in [
      'compression',
      'thumbnail_generation',
      'presign',
      'original_upload',
      'thumbnail_upload',
      'metadata',
      'notification',
    ]) {
      expect(lines.any((line) => line.contains('stage=$stage')), isTrue,
          reason: 'missing $stage in $lines');
    }

    final compression =
        lines.firstWhere((line) => line.contains('stage=compression'));
    expect(compression, contains('result=success'));
    expect(compression, contains('originalBytes=2048'));
    expect(compression, contains('compressedBytes='));
    expect(lines.firstWhere((line) => line.contains('stage=original_upload')),
        contains('sizeBytes='));
    expect(lines.firstWhere((line) => line.contains('stage=thumbnail_upload')),
        contains('sizeBytes='));
    expect(lines.firstWhere((line) => line.contains('stage=notification')),
        contains('enqueued=true'));
  });

  test('uploadMedia logs the failing stage with the same uploadId', () async {
    FlutterImageCompressPlatform.instance = _FakeImageCompress();
    final api = _FakeApi(
      'https://r2.test/upload',
      resultBuilder: (upload, call) => {
        'id': upload['id'],
        'success': upload['id'] != 'original',
        if (upload['id'] == 'original')
          'error': {'code': 'API-FAIL-001', 'message': 'nope'},
        if (upload['id'] != 'original') 'uploadUrl': 'https://r2.test/upload',
        if (upload['id'] != 'original')
          'filename': 'uploads/1/image/${upload['id']}-$call.jpg',
      },
    );

    final tempDir =
        Directory.systemTemp.createTempSync('justus_upload_log_fail');
    addTearDown(() => tempDir.delete(recursive: true));
    final original = File('${tempDir.path}/original.jpg');
    await original.writeAsBytes(List<int>.filled(2048, 7));

    final lines = await _captureLogs(() async {
      await expectLater(
        MediaService(
          api: api,
          httpClient: MockClient((_) async => http.Response('', 200)),
        ).uploadMedia(file: original, type: MediaType.image, userId: 1),
        throwsA(isA<AppError>()),
      );
    });

    final failure = lines.firstWhere((line) => line.contains('result=failure'));
    expect(failure, contains('stage=presign'));
    expect(failure, contains('uploadId='));
    expect(failure, contains('totalDurationMs='));
    expect(failure, contains('API-FAIL-001'));
  });

  group('compressImage only keeps a real saving', () {
    late Directory dir;
    late File original;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('justus_compress_image');
      original = File('${dir.path}/original.jpg');
      await original.writeAsBytes(List<int>.filled(2048, 7));
    });

    tearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (e) {
        if (e is! FileSystemException) rethrow;
      }
    });

    test('a smaller compressed file replaces the original', () async {
      FlutterImageCompressPlatform.instance =
          _FakeImageCompress(compressedSize: 512);

      final result = await CompressionService.compressImage(original);

      expect(result.path, isNot(original.path));
      expect(result.lengthSync(), 512);
      expect(original.lengthSync(), 2048);

      // compressImage hands the temp file to the caller, who owns cleanup.
      await result.delete();
    });

    for (final size in [2048, 4096]) {
      test('a $size-byte output is discarded and the original is returned',
          () async {
        final compressor = _FakeImageCompress(compressedSize: size);
        FlutterImageCompressPlatform.instance = compressor;

        final result = await CompressionService.compressImage(original);

        expect(result.path, original.path);
        expect(result.existsSync(), isTrue);
        expect(File(compressor.generated.single).existsSync(), isFalse);
      });
    }
  });

  test('createVideoThumbnail deletes the extracted video frame', () async {
    final compressor = _FakeImageCompress();
    FlutterImageCompressPlatform.instance = compressor;

    final tempDir = Directory.systemTemp.createTempSync('justus_video_source');
    addTearDown(() => tempDir.delete(recursive: true));
    final video = File('${tempDir.path}/clip.mp4')..writeAsBytesSync([1, 2, 3]);
    final frame = File('${tempDir.path}/frame.jpg')
      ..writeAsBytesSync([4, 5, 6]);

    const channel = MethodChannel('light_compressor');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'getVideoThumbnail' ? frame.path : null,
    );
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    final thumbnail = await CompressionService.createVideoThumbnail(video);

    expect(frame.existsSync(), isFalse);
    expect(thumbnail.path, compressor.generated.single);
    expect(thumbnail.existsSync(), isTrue);
  });
}
