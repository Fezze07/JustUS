import 'dart:async';
import 'dart:io';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:justus/all_imports.dart';

import 'test_helpers/mock_path_provider.dart';

class _FakeImageCompress extends UnsupportedFlutterImageCompress {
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
    await target.writeAsBytes(List<int>.filled(1024, 0));
    return XFile(target.path);
  }
}

class _FakeApi extends ApiService {
  _FakeApi({this.thumbnailPresignSuccess = true});

  final bool thumbnailPresignSuccess;
  int presignCalls = 0;
  int completeCalls = 0;
  Map<String, dynamic>? lastPresignBody;
  Map<String, dynamic>? lastCompleteBody;

  @override
  Future<ResultWrapper<Map<String, dynamic>>> createMediaUploadUrls(
    Map<String, dynamic> body,
  ) async {
    presignCalls++;
    lastPresignBody = body;
    final uploads = (body['uploads'] as List).cast<Map<String, dynamic>>();
    return Success<Map<String, dynamic>>({
      'results': [
        for (final upload in uploads)
          if (upload['id'] == 'thumbnail' && !thumbnailPresignSuccess)
            {
              'id': 'thumbnail',
              'success': false,
              'error': {'message': 'thumbnail presign failed'},
            }
          else
            {
              'id': upload['id'],
              'success': true,
              'uploadUrl': 'https://r2.test/upload/${upload['id']}',
              'filename': 'uploads/1/image/${upload['id']}.jpg',
            },
      ],
    });
  }

  @override
  Future<ResultWrapper<Map<String, dynamic>>> completeMediaUpload(
    Map<String, dynamic> body,
  ) async {
    completeCalls++;
    lastCompleteBody = body;
    return Success<Map<String, dynamic>>({
      'item': {'id': 1, 'name': body['filename']},
      'filename': body['filename'],
      'notification_enqueued': true,
    });
  }
}

class _GatedUploadClient {
  final List<String> started = [];
  final Completer<void> bothStarted = Completer<void>();
  final Map<String, Completer<http.Response>> _gates = {};

  late final MockClient client = MockClient((request) {
    final key = request.url.path.split('/').last;
    started.add(key);
    if (started.length == 2 && !bothStarted.isCompleted) {
      bothStarted.complete();
    }
    return _gate(key).future;
  });

  Completer<http.Response> _gate(String key) =>
      _gates.putIfAbsent(key, Completer.new);

  void complete(String key, {int statusCode = 200, String body = ''}) {
    final gate = _gate(key);
    if (!gate.isCompleted) {
      gate.complete(http.Response(body, statusCode));
    }
  }

  void completeAll({int statusCode = 200}) {
    for (final key in _gates.keys.toList()) {
      complete(key, statusCode: statusCode);
    }
  }
}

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

Future<void> _waitForLog(
  List<String> lines,
  bool Function(String line) matches,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!lines.any(matches)) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for log line; captured: $lines');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

int _durationMs(List<String> lines, String stage, String result) {
  final line = lines.firstWhere(
    (entry) =>
        entry.contains('stage=$stage') && entry.contains('result=$result'),
  );
  return int.parse(RegExp(r'durationMs=(\d+)').firstMatch(line)!.group(1)!);
}

