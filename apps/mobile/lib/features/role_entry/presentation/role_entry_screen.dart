import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/di/app_providers.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/types/user_role.dart';
import '../../../shared/l10n/app_strings.dart';
import '../../../shared/widgets/app_scaffold.dart';
import '../../../shared/widgets/primary_button.dart';
import '../../../shared/widgets/status_banner.dart';

/// Milestone 0 role workspace selector.
///
/// Role selection here switches UI navigation shells only; backend
/// authentication and verification will gate real access in later milestones.
class RoleEntryScreen extends ConsumerWidget {
  const RoleEntryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = AppStrings.of(context);
    final config = ref.watch(appConfigProvider);
    final theme = Theme.of(context);

    return AppScaffold(
      title: strings.appTitle,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: AppColors.primaryContainer,
              borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
            ),
            child: Text(
              '${strings.serviceRegionLabel} • ${config.environment.value}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.primaryDark,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(strings.foundationSubtitle, style: theme.textTheme.bodyMedium),
          if (!config.isSupabaseConfigured) ...[
            const SizedBox(height: AppSpacing.md),
            StatusBanner(
              title: strings.backendNotConfiguredTitle,
              body: strings.backendNotConfiguredBody,
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          _RoleCard(
            icon: Icons.directions_car_outlined,
            title: strings.passengerCardTitle,
            description: strings.passengerCardDescription,
            buttonLabel: strings.continueAsPassenger,
            onPressed: () {
              ref
                  .read(appLoggerProvider)
                  .info(
                    'Selected passenger navigation shell',
                    scope: 'role_entry',
                  );
              ref
                  .read(selectedRoleProvider.notifier)
                  .select(UserRole.passenger);
            },
          ),
          const SizedBox(height: AppSpacing.md),
          _RoleCard(
            icon: Icons.verified_outlined,
            title: strings.driverCardTitle,
            description: strings.driverCardDescription,
            buttonLabel: strings.continueAsDriver,
            isSecondary: true,
            onPressed: () {
              ref
                  .read(appLoggerProvider)
                  .info(
                    'Selected driver navigation shell',
                    scope: 'role_entry',
                  );
              ref.read(selectedRoleProvider.notifier).select(UserRole.driver);
            },
          ),
          const SizedBox(height: AppSpacing.md),
          Text(strings.roleNotice, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.buttonLabel,
    required this.onPressed,
    this.isSecondary = false,
  });

  final IconData icon;
  final String title;
  final String description;
  final String buttonLabel;
  final VoidCallback onPressed;
  final bool isSecondary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: AppColors.primary, size: 24),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(description, style: theme.textTheme.bodyMedium),
            const SizedBox(height: AppSpacing.md),
            PrimaryButton(
              label: buttonLabel,
              isSecondary: isSecondary,
              onPressed: onPressed,
            ),
          ],
        ),
      ),
    );
  }
}
