// =============================================================================
// NotificationService - FCM event display via local notifications
// =============================================================================

import 'dart:async';
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'package:justus/all_imports.dart';

class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();

  bool _localInitialized = false;
  bool _channelCreated = false;
  StreamSubscription<RemoteMessage>? _foregroundSubscription;

  String? _pendingPayload;

  /// Retrieves and clears any pending notification payload that opened the app.
  String? consumePendingPayload() {
    final payload = _pendingPayload;
    _pendingPayload = null;
    return payload;
  }

  // Stream for notification taps (N7)
  final StreamController<String?> _onNotificationTapController =
      StreamController<String?>.broadcast();
  Stream<String?> get onNotificationTap => _onNotificationTapController.stream;

  Future<void> init({bool registerForegroundHandler = true}) async {
    await initLocalNotifications();

    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      try {
        await FirebaseMessaging.instance
            .setForegroundNotificationPresentationOptions();
      } catch (_) {}

      // Handle notification launch payload (N7)
      try {
        final launchDetails =
            await _notifications.getNotificationAppLaunchDetails();
        if (launchDetails != null && launchDetails.didNotificationLaunchApp) {
          final response = launchDetails.notificationResponse;
          if (response != null && response.payload != null) {
            _pendingPayload = response.payload;
            Future.delayed(const Duration(milliseconds: 500), () {
              _onNotificationTapController.add(response.payload);
            });
          }
        }
      } catch (e) {
        AnsiLogger.error('Failed to get launch details: $e',
            tag: 'NotificationService');
      }

      // Handle FCM notification tap when app opened from background/terminated (F-N5)
      try {
        FirebaseMessaging.onMessageOpenedApp.listen((message) {
          final payload = jsonEncode(message.data);
          _pendingPayload = payload;
          _onNotificationTapController.add(payload);
        });

        final initialMessage =
            await FirebaseMessaging.instance.getInitialMessage();
        if (initialMessage != null) {
          final payload = jsonEncode(initialMessage.data);
          _pendingPayload = payload;
          Future.delayed(const Duration(milliseconds: 500), () {
            _onNotificationTapController.add(payload);
          });
        }
      } catch (e) {
        AnsiLogger.error(
            'Failed to register FCM message opened app listener: $e',
            tag: 'NotificationService');
      }
    }

    if (registerForegroundHandler && _foregroundSubscription == null) {
      _foregroundSubscription =
          FirebaseMessaging.onMessage.listen((message) async {
        AnsiLogger.notification(
            'onMessage fired — key=${message.data["notificationKey"]} id=${message.messageId}',
            tag: 'NotificationService');
        await showRemoteMessage(message);
      });
    }
  }

  void dispose() {
    unawaited(_foregroundSubscription?.cancel());
    _foregroundSubscription = null;
  }

  @visibleForTesting
  void resetForTest() {
    dispose();
    _localInitialized = false;
    _channelCreated = false;
    _pendingPayload = null;
  }

  Future<void> initLocalNotifications({bool isBackground = false}) async {
    if (kIsWeb) return;

    if (!_localInitialized) {
      const androidSettings = AndroidInitializationSettings('ic_notification');
      const darwinSettings = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestSoundPermission: false,
        requestBadgePermission: false,
      );
      const linuxSettings =
          LinuxInitializationSettings(defaultActionName: 'Open notification');
      const windowsSettings = WindowsInitializationSettings(
        appName: 'JustUS',
        appUserModelId: 'com.justus.app',
        guid: '09cd7eb2-30eb-4a5d-a8b9-c84f6ad53c8a',
      );
      const initSettings = InitializationSettings(
        android: androidSettings,
        iOS: darwinSettings,
        macOS: darwinSettings,
        linux: linuxSettings,
        windows: windowsSettings,
      );

      try {
        await _notifications.initialize(
          settings: initSettings,
          onDidReceiveNotificationResponse: (response) {
            if (response.payload != null) {
              _pendingPayload = response.payload;
              _onNotificationTapController.add(response.payload);
            }
          },
        );
        _localInitialized = true;
      } catch (e) {
        AnsiLogger.error('Local notifications initialization failed: $e',
            tag: 'NotificationService');
      }
    }

    // Android channel creation (N3)
    if (!isBackground && !_channelCreated && _localInitialized) {
      try {
        final androidImplementation =
            _notifications.resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>();
        if (androidImplementation != null) {
          await androidImplementation.createNotificationChannel(
            const AndroidNotificationChannel(
              'justus_channel',
              'JustUS Notifications',
              description: 'Main channel for JustUS app notifications',
              importance: Importance.high,
            ),
          );
          _channelCreated = true;
        }
      } catch (e) {
        AnsiLogger.error('Failed to create Android notification channel: $e',
            tag: 'NotificationService');
      }
    }
  }

  Future<void> showRemoteMessage(RemoteMessage message,
      {bool isBackground = false}) async {
    if (kIsWeb) return;
    if (!await NotificationService.effectivelyEnabled()) return;

    if (!_localInitialized) {
      await initLocalNotifications(isBackground: isBackground);
    }

    // Load the user's saved locale (N1)
    await LanguageHelper.currentLocaleCode();

    final content = resolveNotificationContent(message);
    if (content == null) return;

    await showNotification(
      id: _notificationId(message),
      title: content.title,
      body: content.body,
      payload: jsonEncode(message.data),
    );
  }

  @visibleForTesting
  ({String title, String body})? resolveNotificationContent(
      RemoteMessage message) {
    final rawTitle =
        (message.data['title'] ?? message.notification?.title)?.toString();
    final rawBody =
        (message.data['body'] ?? message.notification?.body)?.toString();

    final notificationKey = message.data['notificationKey'] as String?;
    if (notificationKey != null && notificationKey.isNotEmpty) {
      final dynamic rawParams = message.data['params'];
      Map<String, dynamic> params = <String, dynamic>{};
      if (rawParams is Map) {
        params = Map<String, dynamic>.from(rawParams);
      } else if (rawParams is String && rawParams.isNotEmpty) {
        try {
          params = jsonDecode(rawParams) as Map<String, dynamic>;
        } catch (_) {}
      }
      final localized = _localizeNotification(notificationKey, params);
      if (localized != null) return localized;

      // Unknown key: the server already localized the text.
      return (title: rawTitle ?? 'JustUS', body: rawBody ?? '');
    }

    if (rawTitle == null ||
        rawTitle.isEmpty ||
        rawBody == null ||
        rawBody.isEmpty) {
      return null;
    }
    return (title: rawTitle, body: rawBody);
  }

  ({String title, String body})? _localizeNotification(
      String key, Map<String, dynamic> params) {
    if (!LanguageHelper.isLocaleInitialized) {
      LanguageHelper.initFromSystemLocale();
    }
    final loc = LanguageHelper.appLoc;
    final partnerName = (params['partnerName'] as String?) ?? 'Your partner';
    final emojiChar = (params['emojiChar'] as String?) ?? '❤️';

    switch (key) {
      case 'requestAccepted':
        return (
          title: loc.notif_requestAccepted_title,
          body: loc.notif_requestAccepted_body(partnerName)
        );
      case 'missyou':
        return (
          title: loc.notif_missyou_title,
          body: loc.notif_missyou_body(partnerName)
        );
      case 'moodUpdated':
        return (
          title: loc.notif_moodUpdated_title,
          body: loc.notif_moodUpdated_body(partnerName)
        );
      case 'answerSubmitted':
        return (
          title: loc.notif_answerSubmitted_title,
          body: loc.notif_answerSubmitted_body(partnerName)
        );
      case 'answerReminder':
        return (
          title: loc.notif_answerReminder_title,
          body: loc.notif_answerReminder_body(partnerName)
        );
      case 'newQuestion':
        return (
          title: loc.notif_newQuestion_title,
          body: loc.notif_newQuestion_body
        );
      case 'driveItemAdded':
        return (
          title: loc.notif_driveItemAdded_title,
          body: loc.notif_driveItemAdded_body(partnerName)
        );
      case 'reactionAdded':
        return (
          title: loc.notif_reactionAdded_title,
          body: loc.notif_reactionAdded_body(partnerName, emojiChar)
        );
      case 'bucketItemAdded':
        return (
          title: loc.notif_bucketItemAdded_title,
          body: loc.notif_bucketItemAdded_body(partnerName)
        );
      case 'cancellationRequested':
        return (
          title: loc.notif_cancellationRequested_title,
          body: loc.notif_cancellationRequested_body(partnerName)
        );
      case 'cancellationDeclined':
        return (
          title: loc.notif_cancellationDeclined_title,
          body: loc.notif_cancellationDeclined_body(partnerName)
        );
      case 'cancellationAccepted':
        return (
          title: loc.notif_cancellationAccepted_title,
          body: loc.notif_cancellationAccepted_body(partnerName)
        );
      default:
        return null;
    }
  }

  Future<void> showNotification({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    const androidDetails = AndroidNotificationDetails(
      'justus_channel',
      'JustUS Notifications',
      channelDescription: 'Main channel for JustUS app notifications',
      importance: Importance.high,
      priority: Priority.high,
    );
    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentBanner: true,
      presentList: true,
      presentSound: true,
    );
    const linuxDetails =
        LinuxNotificationDetails(defaultActionName: 'Open notification');
    const windowsDetails = WindowsNotificationDetails();

    const details = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
      macOS: darwinDetails,
      linux: linuxDetails,
      windows: windowsDetails,
    );

    await _notifications.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: details,
      payload: payload,
    );
  }

  /// Returns true only when both the in-app toggle and the OS-level
  /// notification permission are enabled.  On platforms without FCM support
  /// (desktop, web), only the in-app toggle is checked.
  static Future<bool> effectivelyEnabled() async {
    if (!await StorageService.getNotificationsEnabled()) return false;
    if (kIsWeb ||
        !(defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      return true;
    }
    try {
      final settings =
          await FirebaseMessaging.instance.getNotificationSettings();
      return settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
    } catch (_) {
      // Firebase unavailable (tests, unsupported builds) — trust the toggle.
      return true;
    }
  }

  Future<bool> requestNotificationPermission() async {
    if (!(kIsWeb ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS)) {
      return true;
    }

    try {
      final settings =
          await FirebaseMessaging.instance.requestPermission();
      return settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
    } catch (_) {
      return false;
    }
  }

  Future<bool> ensureNotificationPermission() async {
    if (kIsWeb ||
        !(defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      return true;
    }

    try {
      final settings =
          await FirebaseMessaging.instance.getNotificationSettings();
      final status = settings.authorizationStatus;
      if (status == AuthorizationStatus.authorized ||
          status == AuthorizationStatus.provisional) {
        return true;
      }
    } catch (_) {}

    return requestNotificationPermission();
  }

  Future<({bool applied, ResultWrapper<void>? result})>
      applyNotificationToggle(
    bool enabled, {
    Future<ResultWrapper<void>?> Function()? syncPreference,
  }) async {
    if (enabled && !await ensureNotificationPermission()) {
      await StorageService.setNotificationsEnabled(false);
      return (applied: false, result: null);
    }
    await StorageService.setNotificationsEnabled(enabled);
    final result = syncPreference == null ? null : await syncPreference();
    return (applied: true, result: result);
  }

  int _stableStringHash(String input) {
    int hash = 5381;
    for (int i = 0; i < input.length; i++) {
      hash = ((hash << 5) + hash) + input.codeUnitAt(i);
      hash = hash & 0xffffffff;
    }
    return hash & 0x7fffffff;
  }

  static int _nextNotificationId =
      DateTime.now().millisecondsSinceEpoch & 0x7fffffff;

  int _notificationId(RemoteMessage message) {
    final raw =
        (message.data['notificationId'] ?? message.messageId)?.toString();
    if (raw == null || raw.isEmpty) {
      _nextNotificationId = (_nextNotificationId + 1) & 0x7fffffff;
      if (_nextNotificationId == 0) _nextNotificationId = 1;
      return _nextNotificationId;
    }
    return _stableStringHash(raw);
  }
}
