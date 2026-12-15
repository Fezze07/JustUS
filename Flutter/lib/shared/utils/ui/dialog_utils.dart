import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:justus/all_imports.dart';

class DialogUtils {
  static void showError(
    BuildContext context,
    String message, {
    String? details,
    String? errorCode,
    Future<SentryId?>? eventId,
  }) {
    unawaited(showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => ErrorDialog(
        message: message,
        details: details,
        errorCode: errorCode,
        eventId: eventId,
      ),
    ));
  }

  static void showPartnerInvite(BuildContext context) {
    unawaited(PartnerInviteDialog.show(context));
  }

  static void showPartnerInviteEmail(BuildContext context) {
    unawaited(PartnerInviteEmailDialog.show(context));
  }
}
