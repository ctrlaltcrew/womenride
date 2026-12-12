import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../app/di/app_providers.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/types/user_role.dart';
import '../../../features/auth/domain/account_profile.dart';
import '../../../shared/l10n/app_strings.dart';
import '../../../shared/widgets/primary_button.dart';
import '../../../shared/widgets/status_banner.dart';

class AccountStatusCard extends ConsumerWidget {
  const AccountStatusCard({super.key, required this.role});

  final UserRole role;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = AppStrings.of(context);
    final profile = ref.watch(currentProfileProvider);

    return profile.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusBanner(
            title: strings.profileUnavailableTitle,
            body: strings.profileUnavailableBody,
            tone: StatusBannerTone.error,
          ),
          const SizedBox(height: AppSpacing.sm),
          PrimaryButton(
            label: strings.retryAction,
            isSecondary: true,
            onPressed: () => ref.invalidate(currentProfileProvider),
          ),
        ],
      ),
      data: (value) {
        final status = switch (role) {
          UserRole.passenger => value.passengerVerificationStatus,
          UserRole.driver => value.driverVerificationStatus,
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value.fullName, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.md),
            StatusBanner(
              title:
                  '${strings.verificationHeading(role)}: '
                  '${strings.verificationStatusLabel(status)}',
              body: strings.verificationBody(role, status),
              tone: status == VerificationStatus.approved
                  ? StatusBannerTone.info
                  : StatusBannerTone.warning,
            ),
            const SizedBox(height: AppSpacing.md),
            const _SignOutButton(),
          ],
        );
      },
    );
  }
}

class _SignOutButton extends ConsumerStatefulWidget {
  const _SignOutButton();

  @override
  ConsumerState<_SignOutButton> createState() => _SignOutButtonState();
}

class _SignOutButtonState extends ConsumerState<_SignOutButton> {
  bool _isSigningOut = false;
  bool _hasError = false;

  Future<void> _signOut() async {
    final strings = AppStrings.of(context);
    final repository = ref.read(authRepositoryProvider);
    if (repository == null) {
      return;
    }

    setState(() {
      _isSigningOut = true;
      _hasError = false;
    });
    try {
      await repository.signOut();
      ref.read(selectedRoleProvider.notifier).clear();
    } on AuthException {
      if (mounted) {
        setState(() => _hasError = true);
      }
    } finally {
      if (mounted) {
        setState(() => _isSigningOut = false);
      }
    }

    if (_hasError && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.signedOutError)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PrimaryButton(
          label: strings.signOutAction,
          isSecondary: true,
          onPressed: _isSigningOut ? null : _signOut,
        ),
        if (_isSigningOut) ...[
          const SizedBox(height: AppSpacing.sm),
          const LinearProgressIndicator(),
        ],
      ],
    );
  }
}
