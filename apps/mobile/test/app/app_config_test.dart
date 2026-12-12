import 'package:flutter_test/flutter_test.dart';
import 'package:women_ride/app/config/app_config.dart';

void main() {
  group('AppConfig', () {
    test('defaults to development with unconfigured Supabase', () {
      final config = AppConfig.fromEnvironment();

      expect(config.environment, AppEnvironment.development);
      expect(config.supabaseUrl, isEmpty);
      expect(config.supabaseAnonKey, isEmpty);
      expect(config.defaultLocaleCode, 'en');
      expect(config.isSupabaseConfigured, isFalse);
    });

    test('parses supported environment names and rejects unknown values', () {
      expect(AppEnvironment.parse('staging'), AppEnvironment.staging);
      expect(AppEnvironment.parse('PRODUCTION'), AppEnvironment.production);
      expect(AppEnvironment.parse('development'), AppEnvironment.development);
      expect(() => AppEnvironment.parse('unknown'), throwsFormatException);
      expect(() => AppEnvironment.parse(''), throwsFormatException);
    });

    test(
      'validates Supabase configuration requires an HTTP URL and public key',
      () {
        const missingKey = AppConfig(
          environment: AppEnvironment.development,
          supabaseUrl: 'https://example.supabase.co',
          supabaseAnonKey: '',
          defaultLocaleCode: 'en',
        );
        expect(missingKey.isSupabaseConfigured, isFalse);

        const invalidUrl = AppConfig(
          environment: AppEnvironment.development,
          supabaseUrl: 'not-a-url',
          supabaseAnonKey: 'public-anon-placeholder',
          defaultLocaleCode: 'en',
        );
        expect(invalidUrl.isSupabaseConfigured, isFalse);

        const missingHost = AppConfig(
          environment: AppEnvironment.development,
          supabaseUrl: 'https://',
          supabaseAnonKey: 'public-anon-placeholder',
          defaultLocaleCode: 'en',
        );
        expect(missingHost.isSupabaseConfigured, isFalse);

        const unsupportedScheme = AppConfig(
          environment: AppEnvironment.development,
          supabaseUrl: 'ftp://example.supabase.co',
          supabaseAnonKey: 'public-anon-placeholder',
          defaultLocaleCode: 'en',
        );
        expect(unsupportedScheme.isSupabaseConfigured, isFalse);

        const configured = AppConfig(
          environment: AppEnvironment.staging,
          supabaseUrl: 'https://example.supabase.co',
          supabaseAnonKey: 'public-anon-placeholder',
          defaultLocaleCode: 'en',
        );
        expect(configured.isSupabaseConfigured, isTrue);
      },
    );

    test('requires HTTPS for production Supabase URLs', () {
      const productionHttp = AppConfig(
        environment: AppEnvironment.production,
        supabaseUrl: 'http://example.supabase.co',
        supabaseAnonKey: 'public-anon-placeholder',
        defaultLocaleCode: 'en',
      );
      const productionHttps = AppConfig(
        environment: AppEnvironment.production,
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'public-anon-placeholder',
        defaultLocaleCode: 'en',
      );
      const developmentHttp = AppConfig(
        environment: AppEnvironment.development,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabaseAnonKey: 'public-anon-placeholder',
        defaultLocaleCode: 'en',
      );

      expect(productionHttp.isSupabaseConfigured, isFalse);
      expect(productionHttps.isSupabaseConfigured, isTrue);
      expect(developmentHttp.isSupabaseConfigured, isTrue);
    });
  });
}
