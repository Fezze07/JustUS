import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
  });

  test('getNotificationsEnabled defaults to false on fresh storage', () async {
    expect(await StorageService.getNotificationsEnabled(), isFalse);
  });

  test('getNotificationsEnabled preserves an explicitly stored true', () async {
    SharedPreferences.setMockInitialValues({'notifications_enabled': true});
    StorageService.resetForTest();

    expect(await StorageService.getNotificationsEnabled(), isTrue);
  });

  test('getNotificationsEnabled preserves an explicitly stored false', () async {
    SharedPreferences.setMockInitialValues({'notifications_enabled': false});
    StorageService.resetForTest();

    expect(await StorageService.getNotificationsEnabled(), isFalse);
  });

  test('setNotificationsEnabled persists explicit true and false values',
      () async {
    await StorageService.setNotificationsEnabled(true);
    StorageService.resetForTest();
    expect(await StorageService.getNotificationsEnabled(), isTrue);

    await StorageService.setNotificationsEnabled(false);
    StorageService.resetForTest();
    expect(await StorageService.getNotificationsEnabled(), isFalse);
  });
}
