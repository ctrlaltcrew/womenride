import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../app/di/app_providers.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/types/user_role.dart';
import '../../../shared/l10n/app_strings.dart';
import '../../../shared/widgets/app_scaffold.dart';
import '../../../shared/widgets/primary_button.dart';
import '../../../shared/widgets/status_banner.dart';

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _fullNameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isCreatingAccount = false;
  bool _isSubmitting = false;
  String? _errorMessage;
  String? _statusMessage;

  @override
  void dispose() {
    _fullNameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit(AppStrings strings) async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    final repository = ref.read(authRepositoryProvider);
    if (repository == null) {
      setState(() => _errorMessage = strings.authUnavailableMessage);
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
      _statusMessage = null;
    });

    try {
      if (_isCreatingAccount) {
        final hasSession = await repository.signUp(
          fullName: _fullNameController.text.trim(),
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );
        if (!hasSession && mounted) {
          setState(() => _statusMessage = strings.emailConfirmationMessage);
        }
      } else {
        await repository.signIn(
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );
      }
    } on AuthException catch (error) {
      if (mounted) {
        setState(() => _errorMessage = _authErrorMessage(error, strings));
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  String _authErrorMessage(AuthException error, AppStrings strings) {
    if (error is AuthRetryableFetchException) {
      return strings.authNetworkErrorMessage;
    }

    return switch (error.code) {
      'invalid_credentials' ||
      'invalid_grant' => strings.authInvalidCredentialsMessage,
      'weak_password' => strings.authWeakPasswordMessage,
      'email_not_confirmed' => strings.authEmailNotConfirmedMessage,
      'over_email_send_rate_limit' ||
      'over_request_rate_limit' ||
      'too_many_requests' => strings.authRateLimitMessage,
      _ => strings.authOperationError,
    };
  }

  String? _validateEmail(String? value, AppStrings strings) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) {
      return strings.requiredFieldMessage;
    }
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      return strings.invalidEmailMessage;
    }
    return null;
  }

  String? _validateFullName(String? value, AppStrings strings) {
    final name = value?.trim() ?? '';
    if (name.isEmpty) {
      return strings.requiredFieldMessage;
    }
    if (name.length < 2 || name.length > 120) {
      return strings.invalidNameMessage;
    }
    return null;
  }

  Widget _buildContent(
    BuildContext context,
    UserRole? role,
    AppStrings strings,
  ) {
    if (role == null) {
      return StatusBanner(
        title: strings.authTitle(UserRole.passenger),
        body: strings.authRequiredMessage,
      );
    }

    final repository = ref.watch(authRepositoryProvider);
    if (repository == null) {
      return StatusBanner(
        title: strings.backendNotConfiguredTitle,
        body: strings.authUnavailableMessage,
        tone: StatusBannerTone.warning,
      );
    }

    final session = ref.watch(authSessionProvider);
    return session.when(
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.all(AppSpacing.lg),
          child: CircularProgressIndicator(),
        ),
      ),
      error: (_, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatusBanner(
            title: strings.authSessionError,
            body: strings.authOperationError,
            tone: StatusBannerTone.error,
          ),
          const SizedBox(height: AppSpacing.md),
          PrimaryButton(
            label: strings.retryAction,
            onPressed: () => ref.invalidate(authSessionProvider),
          ),
        ],
      ),
      data: (value) {
        if (value != null) {
          return const Center(child: CircularProgressIndicator());
        }
        return _buildForm(context, role, strings);
      },
    );
  }

  Widget _buildForm(BuildContext context, UserRole role, AppStrings strings) {
    final theme = Theme.of(context);

    return Form(
      key: _formKey,
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(strings.authTitle(role), style: theme.textTheme.headlineSmall),
            const SizedBox(height: AppSpacing.md),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(strings.signInTitle)),
                ButtonSegment(value: true, label: Text(strings.signUpTitle)),
              ],
              selected: {_isCreatingAccount},
              onSelectionChanged: _isSubmitting
                  ? null
                  : (selection) {
                      setState(() {
                        _isCreatingAccount = selection.single;
                        _errorMessage = null;
                        _statusMessage = null;
                      });
                    },
            ),
            const SizedBox(height: AppSpacing.md),
            if (_isCreatingAccount) ...[
              TextFormField(
                controller: _fullNameController,
                textCapitalization: TextCapitalization.words,
                autofillHints: const [AutofillHints.name],
                decoration: InputDecoration(labelText: strings.fullNameLabel),
                validator: (value) => _validateFullName(value, strings),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            TextFormField(
              controller: _emailController,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              autocorrect: false,
              decoration: InputDecoration(labelText: strings.emailLabel),
              validator: (value) => _validateEmail(value, strings),
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _passwordController,
              obscureText: true,
              autofillHints: [
                _isCreatingAccount
                    ? AutofillHints.newPassword
                    : AutofillHints.password,
              ],
              decoration: InputDecoration(labelText: strings.passwordLabel),
              validator: (value) => (value ?? '').isEmpty
                  ? strings.passwordRequiredMessage
                  : null,
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: AppSpacing.md),
              StatusBanner(
                title: strings.authErrorTitle,
                body: _errorMessage!,
                tone: StatusBannerTone.error,
              ),
            ],
            if (_statusMessage case final message?) ...[
              const SizedBox(height: AppSpacing.md),
              StatusBanner(
                title: strings.emailConfirmationTitle,
                body: message,
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            PrimaryButton(
              label: _isCreatingAccount
                  ? strings.signUpAction
                  : strings.signInAction,
              onPressed: _isSubmitting ? null : () => _submit(strings),
            ),
            if (_isSubmitting) ...[
              const SizedBox(height: AppSpacing.md),
              Semantics(
                liveRegion: true,
                label: strings.authInProgressMessage,
                child: const LinearProgressIndicator(),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            TextButton(
              onPressed: _isSubmitting
                  ? null
                  : () {
                      setState(() {
                        _isCreatingAccount = !_isCreatingAccount;
                        _errorMessage = null;
                        _statusMessage = null;
                      });
                    },
              child: Text(
                _isCreatingAccount
                    ? strings.switchToSignIn
                    : strings.switchToSignUp,
              ),
            ),
            TextButton(
              onPressed: _isSubmitting
                  ? null
                  : () {
                      ref.read(selectedRoleProvider.notifier).clear();
                      context.go('/');
                    },
              child: Text(strings.switchRole),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final role = ref.watch(selectedRoleProvider);

    return AppScaffold(
      title: strings.signInTitle,
      body: _buildContent(context, role, strings),
    );
  }
}
