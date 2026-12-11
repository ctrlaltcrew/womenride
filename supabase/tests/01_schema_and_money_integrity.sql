create extension if not exists pgtap with schema extensions;

begin;
set local search_path = public, extensions;

select plan(20);

-- 1. PostGIS extension is installed.
select ok(
  exists (select 1 from pg_extension where extname = 'postgis'),
  'PostGIS extension is installed'
);

-- 2. All expected tables exist in public schema.
select is(
  (
    select count(*)::integer
    from pg_tables
    where schemaname = 'public'
      and tablename in (
        'profiles',
        'identity_verifications',
        'driver_documents',
        'passenger_documents',
        'vehicles',
        'rides',
        'ride_offers',
        'driver_locations',
        'payments',
        'emergency_contacts',
        'safety_reports',
        'reviews',
        'notifications',
        'ride_events',
        'driver_availability',
        'device_tokens',
        'support_tickets',
        'admin_audit_logs',
        'service_zones',
        'platform_settings'
      )
  ),
  20,
  'All 20 expected tables exist in public schema'
);

-- 3. RLS is enabled on all 20 public tables.
select is(
  (
    select count(*)::integer
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relkind = 'r'
      and c.relrowsecurity = true
  ),
  20,
  'RLS is enabled on all 20 public tables'
);

-- 4. Private identity-documents bucket exists and is non-public.
select is(
  (select public from storage.buckets where id = 'identity-documents'),
  false,
  'identity-documents storage bucket is private (public = false)'
);

-- 5. Money columns use integer minor units (bigint / int8), never float.
select is(
  (
    select data_type
    from information_schema.columns
    where table_schema = 'public' and table_name = 'rides' and column_name = 'proposed_fare_paisa'
  ),
  'bigint',
  'rides.proposed_fare_paisa uses integer bigint minor units'
);

select is(
  (
    select data_type
    from information_schema.columns
    where table_schema = 'public' and table_name = 'payments' and column_name = 'amount_paisa'
  ),
  'bigint',
  'payments.amount_paisa uses integer bigint minor units'
);

-- Seed synthetic test auth users (non-personal UUIDs only).
insert into auth.users (id, email)
values
  ('11111111-1111-1111-1111-111111111111', 'passenger1@test.local'),
  ('44444444-4444-4444-4444-444444444444', 'passenger2@test.local'),
  ('22222222-2222-2222-2222-222222222222', 'driver1@test.local'),
  ('33333333-3333-3333-3333-333333333333', 'driver2@test.local');

-- Verify handle_new_user created safe unverified profiles.
select is(
  (select driver_verification_status::text from public.profiles where id = '22222222-2222-2222-2222-222222222222'),
  'unverified',
  'New profile defaults to unverified driver status'
);

-- Approve drivers as postgres/admin fixture.
update public.profiles
set driver_verification_status = 'approved'
where id in ('22222222-2222-2222-2222-222222222222', '33333333-3333-3333-3333-333333333333');

-- 6. Vehicle constraints: motorcycle seat capacity must be 1; unapproved cannot be active.
select throws_ok(
  $$
    insert into public.vehicles (driver_id, vehicle_type, make, model, color, model_year, plate_number, seat_capacity)
    values ('22222222-2222-2222-2222-222222222222', 'motorcycle', 'Honda', 'CD70', 'Black', 2024, 'ISB-MOTO-1', 2)
  $$,
  '23514',
  null,
  'Motorcycle with seat_capacity > 1 is rejected'
);

select throws_ok(
  $$
    insert into public.vehicles (driver_id, vehicle_type, make, model, color, model_year, plate_number, seat_capacity, approval_status, is_active)
    values ('22222222-2222-2222-2222-222222222222', 'car', 'Suzuki', 'Alto', 'White', 2023, 'ISB-CAR-1', 3, 'pending', true)
  $$,
  '23514',
  null,
  'Pending vehicle cannot be marked active'
);

