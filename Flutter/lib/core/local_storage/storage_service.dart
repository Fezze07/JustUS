// =============================================================================
// StorageService - Local storage wrapper
// =============================================================================

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'package:justus/all_imports.dart';

// --- Isolate helpers for JSON operations ---
// Top-level functions required by compute() for isolate offloading.

Map<String, dynamic> _isolateDecodeMap(String json) =>
    jsonDecode(json) as Map<String, dynamic>;

List<dynamic> _isolateDecodeList(String json) =>
    jsonDecode(json) as List<dynamic>;

String _isolateEncodeMap(Map<String, dynamic> map) => jsonEncode(map);

String _isolateEncodeList(List<Map<String, dynamic>> list) => jsonEncode(list);

class StorageService {
  static const String _keyUsername = 'username';
  static const String _keyUserId = 'user_id';
  static const String _keyPartnerId = 'partner_id';
  static const String _keyPartnershipId = 'partnership_id';
  static const String _keyPartnerDisplayName = 'partner_display_name';
  static const String _keyCoupleEmojis = 'couple_emojis';
  static const String _keyMissYouTotal = 'miss_you';
  static const String _keyBucketList = 'bucket_list';
  static const String _keyGameQuestion = 'game_question';
  static const String _keyGameHistory = 'game_history';
  static const String _keyReminderAvailableAt = 'game_reminder_available_at';
  static const String _keyDriveCache = 'drive_cache';
  static const String _keyFavoritesCache = 'favorites_cache';
  static const String _keyFavoritesHasMore = 'favorites_has_more';
  static const String _keyFavoritesCached = 'favorites_cached';
  static const String _keyUserProfile = 'user_profile';
  static const String _keyPartnerProfile = 'partner_profile';
  static const String _keyProfilePicVersion = 'profile_pic_version';
  static const String _keyRecentEmojis = 'recent_emojis';
  static const String _keyMoodMe = 'mood_me';
  static const String _keyMoodPartner = 'mood_partner';
  static const String _keyDeviceFingerprint = 'device_fingerprint';
  static const String _keyRequestBindingSecret = 'request_binding_secret';
  static const String _keyTimeline = 'mood_timeline';
  static const String _keyNotificationsEnabled = 'notifications_enabled';
  static const String _keyPendingSignupEmail = 'pending_signup_email';

  static SharedPreferences? _prefs;
  static const _secureStorage = FlutterSecureStorage();

  static int? _activePartnershipId;

  static int? get activePartnershipId => _activePartnershipId;

  /// Feature cache keys that hold partnership-scoped data. Namespaced with the
  /// active partnership id (F-SC8) and purged on partnership transitions.
  static const _partnershipScopedCacheKeys = [
    _keyMissYouTotal,
    _keyMoodMe,
    _keyMoodPartner,
    _keyRecentEmojis,
    _keyTimeline,
    _keyBucketList,
    _keyGameQuestion,
    _keyGameHistory,
    _keyDriveCache,
    _keyFavoritesCache,
    _keyFavoritesHasMore,
    _keyFavoritesCached,
    _keyPartnerProfile,
  ];

