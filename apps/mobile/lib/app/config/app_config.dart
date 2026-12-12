/// Runtime environment tiers supported by the mobile client.
enum AppEnvironment {
  development('development'),
  staging('staging'),
  production('production');

  const AppEnvironment(this.value);

  final String value;

  static AppEnvironment parse(String raw) {
    for (final env in AppEnvironment.values) {
      if (env.value == raw.trim().toLowerCase()) {
        return env;
      }
    }
    return AppEnvironment.development;
  }
}

/// Non-secret client configuration supplied via `--dart-define`.
///
/// Never place service-role keys, payment secrets, or private provider tokens
/// in [AppConfig].
class AppConfig {
  const AppConfig({
    required this.environment,
    required this.supabaseUrl,
    required this.supabaseAnonKey,
    required this.defaultLocaleCode,
  });

  /// Reads build-time configuration without hardcoding environment credentials.
  factory AppConfig.fromEnvironment() {
    const rawEnv = String.fromEnvironment(
      'APP_ENV',
      defaultValue: 'development',
    );
    const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
    const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
    const defaultLocale = String.fromEnvironment(
      'DEFAULT_LOCALE',
      defaultValue: 'en',
    );

    return AppConfig(
      environment: AppEnvironment.parse(rawEnv),
      supabaseUrl: supabaseUrl.trim(),
      supabaseAnonKey: supabaseAnonKey.trim(),
      defaultLocaleCode: defaultLocale.trim().isEmpty
          ? 'en'
          : defaultLocale.trim(),
    );
  }

  final AppEnvironment environment;
  final String supabaseUrl;
  final String supabaseAnonKey;
  final String defaultLocaleCode;

  /// True only when non-placeholder Supabase public client values are provided.
  bool get isSupabaseConfigured {
    final uri = Uri.tryParse(supabaseUrl);
    return supabaseAnonKey.isNotEmpty &&
        uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }
}
