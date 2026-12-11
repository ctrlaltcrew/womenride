create extension if not exists pgtap with schema extensions;

begin;
set local search_path = public, extensions;

select plan(50);

-- Helper to impersonate a Supabase JWT caller inside this transaction.
create or replace function pg_temp.act_as(
  p_role text,
  p_user_id uuid,
  p_app_metadata jsonb default '{}'::jsonb,
  p_user_metadata jsonb default '{}'::jsonb
)
returns void
language plpgsql
as $$
begin
  if p_role = 'anon' then
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    execute 'set local role anon';
  else
    if p_role not in ('authenticated', 'service_role') then
      raise exception 'Unsupported test role: %', p_role;
    end if;

    perform set_config(
      'request.jwt.claims',
      jsonb_build_object(
        'sub', p_user_id::text,
        'role', p_role,
        'app_metadata', p_app_metadata,
        'user_metadata', p_user_metadata
      )::text,
      true
    );
    execute format('set local role %I', p_role);
  end if;
end;
$$;

-- Seed synthetic test users & fixtures as postgres.
insert into auth.users (id, email)
values
  ('10000000-0000-0000-0000-000000000001', 'passenger_a@test.local'),
  ('10000000-0000-0000-0000-000000000002', 'passenger_b@test.local'),
  ('10000000-0000-0000-0000-000000000003', 'passenger_c@test.local'),
  ('10000000-0000-0000-0000-000000000004', 'passenger_d@test.local'),
  ('20000000-0000-0000-0000-000000000001', 'driver_verified@test.local'),
  ('20000000-0000-0000-0000-000000000002', 'driver_unverified@test.local'),
  ('20000000-0000-0000-0000-000000000003', 'driver_suspended@test.local'),
  ('30000000-0000-0000-0000-000000000001', 'safety_staff@test.local'),
  ('40000000-0000-0000-0000-000000000001', 'admin_staff@test.local');

-- Suspend Passenger B and Driver 3; keep Driver 2 unapproved.
update public.profiles
set is_suspended = true
where id = '10000000-0000-0000-0000-000000000002';

update public.profiles
set driver_verification_status = 'approved',
    is_suspended = true
where id = '20000000-0000-0000-0000-000000000003';

-- Approve Driver 1 + car vehicle; keep Driver 2 unapproved.
update public.profiles
set driver_verification_status = 'approved'
where id = '20000000-0000-0000-0000-000000000001';

insert into public.identity_verifications (id, user_id, target_role, status, method, eligibility_policy_version)
values (
  '45000000-0000-0000-0000-000000000001',
  '20000000-0000-0000-0000-000000000001',
  'driver',
  'approved',
  'manual_review',
  'v1'
);

insert into public.identity_verifications (id, user_id, target_role, status, method, eligibility_policy_version)
values (
  '45000000-0000-0000-0000-000000000002',
  '20000000-0000-0000-0000-000000000003',
  'driver',
  'approved',
  'manual_review',
  'v1'
);

insert into public.vehicles (id, driver_id, vehicle_type, make, model, color, model_year, plate_number, seat_capacity, approval_status, is_active)
values (
  '50000000-0000-0000-0000-000000000001',
  '20000000-0000-0000-0000-000000000001',
  'car',
  'Suzuki',
  'Cultus',
  'Grey',
  2023,
  'ISB-TEST-101',
  3,
  'approved',
  true
);

insert into public.vehicles (id, driver_id, vehicle_type, make, model, color, model_year, plate_number, seat_capacity, approval_status, is_active)
values (
  '50000000-0000-0000-0000-000000000002',
  '20000000-0000-0000-0000-000000000003',
  'car',
  'Toyota',
  'Vitz',
  'Blue',
  2022,
  'ISB-TEST-202',
  3,
  'approved',
  true
);

insert into public.driver_locations (driver_id, location, recorded_at)
values (
  '20000000-0000-0000-0000-000000000001',
  extensions.ST_SetSRID(extensions.ST_MakePoint(73.0485, 33.6850), 4326)::extensions.geography,
  now()
);

