import 'package:flutter/material.dart';

import '../../core/types/user_role.dart';
import '../../features/auth/domain/account_profile.dart';

/// Localization-ready string bundle (English baseline, Urdu-ready structure).
///
/// Full ARB/code-gen localization will be wired when multi-language copy is
/// finalized in later milestones.
class AppStrings {
  const AppStrings._(this.locale);

  factory AppStrings.of(BuildContext context) {
    final locale = Localizations.maybeLocaleOf(context) ?? const Locale('en');
    return AppStrings._(locale);
  }

  final Locale locale;

  static const List<Locale> supportedLocales = [Locale('en'), Locale('ur')];

  String get appTitle => 'Women Ride';
  String get serviceRegionLabel => 'Islamabad & Rawalpindi';
  String get foundationSubtitle =>
      'Women-only mobility for cars and motorcycles. Select a workspace shell to preview navigation.';

  String get backendNotConfiguredTitle => 'Backend connection not configured';
  String get backendNotConfiguredBody =>
      'Configure the Supabase URL and public client key to create or sign in to an account.';

  String get passengerCardTitle => 'Passenger workspace';
  String get passengerCardDescription =>
      'Request rides in supported service zones, propose fares, and compare offers from verified women drivers.';
  String get continueAsPassenger => 'Continue as Passenger';

  String get driverCardTitle => 'Driver workspace';
  String get driverCardDescription =>
      'Complete identity and vehicle verification before accepting or counteroffering ride requests.';
  String get continueAsDriver => 'Continue as Driver';

  String get roleNotice =>
      'Role selection here controls UI navigation only. Eligibility and permissions are enforced server-side.';

  String get switchRole => 'Switch Role';

  String get passengerShellTitle => 'Passenger Workspace';
  String get passengerShellNoticeTitle => 'Passenger account';
  String get passengerShellNoticeBody =>
      'Ride requests, fare proposals, and live trip flows are not available yet.';

  String get driverShellTitle => 'Driver Workspace';
  String get driverShellNoticeTitle => 'Verification-gated workspace';
  String get driverShellNoticeBody =>
      'Drivers must pass documented identity and vehicle approval before going online. Driver application and ride-offer workflows are not available yet.';

  String authTitle(UserRole role) => switch (role) {
    UserRole.passenger => 'Continue as passenger',
    UserRole.driver => 'Continue as driver',
  };
  String get signInTitle => 'Sign in';
  String get signUpTitle => 'Create account';
  String get fullNameLabel => 'Full name';
  String get emailLabel => 'Email';
  String get passwordLabel => 'Password';
  String get signInAction => 'Sign in';
  String get signUpAction => 'Create account';
  String get switchToSignUp => 'New to Women Ride? Create an account';
  String get switchToSignIn => 'Already have an account? Sign in';
  String get authRequiredMessage => 'Choose a workspace before continuing.';
  String get authUnavailableMessage =>
      'Account access is unavailable until Supabase is configured.';
  String get authSessionError =>
      'Your session could not be checked. Check your connection and try again.';
  String get authOperationError =>
      'We could not complete that account request. Check your details and try again.';
  String get authInvalidCredentialsMessage =>
      'The email or password is incorrect. Check them and try again.';
  String get authWeakPasswordMessage =>
      'Choose a stronger password and try again.';
  String get authEmailNotConfirmedMessage =>
      'Confirm your email address before signing in.';
  String get authRateLimitMessage =>
      'There have been too many attempts. Wait a little and try again.';
  String get authNetworkErrorMessage =>
      'We could not reach the account service. Check your connection and try again.';
  String get authInProgressMessage =>
      'Your account request is being submitted.';
  String get authErrorTitle => 'Account request failed';
  String get emailConfirmationTitle => 'Check your email';
  String get emailConfirmationMessage =>
      'Check your email to confirm the new account, then sign in.';
  String get invalidEmailMessage => 'Enter a valid email address.';
  String get requiredFieldMessage => 'This field is required.';
  String get invalidNameMessage => 'Enter a name between 2 and 120 characters.';
  String get passwordRequiredMessage => 'Enter your password.';
  String get retryAction => 'Retry';
  String get signOutAction => 'Sign out';
  String get signedOutError =>
      'We could not sign you out. Check your connection and try again.';
  String get profileUnavailableTitle => 'Account details unavailable';
  String get profileUnavailableBody =>
      'Your profile could not be loaded. Retry when your connection is available.';
  String get passengerVerificationTitle => 'Passenger verification';
  String get passengerCollectionDisabledTitle =>
      'Passenger verification unavailable';
  String get passengerCollectionDisabledBody =>
      'Passenger document collection is currently disabled. You can use your account, but cannot submit verification documents.';
  String get driverVerificationTitle => 'Driver verification';
  String get driverVerificationRequiredBody =>
      'Driver verification and vehicle approval are required before accepting rides. Driver onboarding is not available in this app yet.';

  String verificationStatusLabel(VerificationStatus status) => switch (status) {
    VerificationStatus.unverified => 'Not started',
    VerificationStatus.pending => 'In progress',
    VerificationStatus.underReview => 'Under review',
    VerificationStatus.approved => 'Approved',
    VerificationStatus.rejected => 'Needs changes',
    VerificationStatus.suspended => 'Suspended',
  };

  String passengerStatusBody(VerificationStatus status) => switch (status) {
    VerificationStatus.unverified ||
    VerificationStatus.rejected => passengerCollectionDisabledBody,
    VerificationStatus.pending => 'Your application is in progress.',
    VerificationStatus.underReview => 'Your application is under review.',
    VerificationStatus.approved => 'Your passenger account is approved.',
    VerificationStatus.suspended =>
      'Passenger access is suspended. Contact support for assistance.',
  };

  String verificationHeading(UserRole role) => switch (role) {
    UserRole.passenger => passengerVerificationTitle,
    UserRole.driver => driverVerificationTitle,
  };

  String verificationBody(
    UserRole role,
    VerificationStatus status,
  ) => switch (role) {
    UserRole.passenger => passengerStatusBody(status),
    UserRole.driver when status != VerificationStatus.approved =>
      driverVerificationRequiredBody,
    UserRole.driver =>
      'Driver identity and vehicle approval must both be active before accepting rides.',
  };
}
