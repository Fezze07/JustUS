import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';

import 'package:justus/all_imports.dart';

class MediaService {
  final ApiService _api;
  final http.Client _http;
  final _logger = Logger(
    printer: PrettyPrinter(
        methodCount: 0,
        errorMethodCount: 5,
        lineLength: 50,
        dateTimeFormat: DateTimeFormat.onlyTimeAndSinceStart),
  );

  MediaService({ApiService? api, http.Client? httpClient})
      : _api = api ?? ApiService(),
        _http = httpClient ?? http.Client();

  // ---------------------------------------------------------------------------
  // GET: Request a temporary signed URL for viewing a file
  // ---------------------------------------------------------------------------
  Future<String?> getDownloadUrl(String filename) async {
    return ApiService.resolveProtectedMediaUrl(filename);
  }

  // ---------------------------------------------------------------------------
  // PUT: Compress → Validate → Get PUT signed URL → Upload to R2 → (Optional) Save metadata
  // ---------------------------------------------------------------------------
  Future<Map<String, dynamic>?> uploadMedia({
    required File file,
    required MediaType type,
    required int userId,
    int? partnerId,
    String? mimeType,
    String? customFolder,
    bool skipRegistration = false,
  }) async {
    File? compressed;
    File? thumbnail;
    try {
      // 1. MIME validation of the source format (fast-fail before compression)
      final sourceMime = mimeType ?? _inferMime(file.path, type);
      final allowed = _allowedMimes[type] ?? [];
      if (allowed.isNotEmpty && !allowed.contains(sourceMime)) {
        throw AppError(
          code: ErrorCodes.apiValidation001,
          message: 'Invalid MIME type: $sourceMime',
        );
      }

      // 2. Size guard BEFORE compression (fast-fail)
      if (!CompressionService.isWithinSizeLimit(file)) {
        throw const AppError(
          code: ErrorCodes.apiValidation001,
          message: 'File exceeds 15 MB limit before compression',
        );
      }

      // 3. Compression
      _logger.i('[MediaService] Starting compression for ${type.name}...');
      if (type == MediaType.image) {
        compressed = await CompressionService.compressImage(file);
      } else if (type == MediaType.video) {
        compressed = await CompressionService.compressVideo(file);
      } else {
        compressed = file;
      }

      final finalSize = await compressed.length();
      final originalName = file.path.split(RegExp(r'[/\\]')).last;

      // 4. Describe the bytes actually uploaded: compression can change the
      // container (e.g. .mov -> .mp4), so the R2 key extension and the
      // Content-Type follow the compressed file. The original name is still
      // sent as metadata.
      final upload = effectiveUpload(
        originalName: originalName,
        uploadedPath: compressed.path,
        fallbackMimeType: sourceMime,
      );

      // 5. Thumbnail generation (best-effort) for Drive image/video uploads
      if (!skipRegistration &&
          (type == MediaType.image || type == MediaType.video)) {
        thumbnail = await _createThumbnail(
          source: type == MediaType.video ? compressed : file,
          type: type,
        );
      }
      final thumbnailSize = thumbnail == null ? null : await thumbnail.length();

      // 6. One batch presign request for the original and its thumbnail
      final presignResult = await _api.createMediaUploadUrls({
        if (customFolder != null) 'folder': customFolder,
        'uploads': [
          {
            'id': _originalUploadId,
            'type': type.name,
            'filename': upload.filename,
            'mimeType': upload.mimeType,
            'size': finalSize,
          },
          if (thumbnail != null)
            {
              'id': _thumbnailUploadId,
              'type': MediaType.image.name,
              'filename': 'thumb.jpg',
              'mimeType': 'image/jpeg',
              'size': thumbnailSize,
            },
        ],
      });

      if (presignResult is! Success<Map<String, dynamic>>) {
        throw ErrorHandler.toAppError(presignResult);
      }

      final presigned = _resultsById(presignResult.value);
      final original = presigned[_originalUploadId];
      if (original == null || original['success'] != true) {
        throw AppError(
          code: ErrorCodes.apiFail001,
          message: _descriptorErrorMessage(original),
        );
      }

      final uploadUrl = original['uploadUrl'] as String;
      final r2Filename = original['filename'] as String;

      // 7. Upload directly to Cloudflare R2
      _logger.i('[MediaService] Uploading to R2: $r2Filename');
      final uploadResult = await _http.put(
        Uri.parse(uploadUrl),
        body: await compressed.readAsBytes(),
        headers: {'Content-Type': upload.mimeType},
      );

      if (uploadResult.statusCode != 200) {
        throw AppError(
          code: ErrorCodes.apiFail001,
          message:
              'R2 upload failed [${uploadResult.statusCode}]: ${uploadResult.body}',
        );
      }

      // 8. Thumbnail upload is best-effort: a failed presign or PUT must not
      // fail the original upload or its registration.
      String? thumbnailKey;
      final thumbnailPresign = presigned[_thumbnailUploadId];
      if (thumbnail != null && thumbnailPresign?['success'] == true) {
        thumbnailKey = await _putThumbnail(
          thumbnail: thumbnail,
          uploadUrl: thumbnailPresign!['uploadUrl'] as String,
          storageKey: thumbnailPresign['filename'] as String,
        );
      }

      // 9. Register metadata via backend
      _logger.i('[MediaService] Registering metadata in backend...');
      final completeResult = await _api.completeMediaUpload({
        'kind': skipRegistration ? 'profile' : 'drive',
        'type': type.name,
        'filename': r2Filename,
        'originalName': originalName,
        'mimeType': upload.mimeType,
        'size': finalSize,
        'metadata': {
          'compressed': type == MediaType.image || type == MediaType.video,
          if (thumbnailKey != null) 'thumbnail': thumbnailKey,
          if (partnerId != null) 'partner_id': partnerId,
        },
      });

      if (completeResult is! Success<Map<String, dynamic>>) {
        throw ErrorHandler.toAppError(completeResult);
      }

      if (skipRegistration) {
        return {
          'filename': completeResult.value['filename'],
          'size': finalSize
        };
      }

      return completeResult.value['item'] as Map<String, dynamic>?;
    } catch (e, stack) {
      _logger.e('[MediaService] Exception in uploadMedia',
          error: e, stackTrace: stack);
      rethrow;
    } finally {
      if (compressed != null) {
        await CompressionService.deleteGenerated(compressed, file);
      }
      if (thumbnail != null) {
        await CompressionService.deleteGenerated(thumbnail, file);
      }
    }
  }