insert into public.driver_documents (id, driver_id, document_type, storage_path, mime_type, byte_size)
values (
  '60000000-0000-0000-0000-000000000001',
  '20000000-0000-0000-0000-000000000001',
  'cnic_front',
  '20000000-0000-0000-0000-000000000001/cnic-front.jpg',
  'image/jpeg',
  102400
);

insert into storage.objects (bucket_id, name, owner)
values (
  'identity-documents',
  '20000000-0000-0000-0000-000000000001/cnic-front.jpg',
  '20000000-0000-0000-0000-000000000001'
);

insert into public.emergency_contacts (id, user_id, contact_name, phone_e164)
values (
  '70000000-0000-0000-0000-000000000001',
  '10000000-0000-0000-0000-000000000001',
  'Trusted Contact A',
  '+923001234567'
);

insert into public.notifications (id, user_id, notification_type, title, body)
values (
  '71000000-0000-0000-0000-000000000001',
  '10000000-0000-0000-0000-000000000001',
  'system',
  'Original Title',
  'Original Body'
);

-- Active ride between passenger_a and driver_verified; passenger_b is unrelated.
insert into public.rides (
  id, passenger_id, assigned_driver_id, vehicle_id, service_zone_id, requested_vehicle_type,
  pickup_location, pickup_address, dropoff_location, dropoff_address,
  proposed_fare_paisa, final_fare_paisa, status, idempotency_key
)
values (
  '80000000-0000-0000-0000-000000000001',
  '10000000-0000-0000-0000-000000000001',
  '20000000-0000-0000-0000-000000000001',
  '50000000-0000-0000-0000-000000000001',
  (select id from public.service_zones where code = 'isb-core'),
  'car',
  extensions.ST_SetSRID(extensions.ST_MakePoint(73.0479, 33.6844), 4326)::extensions.geography,
  'F-7 Markaz, Islamabad',
  extensions.ST_SetSRID(extensions.ST_MakePoint(73.0650, 33.6950), 4326)::extensions.geography,
  'Blue Area, Islamabad',
  40000,
  40000,
  'DRIVER_EN_ROUTE',
  'idem-rls-ride-1'
);

-- Open ride used to test offer validation and cross-driver isolation.
insert into public.rides (
  id, passenger_id, service_zone_id, requested_vehicle_type,
  pickup_location, pickup_address, dropoff_location, dropoff_address,
  proposed_fare_paisa, status, idempotency_key
)
values (
  '80000000-0000-0000-0000-000000000002',
  '10000000-0000-0000-0000-000000000003',
  (select id from public.service_zones where code = 'isb-core'),
  'car',
  extensions.ST_SetSRID(extensions.ST_MakePoint(73.0479, 33.6844), 4326)::extensions.geography,
  'F-7 Markaz, Islamabad',
  extensions.ST_SetSRID(extensions.ST_MakePoint(73.0650, 33.6950), 4326)::extensions.geography,
  'Blue Area, Islamabad',
  40000,
  'SEARCHING_DRIVERS',
  'idem-rls-offer-ride-1'
);

insert into public.ride_offers (
  id, ride_id, driver_id, vehicle_id, offer_type, offered_fare_paisa, status, expires_at
)
values (
  '82000000-0000-0000-0000-000000000001',
  '80000000-0000-0000-0000-000000000002',
  '20000000-0000-0000-0000-000000000003',
  '50000000-0000-0000-0000-000000000002',
  'counteroffer',
  45000,
  'pending',
  now() + interval '90 seconds'
);

select is(
  has_function_privilege('authenticated', 'app_security.is_service_or_postgres()', 'EXECUTE'),
  false,
  'Authenticated clients cannot execute the internal service-context helper'
);

-- 1. Anonymous user is denied on profiles and driver_locations.
select pg_temp.act_as('anon', null);
select throws_ok('select count(*) from public.profiles', '42501', null, 'anon cannot query profiles');
select throws_ok('select count(*) from public.driver_locations', '42501', null, 'anon cannot query driver_locations');
reset role;

