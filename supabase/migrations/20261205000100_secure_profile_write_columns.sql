-- Phase 2.1: Keep profile writes least-privilege at the column level.
revoke insert, update on public.profiles from authenticated;

grant insert (id, full_name, phone_e164, preferred_locale, active_role)
  on public.profiles to authenticated;

grant update (
  full_name,
  phone_e164,
  preferred_locale,
  active_role,
  passenger_verification_status,
  driver_verification_status,
  is_suspended
)
  on public.profiles to authenticated;
