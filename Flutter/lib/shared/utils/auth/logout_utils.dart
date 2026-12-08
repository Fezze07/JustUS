import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class LogoutUtils {
  static void showLogoutDialog(BuildContext context, VoidCallback onConfirm) {
    unawaited(showDialog(
      context: context,
      builder: (context) => VPDialog(
        title: context.loc.logout_title,
        content: Text(context.loc.logout_message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.loc.logout_cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.palette.accentPink,
              disabledBackgroundColor:
                  AppButtonStyle.disabledBackground(context.palette.accentPink),
            ),
            onPressed: () {
              Navigator.pop(context);
              onConfirm();
            },
            child: Text(context.loc.logout_confirm),
          ),
        ],
      ),
    ));
  }

  static Future<void> performLogout(BuildContext context) async {
    final authState = context.read<AuthState>();
    await authState.logout();
    final navigator = ErrorHandler.navigatorKey.currentState;
    if (navigator == null || !navigator.mounted) return;
    unawaited(navigator.pushNamedAndRemoveUntil(
      AppRoutes.login,
      (route) => false,
    ));
  }
}
