import 'package:file_picker/file_picker.dart';

import 'package:justus/all_imports.dart';

/// Copies a protected media file to a user-chosen location.
///
/// Bytes come from [MediaCacheService], so a cached file is exported without
/// another download and a cache miss follows the normal signed-URL download
/// path first.
class MediaExportService {
  static final MediaExportService _instance = MediaExportService._();

  factory MediaExportService() => _instance;

  MediaExportService._();

  /// Returns `false` when the user cancels the native save dialog.
  ///
  /// shortcut: `FilePicker.saveFile` holds the whole file in memory; fine for
  /// Drive's 15 MB source cap, stream the bytes if that cap grows.
  Future<bool> export(String key,
      {required String fileName, int? version}) async {
    final cache = MediaCacheService();
    final cacheKey = cache.acquire(key, version: version);
    try {
      final file = await cache.getFile(key, version: version);
      final uri = await FilePicker.saveFile(
        fileName: fileName,
        bytes: await file.readAsBytes(),
        mimeType: MediaService.inferMimeFromPath(fileName) ??
            'application/octet-stream',
      );

      return uri != null;
    } finally {
      await cache.release(cacheKey);
    }
  }
}