-- 2. Passenger A can see own profile and active assigned driver location, but NOT Passenger B or driver docs.
select pg_temp.act_as('authenticated', '10000000-0000-0000-0000-000000000001');
select is((select count(*)::integer from public.profiles), 1, 'Passenger A sees only own profile');
select is((select count(*)::integer from public.driver_locations), 1, 'Passenger A on active ride sees assigned driver location');
select is((select count(*)::integer from public.driver_documents), 0, 'Passenger A cannot read driver documents');
select is((select count(*)::integer from storage.objects where bucket_id = 'identity-documents'), 0, 'Passenger A cannot read private identity storage objects');
select is((select count(*)::integer from public.admin_audit_logs), 0, 'Passenger A cannot read admin_audit_logs');
reset role;

-- 3. Passenger B (unrelated) cannot see Passenger A's profile, ride, emergency contacts, or driver location.
select pg_temp.act_as('authenticated', '10000000-0000-0000-0000-000000000002');
select is((select count(*)::integer from public.profiles where id = '10000000-0000-0000-0000-000000000001'), 0, 'Passenger B cannot read Passenger A profile');
select is((select count(*)::integer from public.rides), 0, 'Passenger B cannot read Passenger A ride');
select is((select count(*)::integer from public.emergency_contacts), 0, 'Passenger B cannot read Passenger A emergency contacts');
select is((select count(*)::integer from public.driver_locations), 0, 'Unrelated Passenger B cannot read driver_locations');
select throws_ok(
  $$
    insert into public.rides (
      passenger_id, service_zone_id, requested_vehicle_type,
      pickup_location, pickup_address, dropoff_location, dropoff_address,
      proposed_fare_paisa, idempotency_key
    )
    values (
      '10000000-0000-0000-0000-000000000002',
      (select id from public.service_zones where code = 'isb-core'),
      'car',
      extensions.ST_SetSRID(extensions.ST_MakePoint(73.0479, 33.6844), 4326)::extensions.geography,
      'F-7 Markaz, Islamabad',
      extensions.ST_SetSRID(extensions.ST_MakePoint(73.0650, 33.6950), 4326)::extensions.geography,
      'Blue Area, Islamabad',
      40000,
      'idem-suspended-passenger-ride'
    )
  $$,
  '42501',
  null,
  'Suspended passenger cannot create a ride'
);
reset role;

-- 4. Location access is revoked immediately once ride completes.
select pg_temp.act_as('service_role', null);
update public.rides
set status = 'RIDE_COMPLETED', completed_at = now()
where id = '80000000-0000-0000-0000-000000000001';
reset role;

select pg_temp.act_as('authenticated', '10000000-0000-0000-0000-000000000001');
select is((select count(*)::integer from public.driver_locations), 0, 'Passenger A loses driver_locations access after ride completion');
reset role;

-- 5. Safety staff (via app_metadata) can read driver_locations; forged user_metadata admin is rejected.
select pg_temp.act_as(
  'authenticated',
  '30000000-0000-0000-0000-000000000001',
  '{"staff_role":"safety"}'::jsonb,
  '{}'::jsonb
);
select is((select count(*)::integer from public.driver_locations), 1, 'Safety staff can read driver_locations');
reset role;

select pg_temp.act_as(
  'authenticated',
  '10000000-0000-0000-0000-000000000002',
  '{}'::jsonb,
  '{"staff_role":"admin"}'::jsonb
);
select is(app_security.is_admin(), false, 'Forged staff_role in user_metadata does not grant admin');
select is((select count(*)::integer from public.admin_audit_logs), 0, 'Forged user_metadata admin cannot read admin_audit_logs');
reset role;

