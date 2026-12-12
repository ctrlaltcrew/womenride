import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:women_ride/app/app.dart';

void main() {
  testWidgets('does not open a workspace before Supabase is configured', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const ProviderScope(child: WomenRideApp()));
    await tester.pumpAndSettle();

    expect(find.text('Women Ride'), findsOneWidget);
    expect(find.text('Backend connection not configured'), findsOneWidget);

    final passengerButton = find.text('Continue as Passenger');
    expect(passengerButton, findsOneWidget);
    await tester.ensureVisible(passengerButton);
    await tester.pumpAndSettle();
    await tester.tap(passengerButton);
    await tester.pumpAndSettle();

    expect(
      find.text('Account access is unavailable until Supabase is configured.'),
      findsOneWidget,
    );
    expect(find.text('Passenger Workspace'), findsNothing);
    expect(find.text('Driver Workspace'), findsNothing);
  });
}
