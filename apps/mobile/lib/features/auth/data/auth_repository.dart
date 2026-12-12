import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/account_profile.dart';

abstract interface class AuthRepository {
  AuthSession? get currentSession;

  Stream<AuthSession?> get authStateChanges;

  Future<void> signIn({required String email, required String password});

  Future<bool> signUp({
    required String fullName,
    required String email,
    required String password,
  });

  Future<void> signOut();

  Future<AccountProfile> loadCurrentProfile();
}

class SupabaseAuthRepository implements AuthRepository {
  const SupabaseAuthRepository(this._client);

  final SupabaseClient _client;

  @override
  AuthSession? get currentSession {
    final user = _client.auth.currentUser;
    return user == null ? null : AuthSession(userId: user.id);
  }

  @override
  Stream<AuthSession?> get authStateChanges =>
      _client.auth.onAuthStateChange.map((state) {
        final user = state.session?.user;
        return user == null ? null : AuthSession(userId: user.id);
      });

  @override
  Future<void> signIn({required String email, required String password}) async {
    await _client.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
  }

  @override
  Future<bool> signUp({
    required String fullName,
    required String email,
    required String password,
  }) async {
    final response = await _client.auth.signUp(
      email: email.trim(),
      password: password,
      data: {'full_name': fullName.trim()},
    );
    return response.session != null;
  }

  @override
  Future<void> signOut() => _client.auth.signOut();

  @override
  Future<AccountProfile> loadCurrentProfile() async {
    final user = _client.auth.currentUser;
    if (user == null) {
      throw const AuthException('Authentication is required.');
    }

    final row = await _client
        .from('profiles')
        .select(
          'full_name, passenger_verification_status, driver_verification_status',
        )
        .eq('id', user.id)
        .single();

    final fullName = row['full_name'];
    if (fullName is! String || fullName.trim().isEmpty) {
      throw const FormatException('Profile name is invalid.');
    }

    return AccountProfile(
      fullName: fullName,
      passengerVerificationStatus: VerificationStatus.parse(
        row['passenger_verification_status'],
      ),
      driverVerificationStatus: VerificationStatus.parse(
        row['driver_verification_status'],
      ),
    );
  }
}
