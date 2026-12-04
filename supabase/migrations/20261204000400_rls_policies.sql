-- Milestone 1: Default-deny Row Level Security policies for all 19 public tables.

-- Revoke all default table/sequence privileges first (default-deny).
revoke all on all tables in schema public from anon, authenticated, public;
revoke all on all sequences in schema public from anon, authenticated, public;
revoke execute on function public.set_updated_at() from public, anon, authenticated;

-- Prevent future migrations in public from silently granting table/sequence access to anon/authenticated.
alter default privileges in schema public revoke all on tables from anon, authenticated, public;
alter default privileges in schema public revoke all on sequences from anon, authenticated, public;

-- Grant explicit least-privilege SQL access to authenticated (enforced row-by-row via RLS).
grant select, insert, update on public.profiles to authenticated;
grant select on public.service_zones to authenticated;
grant select on public.platform_settings to authenticated;
grant select, insert on public.identity_verifications to authenticated;
grant select, insert on public.driver_documents to authenticated;
grant select, insert, update on public.vehicles to authenticated;
grant select, insert, update on public.driver_availability to authenticated;
grant select, insert, update on public.driver_locations to authenticated;
grant select, insert on public.rides to authenticated;
grant select, insert, update on public.ride_offers to authenticated;
grant select on public.ride_events to authenticated;
grant select on public.payments to authenticated;
grant select, insert, update, delete on public.emergency_contacts to authenticated;
grant select, insert, update on public.safety_reports to authenticated;
grant select, insert on public.reviews to authenticated;
grant select on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;
grant select, insert, update, delete on public.device_tokens to authenticated;
grant select, insert, update on public.support_tickets to authenticated;
grant select, insert on public.admin_audit_logs to authenticated;

-- Admin / staff write privileges where RLS allows authorized staff roles.
grant insert, update, delete on public.service_zones to authenticated;
grant insert, update, delete on public.platform_settings to authenticated;
grant update on public.identity_verifications to authenticated;
grant update on public.driver_documents to authenticated;
grant update on public.rides to authenticated;
grant insert on public.ride_events to authenticated;
grant insert, update on public.payments to authenticated;
grant insert on public.notifications to authenticated;

-- Enable RLS on every exposed table.
alter table public.profiles enable row level security;
alter table public.service_zones enable row level security;
alter table public.platform_settings enable row level security;
alter table public.identity_verifications enable row level security;
alter table public.driver_documents enable row level security;
alter table public.vehicles enable row level security;
alter table public.driver_availability enable row level security;
alter table public.driver_locations enable row level security;
alter table public.rides enable row level security;
alter table public.ride_offers enable row level security;
alter table public.ride_events enable row level security;
alter table public.payments enable row level security;
alter table public.emergency_contacts enable row level security;
alter table public.safety_reports enable row level security;
alter table public.reviews enable row level security;
alter table public.notifications enable row level security;
alter table public.device_tokens enable row level security;
alter table public.support_tickets enable row level security;
alter table public.admin_audit_logs enable row level security;

-- 1. profiles
create policy "profiles_select_own_or_staff"
on public.profiles for select to authenticated
using (id = auth.uid() or app_security.is_support_staff());

create policy "profiles_insert_own"
on public.profiles for insert to authenticated
with check (
  id = auth.uid()
  and passenger_verification_status = 'unverified'
  and driver_verification_status = 'unverified'
  and is_suspended = false
);

create policy "profiles_update_own_or_admin"
on public.profiles for update to authenticated
using (id = auth.uid() or app_security.is_admin())
with check (id = auth.uid() or app_security.is_admin());

-- 2. service_zones
create policy "service_zones_select_active_or_admin"
on public.service_zones for select to authenticated
using (is_active = true or app_security.is_admin());

create policy "service_zones_admin_write"
on public.service_zones for all to authenticated
using (app_security.is_admin())
with check (app_security.is_admin());

-- 3. platform_settings
create policy "platform_settings_select_public_or_admin"
on public.platform_settings for select to authenticated
using (is_public = true or app_security.is_admin());

create policy "platform_settings_admin_write"
on public.platform_settings for all to authenticated
using (app_security.is_admin())
with check (app_security.is_admin());

-- 4. identity_verifications
create policy "identity_verifications_select_own_or_admin"
on public.identity_verifications for select to authenticated
using (user_id = auth.uid() or app_security.is_admin());

create policy "identity_verifications_insert_own"
on public.identity_verifications for insert to authenticated
with check (
  user_id = auth.uid()
  and status = 'pending'
  and reviewed_by is null
  and reviewed_at is null
);

