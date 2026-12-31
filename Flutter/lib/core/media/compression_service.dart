import 'dart:io';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:light_compressor_v2/light_compressor_v2.dart';
import 'package:path_provider/path_provider.dart';

import 'package:justus/all_imports.dart';

class CompressionService {
  /// Compresses an image to ~80% quality JPEG
  static Future<File> compressImage(File file) async {
    final tempDir = await getTemporaryDirectory();
    final targetPath =
        '${tempDir.path}/${DateTime.now().millisecondsSinceEpoch}.jpg';

    final result = await FlutterImageCompress.compressAndGetFile(
      file.absolute.path,
      targetPath,
      quality: 80,
    );

    if (result == null) return file;

    final compressed = File(result.path);
    // Sub-byte savings are not worth transcoding to a new container; keep the
    // original and drop the generated copy so nothing leaks.
    if (await compressed.length() >= await file.length()) {
      await deleteGenerated(compressed, file);
      return file;
    }

    return compressed;
  }

  /// Produces a small (<=320px) low-res JPEG thumbnail for gallery grids.
  static Future<File> createThumbnail(File file) async {
    final tempDir = await getTemporaryDirectory();
    final targetPath =
        '${tempDir.path}/thumb_${DateTime.now().millisecondsSinceEpoch}.jpg';

    final result = await FlutterImageCompress.compressAndGetFile(
      file.absolute.path,
      targetPath,
      minWidth: 320,
      minHeight: 320,
      quality: 70,
    );

    if (result == null) return file;

    return File(result.path);
  }

  /// Extracts the first video frame and downsizes it through the same
  /// ≤320 px JPEG thumbnail pipeline used for images.
  static Future<File> createVideoThumbnail(File file) async {
    final frame = File(
        await LightCompressor().getVideoThumbnail(file.path, quality: 90));

    try {
      final thumbnail = await createThumbnail(frame);
      await deleteGenerated(frame, thumbnail);
      return thumbnail;
    } catch (_) {
      await deleteGenerated(frame, file);
      rethrow;
    }
  }

  /// Deletes a generated temp file, never the input it may fall back to.
  static Future<void> deleteGenerated(File generated, File original) async {
    if (generated.path == original.path) return;

    try {
      await generated.delete();
    } catch (e) {
      // Best effort: a leftover temp file must never fail an upload.
      AnsiLogger.error('Failed to delete generated temp file: $e',
          tag: 'CompressionService');
    }
  }

  /// Compresses a video using medium H.264 quality.
  static Future<File> compressVideo(File file) async {
    final result = await LightCompressor().compressVideo(
      path: file.path,
      videoQuality: VideoQuality.medium,
      video: Video(
        videoName: 'compressed_${DateTime.now().millisecondsSinceEpoch}.mp4',
      ),
      android: AndroidConfig(
        isSharedStorage: false,
      ),
      // Required by light_compressor_v2; Android ignores it.
      ios: IOSConfig(
        saveInGallery: false,
      ),
    );

    if (result is OnSuccess && result.destinationPath.isNotEmpty) {
      return File(result.destinationPath);
    }

    return file;
  }

  /// Validates file size before upload (15 MB hard limit)
  static bool isWithinSizeLimit(File file) {
    return file.lengthSync() <= 15 * 1024 * 1024;
  }
}
