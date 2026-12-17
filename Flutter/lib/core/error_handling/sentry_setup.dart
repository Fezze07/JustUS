// sentry_setup.dart
// Inizializzazione Sentry isolata da main(): main() deve restare leggibile e
// l'ordine con FlutterError.onError deve rimanere esplicito.
//
// Uso: await SentrySetup.init();
//      runApp(SentrySetup.wrap(JustUsApp(...)));

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:justus/all_imports.dart';

class SentrySetup {
  SentrySetup._();

  // Public client key, safe to ship
  static const _dsn =
      'https://c5c7771447b4d31b7575c62fc8cdc054@o4512602275119104.ingest.de.sentry.io/4512602284294224';

  static const double productionTracesSampleRate = 0.1;
  static const double debugTracesSampleRate = 1.0;
  static const String _tracesSampleRateOverrideRaw =
      String.fromEnvironment('SENTRY_TRACES_SAMPLE_RATE');

  @visibleForTesting
  static double resolveTracesSampleRate({
    required bool isRelease,
    double? override,
  }) {
    final rate =
        override ?? (double.tryParse(_tracesSampleRateOverrideRaw) ?? -1);
    if (rate >= 0 && rate <= 1) return rate;
    return isRelease ? productionTracesSampleRate : debugTracesSampleRate;
  }

  @visibleForTesting
  static void configure(
    SentryFlutterOptions options, {
    required String version,
    required String buildNumber,
    required bool isRelease,
  }) {
    options.dsn = _dsn;
    options.release = 'justus-flutter@$version+$buildNumber';
    options.dist = buildNumber;
    options.sendDefaultPii = false;
    options.environment = isRelease ? 'production' : 'debug';
    options.tracesSampleRate = resolveTracesSampleRate(isRelease: isRelease);

    // Session Replay solo attorno agli errori: registrare sessioni intere
    // esporrebbe dati personali (profilo, drive, chat). Il buffer resta
    // locale finché non viene catturato un errore.
    options.replay.sessionSampleRate = 0.0;
    options.replay.onErrorSampleRate = 0.0;

    // Default dell'SDK resi espliciti: testo e immagini non-asset mascherati.
    options.privacy.maskAllText = true;
    options.privacy.maskAllImages = true;
  }

  /// Avvia Sentry. Non lancia: un errore qui non deve impedire l'avvio.
  static Future<void> init() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      await SentryFlutter.init((options) {
        configure(
          options,
          version: packageInfo.version,
          buildNumber: packageInfo.buildNumber,
          isRelease: kReleaseMode,
        );
      });
    } catch (e) {
      AnsiLogger.error('Sentry init error: $e', tag: 'Sentry');
    }
  }

  /// Avvolge l'app per Session Replay (screenshot e interazioni). Va montato
  /// sopra MaterialApp; senza questo wrapper ReplayIntegration non registra.
  static Widget wrap(Widget child) => SentryWidget(child: child);
}
