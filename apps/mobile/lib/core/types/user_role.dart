/// Client-side role workspace selection for navigation and UI separation.
///
/// Authorization and eligibility are always enforced server-side.
enum UserRole {
  passenger('passenger'),
  driver('driver');

  const UserRole(this.key);

  final String key;
}
