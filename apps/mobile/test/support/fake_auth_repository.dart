import 'dart:async';

import 'package:women_ride/features/auth/data/auth_repository.dart';
import 'package:women_ride/features/auth/domain/account_profile.dart';

class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({AccountProfile? profile, this.confirmEmail = false})
    : _profile =
          profile ??
          const AccountProfile(
            fullName: 'Test Passenger',
            passengerVerificationStatus: VerificationStatus.unverified,
            driverVerificationStatus: VerificationStatus.unverified,
          );

  final AccountProfile _profile;
  final bool confirmEmail;
  final StreamController<AuthSession?> _controller =
      StreamController<AuthSession?>.broadcast();
  AuthSession? _session;
  String? registeredFullName;
  String? registeredEmail;
  String? signedInEmail;
  int signInCount = 0;
  int signOutCount = 0;

  @override
  AuthSession? get currentSession => _session;

  @override
  Stream<AuthSession?> get authStateChanges async* {
    yield _session;
    yield* _controller.stream;
  }

  @override
  Future<AccountProfile> loadCurrentProfile() async => AccountProfile(
    fullName: registeredFullName ?? _profile.fullName,
    passengerVerificationStatus: _profile.passengerVerificationStatus,
    driverVerificationStatus: _profile.driverVerificationStatus,
  );

  @override
  Future<void> signIn({required String email, required String password}) async {
    signInCount++;
    signedInEmail = email;
    _session = const AuthSession(userId: 'test-user');
    _controller.add(_session);
  }

  @override
  Future<bool> signUp({
    required String fullName,
    required String email,
    required String password,
  }) async {
    registeredFullName = fullName;
    registeredEmail = email;
    if (!confirmEmail) {
      _session = const AuthSession(userId: 'test-user');
      _controller.add(_session);
      return true;
    }
    return false;
  }

  @override
  Future<void> signOut() async {
    signOutCount++;
    _session = null;
    _controller.add(null);
  }

  Future<void> dispose() => _controller.close();
}
