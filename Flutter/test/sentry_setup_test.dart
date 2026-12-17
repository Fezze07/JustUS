import 'package:flutter_test/flutter_test.dart';
import 'package:justus/all_imports.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

void main() {
  test('release configuration keeps privacy settings and samples at 0.1', () {
    final options = SentryFlutterOptions();
    SentrySetup.configure(
      options,
      version: '1.2.3',
      buildNumber: '45',
      isRelease: true,
    );

    expect(options.tracesSampleRate, 0.1);
    expect(options.environment, 'production');
    expect(options.release, 'justus-flutter@1.2.3+45');
    expect(options.dist, '45');
    expect(options.sendDefaultPii, isFalse);
    expect(options.replay.sessionSampleRate, 0.0);
    expect(options.replay.onErrorSampleRate, 0.0);
    expect(options.privacy.maskAllText, isTrue);
    expect(options.privacy.maskAllImages, isTrue);
  });

  test('debug configuration samples higher and keeps privacy settings', () {
    final options = SentryFlutterOptions();
    SentrySetup.configure(
      options,
      version: '1.2.3',
      buildNumber: '45',
      isRelease: false,
    );

    expect(options.tracesSampleRate, SentrySetup.debugTracesSampleRate);
    expect(options.tracesSampleRate, greaterThan(0.1));
    expect(options.environment, 'debug');
    expect(options.sendDefaultPii, isFalse);
    expect(options.replay.sessionSampleRate, 0.0);
    expect(options.replay.onErrorSampleRate, 0.0);
    expect(options.privacy.maskAllText, isTrue);
    expect(options.privacy.maskAllImages, isTrue);
  });

  test('sampling rate is configurable and falls back on invalid overrides', () {
    expect(
      SentrySetup.resolveTracesSampleRate(isRelease: true),
      0.1,
    );
    expect(
      SentrySetup.resolveTracesSampleRate(isRelease: false),
      1.0,
    );
    expect(
      SentrySetup.resolveTracesSampleRate(isRelease: true, override: 0.25),
      0.25,
    );
    expect(
      SentrySetup.resolveTracesSampleRate(isRelease: false, override: 0.0),
      0.0,
    );
    expect(
      SentrySetup.resolveTracesSampleRate(isRelease: true, override: -1),
      0.1,
    );
    expect(
      SentrySetup.resolveTracesSampleRate(isRelease: false, override: 2),
      1.0,
    );
  });
}
