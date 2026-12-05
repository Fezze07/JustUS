import 'package:flutter_test/flutter_test.dart';

import 'package:justus/all_imports.dart';

DriveItem _item({required String content, String? originalName}) => DriveItem(
      id: 1,
      type: 'video',
      content: content,
      originalName: originalName,
      createdAt: '2026-01-01T00:00:00.000Z',
      updatedAt: '2026-01-01T00:00:00.000Z',
      isFavorite: 0,
    );

void main() {
  test('export name uses the stored extension when compression transcoded it',
      () {
    final item = _item(
      content: 'uploads/1/abc.mp4',
      originalName: 'clip.mov',
    );

    expect(item.fileName, 'clip.mp4');
    expect(MediaService.inferMimeFromPath(item.fileName), 'video/mp4');
  });

  test('export name keeps the original extension when it matches the object',
      () {
    final item = _item(
      content: 'uploads/1/abc.pdf',
      originalName: 'My Document.pdf',
    );

    expect(item.fileName, 'My Document.pdf');
    expect(MediaService.inferMimeFromPath(item.fileName), 'application/pdf');
  });

  test('export name falls back to the storage key basename', () {
    expect(_item(content: 'uploads/1/abc.aac').fileName, 'abc.aac');
  });
}