  /// Specialized helper for profile pictures
  Future<String?> uploadProfilePicture(File file, int userId) async {
    final result = await uploadMedia(
      file: file,
      type: MediaType.image,
      userId: userId,
      customFolder: 'profile',
      skipRegistration: true,
    );

    return result?['filename'] as String?;
  }

  static const String _originalUploadId = 'original';
  static const String _thumbnailUploadId = 'thumbnail';

  static Map<String, Map<String, dynamic>> _resultsById(
      Map<String, dynamic> response) {
    final results = <String, Map<String, dynamic>>{};
    final rows = response['results'];
    if (rows is List) {
      for (final row in rows) {
        if (row is Map) {
          final id = row['id']?.toString();
          if (id != null) results[id] = Map<String, dynamic>.from(row);
        }
      }
    }
    return results;
  }

  static String _descriptorErrorMessage(Map<String, dynamic>? result) {
    final error = result?['error'];
    if (error is Map && error['message'] != null) {
      return error['message'].toString();
    }
    return 'Upload URL generation failed';
  }

  Future<File?> _createThumbnail({
    required File source,
    required MediaType type,
  }) async {
    try {
      return type == MediaType.video
          ? await CompressionService.createVideoThumbnail(source)
          : await CompressionService.createThumbnail(source);
    } catch (e, st) {
      _logger.e('[MediaService] Thumbnail generation failed',
          error: e, stackTrace: st);
      return null;
    }
  }

  Future<String?> _putThumbnail({
    required File thumbnail,
    required String uploadUrl,
    required String storageKey,
  }) async {
    try {
      final result = await _http.put(
        Uri.parse(uploadUrl),
        body: await thumbnail.readAsBytes(),
        headers: {'Content-Type': 'image/jpeg'},
      );

      if (result.statusCode != 200) {
        _logger
            .e('[MediaService] Thumbnail upload failed [${result.statusCode}]');
        return null;
      }

      return storageKey;
    } catch (e, st) {
      _logger.e('[MediaService] Thumbnail upload failed',
          error: e, stackTrace: st);
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------
  /// Effective R2 filename and `Content-Type` for the bytes that will be
  /// uploaded. Compression may change the container (`.mov` -> `.mp4`,
  /// `.png` -> `.jpg`); the original name is kept only as metadata.
  static ({String filename, String mimeType}) effectiveUpload({
    required String originalName,
    required String uploadedPath,
    required String fallbackMimeType,
  }) {
    final mimeType = inferMimeFromPath(uploadedPath) ?? fallbackMimeType;
    final extension = _extensionOf(uploadedPath);
    if (extension.isEmpty) {
      return (filename: originalName, mimeType: mimeType);
    }

    final dot = originalName.lastIndexOf('.');
    final base = dot > 0 ? originalName.substring(0, dot) : originalName;
    return (filename: '$base.$extension', mimeType: mimeType);
  }

  static String _extensionOf(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(dot + 1).toLowerCase() : '';
  }

  static String? inferMimeFromPath(String path) {
    final ext = _extensionOf(path);
    const map = {
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
      'png': 'image/png',
      'webp': 'image/webp',
      'gif': 'image/gif',
      'mp4': 'video/mp4',
      'mov': 'video/quicktime',
      'avi': 'video/x-msvideo',
      'mp3': 'audio/mpeg',
      'm4a': 'audio/mp4',
      'aac': 'audio/aac',
      'flac': 'audio/flac',
      'ogg': 'audio/ogg',
      'wav': 'audio/wav',
      'pdf': 'application/pdf',
    };

    return map[ext];
  }

  /// Drive upload type for a MIME string, or `null` when the format is not
  /// supported (including `application/octet-stream`, which carries no type).
  static MediaType? mediaTypeForMime(String mimeType) {
    if (mimeType.startsWith('image/')) return MediaType.image;
    if (mimeType.startsWith('video/')) return MediaType.video;
    if (mimeType.startsWith('audio/')) return MediaType.audio;
    if (mimeType == 'application/pdf') return MediaType.file;
    return null;
  }

  String _inferMime(String path, MediaType type) =>
      inferMimeFromPath(path) ?? 'application/octet-stream';
}

enum MediaType { image, video, audio, file }

const _allowedMimes = {
  MediaType.image: ['image/jpeg', 'image/png', 'image/webp', 'image/gif'],
  MediaType.video: ['video/mp4', 'video/quicktime', 'video/x-msvideo'],
  MediaType.audio: [
    'audio/mpeg',
    'audio/mp4',
    'audio/aac',
    'audio/flac',
    'audio/ogg',
    'audio/wav',
  ],
  MediaType.file: ['application/pdf', 'application/octet-stream'],
};
