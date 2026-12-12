enum VerificationStatus {
  unverified,
  pending,
  underReview('under_review'),
  approved,
  rejected,
  suspended;

  const VerificationStatus([this.databaseValue]);

  final String? databaseValue;

  static VerificationStatus parse(Object? value) {
    if (value is! String) {
      throw const FormatException('Verification status is missing.');
    }

    for (final status in values) {
      if ((status.databaseValue ?? status.name) == value) {
        return status;
      }
    }
    throw FormatException('Unsupported verification status: $value');
  }
}

class AccountProfile {
  const AccountProfile({
    required this.fullName,
    required this.passengerVerificationStatus,
    required this.driverVerificationStatus,
  });

  final String fullName;
  final VerificationStatus passengerVerificationStatus;
  final VerificationStatus driverVerificationStatus;
}

class AuthSession {
  const AuthSession({required this.userId});

  final String userId;
}