-- 6. Selecting active_role = 'driver' does NOT bypass verification for availability, location, or offers.
select pg_temp.act_as('authenticated', '20000000-0000-0000-0000-000000000002');
select lives_ok(
  $$update public.profiles set active_role = 'driver' where id = '20000000-0000-0000-0000-000000000002'$$,
  'Unverified user can switch UI active_role to driver'
);
select throws_ok(
  $$update public.profiles set driver_verification_status = 'approved' where id = '20000000-0000-0000-0000-000000000002'$$,
  '42501',
  null,
  'User cannot self-approve driver_verification_status'
);
select throws_ok(
  $$
    insert into public.driver_locations (driver_id, location)
    values (
      '20000000-0000-0000-0000-000000000002',
      extensions.ST_SetSRID(extensions.ST_MakePoint(73.04, 33.68), 4326)::extensions.geography
    )
  $$,
  '42501',
  null,
  'Unverified user with active_role=driver cannot write driver_locations'
);
select throws_ok(
  $$
    insert into public.vehicles (driver_id, vehicle_type, make, model, color, model_year, plate_number, seat_capacity, approval_status)
    values ('20000000-0000-0000-0000-000000000002', 'car', 'Honda', 'City', 'White', 2024, 'ISB-FAKE-1', 3, 'approved')
  $$,
  '42501',
  null,
  'Driver cannot self-approve a vehicle on insert'
);
select throws_ok(
  $$
    insert into public.driver_availability (driver_id, is_online)
    values ('20000000-0000-0000-0000-000000000002', true)
  $$,
  '42501',
  null,
  'Unverified driver cannot go online without approved vehicle'
);
reset role;

-- 7. Approved vehicle tampering & driver-to-driver isolation.
select pg_temp.act_as('authenticated', '20000000-0000-0000-0000-000000000001');
select throws_ok(
  $$update public.vehicles set plate_number = 'SPOOF-999' where id = '50000000-0000-0000-0000-000000000001'$$,
  '42501',
  null,
  'Driver cannot mutate plate_number or specs on an already-approved vehicle'
);
select throws_ok(
  $$
    insert into public.driver_availability (driver_id, active_vehicle_id, is_online)
    values ('20000000-0000-0000-0000-000000000002', '50000000-0000-0000-0000-000000000001', false)
  $$,
  '42501',
  null,
  'Driver cannot manipulate another driver availability record'
);
select throws_ok(
  $$
    insert into public.driver_availability (driver_id, active_vehicle_id, service_zone_id, is_online)
    values ('20000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000001', null, true)
  $$,
  '23514',
  null,
  'Verified driver cannot go online without an active service_zone_id'
);
reset role;

select pg_temp.act_as('authenticated', '20000000-0000-0000-0000-000000000002');
select is(
  (select count(*)::integer from public.vehicles where id = '50000000-0000-0000-0000-000000000001'),
  0,
  'Driver 2 cannot read Driver 1 vehicles'
);
reset role;

-- 8. Direct client tampering on rides, out-of-zone pickup, payments, and notifications is blocked.
select pg_temp.act_as('authenticated', '10000000-0000-0000-0000-000000000001');
select throws_ok(
  $$update public.rides set status = 'PAYMENT_SETTLED', final_fare_paisa = 1 where id = '80000000-0000-0000-0000-000000000001'$$,
  '42501',
  null,
  'Passenger cannot directly update protected ride fields'
);
select is(
  (select status::text || ':' || final_fare_paisa::text from public.rides where id = '80000000-0000-0000-0000-000000000001'),
  'RIDE_COMPLETED:40000',
  'Passenger direct UPDATE on rides mutates 0 rows (status and fare unchanged)'
);
select throws_ok(
  $$delete from public.rides where id = '80000000-0000-0000-0000-000000000001'$$,
  '42501',
  null,
  'Authenticated user has no DELETE privilege on rides'
);
select throws_ok(
  $$
    insert into public.rides (
      passenger_id, service_zone_id, requested_vehicle_type,
      pickup_location, pickup_address, dropoff_location, dropoff_address,
      proposed_fare_paisa, idempotency_key
    )
    values (
      '10000000-0000-0000-0000-000000000001',
      (select id from public.service_zones where code = 'isb-core'),
      'car',
      extensions.ST_SetSRID(extensions.ST_MakePoint(74.3587, 31.5204), 4326)::extensions.geography,
      'Liberty Market, Lahore',
      extensions.ST_SetSRID(extensions.ST_MakePoint(73.0650, 33.6950), 4326)::extensions.geography,
      'Blue Area, Islamabad',
      50000,
      'idem-lahore-out-of-zone'
    )
  $$,
  '42501',
  null,
  'Passenger cannot bypass the ride-request RPC with a direct out-of-zone INSERT'
);
select pg_temp.act_as('authenticated', '20000000-0000-0000-0000-000000000001');
select throws_ok(
  $$
    insert into public.ride_offers (
      ride_id, driver_id, vehicle_id, offer_type, offered_fare_paisa, status, expires_at
    )
    values (
      '80000000-0000-0000-0000-000000000002',
      '20000000-0000-0000-0000-000000000001',
      '50000000-0000-0000-0000-000000000001',
      'accept',
      40000,
      'pending',
      now() - interval '1 second'
    )
  $$,
  '23514',
  null,
  'Driver cannot create an expired offer'
);
reset role;

