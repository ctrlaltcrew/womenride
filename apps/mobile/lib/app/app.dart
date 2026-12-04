import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/l10n/app_strings.dart';
import 'router/app_router.dart';
import 'theme/app_theme.dart';

/// Root Flutter widget wiring theme, localization delegates, and GoRouter.
class WomenRideApp extends ConsumerWidget {
  const WomenRideApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: 'Women Ride',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      routerConfig: router,
    );
  }
}
