import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:justus/all_imports.dart';
import 'test_helpers/mock_secure_storage.dart';

Map<String, dynamic> _item(int id, String text) => {
      'id': id,
      'text': text,
      'done': false,
      'created_at': '2026-05-0${id}T00:00:00.000Z',
      'updated_at': '2026-05-0${id}T00:00:00.000Z',
      'category': 'Personal',
    };

class _RecordingBucketState extends BucketState {
  int lifecycleCalls = 0;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    lifecycleCalls++;
    super.didChangeAppLifecycleState(state);
  }
}

Future<List<int>> _cachedIds(WidgetTester tester) async {
  final ids = await tester.runAsync(() async {
    return (await StorageService.getBucketList()).map((i) => i.id).toList();
  });

  return ids ?? const <int>[];
}

Future<void> _yieldToRealAsync(WidgetTester tester) async {
  await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)));
  await tester.pump();
}

Future<void> _expectCachedIds(WidgetTester tester, List<int> expected) async {
  final stopwatch = Stopwatch()..start();
  var actual = await _cachedIds(tester);
  while (!listEquals(actual, expected) &&
      stopwatch.elapsed < const Duration(seconds: 5)) {
    await _yieldToRealAsync(tester);
    actual = await _cachedIds(tester);
  }
  expect(actual, expected, reason: 'persisted bucket ids did not settle');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    installMockSecureStorage();
    SharedPreferences.setMockInitialValues({});
    StorageService.resetForTest();
  });

  testWidgets(
      'F-SC13: applying app-pause flushes the pending debounced cache write '
      'immediately', (tester) async {
    final state = BucketState();
    await tester.pumpWidget(
      ChangeNotifierProvider<BucketState>(
        lazy: false,
        create: (_) => state,
        child: const SizedBox(),
      ),
    );

    await state.applyRealtimeEvent(
      eventType: 'insert',
      newRecord: _item(1, 'first'),
      oldRecord: const {},
    );

    // Debounce has not fired yet: nothing persisted.
    expect(await _cachedIds(tester), isEmpty);

    await tester.runAsync(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    });
    await _expectCachedIds(tester, [1]);

    await tester.runAsync(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
  });

  testWidgets(
      'F-SC13: disposing the mounted provider flushes the pending debounced '
      'cache write and stops observing lifecycle events', (tester) async {
    final state = _RecordingBucketState();
    await tester.pumpWidget(
      ChangeNotifierProvider<BucketState>(
        lazy: false,
        create: (_) => state,
        child: const SizedBox(),
      ),
    );

    await state.applyRealtimeEvent(
      eventType: 'insert',
      newRecord: _item(2, 'second'),
      oldRecord: const {},
    );

    await tester.pumpWidget(const SizedBox());
    await _expectCachedIds(tester, [2]);

    final lifecycleCallsAfterDispose = state.lifecycleCalls;
    await tester.runAsync(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    });
    expect(state.lifecycleCalls, lifecycleCallsAfterDispose,
        reason: 'a disposed state must not observe lifecycle events');

    await tester.runAsync(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
  });
}
