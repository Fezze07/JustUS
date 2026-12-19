import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'package:justus/all_imports.dart';

enum _UpdatePhase {
  idle,
  downloading,
  installing,
  permissionRequired,
  completed,
  failed,
}

enum _UpdateFailure { download, verification, permission, install }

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

class _UpdateDialogState extends State<UpdateDialog>
    with WidgetsBindingObserver {
  ApkDownloadCancellation? _cancellation;
  _UpdatePhase _phase = _UpdatePhase.idle;
  _UpdateFailure? _failure;
  VerifiedApk? _pendingApk;
  bool _awaitingPermission = false;
  int _received = 0;
  int? _total;

  bool get _busy =>
      _phase == _UpdatePhase.downloading ||
      _phase == _UpdatePhase.installing ||
      _phase == _UpdatePhase.permissionRequired;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancellation?.cancel();
    if (_phase == _UpdatePhase.permissionRequired) {
      _deleteSync(_pendingApk?.file);
    }
    super.dispose();
  }

  void _deleteSync(File? file) {
    if (file != null && file.existsSync()) file.deleteSync();
  }

  Future<void> _cleanup(File? file) async {
    if (file != null && file.existsSync()) await file.delete();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingPermission) {
      _awaitingPermission = false;
      unawaited(_continueAfterPermission());
    }
  }

  Future<void> _startDownload() async {
    if (_phase != _UpdatePhase.idle && _phase != _UpdatePhase.failed) return;
    final cancellation = ApkDownloadCancellation();
    setState(() {
      _cancellation = cancellation;
      _phase = _UpdatePhase.downloading;
      _failure = null;
      _pendingApk = null;
      _awaitingPermission = false;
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
      await _installOrRequestPermission(verified);
    } on ApkVerificationException catch (e, st) {
      await _cleanup(downloaded);
      if (cancellation.isCancelled || !mounted) return;
      AnsiLogger.error('APK verification failed: $e\n$st',
          tag: 'UpdateService');
      setState(() {
        _phase = _UpdatePhase.failed;
        _failure = _UpdateFailure.verification;
      });
    } catch (e, st) {
      await _cleanup(downloaded);
      if (cancellation.isCancelled || !mounted) return;
      AnsiLogger.error('APK download failed: $e\n$st', tag: 'UpdateService');
      setState(() {
        _phase = _UpdatePhase.failed;
        _failure = _UpdateFailure.download;
      });
    } finally {
      if (identical(_cancellation, cancellation)) _cancellation = null;
    }
  }

  Future<void> _installOrRequestPermission(VerifiedApk verified) async {
    _pendingApk = verified;
    setState(() => _phase = _UpdatePhase.installing);

    final bool permitted;
    try {
      permitted = await widget.installer.hasInstallPermission();
    } catch (e, st) {
      await _recordInstallFailure(_UpdateFailure.install, e, st);
      return;
    }
    if (!mounted) return;

    if (!permitted) {
      setState(() {
        _phase = _UpdatePhase.permissionRequired;
        _awaitingPermission = true;
      });
      try {
        await widget.installer.openInstallPermissionSettings();
      } catch (e, st) {
        if (!mounted || !_awaitingPermission) return;
        _awaitingPermission = false;
        await _recordInstallFailure(_UpdateFailure.permission, e, st);
      }
      return;
    }
    await _launchInstaller(verified);
  }

  Future<void> _continueAfterPermission() async {
    final verified = _pendingApk;
    if (!mounted || verified == null) return;

    final bool permitted;
    try {
      permitted = await widget.installer.hasInstallPermission();
    } catch (e, st) {
      await _recordInstallFailure(_UpdateFailure.install, e, st);
      return;
    }
    if (!mounted) return;

    if (!permitted) {
      await _recordInstallFailure(
        _UpdateFailure.permission,
        const ApkInstallException('PERMISSION_DENIED'),
        null,
      );
      return;
    }
    await _launchInstaller(verified);
  }

  Future<void> _launchInstaller(VerifiedApk verified) async {
    if (!mounted) return;
    setState(() {
      _phase = _UpdatePhase.installing;
      _failure = null;
    });
    try {
      await widget.installer.install(verified);
    } on ApkInstallException catch (e, st) {
      final failure = e.code == 'PERMISSION_REQUIRED'
          ? _UpdateFailure.permission
          : _UpdateFailure.install;
      await _recordInstallFailure(failure, e, st);
      return;
    } catch (e, st) {
      await _recordInstallFailure(_UpdateFailure.install, e, st);
      return;
    }
    if (!mounted) return;
    setState(() {
      _pendingApk = null;
      _phase = _UpdatePhase.completed;
    });
  }

  Future<void> _recordInstallFailure(
    _UpdateFailure failure,
    Object error,
    StackTrace? stack,
  ) async {
    final pending = _pendingApk;
    _pendingApk = null;
    await _cleanup(pending?.file);
    if (!mounted) return;
    final details = stack == null ? '$error' : '$error\n$stack';
    AnsiLogger.error('APK installation failed: $details', tag: 'UpdateService');
    setState(() {
      _phase = _UpdatePhase.failed;
      _failure = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final total = _total;
    final knownTotal = total != null && total > 0;
    final percent =
        knownTotal ? ((_received * 100) ~/ total).clamp(0, 100) : 0;
    final phase = _phase;
    final failure = _failure;
    final failureMessage = switch (failure) {
      _UpdateFailure.verification => loc.update_verificationFailed,
      _UpdateFailure.permission => loc.update_permissionRequired,
      _UpdateFailure.install => loc.update_installFailed,
      _ => loc.update_downloadFailed,
    };

    return PopScope(
      canPop: !widget.mandatory && !_busy,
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
            if (phase == _UpdatePhase.downloading) ...[
              const SizedBox(height: 16),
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
            if (phase == _UpdatePhase.installing ||
                phase == _UpdatePhase.permissionRequired) ...[
              const SizedBox(height: 16),
              Text(loc.update_installing),
              if (phase == _UpdatePhase.permissionRequired) ...[
                const SizedBox(height: 8),
                Text(loc.update_permissionNeeded),
              ],
            ],
            if (phase == _UpdatePhase.failed) ...[
              const SizedBox(height: 16),
              Text(
                failureMessage,
                style:
                    AppTypography.body.copyWith(color: context.palette.danger),
              ),
            ],
            if (phase == _UpdatePhase.completed) ...[
              const SizedBox(height: 16),
              Text(loc.update_downloadComplete),
            ],
          ],
        ),
        actions: [
          if (!widget.mandatory)
            TextButton(
              onPressed: _busy ? null : () => Navigator.pop(context),
              child: Text(loc.update_later),
            ),
          if (phase != _UpdatePhase.completed)
            FilledButton(
              onPressed: _busy ? null : _startDownload,
              child: Text(
                phase == _UpdatePhase.failed
                    ? loc.update_retry
                    : loc.update_now,
              ),
            ),
        ],
      ),
    );
  }
}
