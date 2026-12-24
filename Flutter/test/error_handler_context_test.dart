import 'package:flutter_test/flutter_test.dart';
import 'package:justus/all_imports.dart';
import 'package:material_ui/material_ui.dart';

Widget _app({required Widget home, bool useNavigatorKey = true}) {
  return MaterialApp(
    navigatorKey: useNavigatorKey ? ErrorHandler.navigatorKey : null,
    theme: AppTheme.dark,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    home: home,
  );
}

void main() {
  testWidgets('disposed critical context falls back to the mounted navigator',
      (tester) async {
    late BuildContext stale;
    late StateSetter setHostState;
    var showChild = true;

    await tester.pumpWidget(
      _app(
        home: StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return Scaffold(
              body: showChild
                  ? Builder(builder: (ctx) {
                      stale = ctx;
                      return const Text('child');
                    })
                  : const Text('replaced'),
            );
          },
        ),
      ),
    );

    setHostState(() => showChild = false);
    await tester.pump();
    expect(stale.mounted, isFalse);

    ErrorHandler.handle(
      const AppError(
        code: ErrorCodes.secBlock001,
        message: 'blocked',
        severity: ErrorSeverity.critical,
      ),
      context: stale,
    );
    await tester.pumpAndSettle();

    expect(find.text('[SEC-BLOCK-001] blocked'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  testWidgets('disposed non-critical context falls back to the navigator toast',
      (tester) async {
    late BuildContext stale;
    late StateSetter setHostState;
    var showChild = true;

    await tester.pumpWidget(
      _app(
        home: StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return Scaffold(
              body: showChild
                  ? Builder(builder: (ctx) {
                      stale = ctx;
                      return const Text('child');
                    })
                  : const Text('replaced'),
            );
          },
        ),
      ),
    );

    setHostState(() => showChild = false);
    await tester.pump();
    expect(stale.mounted, isFalse);

    ErrorHandler.handle(
      const AppError(
        code: ErrorCodes.dbRead001,
        message: 'read failed',
        severity: ErrorSeverity.medium,
      ),
      context: stale,
    );
    await tester.pump();

    expect(find.text('[DB-READ-001] read failed'), findsOneWidget);
    await tester.tap(find.text('CLOSE'));
    await tester.pump();
  });

  testWidgets('disposed context with no mounted navigator only logs',
      (tester) async {
    late BuildContext stale;
    late StateSetter setHostState;
    var showChild = true;

    await tester.pumpWidget(
      _app(
        useNavigatorKey: false,
        home: StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return Scaffold(
              body: showChild
                  ? Builder(builder: (ctx) {
                      stale = ctx;
                      return const Text('child');
                    })
                  : const Text('replaced'),
            );
          },
        ),
      ),
    );

    setHostState(() => showChild = false);
    await tester.pump();
    expect(stale.mounted, isFalse);

    expect(
      () => ErrorHandler.handle(
        const AppError(
          code: ErrorCodes.dbRead001,
          message: 'read failed',
          severity: ErrorSeverity.medium,
        ),
        context: stale,
      ),
      returnsNormally,
    );
    await tester.pump();

    expect(find.text('[DB-READ-001] read failed'), findsNothing);
    expect(find.byType(ErrorDialog), findsNothing);
  });

  testWidgets('handle during build defers dialog presentation post-frame',
      (tester) async {
    var reported = false;

    await tester.pumpWidget(
      _app(
        home: Builder(
          builder: (context) {
            if (!reported) {
              reported = true;
              ErrorHandler.handle(
                const AppError(
                  code: ErrorCodes.secBlock001,
                  message: 'blocked during build',
                  severity: ErrorSeverity.critical,
                ),
                context: context,
              );
            }
            return const Scaffold(body: Text('home'));
          },
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(find.text('[SEC-BLOCK-001] blocked during build'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  testWidgets('mounted context shows normal snackbar and dialog paths',
      (tester) async {
    late BuildContext hostContext;
    await tester.pumpWidget(
      _app(
        home: Builder(builder: (context) {
          hostContext = context;
          return const Scaffold(body: Text('home'));
        }),
      ),
    );

    ErrorHandler.handle(
      const AppError(
        code: ErrorCodes.dbRead001,
        message: 'read failed',
        severity: ErrorSeverity.medium,
      ),
      context: hostContext,
    );
    await tester.pump();
    expect(find.text('[DB-READ-001] read failed'), findsOneWidget);
    await tester.tap(find.text('CLOSE'));
    await tester.pump();

    ErrorHandler.handle(
      const AppError(
        code: ErrorCodes.secBlock001,
        message: 'blocked',
        severity: ErrorSeverity.critical,
      ),
      context: hostContext,
    );
    await tester.pumpAndSettle();
    expect(find.text('[SEC-BLOCK-001] blocked'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });
}
