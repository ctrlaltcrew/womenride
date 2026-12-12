import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:women_ride/app/app.dart';
import 'package:women_ride/app/di/app_providers.dart';

import '../../support/fake_auth_repository.dart';

void main() {
  testWidgets('registers a passenger and keeps document collection disabled', (
    tester,
  ) async {
    final repository = FakeAuthRepository();
    addTearDown(repository.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repository)],
        child: const WomenRideApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continue as Passenger'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New to Women Ride? Create an account'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'Ayesha Example');
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'ayesha@example.test',
    );
    await tester.enterText(find.byType(TextFormField).at(2), 'local-password');
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await tester.pumpAndSettle();

    expect(repository.registeredFullName, 'Ayesha Example');
    expect(repository.registeredEmail, 'ayesha@example.test');
    expect(find.text('Passenger Workspace'), findsOneWidget);
    expect(find.text('Ayesha Example'), findsOneWidget);
    expect(find.text('Passenger verification: Not started'), findsOneWidget);
    expect(
      find.text(
        'Passenger document collection is currently disabled. You can use your account, but cannot submit verification documents.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(repository.signOutCount, 1);
    expect(find.text('Women Ride'), findsOneWidget);
    expect(find.text('Passenger Workspace'), findsNothing);
  });

  testWidgets('shows email confirmation when signup has no active session', (
    tester,
  ) async {
    final repository = FakeAuthRepository(confirmEmail: true);
    addTearDown(repository.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repository)],
        child: const WomenRideApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Continue as Driver'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue as Driver'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.text('New to Women Ride? Create an account'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('New to Women Ride? Create an account'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'Driver Example');
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'driver@example.test',
    );
    await tester.enterText(find.byType(TextFormField).at(2), 'local-password');
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await tester.pumpAndSettle();

    expect(find.text('Check your email'), findsOneWidget);
    expect(
      find.text('Check your email to confirm the new account, then sign in.'),
      findsOneWidget,
    );
    expect(find.text('Driver Workspace'), findsNothing);
  });

  testWidgets('signs in and opens the selected workspace', (tester) async {
    final repository = FakeAuthRepository();
    addTearDown(repository.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repository)],
        child: const WomenRideApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Continue as Passenger'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue as Passenger'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'ayesha@example.test',
    );
    await tester.enterText(find.byType(TextFormField).at(1), 'password');
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    expect(repository.signInCount, 1);
    expect(repository.signedInEmail, 'ayesha@example.test');
    expect(find.text('Passenger Workspace'), findsOneWidget);
  });

  testWidgets('validates required fields before making an auth request', (
    tester,
  ) async {
    final repository = FakeAuthRepository();
    addTearDown(repository.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repository)],
        child: const WomenRideApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Continue as Passenger'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue as Passenger'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    expect(find.text('This field is required.'), findsOneWidget);
    expect(find.text('Enter your password.'), findsOneWidget);
    expect(repository.registeredEmail, isNull);
    expect(find.text('Passenger Workspace'), findsNothing);
  });
}