insert into public.vehicles (id, driver_id, vehicle_type, make, model, color, model_year, plate_number, seat_capacity, approval_status, is_active)
values
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', '22222222-2222-2222-2222-222222222222', 'car', 'Suzuki', 'Alto', 'White', 2023, 'ISB-CAR-100', 3, 'approved', true),
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa2', '33333333-3333-3333-3333-333333333333', 'car', 'Toyota', 'Vitz', 'Silver', 2022, 'RWP-CAR-200', 3, 'approved', true);

-- 7. Geospatial: Islamabad & Rawalpindi points resolve to active service zones; Lahore returns NULL.
select is(
  (select code from public.service_zones where id = public.is_point_in_active_service_zone(73.0479, 33.6844)),
  'isb-core',
  'Islamabad Blue Area point maps to isb-core service zone'
);

select is(
  (select code from public.service_zones where id = public.is_point_in_active_service_zone(73.0650, 33.6000)),
  'rwp-core',
  'Rawalpindi point maps to rwp-core service zone'
);

select is(
  public.is_point_in_active_service_zone(74.3587, 31.5204),
  null::uuid,
  'Outside-market point (Lahore) returns NULL service zone'
);

-- 8. Geospatial nearby-driver query returns nearby verified online driver and excludes distant/offline drivers.
insert into public.driver_availability (driver_id, active_vehicle_id, service_zone_id, is_online)
values (
  '22222222-2222-2222-2222-222222222222',
  'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1',
  (select id from public.service_zones where code = 'isb-core'),
  true
);

insert into public.driver_locations (driver_id, location, recorded_at)
values
  (
    '22222222-2222-2222-2222-222222222222',
    extensions.ST_SetSRID(extensions.ST_MakePoint(73.0500, 33.6860), 4326)::extensions.geography,
    now()
  ),
  (
    '33333333-3333-3333-3333-333333333333',
    extensions.ST_SetSRID(extensions.ST_MakePoint(73.0510, 33.6870), 4326)::extensions.geography,
    now()
  );

select is(
  (
    select count(*)::integer
    from app_security.find_nearby_available_drivers(
      extensions.ST_SetSRID(extensions.ST_MakePoint(73.0479, 33.6844), 4326)::extensions.geography,
      'car'::public.vehicle_type,
      (select id from public.service_zones where code = 'isb-core'),
      5000
    )
  ),
  1,
  'Nearby driver query returns only online verified drivers with matching vehicle in zone'
);

-- 9. Money check constraint rejects zero or negative fare.
select throws_ok(
  $$
    insert into public.rides (
      passenger_id, service_zone_id, requested_vehicle_type,
      pickup_location, pickup_address, dropoff_location, dropoff_address,
      proposed_fare_paisa, idempotency_key
    )
    values (
      '11111111-1111-1111-1111-111111111111',
      (select id from public.service_zones where code = 'isb-core'),
      'car',
      extensions.ST_SetSRID(extensions.ST_MakePoint(73.0479, 33.6844), 4326)::extensions.geography,
      'F-7 Markaz, Islamabad',
      extensions.ST_SetSRID(extensions.ST_MakePoint(73.0650, 33.6950), 4326)::extensions.geography,
      'Blue Area, Islamabad',
      0,
      'idem-zero-fare-1'
    )
  $$,
  '23514',
  null,
  'Zero proposed fare in paisa is rejected'
);

-- 10. Ride assignment invariants: no concurrent active rides for same driver, no two accepted offers per ride.
insert into public.rides (
  id, passenger_id, assigned_driver_id, vehicle_id, service_zone_id, requested_vehicle_type,
  pickup_location, pickup_address, dropoff_location, dropoff_address,
  proposed_fare_paisa, final_fare_paisa, status, idempotency_key
)
values (
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb1',
  '11111111-1111-1111-1111-111111111111',
  '22222222-2222-2222-2222-222222222222',
  'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1',
  (select id from public.service_zones where code = 'isb-core'),
  'car',
  extensions.ST_SetSRID(extensions.ST_MakePoint(73.0479, 33.6844), 4326)::extensions.geography,
  'F-7 Markaz, Islamabad',
  extensions.ST_SetSRID(extensions.ST_MakePoint(73.0650, 33.6950), 4326)::extensions.geography,
  'Blue Area, Islamabad',
  40000,
  45000,
  'DRIVER_SELECTED',
  'idem-active-ride-1'
);

