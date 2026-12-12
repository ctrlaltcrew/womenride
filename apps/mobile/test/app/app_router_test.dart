import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:women_ride/app/di/app_providers.dart';
import 'package:women_ride/app/router/app_router.dart';
import 'package:women_ride/app/router/app_routes.dart';
import 'package:women_ride/core/types/user_role.dart';

void main() {
  group('resolveRoleRedirect', () {
    test('redirects deep links to role entry when no role is selected', () {
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.roleEntry,
          role: null,
          isAuthenticated: false,
        ),
        isNull,
      );
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.passengerHome,
          role: null,
          isAuthenticated: false,
        ),
        AppRoutes.roleEntry,
      );
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.driverHome,
          role: null,
          isAuthenticated: true,
        ),
        AppRoutes.roleEntry,
      );
    });

    test('requires authentication before entering the passenger workspace', () {
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.roleEntry,
          role: UserRole.passenger,
          isAuthenticated: false,
        ),
        AppRoutes.auth,
      );
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.auth,
          role: UserRole.passenger,
          isAuthenticated: false,
        ),
        isNull,
      );
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.passengerHome,
          role: UserRole.passenger,
          isAuthenticated: true,
        ),
        isNull,
      );
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.passengerHome,
          role: UserRole.passenger,
          isAuthenticated: false,
        ),
        AppRoutes.auth,
      );
    });

    test('enforces the selected role after authentication', () {
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.roleEntry,
          role: UserRole.driver,
          isAuthenticated: true,
        ),
        AppRoutes.driverHome,
      );
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.auth,
          role: UserRole.driver,
          isAuthenticated: true,
        ),
        AppRoutes.driverHome,
      );
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.driverHome,
          role: UserRole.driver,
          isAuthenticated: true,
        ),
        isNull,
      );
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.driverHome,
          role: UserRole.passenger,
          isAuthenticated: true,
        ),
        AppRoutes.passengerHome,
      );
    });
  });

  group('SelectedRoleNotifier', () {
    test('starts null and updates role selection cleanly', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(selectedRoleProvider), isNull);

      container.read(selectedRoleProvider.notifier).select(UserRole.passenger);
      expect(container.read(selectedRoleProvider), UserRole.passenger);

      container.read(selectedRoleProvider.notifier).select(UserRole.driver);
      expect(container.read(selectedRoleProvider), UserRole.driver);

      container.read(selectedRoleProvider.notifier).clear();
      expect(container.read(selectedRoleProvider), isNull);
    });
  });
}
