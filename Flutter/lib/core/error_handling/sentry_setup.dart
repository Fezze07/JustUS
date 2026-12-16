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

  /// Avvia Sentry. Non lancia: un errore qui non deve impedire l'avvio.
  static Future<void> init() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      await SentryFlutter.init((options) {
        options.dsn = _dsn;
        options.release =
            'justus-flutter@${packageInfo.version}+${packageInfo.buildNumber}';
        options.dist = packageInfo.buildNumber;
        options.sendDefaultPii = false;
        options.environment = kReleaseMode ? 'production' : 'debug';

        // Session Replay solo attorno agli errori: registrare sessioni intere
        // esporrebbe dati personali (profilo, drive, chat). Il buffer resta
        // locale finché non viene catturato un errore.
        options.replay.sessionSampleRate = 0.0;
        options.replay.onErrorSampleRate = 0.0;

        // Default dell'SDK resi espliciti: testo e immagini non-asset mascherati.
        options.privacy.maskAllText = true;
        options.privacy.maskAllImages = true;
      });
    } catch (e) {
      AnsiLogger.error('Sentry init error: $e', tag: 'Sentry');
    }
  }

  /// Avvolge l'app per Session Replay (screenshot e interazioni). Va montato
  /// sopra MaterialApp; senza questo wrapper ReplayIntegration non registra.
  static Widget wrap(Widget child) => SentryWidget(child: child);
}
