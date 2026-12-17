// user_feedback_dialog.dart
// Form di feedback collegato all'evento Sentry mostrato dalla ErrorDialog.
//
// Uso: await UserFeedbackDialog.show(context, eventId: eventId);
// Restituisce true se inviato e collegato all'evento, false se inviato senza
// collegamento, null se annullato.

import 'package:material_ui/material_ui.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:justus/all_imports.dart';

class UserFeedbackDialog extends StatefulWidget {
  /// EventId (asincrono) dell'errore mostrato. `null` quando l'errore non è
  /// stato catturato da Sentry: la segnalazione parte comunque, non collegata.
  final Future<SentryId?>? eventId;

  const UserFeedbackDialog({super.key, this.eventId});

  static Future<bool?> show(
    BuildContext context, {
    Future<SentryId?>? eventId,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (_) => UserFeedbackDialog(eventId: eventId),
    );
  }

  @override
  State<UserFeedbackDialog> createState() => _UserFeedbackDialogState();
}

class _UserFeedbackDialogState extends State<UserFeedbackDialog> {
  static const _maxLength = 1000;

  final _controller = TextEditingController();
  String? _error;
  bool _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      setState(() => _error = context.loc.feedback_empty);
      return;
    }

    setState(() {
      _sending = true;
      _error = null;
    });

    try {
      final future = widget.eventId;
      var eventId = future == null ? null : await future;
      if (eventId == const SentryId.empty()) eventId = null;

      final id = await Sentry.captureFeedback(
        SentryFeedback(message: text, associatedEventId: eventId),
      );

      if (!mounted) return;
      if (id == const SentryId.empty()) {
        setState(() {
          _sending = false;
          _error = context.loc.feedback_failed;
        });
        return;
      }
      Navigator.of(context).pop(eventId != null);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = context.loc.feedback_failed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return VPDialog(
      title: loc.feedback_title,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(loc.feedback_intro),
            const SizedBox(height: AppSpacing.md),
            TextField(
              key: const ValueKey('user-feedback-field'),
              controller: _controller,
              minLines: 3,
              maxLines: 5,
              maxLength: _maxLength,
              enabled: !_sending,
              decoration: InputDecoration(
                labelText: loc.feedback_label,
                hintText: loc.feedback_hint,
                border: const OutlineInputBorder(),
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                style: AppTypography.label.copyWith(
                  color: context.palette.danger,
                ),
              ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              widget.eventId != null
                  ? loc.feedback_linkedNote
                  : loc.feedback_unlinkedNote,
              style: AppTypography.label.copyWith(
                color: context.palette.neutralText,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _sending ? null : () => Navigator.of(context).pop(),
          child: Text(loc.common_cancel),
        ),
        FilledButton(
          key: const ValueKey('user-feedback-send'),
          onPressed: _sending ? null : _send,
          child: _sending
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(loc.feedback_send),
        ),
      ],
    );
  }
}
