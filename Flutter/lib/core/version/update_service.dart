// =============================================================================
// UpdateService - App update checker and downloader
// =============================================================================

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:justus/all_imports.dart';

class UpdateService {
  final VersionRepository _repo;

  UpdateService({VersionRepository? repository})
      : _repo = repository ?? VersionRepository();

  static const Duration _checkTimeout = Duration(seconds: 5);

  bool _isDialogShowing = false;
  Future<void>? _startupCheck;

  Future<void> checkVersionOnStartup(BuildContext context) {
    if (kIsWeb) return Future.value();
    return _startupCheck ??= _checkVersion(context);
  }

  Future<void> checkVersion(BuildContext context,
      {bool showNoUpdateToast = false}) {
    if (kIsWeb) return Future.value();
    return _checkVersion(context, showNoUpdateToast: showNoUpdateToast);
  }

  Future<void> _checkVersion(BuildContext context,
      {bool showNoUpdateToast = false}) async {
    if (_isDialogShowing) return;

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
      AnsiLogger.error('Failed to read package info: $e\n$st',
          tag: 'UpdateService');
      if (context.mounted) _reportFailure(context, showNoUpdateToast);
      return;
    }

    final ResultWrapper<AppVersionResponse> result;
    try {
      result = await _repo.checkAppVersion().timeout(_checkTimeout);
    } catch (e, st) {
      AnsiLogger.error('Version check failed: $e\n$st', tag: 'UpdateService');
      if (context.mounted) _reportFailure(context, showNoUpdateToast);
      return;
    }

    final versionInfo = result.valueOrNull;
    if (versionInfo == null) {
      if (context.mounted) _reportFailure(context, showNoUpdateToast);
      return;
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
      return;
    }

    final bool mandatory =
        versionInfo.forceUpdate || localBuild < versionInfo.minBuild;

    if (context.mounted) {
      await _showUpdateDialog(context, versionInfo, mandatory);
    }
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

    await showDialog<void>(
      context: context,
      barrierDismissible: !mandatory,
      builder: (context) => PopScope(
        canPop: !mandatory,
        child: VPDialog(
          title: context.loc.update_availableTitle,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.loc.update_newVersion),
              if (versionInfo.changelog.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  context.loc.update_changelogTitle,
                  style: AppTypography.body.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(versionInfo.changelog),
              ],
            ],
          ),
          actions: [
            if (!mandatory)
              TextButton(
                onPressed: () {
                  _isDialogShowing = false;
                  Navigator.pop(context);
                },
                child: Text(context.loc.update_later),
              ),
            FilledButton(
              onPressed: () {
                unawaited(_launchUpdateUrl(versionInfo.apkUrl));
                if (!mandatory) {
                  _isDialogShowing = false;
                  Navigator.pop(context);
                }
              },
              child: Text(context.loc.update_now),
            ),
          ],
        ),
      ),
    );
    if (!mandatory) {
      _isDialogShowing = false;
    }
  }

  Future<void> _launchUpdateUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      AnsiLogger.error('Could not launch $url', tag: 'UpdateService');
    }
  }
}