select throws_ok(
  $$
    insert into public.rides (
      passenger_id, assigned_driver_id, vehicle_id, service_zone_id, requested_vehicle_type,
      pickup_location, pickup_address, dropoff_location, dropoff_address,
      proposed_fare_paisa, final_fare_paisa, status, idempotency_key
    )
    values (
      '44444444-4444-4444-4444-444444444444',
      '22222222-2222-2222-2222-222222222222',
      'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1',
      (select id from public.service_zones where code = 'isb-core'),
      'car',
      extensions.ST_SetSRID(extensions.ST_MakePoint(73.0479, 33.6844), 4326)::extensions.geography,
      'G-9 Markaz, Islamabad',
      extensions.ST_SetSRID(extensions.ST_MakePoint(73.0650, 33.6950), 4326)::extensions.geography,
      'F-10 Markaz, Islamabad',
      35000,
      38000,
      'RIDE_STARTED',
      'idem-active-ride-2'
    )
  $$,
  '23505',
  null,
  'Driver cannot hold two concurrent active rides'
);

insert into public.ride_offers (ride_id, driver_id, vehicle_id, offer_type, offered_fare_paisa, status, expires_at)
values (
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb1',
  '22222222-2222-2222-2222-222222222222',
  'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1',
  'counteroffer',
  45000,
  'accepted',
  now() + interval '90 seconds'
);

select throws_ok(
  $$
    insert into public.ride_offers (ride_id, driver_id, vehicle_id, offer_type, offered_fare_paisa, status, expires_at)
    values (
      'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb1',
      '33333333-3333-3333-3333-333333333333',
      'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa2',
      'accept',
      40000,
      'accepted',
      now() + interval '90 seconds'
    )
  $$,
  '23505',
  null,
  'Only one accepted offer is permitted per ride'
);

-- 11. Payments uniqueness & currency integrity.
insert into public.payments (ride_id, passenger_id, driver_id, payment_method, amount_paisa, status, idempotency_key)
values (
  'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb1',
  '11111111-1111-1111-1111-111111111111',
  '22222222-2222-2222-2222-222222222222',
  'digital',
  45000,
  'pending',
  'pay-idem-001'
);

select throws_ok(
  $$
    insert into public.payments (ride_id, passenger_id, driver_id, payment_method, amount_paisa, status, idempotency_key)
    values (
      'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb1',
      '11111111-1111-1111-1111-111111111111',
      '22222222-2222-2222-2222-222222222222',
      'digital',
      45000,
      'settled',
      'pay-idem-001'
    )
  $$,
  '23505',
  null,
  'Duplicate payment or replayed idempotency_key is rejected'
);

-- 12. Append-only audit trails (ride_events and admin_audit_logs).
insert into public.ride_events (id, ride_id, actor_id, event_type, from_status, to_status)
values ('cccccccc-cccc-cccc-cccc-ccccccccccc1', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb1', '11111111-1111-1111-1111-111111111111', 'ride_created', null, 'REQUESTED');

select throws_ok(
  $$
    update public.ride_events set event_type = 'tampered' where id = 'cccccccc-cccc-cccc-cccc-ccccccccccc1'
  $$,
  '42501',
  null,
  'ride_events rejects UPDATE (append-only)'
);

select throws_ok(
  $$
    delete from public.ride_events where id = 'cccccccc-cccc-cccc-cccc-ccccccccccc1'
  $$,
  '42501',
  null,
  'ride_events rejects DELETE (append-only)'
);

insert into public.admin_audit_logs (id, actor_id, actor_role, action, target_table, target_id)
values ('dddddddd-dddd-dddd-dddd-ddddddddddd1', '11111111-1111-1111-1111-111111111111', 'admin', 'approve_driver', 'profiles', '22222222-2222-2222-2222-222222222222');

select throws_ok(
  $$
    delete from public.admin_audit_logs where id = 'dddddddd-dddd-dddd-dddd-ddddddddddd1'
  $$,
  '42501',
  null,
  'admin_audit_logs rejects DELETE (append-only)'
);

select * from finish();
rollback;
