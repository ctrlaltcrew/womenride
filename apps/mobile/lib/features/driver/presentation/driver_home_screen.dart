import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/di/app_providers.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/types/user_role.dart';
import '../../../shared/l10n/app_strings.dart';
import '../../../shared/widgets/app_scaffold.dart';
import '../../../shared/widgets/primary_button.dart';
import '../../../shared/widgets/status_banner.dart';
import '../../auth/presentation/account_status_card.dart';

/// Milestone 0 driver workspace shell.
class DriverHomeScreen extends ConsumerWidget {
  const DriverHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = AppStrings.of(context);

    return AppScaffold(
      title: strings.driverShellTitle,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusBanner(
            title: strings.driverShellNoticeTitle,
            body: strings.driverShellNoticeBody,
            tone: StatusBannerTone.warning,
          ),
          const SizedBox(height: AppSpacing.lg),
          const AccountStatusCard(role: UserRole.driver),
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: strings.switchRole,
            icon: Icons.swap_horiz,
            isSecondary: true,
            onPressed: () {
              ref.read(selectedRoleProvider.notifier).clear();
            },
          ),
        ],
      ),
    );
  }
}
