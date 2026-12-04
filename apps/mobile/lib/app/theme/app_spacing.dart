/// Layout spacing, corner radii, and accessible touch target tokens.
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;

  static const double radiusMd = 12;
  static const double radiusLg = 16;

  /// Minimum interactive target height (WCAG / Material accessibility).
  static const double minTouchTarget = 48;
}
