import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

class UpdateDialog extends StatefulWidget {
  final AppVersionResponse versionInfo;
  final bool mandatory;
  final ApkDownloader downloader;
  final ApkVerifier verifier;
  final ApkInstaller installer;

  const UpdateDialog({
    super.key,
    required this.versionInfo,
    required this.mandatory,
    required this.downloader,
    required this.verifier,
    required this.installer,
  });

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  ApkDownloadCancellation? _cancellation;
  bool _downloading = false;
  bool _failed = false;
  bool _verificationFailed = false;
  bool _completed = false;
  int _received = 0;
  int? _total;

  @override
  void dispose() {
    _cancellation?.cancel();
    super.dispose();
  }

  Future<void> _cleanup(File? file) async {
    if (file != null && file.existsSync()) await file.delete();
  }

  Future<void> _startDownload() async {
    if (_downloading || _completed) return;
    final cancellation = ApkDownloadCancellation();
    setState(() {
      _cancellation = cancellation;
      _downloading = true;
      _failed = false;
      _verificationFailed = false;
      _completed = false;
      _received = 0;
      _total = null;
    });

    File? downloaded;
    try {
      if (!widget.verifier.isValidSha256(widget.versionInfo.sha256)) {
        throw const ApkVerificationException('Missing or malformed SHA-256');
      }
      downloaded = await widget.downloader.download(
        widget.versionInfo.apkUrl,
        cancellation: cancellation,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total;
          });
        },
      );
      if (cancellation.isCancelled) {
        throw const ApkDownloadException('Download cancelled');
      }
      final verified = await widget.verifier.verify(
        downloaded,
        widget.versionInfo.sha256,
      );
      if (cancellation.isCancelled || !mounted) {
        throw const ApkDownloadException('Download cancelled');
      }
      await widget.installer.install(verified);
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _completed = true;
      });
    } on ApkVerificationException catch (e, st) {
      await _cleanup(downloaded);
      if (cancellation.isCancelled || !mounted) return;
      AnsiLogger.error('APK verification failed: $e\n$st',
          tag: 'UpdateService');
      setState(() {
        _downloading = false;
        _failed = true;
        _verificationFailed = true;
      });
    } catch (e, st) {
      await _cleanup(downloaded);
      if (cancellation.isCancelled || !mounted) return;
      AnsiLogger.error('APK download failed: $e\n$st', tag: 'UpdateService');
      setState(() {
        _downloading = false;
        _failed = true;
      });
    } finally {
      if (identical(_cancellation, cancellation)) _cancellation = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final total = _total;
    final knownTotal = total != null && total > 0;
    final percent =
        knownTotal ? ((_received * 100) ~/ total).clamp(0, 100) : 0;

    return PopScope(
      canPop: !widget.mandatory && !_downloading,
      child: VPDialog(
        title: loc.update_availableTitle,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(loc.update_newVersion),
            if (widget.versionInfo.changelog.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                loc.update_changelogTitle,
                style: AppTypography.body.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(widget.versionInfo.changelog),
            ],
            if (_downloading || _failed || _completed) ...[
              const SizedBox(height: 16),
              if (!_failed && !_completed) ...[
                Text(loc.update_downloading),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: knownTotal ? _received / total : null,
                ),
                const SizedBox(height: 8),
                Text(
                  knownTotal
                      ? loc.update_downloadProgress(
                          '$percent', '$_received', '$total')
                      : loc.update_downloadProgressUnknown('$_received'),
                ),
              ],
              if (_failed)
                Text(
                  _verificationFailed
                      ? loc.update_verificationFailed
                      : loc.update_downloadFailed,
                  style:
                      AppTypography.body.copyWith(color: context.palette.danger),
                ),
              if (_completed) Text(loc.update_downloadComplete),
            ],
          ],
        ),
        actions: [
          if (!widget.mandatory)
            TextButton(
              onPressed: _downloading ? null : () => Navigator.pop(context),
              child: Text(loc.update_later),
            ),
          if (!_completed)
            FilledButton(
              onPressed: _downloading ? null : _startDownload,
              child: Text(_failed ? loc.update_retry : loc.update_now),
            ),
        ],
      ),
    );
  }
}
