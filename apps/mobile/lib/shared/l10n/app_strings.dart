import 'package:flutter/material.dart';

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
      'Milestone 0 mobile foundation only. Supabase Auth, ride matching, payments, and safety workflows will be added in upcoming milestones.';

  String get passengerCardTitle => 'Passenger workspace';
  String get passengerCardDescription =>
      'Request rides in supported service zones, propose fares, and compare offers from verified women drivers.';
  String get continueAsPassenger => 'Open Passenger Shell';

  String get driverCardTitle => 'Driver workspace';
  String get driverCardDescription =>
      'Complete identity and vehicle verification before accepting or counteroffering ride requests.';
  String get continueAsDriver => 'Open Driver Shell';

  String get roleNotice =>
      'Role selection here controls UI navigation only. Eligibility and permissions are enforced server-side.';

  String get switchRole => 'Switch Role';

  String get passengerShellTitle => 'Passenger Workspace';
  String get passengerShellNoticeTitle => 'Navigation shell ready';
  String get passengerShellNoticeBody =>
      'Authentication, service-zone lookup, fare proposal, and live trip flows are scheduled for Milestones 1–4.';

  String get driverShellTitle => 'Driver Workspace';
  String get driverShellNoticeTitle => 'Verification-gated workspace';
  String get driverShellNoticeBody =>
      'Drivers must pass documented identity and vehicle approval before going online. Onboarding, availability, and offer workflows are scheduled for Milestones 1–4.';
}