create policy "identity_verifications_admin_update"
on public.identity_verifications for update to authenticated
using (app_security.is_admin())
with check (app_security.is_admin());

-- 5. driver_documents
create policy "driver_documents_select_own_or_admin"
on public.driver_documents for select to authenticated
using (driver_id = auth.uid() or app_security.is_admin());

create policy "driver_documents_insert_own"
on public.driver_documents for insert to authenticated
with check (
  driver_id = auth.uid()
  and status = 'pending'
  and reviewed_by is null
  and reviewed_at is null
  and split_part(storage_path, '/', 1) = auth.uid()::text
  and (
    verification_id is null
    or exists (
      select 1
      from public.identity_verifications iv
      where iv.id = driver_documents.verification_id
        and iv.user_id = auth.uid()
    )
  )
);

create policy "driver_documents_admin_update"
on public.driver_documents for update to authenticated
using (app_security.is_admin())
with check (app_security.is_admin());

-- 6. vehicles
create policy "vehicles_select_own_assigned_passenger_or_staff"
on public.vehicles for select to authenticated
using (
  driver_id = auth.uid()
  or app_security.is_support_staff()
  or exists (
    select 1
    from public.rides r
    where r.vehicle_id = vehicles.id
      and r.passenger_id = auth.uid()
      and r.status in (
        'DRIVER_SELECTED',
        'DRIVER_EN_ROUTE',
        'DRIVER_ARRIVED',
        'RIDE_STARTED',
        'RIDE_COMPLETED',
        'PAYMENT_SETTLED'
      )
  )
);

create policy "vehicles_insert_own"
on public.vehicles for insert to authenticated
with check (
  driver_id = auth.uid()
  and approval_status = 'pending'
  and is_active = false
  and reviewed_by is null
  and reviewed_at is null
);

create policy "vehicles_update_own_or_admin"
on public.vehicles for update to authenticated
using (driver_id = auth.uid() or app_security.is_admin())
with check (driver_id = auth.uid() or app_security.is_admin());

-- 7. driver_availability
create policy "driver_availability_select_own_or_staff"
on public.driver_availability for select to authenticated
using (driver_id = auth.uid() or app_security.is_support_staff());

create policy "driver_availability_insert_own"
on public.driver_availability for insert to authenticated
with check (driver_id = auth.uid());

create policy "driver_availability_update_own_or_admin"
on public.driver_availability for update to authenticated
using (driver_id = auth.uid() or app_security.is_admin())
with check (driver_id = auth.uid() or app_security.is_admin());

-- 8. driver_locations (never publicly readable; restricted to self, active ride passenger, safety staff)
create policy "driver_locations_select_scoped"
on public.driver_locations for select to authenticated
using (
  driver_id = auth.uid()
  or app_security.is_safety_staff()
  or app_security.is_active_ride_passenger_for_driver(driver_id, auth.uid())
);

create policy "driver_locations_insert_own_verified"
on public.driver_locations for insert to authenticated
with check (
  driver_id = auth.uid()
  and app_security.is_verified_driver(auth.uid())
);

create policy "driver_locations_update_own_verified"
on public.driver_locations for update to authenticated
using (
  driver_id = auth.uid()
  and app_security.is_verified_driver(auth.uid())
)
with check (
  driver_id = auth.uid()
  and app_security.is_verified_driver(auth.uid())
);

-- 9. rides
create policy "rides_select_participant_or_staff"
on public.rides for select to authenticated
using (
  passenger_id = auth.uid()
  or assigned_driver_id = auth.uid()
  or app_security.is_support_staff()
);

create policy "rides_insert_passenger"
on public.rides for insert to authenticated
with check (
  passenger_id = auth.uid()
  and status = 'REQUESTED'
  and assigned_driver_id is null
  and vehicle_id is null
  and final_fare_paisa is null
);

create policy "rides_update_admin_only"
on public.rides for update to authenticated
using (app_security.is_admin())
with check (app_security.is_admin());

-- 10. ride_offers
create policy "ride_offers_select_driver_passenger_or_staff"
on public.ride_offers for select to authenticated
using (
  driver_id = auth.uid()
  or app_security.is_support_staff()
  or exists (
    select 1
    from public.rides r
    where r.id = ride_offers.ride_id
      and r.passenger_id = auth.uid()
  )
);

create policy "ride_offers_insert_verified_driver"
on public.ride_offers for insert to authenticated
with check (
  driver_id = auth.uid()
  and status = 'pending'
  and app_security.is_verified_driver(auth.uid())
);

