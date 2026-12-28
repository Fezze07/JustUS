import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart' as path_provider;

import 'package:justus/all_imports.dart';

class ApkDownloadException implements Exception {
  final String message;

  const ApkDownloadException(this.message);

  @override
  String toString() => 'ApkDownloadException: $message';
}

class ApkDownloadCancellation {
  bool _cancelled = false;
  final Completer<void> _completer = Completer<void>();

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _completer.complete();
  }

  Future<void> get whenCancelled => _completer.future;
}

class ApkDownloader {
  ApkDownloader({
    http.Client? client,
    Future<Directory> Function()? getTemporaryDirectory,
    this.connectTimeout = const Duration(seconds: 15),
    this.chunkTimeout = const Duration(seconds: 30),
  })  : _client = client ?? AppHttpClient.shared,
        _getTemporaryDirectory =
            getTemporaryDirectory ?? path_provider.getTemporaryDirectory;

  final http.Client _client;
  final Future<Directory> Function() _getTemporaryDirectory;
  final Duration connectTimeout;
  final Duration chunkTimeout;

  Future<File> download(
    String url, {
    void Function(int received, int? total)? onProgress,
    ApkDownloadCancellation? cancellation,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw const ApkDownloadException('Invalid or non-HTTPS APK URL');
    }
    if (cancellation?.isCancelled ?? false) {
      throw const ApkDownloadException('Download cancelled');
    }

    final baseDir = await _getTemporaryDirectory();
    if (cancellation?.isCancelled ?? false) {
      throw const ApkDownloadException('Download cancelled');
    }
    final dir = Directory(
        '${baseDir.path}${Platform.pathSeparator}apk_downloads');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final target = File('${dir.path}${Platform.pathSeparator}justus.apk');
    final part = File('${target.path}.part');
    if (part.existsSync()) await part.delete();

    RandomAccessFile? raf;
    StreamIterator<List<int>>? iterator;
    var finished = false;
    try {
      final responseFuture = _client.send(http.Request('GET', uri));
      final response = cancellation == null
          ? await responseFuture.timeout(connectTimeout)
          : await Future.any<http.StreamedResponse?>([
              responseFuture,
              cancellation.whenCancelled.then((_) => null),
            ]).timeout(connectTimeout);
      if (response == null) {
        throw const ApkDownloadException('Download cancelled');
      }
      if (response.statusCode != 200) {
        throw ApkDownloadException('HTTP ${response.statusCode}');
      }

      final length = response.contentLength;
      final int? total = length != null && length >= 0 ? length : null;
      raf = await part.open(mode: FileMode.write);
      iterator = StreamIterator<List<int>>(response.stream);
      var received = 0;
      onProgress?.call(received, total);

      while (true) {
        if (cancellation?.isCancelled ?? false) {
          throw const ApkDownloadException('Download cancelled');
        }
        final bool hasNext;
        if (cancellation == null) {
          hasNext = await iterator.moveNext().timeout(chunkTimeout);
        } else {
          hasNext = await Future.any<bool>([
            iterator.moveNext(),
            cancellation.whenCancelled.then((_) => false),
          ]).timeout(chunkTimeout);
          if (cancellation.isCancelled) {
            throw const ApkDownloadException('Download cancelled');
          }
        }
        if (!hasNext) break;

        final chunk = iterator.current;
        await raf.writeFrom(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }

      await raf.close();
      raf = null;
      if (target.existsSync()) await target.delete();
      await part.rename(target.path);
      finished = true;
      return target;
    } finally {
      await iterator?.cancel();
      await raf?.close();
      if (!finished && part.existsSync()) await part.delete();
    }
  }
}
