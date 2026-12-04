import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logging/app_logger.dart';
import '../../core/types/user_role.dart';
import '../config/app_config.dart';

/// Provides build-time public configuration (override in tests as needed).
final appConfigProvider = Provider<AppConfig>(
  (ref) => AppConfig.fromEnvironment(),
);

/// Provides the non-sensitive application logger.
final appLoggerProvider = Provider<AppLogger>((ref) => const DebugAppLogger());

/// Holds the active client-side role workspace for navigation only.
///
/// Never treat this client value as an authorization boundary.
class SelectedRoleNotifier extends Notifier<UserRole?> {
  @override
  UserRole? build() => null;

  void select(UserRole role) {
    state = role;
  }

  void clear() {
    state = null;
  }
}

final selectedRoleProvider = NotifierProvider<SelectedRoleNotifier, UserRole?>(
  SelectedRoleNotifier.new,
);