create policy "ride_offers_update_own_or_admin"
on public.ride_offers for update to authenticated
using (driver_id = auth.uid() or app_security.is_admin())
with check (driver_id = auth.uid() or app_security.is_admin());

-- 11. ride_events
create policy "ride_events_select_participant_or_staff"
on public.ride_events for select to authenticated
using (
  app_security.is_support_staff()
  or exists (
    select 1
    from public.rides r
    where r.id = ride_events.ride_id
      and (r.passenger_id = auth.uid() or r.assigned_driver_id = auth.uid())
  )
);

create policy "ride_events_insert_admin_only"
on public.ride_events for insert to authenticated
with check (app_security.is_admin());

-- 12. payments
create policy "payments_select_participant_or_staff"
on public.payments for select to authenticated
using (
  passenger_id = auth.uid()
  or driver_id = auth.uid()
  or app_security.is_support_staff()
);

create policy "payments_admin_write_only"
on public.payments for all to authenticated
using (app_security.is_admin())
with check (app_security.is_admin());

-- 13. emergency_contacts
create policy "emergency_contacts_owner_all"
on public.emergency_contacts for all to authenticated
using (user_id = auth.uid())
with check (user_id = auth.uid());

-- 14. safety_reports
create policy "safety_reports_select_reporter_or_safety_staff"
on public.safety_reports for select to authenticated
using (reporter_id = auth.uid() or app_security.is_safety_staff());

create policy "safety_reports_insert_reporter"
on public.safety_reports for insert to authenticated
with check (
  reporter_id = auth.uid()
  and status = 'open'
  and delivery_status = 'recorded'
  and escalation_owner_id is null
  and acknowledged_at is null
  and resolved_at is null
  and (
    ride_id is null
    or exists (
      select 1
      from public.rides r
      where r.id = safety_reports.ride_id
        and (r.passenger_id = auth.uid() or r.assigned_driver_id = auth.uid())
    )
  )
);

create policy "safety_reports_update_safety_staff"
on public.safety_reports for update to authenticated
using (app_security.is_safety_staff())
with check (app_security.is_safety_staff());

-- 15. reviews
create policy "reviews_select_participants_or_staff"
on public.reviews for select to authenticated
using (
  reviewer_id = auth.uid()
  or reviewee_id = auth.uid()
  or app_security.is_support_staff()
);

create policy "reviews_insert_completed_ride_participant"
on public.reviews for insert to authenticated
with check (
  reviewer_id = auth.uid()
  and exists (
    select 1
    from public.rides r
    where r.id = reviews.ride_id
      and r.status in ('RIDE_COMPLETED', 'PAYMENT_SETTLED')
      and (
        (r.passenger_id = auth.uid() and r.assigned_driver_id = reviews.reviewee_id)
        or (r.assigned_driver_id = auth.uid() and r.passenger_id = reviews.reviewee_id)
      )
  )
);

-- 16. notifications
create policy "notifications_select_own"
on public.notifications for select to authenticated
using (user_id = auth.uid());

create policy "notifications_update_own_read"
on public.notifications for update to authenticated
using (user_id = auth.uid())
with check (user_id = auth.uid());

create policy "notifications_admin_insert"
on public.notifications for insert to authenticated
with check (app_security.is_admin());

-- 17. device_tokens
create policy "device_tokens_owner_all"
on public.device_tokens for all to authenticated
using (user_id = auth.uid())
with check (user_id = auth.uid());

-- 18. support_tickets
create policy "support_tickets_select_own_or_support"
on public.support_tickets for select to authenticated
using (user_id = auth.uid() or app_security.is_support_staff());

create policy "support_tickets_insert_own"
on public.support_tickets for insert to authenticated
with check (
  user_id = auth.uid()
  and status = 'open'
  and assigned_to is null
  and resolved_at is null
  and (
    ride_id is null
    or exists (
      select 1
      from public.rides r
      where r.id = support_tickets.ride_id
        and (r.passenger_id = auth.uid() or r.assigned_driver_id = auth.uid())
    )
  )
);

create policy "support_tickets_update_support"
on public.support_tickets for update to authenticated
using (app_security.is_support_staff())
with check (app_security.is_support_staff());

-- 19. admin_audit_logs (append-only; visible and writable only to admins/service_role)
create policy "admin_audit_logs_select_admin_only"
on public.admin_audit_logs for select to authenticated
using (app_security.is_admin());

create policy "admin_audit_logs_insert_admin_only"
on public.admin_audit_logs for insert to authenticated
with check (app_security.is_admin() and actor_id = auth.uid());