  static Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
  }

  static SharedPreferences get prefsSync {
    assert(_prefs != null, 'SharedPreferences not yet initialized');
    return _prefs!;
  }

  static Future<SharedPreferences> get prefs async {
    _prefs ??= await SharedPreferences.getInstance();

    return _prefs!;
  }

  static void resetForTest() {
    _prefs = null;
    _activePartnershipId = null;
    CacheService.setPartnership(null);
  }

  // -------------------- Helpers --------------------

  /// Namespaces a partnership-scoped feature cache key with the active
  /// partnership id, so a partnership change never exposes the previous
  /// partner's cached data (F-SC8).
  static String _feat(String base) =>
      _activePartnershipId == null ? base : '$base:$_activePartnershipId';

  /// Sets the active partnership used to namespace feature caches and
  /// checkpoints. Called on cold start (`AuthState.init`) and after every
  /// partnership id write. Does not clear any cached data.
  static void setActivePartnership(int? partnershipId) {
    _activePartnershipId = partnershipId;
    CacheService.setPartnership(partnershipId);
  }

  /// Removes partnership-scoped feature cache and checkpoint variants for the
  /// previous/next scope plus the unscoped legacy variant.
  static Future<void> purgeCacheVariants({int? oldId, int? newId}) async {
    final p = await prefs;
    final oldScope = oldId?.toString();
    final newScope = newId?.toString();
    for (final base in _partnershipScopedCacheKeys) {
      await p.remove(base);
      if (oldScope != null) await p.remove('$base:$oldScope');
      if (newScope != null) await p.remove('$base:$newScope');
    }
    await CacheService.purge(oldId: oldId, newId: newId);
  }

  static Future<void> _saveJson(String key, Map<String, dynamic> json) async {
    final p = await prefs;
    final encoded = await compute(_isolateEncodeMap, json);
    await p.setString(key, encoded);
  }

  static Future<T?> _getJson<T>(
      String key, T Function(Map<String, dynamic>) fromJson) async {
    final p = await prefs;
    final raw = p.getString(key);
    if (raw == null) return null;
    try {
      final decoded = await compute(_isolateDecodeMap, raw);
      return fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _saveJsonList<T>(
      String key, List<T> list, Map<String, dynamic> Function(T) toJson) async {
    final p = await prefs;
    final maps = list.map((e) => toJson(e)).toList();
    final encoded = await compute(_isolateEncodeList, maps);
    await p.setString(key, encoded);
  }

  static Future<List<T>> _getJsonList<T>(
      String key, T Function(Map<String, dynamic>) fromJson) async {
    final p = await prefs;
    final raw = p.getString(key);
    if (raw == null) return [];
    try {
      final decoded = await compute(_isolateDecodeList, raw);
      return decoded.map((e) => fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }

  // -------------------- Username --------------------

  static Future<void> saveUsername(String username) async {
    final p = await prefs;
    await p.setString(_keyUsername, username);
  }

  static Future<String?> getUsername() async {
    final p = await prefs;

    return p.getString(_keyUsername);
  }

  // -------------------- User ID (DB Integer ID) --------------------

  static Future<void> saveUserId(int id) async {
    await _secureStorage.write(key: _keyUserId, value: id.toString());
  }

  static Future<int?> getUserId() async {
    final val = await _secureStorage.read(key: _keyUserId);

    return val != null ? int.tryParse(val) : null;
  }

  // -------------------- Device Binding --------------------

  static Future<String> getOrCreateDeviceFingerprint() async {
    final existing = await _secureStorage.read(key: _keyDeviceFingerprint);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }

    final created = const Uuid().v4();
    await _secureStorage.write(key: _keyDeviceFingerprint, value: created);

    return created;
  }

  static Future<void> saveRequestBindingSecret(String secret) async {
    await _secureStorage.write(key: _keyRequestBindingSecret, value: secret);
    ApiService.setCachedRequestBindingSecret(secret);
  }

  static Future<String?> getRequestBindingSecret() async {
    return _secureStorage.read(key: _keyRequestBindingSecret);
  }

  // -------------------- Partner --------------------

  static Future<void> savePartner(int partnerId, String displayName) async {
    final p = await prefs;
    await _secureStorage.write(key: _keyPartnerId, value: partnerId.toString());
    await p.setString(_keyPartnerDisplayName, displayName);
  }

  static Future<int?> getPartnerId() async {
    final val = await _secureStorage.read(key: _keyPartnerId);
    final id = val != null ? int.tryParse(val) : null;

    return id != null && id != -1 ? id : null;
  }

  static Future<String?> getPartnerDisplayName() async {
    final p = await prefs;

    return p.getString(_keyPartnerDisplayName);
  }

  static Future<void> savePartnershipId(int partnershipId) async {
    final oldId = await getPartnershipId();
    await _secureStorage.write(
        key: _keyPartnershipId, value: partnershipId.toString());
    if (oldId != partnershipId) {
      await purgeCacheVariants(oldId: oldId, newId: partnershipId);
    }
    setActivePartnership(partnershipId);
  }

  static Future<int?> getPartnershipId() async {
    final val = await _secureStorage.read(key: _keyPartnershipId);
    final id = val != null ? int.tryParse(val) : null;

    return id != null && id != -1 ? id : null;
  }

  // -------------------- Couple Emoji --------------------

  static Future<void> saveCoupleEmojis(int partnershipId, String emojis) async {
    final p = await prefs;
    await p.setString(
      _keyCoupleEmojis,
      jsonEncode({'partnership_id': partnershipId, 'emojis': emojis}),
    );
  }

  /// Returns the cached emoji only when it was stored for [partnershipId].
  static Future<String?> getCoupleEmojis(int partnershipId) async {
    final raw = (await prefs).getString(_keyCoupleEmojis);
    if (raw == null) {
      return null;
    }
    try {
      final stored = jsonDecode(raw) as Map<String, dynamic>;
      if (stored['partnership_id'] != partnershipId) {
        return null;
      }

      return stored['emojis'] as String?;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearCoupleEmojis() async {
    await (await prefs).remove(_keyCoupleEmojis);
  }

  // -------------------- Miss You --------------------

  static Future<void> saveTotalMissYou(int total) async {
    final p = await prefs;
    await p.setInt(_feat(_keyMissYouTotal), total);
  }

  static Future<int?> getTotalMissYou() async {
    final p = await prefs;

    return p.containsKey(_feat(_keyMissYouTotal))
        ? p.getInt(_feat(_keyMissYouTotal))
        : null;
  }

  // -------------------- Bucket List --------------------

  static Future<void> saveBucketList(List<BucketItem> list) async {
    await _saveJsonList(_feat(_keyBucketList), list, (e) => e.toJson());
  }

  static Future<List<BucketItem>> getBucketList() async {
    return _getJsonList(_feat(_keyBucketList), BucketItem.fromJson);
  }

  // -------------------- Game --------------------

  static Future<void> saveGameQuestion(GameNewQuestionResponse question) async {
    await _saveJson(_feat(_keyGameQuestion), question.toJson());
  }

  static Future<GameNewQuestionResponse?> getCachedGameQuestion() async {
    return _getJson(_feat(_keyGameQuestion), GameNewQuestionResponse.fromJson);
  }

  static Future<void> clearCachedGameQuestion() async {
    final p = await prefs;
    await p.remove(_feat(_keyGameQuestion));
  }

  static Future<void> saveGameHistory(List<GameHistoryItem> items) async {
    await _saveJsonList(_feat(_keyGameHistory), items, (e) => e.toJson());
  }

  static Future<void> clearGameHistory() async {
    final p = await prefs;
    await p.remove(_feat(_keyGameHistory));
  }

  static Future<List<GameHistoryItem>> getGameHistory() async {
    return _getJsonList(_feat(_keyGameHistory), GameHistoryItem.fromJson);
  }

  /// Caches the server-provided reminder expiration for [userId]. The key is
  /// user scoped (not partnership scoped): the backend cooldown belongs to the
  /// sender, independent of the recipient/partnership.
  static Future<void> saveReminderAvailableAt(
      int userId, DateTime? availableAt) async {
    final p = await prefs;
    final key = '$_keyReminderAvailableAt:$userId';
    if (availableAt == null) {
      await p.remove(key);
    } else {
      await p.setString(key, availableAt.toIso8601String());
    }
  }

  static Future<DateTime?> getReminderAvailableAt(int userId) async {
    final raw = (await prefs).getString('$_keyReminderAvailableAt:$userId');
    return raw != null ? DateTime.tryParse(raw) : null;
  }

  // -------------------- Drive --------------------

  static Future<void> saveDriveItems(List<DriveItem> items) async {
    await _saveJsonList(_feat(_keyDriveCache), items, (e) => e.toJson());
  }

  static Future<List<DriveItem>> getDriveItems() async {
    return _getJsonList(_feat(_keyDriveCache), DriveItem.fromJson);
  }

  static Future<void> saveFavoriteItems(
      List<DriveItem> items, bool hasMore) async {
    await _saveJsonList(_feat(_keyFavoritesCache), items, (e) => e.toJson());
    final p = await prefs;
    await p.setBool(_feat(_keyFavoritesHasMore), hasMore);
    await p.setBool(_feat(_keyFavoritesCached), true);
  }

  static Future<(List<DriveItem>, bool, bool)> getFavoriteItems() async {
    final items =
        await _getJsonList(_feat(_keyFavoritesCache), DriveItem.fromJson);
    final p = await prefs;
    final hasMore = p.getBool(_feat(_keyFavoritesHasMore)) ?? false;
    final cached = p.getBool(_feat(_keyFavoritesCached)) ?? false;
    return (items, hasMore, cached);
  }

  // -------------------- Profile --------------------

  static Future<void> saveUserProfile(User user) async {
    await _saveJson(_keyUserProfile, user.toCacheJson());
  }

  static Future<User?> getUserProfile() async {
    return _getJson(_keyUserProfile, User.fromJson);
  }

  static Future<void> savePartnerProfile(User user) async {
    await _saveJson(_feat(_keyPartnerProfile), user.toCacheJson());
  }

  static Future<User?> getPartnerProfile() async {
    return _getJson(_feat(_keyPartnerProfile), User.fromJson);
  }

  static Future<void> saveProfilePicVersion(int version) async {
    final p = await prefs;
    await p.setInt(_keyProfilePicVersion, version);
  }

  static Future<int?> getProfilePicVersion() async {
    final p = await prefs;

    return p.getInt(_keyProfilePicVersion);
  }

  // -------------------- Notifications --------------------

  static Future<bool> getNotificationsEnabled() async =>
      (await prefs).getBool(_keyNotificationsEnabled) ?? false;

  static Future<void> setNotificationsEnabled(bool enabled) async =>
      (await prefs).setBool(_keyNotificationsEnabled, enabled);

  // -------------------- Mood --------------------

  static Future<void> saveMood(String target, String emoji) async {
    final p = await prefs;
    final key = _feat(target == 'me' ? _keyMoodMe : _keyMoodPartner);
    await p.setString(key, emoji);
  }

  static Future<String?> getMood(String target) async {
    final p = await prefs;
    final key = _feat(target == 'me' ? _keyMoodMe : _keyMoodPartner);

    return p.getString(key);
  }

  static Future<void> saveRecentEmojis(List<String> emojis) async {
    final p = await prefs;
    await p.setStringList(_feat(_keyRecentEmojis), emojis);
  }

  static Future<List<String>> getRecentEmojis() async {
    final p = await prefs;

    return p.getStringList(_feat(_keyRecentEmojis)) ?? [];
  }

  static Future<void> saveTimeline(List<MoodEntry> entries) async {
    await _saveJsonList(_feat(_keyTimeline), entries, (e) => e.toJson());
  }

  static Future<List<MoodEntry>> getTimeline() async {
    return _getJsonList(_feat(_keyTimeline), MoodEntry.fromJson);
  }

  static Future<void> savePendingSignupEmail(String email) async {
    final p = await prefs;
    final trimmed = email.trim();
    if (trimmed.isEmpty) {
      await p.remove(_keyPendingSignupEmail);
      return;
    }
    await p.setString(_keyPendingSignupEmail, trimmed);
  }

  static Future<String?> getPendingSignupEmail() async {
    final p = await prefs;
    return p.getString(_keyPendingSignupEmail);
  }

  static Future<void> clearPendingSignupEmail() async {
    final p = await prefs;
    await p.remove(_keyPendingSignupEmail);
  }

  // -------------------- Clear Cache --------------------

  static Future<void> clearPartner() async {
    final oldId = await getPartnershipId();
    await purgeCacheVariants(oldId: oldId);
    await _secureStorage.delete(key: _keyPartnerId);
    await _secureStorage.delete(key: _keyPartnershipId);
    final p = await prefs;
    await p.remove(_keyPartnerDisplayName);
    await p.remove(_feat(_keyPartnerProfile));
    setActivePartnership(null);
  }

  static Future<void> clearAppCache() async {
    final p = await prefs;
    final scope = _activePartnershipId?.toString();
    for (final base in _partnershipScopedCacheKeys) {
      await p.remove(base);
      if (scope != null) await p.remove('$base:$scope');
    }
    for (final base in [
      _keyUserProfile,
      _keyProfilePicVersion,
    ]) {
      await p.remove(base);
    }
  }

  static Future<void> clearAll() async {
    final p = await prefs;
    final preservedString = <String, String?>{
      LanguageHelper.storageKey: p.getString(LanguageHelper.storageKey),
      ThemeProvider.storageKey: p.getString(ThemeProvider.storageKey),
    };
    final preservedBool = <String, bool?>{
      _keyNotificationsEnabled: p.getBool(_keyNotificationsEnabled),
    };
    final preservedFingerprint =
        await _secureStorage.read(key: _keyDeviceFingerprint);
    await p.clear();
    for (final entry in preservedString.entries) {
      final value = entry.value;
      if (value != null) {
        await p.setString(entry.key, value);
      }
    }
    for (final entry in preservedBool.entries) {
      final value = entry.value;
      if (value != null) {
        await p.setBool(entry.key, value);
      }
    }
    await _secureStorage.deleteAll();
    if (preservedFingerprint != null && preservedFingerprint.isNotEmpty) {
      await _secureStorage.write(
          key: _keyDeviceFingerprint, value: preservedFingerprint);
    }
    _activePartnershipId = null;
    CacheService.setPartnership(null);
  }
}

/// Serializes async cache writes so snapshots are persisted in submission
/// order (F-SC12).
///
/// A feature state that mutates and persists concurrently (e.g. drive sync vs
/// optimistic mutations) must not let an older snapshot's write land after a
/// newer one. Each enqueued job runs to completion before the next starts,
/// and errors are forwarded to the submitting caller without stalling the
/// chain.
class CacheWriteQueue {
  Future<void>? _tail;

  /// Schedules [write]; the returned future completes with its result.
  Future<void> enqueue(Future<void> Function() write) {
    final completer = Completer<void>();
    final previous = _tail;
    _tail = () async {
      if (previous != null) {
        try {
          await previous;
        } catch (e) {
          // A previous write already reported its error to its own caller;
          // the chain must keep accepting writes.
          AnsiLogger.error('Previous storage write failed: $e',
              tag: 'StorageService');
        }
      }
      try {
        await write();
        if (!completer.isCompleted) completer.complete();
      } catch (e, st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      }
    }();

    return completer.future;
  }
}
