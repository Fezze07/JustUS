// =============================================================================
// ResetPasswordScreen - Violet-Punk Styling (Post-Email Recovery Flow)
// =============================================================================

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key});

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final _formKey = GlobalKey<FormState>();

  // Controllers
  final _newController = TextEditingController();
  final _confirmController = TextEditingController();

  bool _obscureNew = true;
  bool _obscureConfirm = true;

  @override
  void dispose() {
    _newController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = Scaffold(
      backgroundColor: context.palette.canvas,
      body: SafeArea(
        child: Column(
          children: [
            VPHeader(title: context.loc.auth_resetPasswordTitle),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        context.loc.auth_resetPasswordSubtitle,
                        style: AppTypography.body.copyWith(
                          color: context.palette.contentTertiary,
                        ),
                      ),
                      const SizedBox(height: 32),

                      // New Password
                      VPTextField(
                        controller: _newController,
                        label: context.loc.auth_newPasswordLabel,
                        isPassword: true,
                        obscureText: _obscureNew,
                        onTogglePassword: () =>
                            setState(() => _obscureNew = !_obscureNew),
                        hint: context.loc.auth_newPasswordHint,
                        autofillHints: const [AutofillHints.newPassword],
                      ),

                      const SizedBox(height: 24),

                      // Confirm Password
                      VPTextField(
                        controller: _confirmController,
                        label: context.loc.auth_confirmPasswordLabel,
                        isPassword: true,
                        obscureText: _obscureConfirm,
                        onTogglePassword: () =>
                            setState(() => _obscureConfirm = !_obscureConfirm),
                        hint: context.loc.auth_confirmPasswordHint,
                        autofillHints: const [AutofillHints.newPassword],
                      ),

                      const SizedBox(height: 48),

                      // Submit Button
                      Consumer<AuthState>(
                        builder: (context, authState, _) {
                          return VPButton(
                            label: context.loc.auth_updatePassword,
                            isLoading: authState.isLoading,
                            onPressed: () async {
                              final newPassword = _newController.text;
                              final confirmPassword = _confirmController.text;

                              final newError = Validators.validatePassword(
                                context,
                                newPassword,
                              );
                              final confirmError = confirmPassword !=
                                      newPassword
                                  ? context.loc.auth_validationPasswordMismatch
                                  : null;

                              final firstError = newError ?? confirmError;
                              if (firstError != null) {
                                ErrorHandler.showSnackBar(
                                  context,
                                  firstError,
                                  isError: true,
                                );
                                return;
                              }

                              final success = await authState
                                  .updatePasswordNew(newPassword);

                              if (!context.mounted) return;

                              if (success) {
                                TextInput.finishAutofillContext();
                                String routeName;
                                try {
                                  routeName = await AuthNavigationUtils
                                      .determinePostAuthRouteName(context);
                                } catch (e, st) {
                                  if (!context.mounted) return;
                                  ErrorHandler.handle(e,
                                      context: context, stackTrace: st);
                                  routeName = AuthNavigationUtils
                                      .fallbackPostAuthRouteName(context);
                                }
                                if (!context.mounted) return;

                                unawaited(Navigator.pushReplacementNamed(
                                  context,
                                  routeName,
                                ));
                              }
                            },
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return AutofillGroup(
      onDisposeAction: AutofillContextAction.cancel,
      child: content,
    );
  }
}
