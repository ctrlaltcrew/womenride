import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/logging/app_logger.dart';
import '../../core/types/user_role.dart';
import '../../features/auth/data/auth_repository.dart';
import '../../features/auth/domain/account_profile.dart';
import '../config/app_config.dart';

/// Provides build-time public configuration (override in tests as needed).
final appConfigProvider = Provider<AppConfig>(
  (ref) => AppConfig.fromEnvironment(),
);

/// Provides the non-sensitive application logger.
final appLoggerProvider = Provider<AppLogger>((ref) => const DebugAppLogger());

final authRepositoryProvider = Provider<AuthRepository?>((ref) {
  final config = ref.watch(appConfigProvider);
  if (!config.isSupabaseConfigured) {
    return null;
  }
  return SupabaseAuthRepository(Supabase.instance.client);
});

final authSessionProvider = StreamProvider<AuthSession?>((ref) {
  final repository = ref.watch(authRepositoryProvider);
  if (repository == null) {
    return Stream<AuthSession?>.value(null);
  }
  return repository.authStateChanges;
});

final currentProfileProvider = FutureProvider<AccountProfile>((ref) {
  final session = ref.watch(authSessionProvider).asData?.value;
  if (session == null) {
    throw const AuthException('An active session is required.');
  }

  final repository = ref.watch(authRepositoryProvider);
  if (repository == null) {
    throw StateError('Supabase authentication is not configured.');
  }
  return repository.loadCurrentProfile();
});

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
