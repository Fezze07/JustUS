// =============================================================================
// ErrorDialog - Standard error reporting dialog
// =============================================================================
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:justus/all_imports.dart';

class ErrorDialog extends StatelessWidget {
  final String message;
  final String title;
  final String? details;
  final String? errorCode;
  final VoidCallback? onRetry;

  /// EventId (asincrono) della cattura Sentry collegata a questo errore.
  /// `null` quando l'errore non è stato catturato.
  final Future<SentryId?>? eventId;

  const ErrorDialog({
    super.key,
    required this.message,
    this.title = '',
    this.details,
    this.errorCode,
    this.onRetry,
    this.eventId,
  });

  static Future<void> show(
    BuildContext context, {
    required String message,
    String title = '',
    String? details,
    String? errorCode,
    VoidCallback? onRetry,
    Future<SentryId?>? eventId,
  }) {
    return showDialog(
      context: context,
      builder: (context) => ErrorDialog(
        message: message,
        title: title,
        details: details,
        errorCode: errorCode,
        onRetry: onRetry,
        eventId: eventId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final resolvedTitle = title.isEmpty ? context.loc.error_dialogTitle : title;

    return VPDialog(
      title: resolvedTitle,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message),
            if (kDebugMode && errorCode != null) ...[
              const SizedBox(height: AppSpacing.md),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: context.palette.danger.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                ),
                child: Text(
                  '${context.loc.error_codePrefix} $errorCode',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: context.palette.danger,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ],
            if (kDebugMode && details != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                details!,
                style: TextStyle(
                  fontSize: 12,
                  color: context.palette.neutralText,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            final linked =
                await UserFeedbackDialog.show(context, eventId: eventId);
            if (linked == null || !context.mounted) return;
            ErrorHandler.showSnackBar(
              context,
              linked
                  ? context.loc.feedback_sent
                  : context.loc.feedback_sentUnlinked,
            );
          },
          child: Text(context.loc.feedback_title),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.loc.common_close),
        ),
        if (onRetry != null)
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              onRetry!();
            },
            child: Text(context.loc.common_retry),
          ),
      ],
    );
  }
}
