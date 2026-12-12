import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/types/user_role.dart';
import '../../features/auth/domain/account_profile.dart';
import '../../features/auth/presentation/auth_screen.dart';
import '../../features/driver/presentation/driver_home_screen.dart';
import '../../features/passenger/presentation/passenger_home_screen.dart';
import '../../features/role_entry/presentation/role_entry_screen.dart';
import '../di/app_providers.dart';
import 'app_routes.dart';

/// Bridges Riverpod role state updates into GoRouter without recreating
/// the router instance on every state transition.
class _RoleRouterRefreshListenable extends ChangeNotifier {
  _RoleRouterRefreshListenable(Ref ref) {
    _roleSubscription = ref.listen<UserRole?>(
      selectedRoleProvider,
      (_, _) => notifyListeners(),
    );
    _authSubscription = ref.listen<AsyncValue<AuthSession?>>(
      authSessionProvider,
      (_, _) => notifyListeners(),
    );
  }

  late final ProviderSubscription<UserRole?> _roleSubscription;
  late final ProviderSubscription<AsyncValue<AuthSession?>> _authSubscription;

  @override
  void dispose() {
    _roleSubscription.close();
    _authSubscription.close();
    super.dispose();
  }
}

/// Computes the target redirect for the selected workspace and auth state.
String? resolveRoleRedirect({
  required String currentLocation,
  required UserRole? role,
  required bool isAuthenticated,
}) {
  if (currentLocation == AppRoutes.roleEntry) {
    if (role == null) {
      return null;
    }
    return isAuthenticated ? _homeForRole(role) : AppRoutes.auth;
  }

  if (role == null) {
    return AppRoutes.roleEntry;
  }
  if (currentLocation == AppRoutes.auth) {
    return isAuthenticated ? _homeForRole(role) : null;
  }
  if (!isAuthenticated) {
    return AppRoutes.auth;
  }

  final expectedHome = _homeForRole(role);
  if (currentLocation != expectedHome) {
    return expectedHome;
  }
  return null;
}

String _homeForRole(UserRole role) => switch (role) {
  UserRole.passenger => AppRoutes.passengerHome,
  UserRole.driver => AppRoutes.driverHome,
};

final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshListenable = _RoleRouterRefreshListenable(ref);
  ref.onDispose(refreshListenable.dispose);

  return GoRouter(
    initialLocation: AppRoutes.roleEntry,
    refreshListenable: refreshListenable,
    redirect: (context, state) {
      final session = ref.read(authSessionProvider).asData?.value;
      return resolveRoleRedirect(
        currentLocation: state.matchedLocation,
        role: ref.read(selectedRoleProvider),
        isAuthenticated: session != null,
      );
    },
    routes: [
      GoRoute(
        path: AppRoutes.roleEntry,
        builder: (context, state) => const RoleEntryScreen(),
      ),
      GoRoute(
        path: AppRoutes.auth,
        builder: (context, state) => const AuthScreen(),
      ),
      GoRoute(
        path: AppRoutes.passengerHome,
        builder: (context, state) => const PassengerHomeScreen(),
      ),
      GoRoute(
        path: AppRoutes.driverHome,
        builder: (context, state) => const DriverHomeScreen(),
      ),
    ],
  );
});
