// =============================================================================
// ChangePasswordScreen - Violet-Punk Styling
// =============================================================================

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:justus/all_imports.dart';

class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _formKey = GlobalKey<FormState>();

  // Controllers
  final _oldController = TextEditingController();
  final _newController = TextEditingController();
  final _confirmController = TextEditingController();

  bool _obscureOld = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;

  @override
  void dispose() {
    _oldController.dispose();
    _newController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = VPScaffold(
      showAppBar: false,
      body: SafeArea(
        child: Column(
          children: [
            VPHeader(title: context.loc.auth_changePasswordTitle),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        context.loc.auth_changePasswordSubtitle,
                        style: AppTypography.body.copyWith(
                          color: context.palette.contentTertiary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xl),

                      // Old Password
                      VPTextField(
                        controller: _oldController,
                        label: context.loc.auth_currentPasswordLabel,
                        isPassword: true,
                        obscureText: _obscureOld,
                        onTogglePassword: () =>
                            setState(() => _obscureOld = !_obscureOld),
                        hint: context.loc.auth_currentPasswordHint,
                        autofillHints: const [AutofillHints.password],
                      ),

                      const SizedBox(height: AppSpacing.lg),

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

                      const SizedBox(height: AppSpacing.lg),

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

                      const SizedBox(height: AppDims.formSectionGap),

                      // Update Button
                      Consumer<AuthState>(
                        builder: (context, authState, _) {
                          return VPButton(
                            label: context.loc.auth_updatePassword,
                            isLoading: authState.isLoading,
                            onPressed: () async {
                              final oldPassword = _oldController.text;
                              final newPassword = _newController.text;
                              final confirmPassword = _confirmController.text;

                              final oldError = Validators.validateRequired(
                                context,
                                oldPassword,
                                context.loc.auth_currentPasswordLabel,
                              );
                              final newError = Validators.validatePassword(
                                context,
                                newPassword,
                              );
                              final confirmError = confirmPassword !=
                                      newPassword
                                  ? context.loc.auth_validationPasswordMismatch
                                  : null;

                              final firstError =
                                  oldError ?? newError ?? confirmError;
                              if (firstError != null) {
                                ErrorHandler.showSnackBar(
                                  context,
                                  firstError,
                                  isError: true,
                                );
                                return;
                              }

                              final result = await authState.changePassword(
                                currentPassword: oldPassword,
                                newPassword: newPassword,
                              );

                              if (!context.mounted) return;

                              // I messaggi (successo o password attuale errata)
                              // sono mostrati dal listener globale di AuthState.
                              if (result == ChangePasswordResult.success) {
                                TextInput.finishAutofillContext();
                                Navigator.pop(context);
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
