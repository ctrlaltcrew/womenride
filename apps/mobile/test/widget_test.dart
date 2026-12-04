import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:women_ride/app/app.dart';

void main() {
  testWidgets('navigates between role entry, passenger, and driver shells', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const ProviderScope(child: WomenRideApp()));
    await tester.pumpAndSettle();

    expect(find.text('Women Ride'), findsOneWidget);
    expect(find.text('Backend connection not configured'), findsOneWidget);

    final passengerButton = find.text('Open Passenger Shell');
    expect(passengerButton, findsOneWidget);
    await tester.ensureVisible(passengerButton);
    await tester.pumpAndSettle();
    await tester.tap(passengerButton);
    await tester.pumpAndSettle();

    expect(find.text('Passenger Workspace'), findsOneWidget);
    expect(find.text('Navigation shell ready'), findsOneWidget);

    final switchButton = find.text('Switch Role');
    await tester.ensureVisible(switchButton);
    await tester.pumpAndSettle();
    await tester.tap(switchButton);
    await tester.pumpAndSettle();

    expect(find.text('Women Ride'), findsOneWidget);

    final driverButton = find.text('Open Driver Shell');
    expect(driverButton, findsOneWidget);
    await tester.ensureVisible(driverButton);
    await tester.pumpAndSettle();
    await tester.tap(driverButton);
    await tester.pumpAndSettle();

    expect(find.text('Driver Workspace'), findsOneWidget);
    expect(find.text('Verification-gated workspace'), findsOneWidget);
  });
}
