// error_handler.dart
// Sistema centralizzato di gestione errori per l'intera app Flutter.
//
// Responsabilità:
//   1. Convertire qualsiasi eccezione/risposta API in AppError
//   2. Log differenziato: Debug → completo, Produzione → minimo
//   3. Mostrare la UI corretta (Snackbar / Dialog / full screen)
//   4. Gestire reautenticazione automatica se necessario
//
// Utilizzo:
//   ErrorHandler.handle(err, context: context);           // dal catch
//   ErrorHandler.handleGlobal(err, stackTrace);           // da runZonedGuarded / FlutterError.onError

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

import 'package:justus/all_imports.dart';

class ErrorHandler {
  ErrorHandler._();

  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();
  static OverlayEntry? _currentOverlay;

  /// Gestisce un errore con contesto (per UI).
  static void handle(
    Object error, {
    BuildContext? context,
    StackTrace? stackTrace,
    bool showUI = true,
  }) {
    final appError = toAppError(error);
    _log(appError, stackTrace);

    if (showUI) {
      _scheduleUI(context, appError);
    }
  }

  /// Gestisce errori globali (zona / FlutterError) — senza BuildContext.
  static void handleGlobal(Object error, StackTrace stackTrace) {
    final appError = toAppError(error);
    _log(appError, stackTrace);
    final eventId = _capture(error, stackTrace);

    // Defer always to post-frame: handleGlobal is called by FlutterError.onError
    // which fires during the build phase — inserting into Overlay during build crashes.
    _scheduleUI(null, appError, eventId: eventId, alwaysDefer: true);
  }

