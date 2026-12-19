import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';

class _RecordedCall {
  _RecordedCall(this.method, this.arguments);

  final String method;
  final Object? arguments;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const localChannel =
      MethodChannel('dexterous.com/flutter/local_notifications');
  const messagingChannel =
      MethodChannel('plugins.flutter.io/firebase_messaging');

  final localCalls = <_RecordedCall>[];
  final messagingCalls = <_RecordedCall>[];
  var permissionSettings = <String, int>{'authorizationStatus': 1};
  Map<String, int>? requestPermissionSettings;
  Object? requestPermissionError;

  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  setUp(() {
    localCalls.clear();
    messagingCalls.clear();
    permissionSettings = <String, int>{'authorizationStatus': 1};
    requestPermissionSettings = null;
    requestPermissionError = null;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();

    SharedPreferences.setMockInitialValues(<String, Object>{
      'notifications_enabled': true,
      'app_language_code': 'en',
    });
    StorageService.resetForTest();
    LanguageHelper.setAppLocale(LanguageHelper.fallbackLocale);

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(localChannel, (call) async {
      localCalls.add(_RecordedCall(call.method, call.arguments));
      switch (call.method) {
        case 'initialize':
          return true;
        case 'getNotificationAppLaunchDetails':
          return <String, Object?>{
            'notificationLaunchedApp': false,
            'notificationResponse': null,
          };
        case 'requestNotificationsPermission':
        case 'requestPermissions':
          return true;
        default:
          return null;
      }
    });
    messenger.setMockMethodCallHandler(messagingChannel, (call) async {
      messagingCalls.add(_RecordedCall(call.method, call.arguments));
      switch (call.method) {
        case 'Messaging#requestPermission':
          final error = requestPermissionError;
          if (error != null) throw error;
          return requestPermissionSettings ?? permissionSettings;
        case 'Messaging#getNotificationSettings':
          return permissionSettings;
        case 'Messaging#getInitialMessage':
          return null;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    NotificationService().resetForTest();
    debugDefaultTargetPlatformOverride = null;
    StorageService.resetForTest();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(localChannel, null);
    messenger.setMockMethodCallHandler(messagingChannel, null);
  });

  test(
      'Android init sets up local notifications and channel without requesting permission',
      () async {
    await NotificationService().init();
    await pumpEventQueue();

    final localMethods = localCalls.map((call) => call.method).toList();
    expect(localMethods, contains('initialize'));
    expect(localMethods, contains('createNotificationChannel'));
    expect(localMethods, isNot(contains('requestNotificationsPermission')));
    expect(localMethods, isNot(contains('requestPermissions')));

    final channelCall = localCalls
        .firstWhere((call) => call.method == 'createNotificationChannel');
    final channelArgs = channelCall.arguments as Map<Object?, Object?>;
    expect(channelArgs['id'], 'justus_channel');

    final messagingMethods =
        messagingCalls.map((call) => call.method).toList();
    expect(messagingMethods, contains('Messaging#getInitialMessage'));
    expect(messagingMethods, contains('Messaging#startForegroundMessages'));
    expect(messagingMethods, isNot(contains('Messaging#requestPermission')));
    expect(messagingMethods, isNot(contains('Messaging#getNotificationSettings')));
  });

  test('Android init keeps the foreground message handler working', () async {
    await NotificationService().init();
    await pumpEventQueue();

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      messagingChannel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('Messaging#onMessage', <String, dynamic>{
          'messageId': 'msg-1',
          'data': <String, dynamic>{
            'title': 'Foreground title',
            'body': 'Foreground body',
          },
        }),
      ),
      (_) {},
    );
    await pumpEventQueue();

    final showCalls =
        localCalls.where((call) => call.method == 'show').toList();
    expect(showCalls, hasLength(1));
    final showArgs = showCalls.single.arguments as Map<Object?, Object?>;
    expect(showArgs['title'], 'Foreground title');
    expect(showArgs['body'], 'Foreground body');
  });

  test(
      'iOS init disables Darwin permission prompts and skips permission requests',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    IOSFlutterLocalNotificationsPlugin.registerWith();

    await NotificationService().init();
    await pumpEventQueue();

    final initializeCall =
        localCalls.firstWhere((call) => call.method == 'initialize');
    final initializeArgs = initializeCall.arguments as Map<Object?, Object?>;
    expect(initializeArgs['requestAlertPermission'], isFalse);
    expect(initializeArgs['requestSoundPermission'], isFalse);
    expect(initializeArgs['requestBadgePermission'], isFalse);
    expect(initializeArgs['requestProvisionalPermission'], isFalse);
    expect(initializeArgs['requestCriticalPermission'], isFalse);

    final localMethods = localCalls.map((call) => call.method).toList();
    expect(localMethods, isNot(contains('requestPermissions')));
    expect(localMethods, isNot(contains('requestNotificationsPermission')));
    expect(localMethods, isNot(contains('createNotificationChannel')));

    final messagingMethods =
        messagingCalls.map((call) => call.method).toList();
    expect(messagingMethods,
        contains('Messaging#setForegroundNotificationPresentationOptions'));
    expect(messagingMethods, contains('Messaging#getInitialMessage'));
    expect(messagingMethods, isNot(contains('Messaging#requestPermission')));
    expect(messagingMethods, isNot(contains('Messaging#getNotificationSettings')));
  });

