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
        resolveRoleRedirect(currentLocation: AppRoutes.roleEntry, role: null),
        isNull,
      );
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.passengerHome,
          role: null,
        ),
        AppRoutes.roleEntry,
      );
      expect(
        resolveRoleRedirect(currentLocation: AppRoutes.driverHome, role: null),
        AppRoutes.roleEntry,
      );
    });

    test('enforces passenger role boundary on navigation routes', () {
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.roleEntry,
          role: UserRole.passenger,
        ),
        AppRoutes.passengerHome,
      );
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.driverHome,
          role: UserRole.passenger,
        ),
        AppRoutes.passengerHome,
      );
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.passengerHome,
          role: UserRole.passenger,
        ),
        isNull,
      );
    });

    test('enforces driver role boundary on navigation routes', () {
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.roleEntry,
          role: UserRole.driver,
        ),
        AppRoutes.driverHome,
      );
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.passengerHome,
          role: UserRole.driver,
        ),
        AppRoutes.driverHome,
      );
      expect(
        resolveRoleRedirect(
          currentLocation: AppRoutes.driverHome,
          role: UserRole.driver,
        ),
        isNull,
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
