import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:justus/all_imports.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// Verifies the User Feedback contract: the comment is trimmed, capped,
/// linked to the event that was already captured, carries no PII, and the
/// feedback submit never captures the exception a second time.
void main() {
  late List<SentryFeedback> feedbacks;
  late int exceptions;
  late SentryId? capturedEventId;
  var initialized = false;

  Future<void> initSentry(WidgetTester tester) async {
    await tester.runAsync(() async {
      await Sentry.init((options) {
        options.dsn = 'https://public@example.com/1';
        // Keep everything in-memory: the transport echoes the event id and
        // never opens a socket, so the dialog sees a successful send.
        options.transport = _CapturingTransport();
        options.beforeSend = (event, hint) {
          exceptions++;
          capturedEventId = event.eventId;
          return event;
        };
        options.beforeSendFeedback = (event, hint) {
          feedbacks.add(event.contexts.feedback!);
          return event;
        };
      });
    });
    initialized = true;
  }

  setUp(() {
    feedbacks = [];
    exceptions = 0;
    capturedEventId = null;
    initialized = false;
  });

  tearDown(() async {
    if (initialized) await Sentry.close();
  });

  Widget host(Future<SentryId?>? eventId) {
    return MaterialApp(
      theme: AppTheme.dark,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('it'),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () =>
                  UserFeedbackDialog.show(context, eventId: eventId),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> open(WidgetTester tester, Future<SentryId?>? eventId) async {
    await tester.pumpWidget(host(eventId));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester, String text) async {
    await tester.enterText(
        find.byKey(const ValueKey('user-feedback-field')), text);
    await tester.tap(find.byKey(const ValueKey('user-feedback-send')));
    await tester.pumpAndSettle();
  }

  testWidgets('sends trimmed text linked to the event, without PII',
      (tester) async {
    await initSentry(tester);
    final eventId = SentryId.fromId('0123456789abcdef0123456789abcdef');
    await open(tester, Future.value(eventId));

    await submit(tester, '  non riesco ad aprire il drive  ');

    expect(feedbacks, hasLength(1));
    expect(feedbacks.single.message, 'non riesco ad aprire il drive');
    expect(feedbacks.single.associatedEventId, eventId);
    expect(feedbacks.single.contactEmail, isNull);
    expect(feedbacks.single.name, isNull);
    expect(exceptions, 0, reason: 'feedback must not capture a new exception');
    expect(find.byKey(const ValueKey('user-feedback-field')), findsNothing);
  });

  testWidgets('without an eventId the report is sent but not linked',
      (tester) async {
    await initSentry(tester);
    await open(tester, null);
    expect(
        find.text(
            'La segnalazione non potrà essere collegata all\'errore tecnico.'),
        findsOneWidget);

    await submit(tester, 'problema');

    expect(feedbacks, hasLength(1));
    expect(feedbacks.single.message, 'problema');
    expect(feedbacks.single.associatedEventId, isNull);
  });

  testWidgets('rejects an empty report and keeps the form open',
      (tester) async {
    await initSentry(tester);
    await open(tester, null);

    await submit(tester, '   ');

    expect(find.text('Scrivi una breve descrizione del problema.'),
        findsOneWidget);
    expect(feedbacks, isEmpty);
    expect(find.byKey(const ValueKey('user-feedback-field')), findsOneWidget);
  });

  testWidgets('caps the report at 1000 characters', (tester) async {
    await initSentry(tester);
    await open(tester, null);

    await tester.enterText(
        find.byKey(const ValueKey('user-feedback-field')), 'a' * 1005);

    final field = tester
        .widget<TextField>(find.byKey(const ValueKey('user-feedback-field')));
    expect(field.controller!.text.length, 1000);
  });

  testWidgets('disables send while in flight and sends exactly once',
      (tester) async {
    await initSentry(tester);
    final pending = Completer<SentryId>();
    await open(tester, pending.future);

    await tester.enterText(
        find.byKey(const ValueKey('user-feedback-field')), 'lento');
    await tester.tap(find.byKey(const ValueKey('user-feedback-send')));
    await tester.pump();

    final send = find.byKey(const ValueKey('user-feedback-send'));
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    expect(feedbacks, isEmpty);

    pending.complete(SentryId.fromId('0123456789abcdef0123456789abcdef'));
    await tester.pumpAndSettle();

    expect(feedbacks, hasLength(1));
  });

  testWidgets('a failed send shows the error and allows another attempt',
      (tester) async {
    await initSentry(tester);
    final pending = Completer<SentryId?>();
    await open(tester, pending.future);

    await tester.enterText(
        find.byKey(const ValueKey('user-feedback-field')), 'non parte');
    await tester.tap(find.byKey(const ValueKey('user-feedback-send')));
    pending.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.text('Invio non riuscito. Riprova.'), findsOneWidget);
    expect(feedbacks, isEmpty);
    final send = find.byKey(const ValueKey('user-feedback-send'));
    expect(tester.widget<FilledButton>(send).onPressed, isNotNull);
  });

  testWidgets('ErrorHandler links the feedback to the event it captured',
      (tester) async {
    await initSentry(tester);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: ErrorHandler.navigatorKey,
      theme: AppTheme.dark,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('it'),
      home: const Scaffold(body: Text('home')),
    ));

    ErrorHandler.handleGlobal(
      const AppError(
        code: ErrorCodes.secBlock001,
        message: 'blocked',
        severity: ErrorSeverity.critical,
      ),
      StackTrace.current,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Segnala un problema'));
    await tester.pumpAndSettle();
    await submit(tester, 'mi ha bloccato');

    expect(exceptions, 1,
        reason: 'the error is captured once, not by feedback');
    expect(feedbacks, hasLength(1));
    expect(feedbacks.single.associatedEventId, capturedEventId);
    expect(feedbacks.single.associatedEventId, isNotNull);

    // Let the success toast expire so no timer leaks into the next test.
    await tester.pump(const Duration(seconds: 5));
  });
}

/// In-memory transport: no network, and the returned id matches the event's,
/// like a real successful delivery.
class _CapturingTransport implements Transport {
  @override
  Future<SentryId?> send(SentryEnvelope envelope) async =>
      envelope.header.eventId;
}
