import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:justus/all_imports.dart';

class ApiSessionState {
  String? _cachedDeviceFingerprint;
  String? _cachedRequestBindingSecret;
  Future<String?>? _bindingSecretRecovery;
  DateTime? _lastBindingSecretSyncAttempt;

  Future<void> Function()? onSessionExpired;
  Future<void> Function()? onMissingBindingSecret;

  Future<bool> Function(String? staleAccessToken)? tokenRefreshHandler;
  String? Function()? readAccessTokenForTest;

  String? get cachedRequestBindingSecret => _cachedRequestBindingSecret;

  void setCachedRequestBindingSecret(String secret) {
    _cachedRequestBindingSecret = secret;
  }

  void clearHeadersCache() {
    _cachedDeviceFingerprint = null;
    _cachedRequestBindingSecret = null;
    _bindingSecretRecovery = null;
    _lastBindingSecretSyncAttempt = null;
  }

  Future<void> primeDeviceFingerprint() async {
    _cachedDeviceFingerprint ??=
        await StorageService.getOrCreateDeviceFingerprint();
  }

  Future<String> ensureDeviceFingerprint() async {
    final cached = _cachedDeviceFingerprint;
    if (cached != null) return cached;

    final fingerprint = await StorageService.getOrCreateDeviceFingerprint();
    _cachedDeviceFingerprint = fingerprint;

    return fingerprint;
  }

  Map<String, String> get authHeaders {
    final token = readAccessToken();
    if (token == null || token.isEmpty) {
      return const {};
    }

    final fingerprint = _cachedDeviceFingerprint;

    return {
      'Authorization': 'Bearer $token',
      if (fingerprint != null && fingerprint.isNotEmpty)
        'X-Device-Fingerprint': fingerprint,
    };
  }

  String? readAccessToken() {
    final override = readAccessTokenForTest;
    if (override != null) {
      return override();
    }

    try {
      return Supabase.instance.client.auth.currentSession?.accessToken;
    } catch (error) {
      AnsiLogger.error(
        'Access token unavailable: $error',
        tag: 'ApiService',
      );

      return null;
    }
  }

  Future<String?> ensureBindingSecret() async {
    var secret = _cachedRequestBindingSecret;
    if (secret == null) {
      secret = await StorageService.getRequestBindingSecret();
      _cachedRequestBindingSecret = secret;
    }

    return secret;
  }

  Future<String?> recoverBindingSecret() {
    final inFlight = _bindingSecretRecovery;
    if (inFlight != null) return inFlight;

    final now = DateTime.now();
    final lastAttempt = _lastBindingSecretSyncAttempt;
    if (lastAttempt != null &&
        now.difference(lastAttempt) < const Duration(seconds: 30)) {
      return Future.value(_cachedRequestBindingSecret);
    }

    _lastBindingSecretSyncAttempt = now;
    final recovery = _runBindingSecretRecovery().whenComplete(() {
      _bindingSecretRecovery = null;
    });
    _bindingSecretRecovery = recovery;

    return recovery;
  }

  Future<String?> _runBindingSecretRecovery() async {
    final previous = _cachedRequestBindingSecret;

    try {
      await onMissingBindingSecret?.call();
    } catch (e) {
      AnsiLogger.error('Binding secret recovery failed: $e', tag: 'ApiService');
    }

    final cached = _cachedRequestBindingSecret;
    final stored = await StorageService.getRequestBindingSecret();
    final secret = cached != previous ? cached : (stored ?? cached);
    _cachedRequestBindingSecret = secret;

    return (secret == null || secret.isEmpty) ? null : secret;
  }
}