  static void _scheduleUI(
    BuildContext? context,
    AppError err, {
    Future<SentryId?>? eventId,
    bool alwaysDefer = false,
  }) {
    if (alwaysDefer || _isInFrame()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showUI(context, err, eventId: eventId);
      });
      return;
    }
    _showUI(context, err, eventId: eventId);
  }

  static bool _isInFrame() {
    final phase = SchedulerBinding.instance.schedulerPhase;
    return phase == SchedulerPhase.transientCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks ||
        phase == SchedulerPhase.persistentCallbacks;
  }

  // ---------------------------------------------------------------------------
  // Conversione → AppError
  // ---------------------------------------------------------------------------

  /// Converte qualsiasi errore/risposta API in un [AppError] con codice
  /// strutturato. Pubblico perché i repository lo usano per conservare il
  /// codice quando avvolgono l'eccezione in un [GenericError].
  static AppError toAppError(Object error) {
    if (error is AppError) return error;

    if (error is GenericError) {
      if (error.details is AppError) {
        return error.details as AppError;
      }

      return AppError(
        code: error.code?.toString() ?? ErrorCodes.localUnknown,
        message: error.message ?? 'Unknown API error',
      );
    }

    if (error is NetworkError) {
      return AppError.network();
    }

    // Errori Supabase Auth
    if (error is AuthException) {
      return AppError(
        code: ErrorCodes.authFail001,
        message: error.message,
        severity: ErrorSeverity.high,
      );
    }

    // Errori Supabase Postgres / DB
    if (error is PostgrestException) {
      final serverCode = ErrorCodes.resolveServerCode(error.message);
      if (serverCode != null) {
        return AppError(
            code: serverCode,
            message: error.message,
            severity: ErrorSeverity.medium);
      }
      if (error.code == '404' || error.message.contains('not found')) {
        return AppError(code: ErrorCodes.dbNotFound001, message: error.message);
      }
      if (error.code?.startsWith('23') ?? false) {
        return AppError(
            code: ErrorCodes.dbWrite001,
            message: error.message,
            severity: ErrorSeverity.medium);
      }

      return AppError(
          code: ErrorCodes.dbRead001,
          message: error.message,
          severity: ErrorSeverity.medium);
    }

    // Errori di rete
    if (error is SocketException || error is HttpException) {
      return AppError.network();
    }

    if (error is TimeoutException) {
      return AppError.timeout();
    }

    // Fallback generico
    return AppError.fromException(error);
  }

  // ---------------------------------------------------------------------------
  // Logging
  // ---------------------------------------------------------------------------

  /// Invia un errore imprevisto a Sentry. No-op quando Sentry non è
  /// configurato (test).
  ///
  /// Chiamato solo da [handleGlobal]: gli errori gestiti da [handle] restano
  /// locali. Un errore gestito che merita una segnalazione va catturato
  /// esplicitamente nel punto in cui viene gestito.
  ///
  /// Restituisce il [Future] con l'eventId della cattura: la schermata di
  /// errore lo conserva per collegare il feedback dell'utente allo stesso
  /// evento. `null` quando Sentry è disabilitato.
  static Future<SentryId?>? _capture(Object error, StackTrace? stackTrace) {
    if (!Sentry.isEnabled) return null;
    return Sentry.captureException(error, stackTrace: stackTrace);
  }

  static void _log(AppError err, StackTrace? stackTrace) {
    AnsiLogger.error('┌── AppError ──────────────────────────────',
        tag: 'ErrorHandler');
    AnsiLogger.error('│  code:     ${err.code}', tag: 'ErrorHandler');
    AnsiLogger.error('│  message:  ${err.message}', tag: 'ErrorHandler');
    if (err.requestId != null) {
      AnsiLogger.error('│  req_id:   ${err.requestId}', tag: 'ErrorHandler');
    }
    if (err.details != null) {
      AnsiLogger.error('│  details:  ${err.details}', tag: 'ErrorHandler');
    }
    if (stackTrace != null) {
      AnsiLogger.error('│  stack:\n$stackTrace', tag: 'ErrorHandler');
    }
    AnsiLogger.error('└──────────────────────────────────────────',
        tag: 'ErrorHandler');
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  static void _showUI(BuildContext? context, AppError err,
      {Future<SentryId?>? eventId}) {
    try {
      final ctx = _resolveContext(context);
      if (ctx == null) return;

      final message = kDebugMode
          ? '[${err.code}] ${err.message}' // debug: tecnico
          : err.userMessage(ctx.loc); // produzione: user-friendly

      if (err.requiresReauth) {
        _showReauthDialog(ctx, err);
      } else if (err.isCritical) {
        _showErrorDialog(ctx, err, message, eventId: eventId);
      } else {
        showSnackBar(ctx, message, isError: true);
      }
    } catch (e, st) {
      AnsiLogger.error('ErrorHandler UI failed: $e\n$st', tag: 'ErrorHandler');
    }
  }

  /// Feedback non bloccante. È l'unico meccanismo di snackbar dell'app.
  ///
  /// Sopravvive al pop della route che lo ha generato, perché l'overlay vive
  /// sul Navigator radice: se [context] non è più montato si ripiega su
  /// [navigatorKey].
  static void showSnackBar(
    BuildContext? context,
    String message, {
    bool isError = false,
    Color? backgroundColor,
  }) {
    final ctx = _resolveContext(context);
    if (ctx == null) return;

    // Guard: if called during a build/layout/paint phase, defer to next frame.
    if (_isInFrame()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        showSnackBar(context, message,
            isError: isError, backgroundColor: backgroundColor);
      });
      return;
    }

    // Rimuoviamo l'eventuale toast precedente
    _currentOverlay?.remove();
    _currentOverlay = null;

    // A global listener in `MaterialApp.builder` lives ABOVE the Navigator, so
    // `Navigator.of` from there would fail; fall back to the root navigator key.
    final overlay = Navigator.maybeOf(ctx, rootNavigator: true)?.overlay ??
        navigatorKey.currentState?.overlay;
    if (overlay == null) return;

    final surface = backgroundColor ??
        (isError ? ctx.palette.dangerSurface : ctx.palette.surfaceElevated);
    final isSticky = isError && kDebugMode;
    final foreground = isError
        ? ctx.palette.onDanger
        : (backgroundColor != null
            ? ctx.palette.onPrimary
            : ctx.palette.contentPrimary);
    final shadowColor = ctx.palette.shadowToast;

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (context) {
        // Uniform gap above the keyboard / system bottom inset on every screen.
        final bottomOffset = MediaQuery.viewInsetsOf(context).bottom +
            MediaQuery.paddingOf(context).bottom +
            AppSpacing.xl;

        return Positioned(
          bottom: bottomOffset,
          left: AppSpacing.md,
          right: AppSpacing.md,
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(AppRadius.sm),
                boxShadow: [
                  BoxShadow(
                      color: shadowColor,
                      blurRadius: 10,
                      offset: const Offset(0, 4))
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      message,
                      style: AppTypography.body.copyWith(color: foreground),
                    ),
                  ),
                  if (isSticky)
                    TextButton(
                      onPressed: () {
                        if (entry.mounted) {
                          entry.remove();
                          if (_currentOverlay == entry) _currentOverlay = null;
                        }
                      },
                      child: Text(context.loc.common_close.toUpperCase(),
                          style: AppTypography.body.copyWith(
                              color: foreground, fontWeight: FontWeight.bold)),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );

    _currentOverlay = entry;
    overlay.insert(entry);

    // In debug un errore resta finché non viene chiuso esplicitamente.
    if (!isSticky) {
      Future.delayed(const Duration(seconds: 4), () {
        if (entry.mounted) {
          entry.remove();
          if (_currentOverlay == entry) _currentOverlay = null;
        }
      });
    }
  }

  static BuildContext? _resolveContext(BuildContext? context) {
    if (context != null && context.mounted) return context;
    final fallback = navigatorKey.currentContext;
    return fallback != null && fallback.mounted ? fallback : null;
  }

  // ---- Dialog (errori critici) -----------------------------------------------
  static void _showErrorDialog(
      BuildContext context, AppError err, String message,
      {Future<SentryId?>? eventId}) {
    if (!context.mounted) return;
    DialogUtils.showError(context, message,
        errorCode: err.code,
        details: err.details?.toString(),
        eventId: eventId);
  }

  // ---- Dialog di reautenticazione --------------------------------------------
  static void _showReauthDialog(BuildContext context, AppError err) {
    if (!context.mounted) return;
    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => VPDialog(
        title: ctx.loc.error_reauthTitle,
        content: Text(kDebugMode
            ? '[${err.code}] ${err.message}'
            : err.userMessage(ctx.loc)),
        actions: [
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              // Naviga al login — l'AuthState gestirà il logout vero e proprio
              final future = navigatorKey.currentState?.pushNamedAndRemoveUntil(
                AppRoutes.login,
                (route) => false,
              );
              if (future != null) unawaited(future);
            },
            child: Text(ctx.loc.error_reauthAction),
          ),
        ],
      ),
    ));
  }

  // ---------------------------------------------------------------------------
  // Static helper per usarlo inline (throwOnError)
  // ---------------------------------------------------------------------------

  /// Lancia un AppError se il record Supabase contiene un errore.
  static T throwOnError<T>({
    required T? data,
    required dynamic error,
    String errorKey = 'DB_READ_001',
  }) {
    if (error != null) {
      throw AppError.fromException(error as Object, ErrorCodes.dbRead001);
    }
    if (data == null) {
      throw const AppError(
          code: ErrorCodes.dbNotFound001, message: 'No data returned');
    }

    return data;
  }
}
