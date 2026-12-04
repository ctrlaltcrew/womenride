import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/types/user_role.dart';
import '../../features/driver/presentation/driver_home_screen.dart';
import '../../features/passenger/presentation/passenger_home_screen.dart';
import '../../features/role_entry/presentation/role_entry_screen.dart';
import '../di/app_providers.dart';
import 'app_routes.dart';

/// Bridges Riverpod role state updates into GoRouter without recreating
/// the router instance on every state transition.
class _RoleRouterRefreshListenable extends ChangeNotifier {
  _RoleRouterRefreshListenable(Ref ref) {
    _subscription = ref.listen<UserRole?>(
      selectedRoleProvider,
      (_, _) => notifyListeners(),
    );
  }

  late final ProviderSubscription<UserRole?> _subscription;

  @override
  void dispose() {
    _subscription.close();
    super.dispose();
  }
}

/// Computes the target redirect path for [currentLocation] and [role], or null
/// when the current location is already valid.
String? resolveRoleRedirect({
  required String currentLocation,
  required UserRole? role,
}) {
  if (role == null) {
    return currentLocation == AppRoutes.roleEntry ? null : AppRoutes.roleEntry;
  }

  final expectedHome = switch (role) {
    UserRole.passenger => AppRoutes.passengerHome,
    UserRole.driver => AppRoutes.driverHome,
  };

  if (currentLocation == AppRoutes.roleEntry ||
      currentLocation != expectedHome) {
    return expectedHome;
  }
  return null;
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshListenable = _RoleRouterRefreshListenable(ref);
  ref.onDispose(refreshListenable.dispose);

  return GoRouter(
    initialLocation: AppRoutes.roleEntry,
    refreshListenable: refreshListenable,
    redirect: (context, state) => resolveRoleRedirect(
      currentLocation: state.matchedLocation,
      role: ref.read(selectedRoleProvider),
    ),
    routes: [
      GoRoute(
        path: AppRoutes.roleEntry,
        builder: (context, state) => const RoleEntryScreen(),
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
