import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';

void main() {
  test('inferMimeFromPath resolves every supported extension', () {
    const expected = {
      '/tmp/photo.jpg': 'image/jpeg',
      'C:\\pics\\photo.JPEG': 'image/jpeg',
      '/tmp/photo.png': 'image/png',
      '/tmp/photo.webp': 'image/webp',
      '/tmp/photo.gif': 'image/gif',
      '/tmp/clip.mp4': 'video/mp4',
      '/tmp/clip.mov': 'video/quicktime',
      '/tmp/clip.avi': 'video/x-msvideo',
      '/tmp/song.mp3': 'audio/mpeg',
      '/tmp/song.m4a': 'audio/mp4',
      '/tmp/song.aac': 'audio/aac',
      '/tmp/song.flac': 'audio/flac',
      '/tmp/song.ogg': 'audio/ogg',
      '/tmp/song.opus': 'audio/ogg',
      '/tmp/song.wav': 'audio/wav',
      '/tmp/document.pdf': 'application/pdf',
    };

    expected.forEach((path, mime) {
      expect(MediaService.inferMimeFromPath(path), mime, reason: path);
    });
  });

  test('inferMimeFromPath returns null for unsupported or missing extensions',
      () {
    expect(MediaService.inferMimeFromPath('/tmp/clip.mkv'), isNull);
    expect(MediaService.inferMimeFromPath('/tmp/archive.zip'), isNull);
    expect(MediaService.inferMimeFromPath('/tmp/no-extension'), isNull);
  });

  group('mediaTypeForMime', () {
    test('classifies every supported family, including AAC and FLAC audio', () {
      expect(MediaService.mediaTypeForMime('image/png'), MediaType.image);
      expect(MediaService.mediaTypeForMime('video/mp4'), MediaType.video);
      expect(MediaService.mediaTypeForMime('audio/aac'), MediaType.audio);
      expect(MediaService.mediaTypeForMime('audio/flac'), MediaType.audio);
      expect(MediaService.mediaTypeForMime('application/pdf'), MediaType.file);
    });

    test('rejects formats whose actual type cannot be established', () {
      expect(
        MediaService.mediaTypeForMime('application/octet-stream'),
        isNull,
      );
      expect(MediaService.mediaTypeForMime('text/plain'), isNull);
    });
  });

  group('effectiveUpload (27.3)', () {
    test('a compressed video uploads with the mp4 container', () {
      final upload = MediaService.effectiveUpload(
        originalName: 'IMG_0042.mov',
        uploadedPath: '/tmp/compressed_1700000000000.mp4',
        fallbackMimeType: 'video/quicktime',
      );

      expect(upload.filename, 'IMG_0042.mp4');
      expect(upload.mimeType, 'video/mp4');
    });

    test('a compressed image uploads as jpg', () {
      final upload = MediaService.effectiveUpload(
        originalName: 'photo.png',
        uploadedPath: '/tmp/1700000000000.jpg',
        fallbackMimeType: 'image/png',
      );

      expect(upload.filename, 'photo.jpg');
      expect(upload.mimeType, 'image/jpeg');
    });

    test('a compression fallback keeps the original format and name', () {
      final upload = MediaService.effectiveUpload(
        originalName: 'clip.mov',
        uploadedPath: '/tmp/clip.mov',
        fallbackMimeType: 'video/quicktime',
      );

      expect(upload.filename, 'clip.mov');
      expect(upload.mimeType, 'video/quicktime');
    });
  });
}
