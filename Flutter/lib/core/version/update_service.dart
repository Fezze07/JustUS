// =============================================================================
// UpdateService - App update checker and downloader
// =============================================================================

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:justus/all_imports.dart';

enum _VersionCheckOutcome { completed, retryableFailure }

class UpdateService {
  final VersionRepository _repo;
  final ApkDownloader _downloader;
  final ApkVerifier _verifier;
  final ApkInstaller _installer;

  UpdateService({
    VersionRepository? repository,
    ApkDownloader? downloader,
    ApkVerifier? verifier,
    ApkInstaller? installer,
  }) : _repo = repository ?? VersionRepository(),
       _downloader = downloader ?? ApkDownloader(),
       _verifier = verifier ?? const ApkVerifier(),
       _installer =
           installer ??
           (defaultTargetPlatform == TargetPlatform.android
               ? const AndroidApkInstaller()
               : const NoopApkInstaller());

  static const Duration _checkTimeout = Duration(seconds: 5);

  bool _isDialogShowing = false;
  Future<void>? _startupCheck;
  bool _startupCheckRetryPending = false;
  Future<_VersionCheckOutcome>? _checkInFlight;
  final ValueNotifier<AppVersionResponse?> _mandatoryUpdate =
      ValueNotifier<AppVersionResponse?>(null);

  ValueListenable<AppVersionResponse?> get mandatoryUpdate => _mandatoryUpdate;

  Widget buildUpdateDialog(
    AppVersionResponse versionInfo, {
    required bool mandatory,
  }) {
    return UpdateDialog(
      versionInfo: versionInfo,
      mandatory: mandatory,
      downloader: _downloader,
      verifier: _verifier,
      installer: _installer,
    );
  }

  Future<void> checkVersionOnStartup(BuildContext context) {
    if (kIsWeb) return Future.value();

    final active = _startupCheck;
    if (active != null) return active;

    _startupCheckRetryPending = false;
    final check = _runStartupCheck(context);
    _startupCheck = check;
    return check;
  }

  Future<void> retryFailedStartupCheckOnResume(BuildContext context) {
    if (kIsWeb || !_startupCheckRetryPending) return Future.value();
    return checkVersionOnStartup(context);
  }

  Future<void> _runStartupCheck(BuildContext context) async {
    var retryableFailure = true;
    try {
      final outcome = await _startCheck(context);
      retryableFailure = outcome == _VersionCheckOutcome.retryableFailure;
    } finally {
      if (retryableFailure) {
        _startupCheck = null;
        _startupCheckRetryPending = true;
      }
    }
  }

  Future<void> checkVersion(
    BuildContext context, {
    bool showNoUpdateToast = false,
  }) async {
    if (kIsWeb || _isDialogShowing) return;
    await _startCheck(context, showNoUpdateToast: showNoUpdateToast);
  }

  Future<_VersionCheckOutcome> _startCheck(
    BuildContext context, {
    bool showNoUpdateToast = false,
  }) {
    final active = _checkInFlight;
    if (active != null) return active;

    late final Future<_VersionCheckOutcome> check;
    check = _checkVersion(context, showNoUpdateToast: showNoUpdateToast)
        .whenComplete(() {
          if (identical(_checkInFlight, check)) _checkInFlight = null;
        });
    _checkInFlight = check;
    return check;
  }

  Future<_VersionCheckOutcome> _checkVersion(
    BuildContext context, {
    bool showNoUpdateToast = false,
  }) async {
    if (_isDialogShowing) return _VersionCheckOutcome.completed;

    final int localBuild;
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      localBuild = int.tryParse(packageInfo.buildNumber) ?? 0;
      AnsiLogger.log(
        'App locale: version=${packageInfo.version} build=$localBuild',
        color: AnsiLogger.orange,
        tag: 'UpdateService',
      );
    } catch (e, st) {
      AnsiLogger.error(
        'Failed to read package info: $e\n$st',
        tag: 'UpdateService',
      );
      if (context.mounted) _reportFailure(context, showNoUpdateToast);
      return _VersionCheckOutcome.completed;
    }

    final ResultWrapper<AppVersionResponse> result;
    try {
      result = await _repo.checkAppVersion().timeout(_checkTimeout);
    } catch (e, st) {
      AnsiLogger.error('Version check failed: $e\n$st', tag: 'UpdateService');
      if (context.mounted) _reportFailure(context, showNoUpdateToast);
      return _VersionCheckOutcome.retryableFailure;
    }

    final versionInfo = result.valueOrNull;
    if (versionInfo == null) {
      if (context.mounted) _reportFailure(context, showNoUpdateToast);
      return _isRetryableFailure(result)
          ? _VersionCheckOutcome.retryableFailure
          : _VersionCheckOutcome.completed;
    }

    AnsiLogger.log(
      'Server: version=${versionInfo.version} build=${versionInfo.build} '
      'min_build=${versionInfo.minBuild}',
      color: AnsiLogger.orange,
      tag: 'UpdateService',
    );

    final serverBuild = versionInfo.build;

    if (localBuild >= serverBuild) {
      if (showNoUpdateToast && context.mounted) {
        ErrorHandler.showSnackBar(context, context.loc.update_upToDate);
      }
      return _VersionCheckOutcome.completed;
    }

    final bool mandatory =
        versionInfo.forceUpdate || localBuild < versionInfo.minBuild;

    if (mandatory) {
      if (_isDialogShowing) return _VersionCheckOutcome.completed;
      _isDialogShowing = true;
      _mandatoryUpdate.value = versionInfo;
      // Mandatory updates are only cleared by installing and relaunching.
      await Completer<void>().future;
      return _VersionCheckOutcome.completed;
    }

    if (context.mounted && !_isDialogShowing) {
      await _showUpdateDialog(context, versionInfo, mandatory);
    }
    return _VersionCheckOutcome.completed;
  }

  bool _isRetryableFailure(ResultWrapper<AppVersionResponse> result) {
    if (result is NetworkError<AppVersionResponse>) return true;
    if (result is GenericError<AppVersionResponse>) {
      final details = result.details;
      return details is AppError &&
          (details.code == ErrorCodes.localTimeout001 ||
              details.code == ErrorCodes.localNetworkError);
    }
    return false;
  }

  void _reportFailure(BuildContext context, bool showNoUpdateToast) {
    if (showNoUpdateToast) {
      ErrorHandler.handle(AppError.network(), context: context);
    }
  }

  Future<void> _showUpdateDialog(
    BuildContext context,
    AppVersionResponse versionInfo,
    bool mandatory,
  ) async {
    _isDialogShowing = true;

    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: !mandatory,
        builder: (context) =>
            buildUpdateDialog(versionInfo, mandatory: mandatory),
      );
    } finally {
      _isDialogShowing = false;
    }
  }
}
