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
      '/tmp/song.ogg': 'audio/ogg',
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
}