select pg_temp.act_as('authenticated', '20000000-0000-0000-0000-000000000003');
select throws_ok(
  $$
    insert into public.ride_offers (
      ride_id, driver_id, vehicle_id, offer_type, offered_fare_paisa, status, expires_at
    )
    values (
      '80000000-0000-0000-0000-000000000002',
      '20000000-0000-0000-0000-000000000003',
      '50000000-0000-0000-0000-000000000002',
      'counteroffer',
      45000,
      'pending',
      now() + interval '90 seconds'
    )
  $$,
  '42501',
  null,
  'Suspended driver cannot create an offer despite an approved vehicle'
);
reset role;

select pg_temp.act_as('authenticated', '20000000-0000-0000-0000-000000000001');
select lives_ok(
  $$update public.ride_offers set status = 'withdrawn' where id = '82000000-0000-0000-0000-000000000001'$$,
  'Driver cannot update another driver offer'
);
reset role;
select is(
  (select status::text from public.ride_offers where id = '82000000-0000-0000-0000-000000000001'),
  'pending',
  'Another driver offer remains unchanged after unauthorized update'
);

select pg_temp.act_as('service_role', null);
select is(auth.role(), 'service_role', 'Trusted server caller has the signed service_role JWT role');
select lives_ok(
  $$
    insert into public.rides (
      id, passenger_id, service_zone_id, requested_vehicle_type,
      pickup_location, pickup_address, dropoff_location, dropoff_address,
      proposed_fare_paisa, status, idempotency_key
    )
    values (
      '80000000-0000-0000-0000-000000000003',
      '10000000-0000-0000-0000-000000000004',
      (select id from public.service_zones where code = 'isb-core'),
      'car',
      extensions.ST_SetSRID(extensions.ST_MakePoint(73.0479, 33.6844), 4326)::extensions.geography,
      'F-7 Markaz, Islamabad',
      extensions.ST_SetSRID(extensions.ST_MakePoint(73.0650, 33.6950), 4326)::extensions.geography,
      'Blue Area, Islamabad',
      40000,
      'SEARCHING_DRIVERS',
      'idem-trusted-service-ride'
    );

    insert into public.ride_offers (
      ride_id, driver_id, vehicle_id, offer_type, offered_fare_paisa, status, expires_at
    )
    values (
      '80000000-0000-0000-0000-000000000003',
      '20000000-0000-0000-0000-000000000001',
      '50000000-0000-0000-0000-000000000001',
      'accept',
      40000,
      'pending',
      now() + interval '90 seconds'
    );
  $$,
  'Trusted service_role can create a valid ride and offer'
);
reset role;
select pg_temp.act_as('authenticated', '10000000-0000-0000-0000-000000000001');

select throws_ok(
  $$
    insert into public.payments (ride_id, passenger_id, driver_id, payment_method, amount_paisa, status, idempotency_key)
    values ('80000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', 'digital', 1, 'settled', 'fake-pay-1')
  $$,
  '42501',
  null,
  'Passenger cannot directly insert settled payments'
);
select throws_ok(
  $$update public.notifications set title = 'Tampered' where id = '71000000-0000-0000-0000-000000000001'$$,
  '42501',
  null,
  'User cannot tamper notification title (only read_at is updatable)'
);
select lives_ok(
  $$update public.notifications set read_at = now() where id = '71000000-0000-0000-0000-000000000001'$$,
  'User can mark own notification read_at'
);
reset role;

