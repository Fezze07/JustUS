// =============================================================================
// RegisterScreen - Violet-Punk Style
// =============================================================================

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:justus/all_imports.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = VPAuthLayout(
      title: context.loc.auth_registerTitle,
      subtitle: context.loc.auth_registerSubtitle,
      footer: VPAuthLink(
        text: context.loc.auth_alreadyAccount,
        actionText: context.loc.auth_logIn,
        onTap: () {
          Navigator.pop(context); // Go back to Login
        },
      ),
      children: [
        VPTextField(
          controller: _nameController,
          label: context.loc.auth_nameLabel,
          hint: context.loc.auth_nameHint,
          icon: Icons.person_outline,
        ),
        const SizedBox(height: 16),
        VPTextField(
          controller: _emailController,
          label: context.loc.auth_emailLabel,
          hint: context.loc.auth_registerEmailHint,
          icon: Icons.email_outlined,
          inputType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
        ),
        const SizedBox(height: 16),
        VPTextField(
          controller: _passwordController,
          label: context.loc.auth_passwordLabel,
          hint: '••••••••••',
          icon: Icons.lock_outline,
          isPassword: true,
          obscureText: _obscurePassword,
          onTogglePassword: () =>
              setState(() => _obscurePassword = !_obscurePassword),
          autofillHints: const [AutofillHints.newPassword],
        ),
        const SizedBox(height: 16),
        VPTextField(
          controller: _confirmPasswordController,
          label: context.loc.auth_confirmPasswordLabel,
          hint: context.loc.auth_registerConfirmPasswordHint,
          icon: Icons.lock_outline,
          isPassword: true,
          obscureText: _obscureConfirmPassword,
          onTogglePassword: () => setState(
              () => _obscureConfirmPassword = !_obscureConfirmPassword),
          autofillHints: const [AutofillHints.newPassword],
        ),

        const SizedBox(height: 40),

        // Action Button
        Consumer<AuthState>(
          builder: (context, state, _) {
            return VPButton(
              label: context.loc.auth_createAccount,
              isLoading: state.isLoading,
              onPressed: () async {
                final email = _emailController.text.trim();
                final password = _passwordController.text;
                final confirmPassword = _confirmPasswordController.text;
                final name = _nameController.text.trim();

                final nameError = Validators.validateRequired(
                  context,
                  name,
                  context.loc.auth_nameFieldName,
                );
                final emailError = Validators.validateEmail(context, email);
                final passwordError =
                    Validators.validatePassword(context, password);
                final confirmError = confirmPassword != password
                    ? context.loc.auth_validationPasswordMismatch
                    : null;

                if (nameError != null ||
                    emailError != null ||
                    passwordError != null ||
                    confirmError != null) {
                  final errorMessage =
                      nameError ?? emailError ?? passwordError ?? confirmError!;
                  ErrorHandler.showSnackBar(context, errorMessage,
                      isError: true);

                  return;
                }

                final authState = context.read<AuthState>();
                final success = await authState.register(
                  email,
                  password,
                  name,
                );

                if (!context.mounted) return;

                if (success) {
                  TextInput.finishAutofillContext();
                  unawaited(showDialog(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => VPDialog(
                      title: context.loc.auth_confirmEmailTitle,
                      content: Text(
                        context.loc.auth_confirmEmailMessage(email),
                        style: AppTypography.body.copyWith(
                          color: context.palette.contentSecondary,
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () {
                            Navigator.of(context).pop();
                            Navigator.of(context).pop(); // Torna al login
                          },
                          child: Text(
                            context.loc.auth_goToLogin,
                            style: AppTypography.body.copyWith(
                              color: context.palette.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ));
                }
              },
            );
          },
        ),
      ],
    );
    return AutofillGroup(
      onDisposeAction: AutofillContextAction.cancel,
      child: layout,
    );
  }
}
