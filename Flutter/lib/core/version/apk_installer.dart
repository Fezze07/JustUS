import 'package:flutter/services.dart';

import 'package:justus/all_imports.dart';

class ApkInstallException implements Exception {
  final String code;
  final String? message;

  const ApkInstallException(this.code, [this.message]);

  @override
  String toString() => 'ApkInstallException($code): $message';
}

class AndroidApkInstaller implements ApkInstaller {
  static const MethodChannel _channel =
      MethodChannel('com.fezze.justus/apk_installer');

  const AndroidApkInstaller();

  @override
  Future<bool> hasInstallPermission() =>
      _invokeBool('hasInstallPermission');

  @override
  Future<void> openInstallPermissionSettings() async {
    final opened = await _invokeBool('openInstallPermissionSettings');
    if (!opened) {
      throw const ApkInstallException(
        'SETTINGS_UNAVAILABLE',
        'Unable to open install permission settings',
      );
    }
  }

  @override
  Future<void> install(VerifiedApk apk) async {
    final installed = await _invokeBool('installApk', {'path': apk.file.path});
    if (!installed) {
      throw const ApkInstallException(
        'INSTALL_FAILED',
        'Package installer did not start',
      );
    }
  }

  Future<bool> _invokeBool(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<bool>(method, arguments) ?? false;
    } on PlatformException catch (e) {
      throw ApkInstallException(e.code, e.message);
    } on MissingPluginException {
      throw const ApkInstallException(
        'UNAVAILABLE',
        'APK installer channel unavailable',
      );
    }
  }
}