Future<File> _createSourceImage() async {
  final dir = Directory.systemTemp.createTempSync('justus_media_upload');
  addTearDown(() => dir.delete(recursive: true));
  final file = File('${dir.path}/original.jpg');
  await file.writeAsBytes(List<int>.filled(2048, 7));
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockPathProvider();
    FlutterImageCompressPlatform.instance = _FakeImageCompress();
  });

  tearDown(() {
    FlutterImageCompressPlatform.instance = UnsupportedFlutterImageCompress();
  });

  test('original and thumbnail PUTs start before either completes', () async {
    final api = _FakeApi();
    final client = _GatedUploadClient();
    addTearDown(client.completeAll);
    final original = await _createSourceImage();

    var completed = false;
    final upload = MediaService(api: api, httpClient: client.client)
        .uploadMedia(file: original, type: MediaType.image, userId: 1)
        .whenComplete(() => completed = true);

    await client.bothStarted.future.timeout(const Duration(seconds: 5));
    expect(client.started, unorderedEquals(['original', 'thumbnail']));
    expect(completed, isFalse);

    client.complete('original');
    client.complete('thumbnail');
    final result = await upload;

    expect(result, isNotNull);
    expect(api.presignCalls, 1);
    expect(api.completeCalls, 1);
    expect(
      api.lastCompleteBody!['metadata']['thumbnail'],
      'uploads/1/image/thumbnail.jpg',
    );
  });

  test(
    'a failed thumbnail PUT still registers the original without it',
    () async {
      final api = _FakeApi();
      final started = <String>[];
      final client = MockClient((request) async {
        final key = request.url.path.split('/').last;
        started.add(key);
        return http.Response('', key == 'thumbnail' ? 500 : 200);
      });
      final original = await _createSourceImage();

      Map<String, dynamic>? result;
      final lines = await _captureLogs(() async {
        result = await MediaService(
          api: api,
          httpClient: client,
        ).uploadMedia(file: original, type: MediaType.image, userId: 1);
      });

      expect(result, isNotNull);
      expect(started, unorderedEquals(['original', 'thumbnail']));
      expect(api.completeCalls, 1);
      expect(
        api.lastCompleteBody!['metadata'].containsKey('thumbnail'),
        isFalse,
      );
      expect(
        lines.any(
          (line) =>
              line.contains('stage=original_upload') &&
              line.contains('result=success'),
        ),
        isTrue,
      );
      expect(
        lines.any(
          (line) =>
              line.contains('stage=thumbnail_upload') &&
              line.contains('result=failure'),
        ),
        isTrue,
      );
    },
  );

  test(
    'a failed thumbnail presign does not block the original upload',
    () async {
      final api = _FakeApi(thumbnailPresignSuccess: false);
      final started = <String>[];
      final client = MockClient((request) async {
        started.add(request.url.path.split('/').last);
        return http.Response('', 200);
      });
      final original = await _createSourceImage();

      final result = await MediaService(
        api: api,
        httpClient: client,
      ).uploadMedia(file: original, type: MediaType.image, userId: 1);

      expect(result, isNotNull);
      expect(started, ['original']);
      expect(api.completeCalls, 1);
      expect(
        api.lastCompleteBody!['metadata'].containsKey('thumbnail'),
        isFalse,
      );
    },
  );

  test(
    'an original failure waits for the thumbnail and skips completion',
    () async {
      final api = _FakeApi();
      final client = _GatedUploadClient();
      addTearDown(client.completeAll);
      final original = await _createSourceImage();

      final lines = <String>[];
      await runZoned(
        () async {
          var completed = false;
          final upload = MediaService(api: api, httpClient: client.client)
              .uploadMedia(file: original, type: MediaType.image, userId: 1)
              .whenComplete(() => completed = true);
          final expectation = expectLater(upload, throwsA(isA<AppError>()));

          await client.bothStarted.future.timeout(const Duration(seconds: 5));
          client.complete('original', statusCode: 500, body: 'upload failed');
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(completed, isFalse);

          client.complete('thumbnail');
          await expectation;
          expect(completed, isTrue);

          expect(api.completeCalls, 0);
          expect(client.started, unorderedEquals(['original', 'thumbnail']));
        },
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => lines.add(line),
        ),
      );

      expect(
        lines.any(
          (line) =>
              line.contains('stage=original_upload') &&
              line.contains('result=failure') &&
              line.contains('R2 upload failed'),
        ),
        isTrue,
      );
    },
  );

  test('original and thumbnail logs report independent durations', () async {
    final api = _FakeApi();
    final client = _GatedUploadClient();
    addTearDown(client.completeAll);
    final original = await _createSourceImage();

    final lines = <String>[];
    await runZoned(
      () async {
        final upload = MediaService(
          api: api,
          httpClient: client.client,
        ).uploadMedia(file: original, type: MediaType.image, userId: 1);

        await client.bothStarted.future.timeout(const Duration(seconds: 5));
        await Future<void>.delayed(const Duration(milliseconds: 25));
        client.complete('original');
        await _waitForLog(
          lines,
          (line) =>
              line.contains('stage=original_upload') &&
              line.contains('result=success'),
        );
        expect(
          lines.any((line) => line.contains('stage=thumbnail_upload')),
          isFalse,
        );

        await Future<void>.delayed(const Duration(milliseconds: 300));
        client.complete('thumbnail');
        expect(await upload, isNotNull);
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => lines.add(line),
      ),
    );

    final originalDuration = _durationMs(lines, 'original_upload', 'success');
    final thumbnailDuration = _durationMs(lines, 'thumbnail_upload', 'success');
    expect(originalDuration, lessThan(200));
    expect(thumbnailDuration, greaterThanOrEqualTo(280));
    expect(originalDuration, lessThan(thumbnailDuration));
  });
}
