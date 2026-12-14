// sentry_setup.dart
// Inizializzazione Sentry isolata da main(): main() deve restare leggibile e
// l'ordine con FlutterError.onError deve rimanere esplicito.
//
// Uso: await SentrySetup.init();

import 'package:flutter/foundation.dart';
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
      await SentryFlutter.init((options) {
        options.dsn = _dsn;
        options.sendDefaultPii = false;
        options.environment = kReleaseMode ? 'production' : 'debug';
      });
    } catch (e) {
      AnsiLogger.error('Sentry init error: $e', tag: 'Sentry');
    }
  }
}