  test('background Android local init skips permission and channel creation',
      () async {
    await NotificationService().initLocalNotifications(isBackground: true);
    await pumpEventQueue();

    final localMethods = localCalls.map((call) => call.method).toList();
    expect(localMethods, contains('initialize'));
    expect(localMethods, isNot(contains('createNotificationChannel')));
    expect(localMethods, isNot(contains('requestNotificationsPermission')));
    expect(localMethods, isNot(contains('requestPermissions')));
    expect(messagingCalls, isEmpty);
  });

  test('background iOS local init uses non-prompting Darwin settings',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    IOSFlutterLocalNotificationsPlugin.registerWith();

    await NotificationService().initLocalNotifications(isBackground: true);
    await pumpEventQueue();

    final initializeCall =
        localCalls.firstWhere((call) => call.method == 'initialize');
    final initializeArgs = initializeCall.arguments as Map<Object?, Object?>;
    expect(initializeArgs['requestAlertPermission'], isFalse);
    expect(initializeArgs['requestSoundPermission'], isFalse);
    expect(initializeArgs['requestBadgePermission'], isFalse);
    expect(initializeArgs['requestProvisionalPermission'], isFalse);
    expect(initializeArgs['requestCriticalPermission'], isFalse);

    final localMethods = localCalls.map((call) => call.method).toList();
    expect(localMethods, isNot(contains('requestPermissions')));
    expect(localMethods, isNot(contains('requestNotificationsPermission')));
    expect(messagingCalls, isEmpty);
  });

  test('requestNotificationPermission returns true for authorized/provisional',
      () async {
    final service = NotificationService();

    for (final status in <int>[1, 2]) {
      messagingCalls.clear();
      permissionSettings = <String, int>{'authorizationStatus': status};

      expect(await service.requestNotificationPermission(), isTrue);

      final permissionCalls = messagingCalls
          .where((call) => call.method == 'Messaging#requestPermission')
          .toList();
      expect(permissionCalls, hasLength(1));
      final args = permissionCalls.single.arguments as Map<Object?, Object?>;
      expect(args['appName'], defaultFirebaseAppName);
      final permissions = args['permissions'] as Map<Object?, Object?>;
      expect(permissions['alert'], isTrue);
      expect(permissions['badge'], isTrue);
      expect(permissions['sound'], isTrue);
    }
  });

  test(
      'requestNotificationPermission returns false for denied/notDetermined/deniedPermanently',
      () async {
    final service = NotificationService();

    for (final status in <int>[-1, 0, 3]) {
      permissionSettings = <String, int>{'authorizationStatus': status};

      expect(await service.requestNotificationPermission(), isFalse);
    }

    expect(
      messagingCalls
          .where((call) => call.method == 'Messaging#requestPermission')
          .length,
      3,
    );
  });

  test('requestNotificationPermission returns false when the request fails',
      () async {
    requestPermissionError = PlatformException(code: 'request-failed');

    expect(await NotificationService().requestNotificationPermission(), isFalse);
  });

  test('requestNotificationPermission returns true on desktop without prompting',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;

    expect(await NotificationService().requestNotificationPermission(), isTrue);
    expect(localCalls, isEmpty);
    expect(messagingCalls, isEmpty);
  });

  test(
      'ensureNotificationPermission returns true without prompting when already granted',
      () async {
    final service = NotificationService();

    for (final status in <int>[1, 2]) {
      messagingCalls.clear();
      permissionSettings = <String, int>{'authorizationStatus': status};

      expect(await service.ensureNotificationPermission(), isTrue);

      expect(
        messagingCalls
            .where((call) => call.method == 'Messaging#getNotificationSettings')
            .length,
        1,
      );
      expect(
        messagingCalls
            .where((call) => call.method == 'Messaging#requestPermission'),
        isEmpty,
      );
    }
  });

  test('ensureNotificationPermission requests permission when not yet granted',
      () async {
    permissionSettings = <String, int>{'authorizationStatus': 0};
    requestPermissionSettings = <String, int>{'authorizationStatus': 1};

    expect(await NotificationService().ensureNotificationPermission(), isTrue);

    expect(
      messagingCalls
          .where((call) => call.method == 'Messaging#requestPermission')
          .length,
      1,
    );
  });

  test('ensureNotificationPermission returns false when permission is denied',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    permissionSettings = <String, int>{'authorizationStatus': 0};
    requestPermissionSettings = <String, int>{'authorizationStatus': 0};

    expect(await NotificationService().ensureNotificationPermission(), isFalse);

    expect(
      messagingCalls
          .where((call) => call.method == 'Messaging#requestPermission')
          .length,
      1,
    );
  });

  test('ensureNotificationPermission returns true on desktop without prompting',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;

    expect(await NotificationService().ensureNotificationPermission(), isTrue);
    expect(localCalls, isEmpty);
    expect(messagingCalls, isEmpty);
  });

  test('applyNotificationToggle saves ON and syncs when permission is granted',
      () async {
    await StorageService.setNotificationsEnabled(false);
    permissionSettings = <String, int>{'authorizationStatus': 1};
    var syncCalls = 0;

    final outcome = await NotificationService().applyNotificationToggle(
      true,
      syncPreference: () async {
        syncCalls += 1;
        return const Success<void>(null);
      },
    );

    expect(outcome.applied, isTrue);
    expect(outcome.result, isA<Success<void>>());
    expect(await StorageService.getNotificationsEnabled(), isTrue);
    expect(syncCalls, 1);
    expect(
      messagingCalls
          .where((call) => call.method == 'Messaging#requestPermission'),
      isEmpty,
    );
  });

  test(
      'applyNotificationToggle leaves storage OFF and skips sync when permission is denied',
      () async {
    permissionSettings = <String, int>{'authorizationStatus': 0};
    requestPermissionSettings = <String, int>{'authorizationStatus': 0};
    var syncCalls = 0;

    final outcome = await NotificationService().applyNotificationToggle(
      true,
      syncPreference: () async {
        syncCalls += 1;
        return const Success<void>(null);
      },
    );

    expect(outcome.applied, isFalse);
    expect(outcome.result, isNull);
    expect(await StorageService.getNotificationsEnabled(), isFalse);
    expect(syncCalls, 0);
  });

  test('applyNotificationToggle disables without requesting permission and syncs',
      () async {
    permissionSettings = <String, int>{'authorizationStatus': 0};
    var syncCalls = 0;

    final outcome = await NotificationService().applyNotificationToggle(
      false,
      syncPreference: () async {
        syncCalls += 1;
        return const Success<void>(null);
      },
    );

    expect(outcome.applied, isTrue);
    expect(await StorageService.getNotificationsEnabled(), isFalse);
    expect(syncCalls, 1);
    expect(messagingCalls, isEmpty);
  });
}
