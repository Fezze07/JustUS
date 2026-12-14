import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:justus/all_imports.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// Verifies the Sentry capture split: handled errors stay local, only the
/// global/unexpected path reports, and one error produces one event.
void main() {
  late int captured;
  late Completer<void> firstCapture;
  late FlutterExceptionHandler? originalOnError;

  setUp(() async {
    captured = 0;
    firstCapture = Completer<void>();
    originalOnError = FlutterError.onError;

    await Sentry.init((options) {
      options.dsn = 'https://public@example.com/1';
      // Dropping the event here keeps the test off the network while still
      // counting what the SDK decided to report.
      options.beforeSend = (event, hint) {
        captured++;
        if (!firstCapture.isCompleted) firstCapture.complete();
        return null;
      };
    });
  });

  tearDown(() async {
    FlutterError.onError = originalOnError;
    await Sentry.close();
  });

  test('handle() logs locally but does not report to Sentry', () async {
    ErrorHandler.handle(StateError('handled by the app'));

    // Give the client queue time to process anything it received.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(captured, 0);
  });

  test('handleGlobal() reports exactly one event to Sentry', () async {
    ErrorHandler.handleGlobal(StateError('unexpected'), StackTrace.current);

    await firstCapture.future.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(captured, 1);
  });

  test('a FlutterError routed through ErrorHandler reports once', () async {
    // Same wiring as main(): Sentry is initialized first, then FlutterError
    // reports through ErrorHandler instead of Sentry's own hook.
    FlutterError.onError = (details) {
      ErrorHandler.handleGlobal(
          details.exception, details.stack ?? StackTrace.current);
    };

    FlutterError.reportError(
        FlutterErrorDetails(exception: StateError('framework error')));

    await firstCapture.future.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(captured, 1);
  });
}
