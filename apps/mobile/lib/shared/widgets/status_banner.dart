import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_spacing.dart';

enum StatusBannerTone { info, warning, error }

/// Calm, structured notice banner for verification, environment, or offline states.
class StatusBanner extends StatelessWidget {
  const StatusBanner({
    super.key,
    required this.title,
    required this.body,
    this.tone = StatusBannerTone.info,
  });

  final String title;
  final String body;
  final StatusBannerTone tone;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, icon) = switch (tone) {
      StatusBannerTone.info => (
        AppColors.infoContainer,
        AppColors.info,
        Icons.info_outline,
      ),
      StatusBannerTone.warning => (
        AppColors.warningContainer,
        AppColors.warning,
        Icons.verified_user_outlined,
      ),
      StatusBannerTone.error => (
        AppColors.errorContainer,
        AppColors.error,
        Icons.error_outline,
      ),
    };

    return Semantics(
      container: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: fg, size: 22),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: Theme.of(
                      context,
                    ).textTheme.titleMedium?.copyWith(color: fg, fontSize: 15),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    body,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