-- 9. Cross-user oracle protection & foreign-key ride isolation on safety_reports/support_tickets.
select pg_temp.act_as('authenticated', '10000000-0000-0000-0000-000000000002');
select is(
  app_security.is_verified_driver('20000000-0000-0000-0000-000000000001'),
  false,
  'Non-staff user cannot probe another user driver verification status via SECURITY DEFINER helper'
);
select is(
  app_security.is_active_ride_passenger_for_driver('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001'),
  false,
  'Unrelated user cannot probe active ride participation between two other users'
);
select throws_ok(
  $$
    insert into public.safety_reports (ride_id, reporter_id, category, description)
    values ('80000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002', 'other', 'Not my ride')
  $$,
  '42501',
  null,
  'User cannot attach a safety_report to another user ride'
);
select throws_ok(
  $$
    insert into public.support_tickets (user_id, ride_id, subject, description)
    values ('10000000-0000-0000-0000-000000000002', '80000000-0000-0000-0000-000000000001', 'Spoofed ride', 'Trying to reference another ride')
  $$,
  '42501',
  null,
  'User cannot attach a support_ticket to another user ride'
);
reset role;

-- 10. Private storage isolation, path traversal defense, & automated admin audit logging.
select pg_temp.act_as('authenticated', '20000000-0000-0000-0000-000000000001');
select is(
  (select count(*)::integer from storage.objects where bucket_id = 'identity-documents'),
  1,
  'Verified driver sees own private identity document object'
);
select throws_ok(
  $$
    insert into storage.objects (bucket_id, name, owner)
    values ('identity-documents', '20000000-0000-0000-0000-000000000002/evil.jpg', '20000000-0000-0000-0000-000000000001')
  $$,
  '42501',
  null,
  'Driver 1 cannot upload into Driver 2 private storage folder'
);
select throws_ok(
  $$
    insert into storage.objects (bucket_id, name, owner)
    values ('identity-documents', '20000000-0000-0000-0000-000000000001/../20000000-0000-0000-0000-000000000002/evil.jpg', '20000000-0000-0000-0000-000000000001')
  $$,
  '42501',
  null,
  'Storage policy rejects .. path traversal segments'
);
reset role;

select pg_temp.act_as('authenticated', '20000000-0000-0000-0000-000000000002');
delete from storage.objects where bucket_id = 'identity-documents' and name = '20000000-0000-0000-0000-000000000001/cnic-front.jpg';
select throws_ok(
  $$
    insert into public.driver_documents (driver_id, verification_id, document_type, storage_path, mime_type, byte_size)
    values (
      '20000000-0000-0000-0000-000000000002',
      '45000000-0000-0000-0000-000000000001',
      'cnic_front',
      '20000000-0000-0000-0000-000000000002/cnic.jpg',
      'image/jpeg',
      2048
    )
  $$,
  '42501',
  null,
  'Driver 2 cannot link driver_documents to Driver 1 verification_id'
);
reset role;

select is(
  (select count(*)::integer from storage.objects where bucket_id = 'identity-documents' and name = '20000000-0000-0000-0000-000000000001/cnic-front.jpg'),
  1,
  'Driver 2 DELETE on Driver 1 storage object deleted 0 rows'
);

select pg_temp.act_as(
  'authenticated',
  '40000000-0000-0000-0000-000000000001',
  '{"staff_role":"admin"}'::jsonb,
  '{}'::jsonb
);
select is(
  (select count(*)::integer from storage.objects where bucket_id = 'identity-documents'),
  1,
  'Authorized admin (app_metadata.staff_role=admin) can read identity document object for review'
);
update public.profiles
set driver_verification_status = 'approved'
where id = '20000000-0000-0000-0000-000000000002';
select is(
  (select count(*)::integer from public.admin_audit_logs where target_table = 'profiles' and target_id = '20000000-0000-0000-0000-000000000002'),
  1,
  'Admin JWT verification update automatically writes an immutable admin_audit_logs entry'
);
reset role;

select * from finish();
rollback;
