import 'dart:io';

import 'package:crypto/crypto.dart';

class ApkVerificationException implements Exception {
  final String message;

  const ApkVerificationException(this.message);

  @override
  String toString() => 'ApkVerificationException: $message';
}

final class VerifiedApk {
  final File file;

  const VerifiedApk._(this.file);
}

abstract class ApkInstaller {
  Future<bool> hasInstallPermission();

  Future<void> openInstallPermissionSettings();

  Future<void> install(VerifiedApk apk);
}

class NoopApkInstaller implements ApkInstaller {
  const NoopApkInstaller();

  @override
  Future<bool> hasInstallPermission() async => true;

  @override
  Future<void> openInstallPermissionSettings() async {}

  @override
  Future<void> install(VerifiedApk apk) async {}
}

class ApkVerifier {
  const ApkVerifier();

  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

  bool isValidSha256(String value) => _sha256Pattern.hasMatch(value);

  Future<VerifiedApk> verify(File file, String expectedSha256) async {
    if (!isValidSha256(expectedSha256)) {
      throw const ApkVerificationException('Missing or malformed SHA-256');
    }
    final sink = _DigestSink();
    final input = sha256.startChunkedConversion(sink);
    await for (final chunk in file.openRead()) {
      input.add(chunk);
    }
    input.close();
    if (sink.digest.toString() != expectedSha256) {
      throw const ApkVerificationException('SHA-256 mismatch');
    }
    return VerifiedApk._(file);
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? _value;

  Digest get digest => _value!;

  @override
  void add(Digest data) => _value = data;

  @override
  void close() {}
}
