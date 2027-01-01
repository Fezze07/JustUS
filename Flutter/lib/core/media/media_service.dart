import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'package:justus/all_imports.dart';

class MediaService {
  final ApiService _api;
  final http.Client _http;

  MediaService({ApiService? api, http.Client? httpClient})
      : _api = api ?? ApiService(),
        _http = httpClient ?? AppHttpClient.shared;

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
    final uploadId = const Uuid().v4();
    final total = Stopwatch()..start();
    var stage = 'validation';
    var stageWatch = Stopwatch()..start();
    void begin(String name) {
      stage = name;
      stageWatch = Stopwatch()..start();
    }

    File? compressed;
    File? thumbnail;
    int? thumbnailSize;
    int? originalSize;
    try {
      if (customFolder == 'profile' && type != MediaType.image) {
        throw const AppError(
          code: ErrorCodes.apiValidation001,
          message: 'Profile uploads must be images',
        );
      }

      // 1. MIME validation of the source format (fast-fail before compression)
      final sourceMime = mimeType ?? _inferMime(file.path, type);
      originalSize = await file.length();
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
      begin('compression');
      if (type == MediaType.image) {
        compressed = await CompressionService.compressImage(file);
      } else if (type == MediaType.video) {
        compressed = await CompressionService.compressVideo(file);
      } else {
        compressed = file;
      }

      final finalSize = await compressed.length();
      final originalName = file.path.split(RegExp(r'[/\\]')).last;
      _logStage(
        uploadId: uploadId,
        stage: 'compression',
        result: 'success',
        durationMs: stageWatch.elapsedMilliseconds,
        fields: {
          'type': type.name,
          'originalBytes': originalSize,
          'compressedBytes': finalSize,
        },
      );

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
      begin('thumbnail_generation');
      if (!skipRegistration &&
          (type == MediaType.image || type == MediaType.video)) {
        final generated = await _createThumbnail(
          uploadId: uploadId,
          source: type == MediaType.video ? compressed : file,
          type: type,
        );
        thumbnail = generated?.file;
        thumbnailSize = generated?.size;
      } else {
        _logStage(
          uploadId: uploadId,
          stage: 'thumbnail_generation',
          result: 'skipped',
          durationMs: 0,
          fields: {'reason': skipRegistration ? 'profile' : 'type'},
        );
      }

      // 6. One batch presign request for the original and its thumbnail
      begin('presign');
      final presignResult = await _api.createMediaUploadUrls({
        'folder': ?customFolder,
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

      _logStage(
        uploadId: uploadId,
        stage: 'presign',
        result: 'success',
        durationMs: stageWatch.elapsedMilliseconds,
        fields: {
          'descriptors': thumbnail == null ? 1 : 2,
          'originalBytes': finalSize,
          'thumbnailBytes': ?thumbnailSize,
        },
      );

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

      // 7. Upload the original and its thumbnail to Cloudflare R2 concurrently
      begin('original_upload');
      final originalWatch = Stopwatch()..start();
      stageWatch = originalWatch;
      final originalFuture = _sendOriginal(
        uploadUrl: uploadUrl,
        compressed: compressed,
        mimeType: upload.mimeType,
      );
      final thumbnailFuture = _uploadThumbnail(
        uploadId: uploadId,
        thumbnail: thumbnail,
        sizeBytes: thumbnailSize,
        presign: presigned[_thumbnailUploadId],
      );

      http.Response? uploadResult;
      Object? originalError;
      StackTrace? originalStack;
      try {
        uploadResult = await originalFuture;
      } catch (e, st) {
        originalError = e;
        originalStack = st;
      }
      originalWatch.stop();
      if (originalError == null && uploadResult!.statusCode == 200) {
        _logStage(
          uploadId: uploadId,
          stage: 'original_upload',
          result: 'success',
          durationMs: originalWatch.elapsedMilliseconds,
          fields: {
            'sizeBytes': finalSize,
            'statusCode': uploadResult.statusCode,
          },
        );
      }

      // 8. Thumbnail upload is best-effort: a failed presign or PUT must not
      // fail the original upload or its registration.
      final thumbnailKey = await thumbnailFuture;

      if (originalError != null) {
        stage = 'original_upload';
        stageWatch = originalWatch;
        Error.throwWithStackTrace(originalError, originalStack!);
      }
      if (uploadResult!.statusCode != 200) {
        stage = 'original_upload';
        stageWatch = originalWatch;
        throw AppError(
          code: ErrorCodes.apiFail001,
          message:
              'R2 upload failed [${uploadResult.statusCode}]: ${uploadResult.body}',
        );
      }

      // 9. Register metadata via backend
      begin('metadata');
      final completeResult = await _api.completeMediaUpload({
        'kind': skipRegistration ? 'profile' : 'drive',
        'type': type.name,
        'filename': r2Filename,
        'originalName': originalName,
        'mimeType': upload.mimeType,
        'size': finalSize,
        'uploadId': uploadId,
        'metadata': {
          'compressed': type == MediaType.image || type == MediaType.video,
          'thumbnail': ?thumbnailKey,
          'partner_id': ?partnerId,
        },
      });

      if (completeResult is! Success<Map<String, dynamic>>) {
        throw ErrorHandler.toAppError(completeResult);
      }

      final item = completeResult.value['item'];
      final itemId = item is Map ? item['id'] : null;
      _logStage(
        uploadId: uploadId,
        stage: 'metadata',
        result: 'success',
        durationMs: stageWatch.elapsedMilliseconds,
        fields: {
          'kind': skipRegistration ? 'profile' : 'drive',
          'sizeBytes': finalSize,
          'itemId': ?itemId,
        },
      );

      // 10. Drive notifications are enqueued by the backend inside the
      // completion RPC; the client only reports the returned flag.
      final notificationEnqueued =
          completeResult.value['notification_enqueued'] == true;
      _logStage(
        uploadId: uploadId,
        stage: 'notification',
        result: skipRegistration
            ? 'skipped'
            : (notificationEnqueued ? 'success' : 'skipped'),
        durationMs: 0,
        fields: {
          'mode': 'backend_outbox',
          if (skipRegistration) 'reason': 'profile',
          if (!skipRegistration) 'enqueued': notificationEnqueued,
        },
      );

      if (skipRegistration) {
        return {
          'filename': completeResult.value['filename'],
          'size': finalSize
        };
      }

      return completeResult.value['item'] as Map<String, dynamic>?;
    } catch (e, stack) {
      _logStage(
        uploadId: uploadId,
        stage: stage,
        result: 'failure',
        durationMs: stageWatch.elapsedMilliseconds,
        fields: {
          'totalDurationMs': total.elapsedMilliseconds,
          'type': type.name,
          'originalBytes': ?originalSize,
        },
        error: e,
        stackTrace: stack,
      );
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

  void _logStage({
    required String uploadId,
    required String stage,
    required String result,
    required int durationMs,
    Map<String, Object?> fields = const {},
    Object? error,
    StackTrace? stackTrace,
  }) {
    final parts = <String>[
      'uploadId=$uploadId',
      'stage=$stage',
      'result=$result',
      'durationMs=$durationMs',
      for (final entry in fields.entries) '${entry.key}=${entry.value}',
    ];
    final message = parts.join(' ');

    if (error != null || result == 'failure') {
      final details = error == null ? '' : ' error=$error';
      final stack = stackTrace == null ? '' : '\n$stackTrace';
      AnsiLogger.error('$message$details$stack', tag: 'MediaService');
    } else {
      AnsiLogger.api(message, tag: 'MediaService');
    }
  }

  /// Best-effort thumbnail: any generation or size-validation failure returns
  /// `null` so the original upload is never blocked by its thumbnail.
  Future<({File file, int size})?> _createThumbnail({
    required String uploadId,
    required File source,
    required MediaType type,
  }) async {
    final watch = Stopwatch()..start();
    try {
      final thumbnail = type == MediaType.video
          ? await CompressionService.createVideoThumbnail(source)
          : await CompressionService.createThumbnail(source);
      final size = await thumbnail.length();
      if (size <= 0) {
        throw const FileSystemException('Generated thumbnail is empty');
      }
      _logStage(
        uploadId: uploadId,
        stage: 'thumbnail_generation',
        result: 'success',
        durationMs: watch.elapsedMilliseconds,
        fields: {
          'type': type.name,
          'sizeBytes': size,
        },
      );
      return (file: thumbnail, size: size);
    } catch (e, st) {
      _logStage(
        uploadId: uploadId,
        stage: 'thumbnail_generation',
        result: 'failure',
        durationMs: watch.elapsedMilliseconds,
        fields: {'type': type.name},
        error: e,
        stackTrace: st,
      );
      return null;
    }
  }

  Future<http.Response> _sendOriginal({
    required String uploadUrl,
    required File compressed,
    required String mimeType,
  }) async {
    return _http.put(
      Uri.parse(uploadUrl),
      body: await compressed.readAsBytes(),
      headers: {'Content-Type': mimeType},
    );
  }

  Future<String?> _uploadThumbnail({
    required String uploadId,
    required File? thumbnail,
    required int? sizeBytes,
    required Map<String, dynamic>? presign,
  }) async {
    if (thumbnail == null) return null;
    final presignEntry = presign;
    if (presignEntry?['success'] != true) {
      _logStage(
        uploadId: uploadId,
        stage: 'thumbnail_upload',
        result: 'skipped',
        durationMs: 0,
        fields: {'reason': 'presign_failed'},
      );
      return null;
    }
    return _putThumbnail(
      uploadId: uploadId,
      thumbnail: thumbnail,
      sizeBytes: sizeBytes!,
      uploadUrl: presignEntry!['uploadUrl'] as String,
      storageKey: presignEntry['filename'] as String,
    );
  }

  Future<String?> _putThumbnail({
    required String uploadId,
    required File thumbnail,
    required int sizeBytes,
    required String uploadUrl,
    required String storageKey,
  }) async {
    final watch = Stopwatch()..start();
    try {
      final result = await _http.put(
        Uri.parse(uploadUrl),
        body: await thumbnail.readAsBytes(),
        headers: {'Content-Type': 'image/jpeg'},
      );

      if (result.statusCode != 200) {
        _logStage(
          uploadId: uploadId,
          stage: 'thumbnail_upload',
          result: 'failure',
          durationMs: watch.elapsedMilliseconds,
          fields: {
            'sizeBytes': sizeBytes,
            'statusCode': result.statusCode,
          },
        );
        return null;
      }

      _logStage(
        uploadId: uploadId,
        stage: 'thumbnail_upload',
        result: 'success',
        durationMs: watch.elapsedMilliseconds,
        fields: {
          'sizeBytes': sizeBytes,
          'statusCode': result.statusCode,
        },
      );
      return storageKey;
    } catch (e, st) {
      _logStage(
        uploadId: uploadId,
        stage: 'thumbnail_upload',
        result: 'failure',
        durationMs: watch.elapsedMilliseconds,
        fields: {'sizeBytes': sizeBytes},
        error: e,
        stackTrace: st,
      );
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
      'opus': 'audio/ogg',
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
