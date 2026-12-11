create extension if not exists pgtap with schema extensions;

begin;
set local search_path = public, extensions;

select no_plan();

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
    if p_role <> 'authenticated' then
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
    execute 'set local role authenticated';
  end if;
end;
$$;

create or replace function pg_temp.make_request(
  p_idempotency_key text default 'request-key-0001',
  p_pickup_longitude double precision default 73.0479,
  p_pickup_latitude double precision default 33.6844,
  p_dropoff_longitude double precision default 73.0650,
  p_dropoff_latitude double precision default 33.6950,
  p_requested_vehicle_type public.vehicle_type default 'car',
  p_proposed_fare_paisa bigint default 10000,
  p_payment_method public.payment_method default 'cash'
)
returns uuid
language sql
security definer
set search_path = ''
as $$
  select public.create_ride_request(
    p_pickup_longitude,
    p_pickup_latitude,
    'F-7 Markaz, Islamabad',
    p_dropoff_longitude,
    p_dropoff_latitude,
    'Blue Area, Islamabad',
    p_requested_vehicle_type,
    p_proposed_fare_paisa,
    p_payment_method,
    p_idempotency_key
  );
$$;

insert into auth.users (id, email)
values
  ('61000000-0000-0000-0000-000000000001', 'ride_passenger_approved@test.local'),
  ('61000000-0000-0000-0000-000000000002', 'ride_passenger_suspended@test.local'),
  ('61000000-0000-0000-0000-000000000003', 'ride_passenger_unverified@test.local'),
  ('61000000-0000-0000-0000-000000000004', 'ride_passenger_missing_profile@test.local'),
  ('61000000-0000-0000-0000-000000000005', 'ride_driver_only@test.local'),
  ('61000000-0000-0000-0000-000000000006', 'ride_boundary_passenger@test.local'),
  ('61000000-0000-0000-0000-000000000007', 'ride_inactive_zone_passenger@test.local'),
  ('61000000-0000-0000-0000-000000000008', 'ride_missing_tariff_passenger@test.local'),
  ('61000000-0000-0000-0000-000000000009', 'ride_fare_passenger@test.local'),
  ('61000000-0000-0000-0000-000000000010', 'ride_motorcycle_passenger@test.local'),
  ('61000000-0000-0000-0000-000000000011', 'ride_rawalpindi_passenger@test.local');

update public.profiles
set passenger_verification_status = 'approved'
where id in (
  '61000000-0000-0000-0000-000000000001',
  '61000000-0000-0000-0000-000000000002',
  '61000000-0000-0000-0000-000000000006',
  '61000000-0000-0000-0000-000000000007',
  '61000000-0000-0000-0000-000000000008',
  '61000000-0000-0000-0000-000000000009',
  '61000000-0000-0000-0000-000000000010',
  '61000000-0000-0000-0000-000000000011'
);

update public.profiles
set is_suspended = true
where id = '61000000-0000-0000-0000-000000000002';

update public.profiles
set driver_verification_status = 'approved'
where id in (
  '61000000-0000-0000-0000-000000000001',
  '61000000-0000-0000-0000-000000000005'
);

update public.profiles
set active_role = 'driver'
where id = '61000000-0000-0000-0000-000000000001';

delete from public.profiles
where id = '61000000-0000-0000-0000-000000000004';

insert into public.platform_settings (key, value, is_public, description)
values (
  'ride_fare_tariffs',
  '{
    "Islamabad": {
      "car": {"base_fare_paisa": 10000, "per_kilometer_fare_paisa": 10000},
      "motorcycle": {"base_fare_paisa": 5000, "per_kilometer_fare_paisa": 5000}
    },
    "Rawalpindi": {
      "car": {"base_fare_paisa": 12000, "per_kilometer_fare_paisa": 11000},
      "motorcycle": {"base_fare_paisa": 6000, "per_kilometer_fare_paisa": 6000}
    }
  }'::jsonb,
  false,
  'Synthetic tariff fixture for ride-request tests'
)
on conflict (key) do update
set value = excluded.value,
    is_public = excluded.is_public,
    description = excluded.description;

select ok(
  has_function_privilege(
    'authenticated',
    'public.create_ride_request(double precision,double precision,text,double precision,double precision,text,public.vehicle_type,bigint,public.payment_method,text)',
    'EXECUTE'
  ),
  'Authenticated users can execute the ride-request RPC'
);
select ok(
  not has_function_privilege(
    'anon',
    'public.create_ride_request(double precision,double precision,text,double precision,double precision,text,public.vehicle_type,bigint,public.payment_method,text)',
    'EXECUTE'
  )
  and not has_function_privilege(
    'service_role',
    'public.create_ride_request(double precision,double precision,text,double precision,double precision,text,public.vehicle_type,bigint,public.payment_method,text)',
    'EXECUTE'
  ),
  'Anonymous and service-role callers cannot execute the ride-request RPC'
);
select is(
  (
    select count(*)::integer
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname = 'create_ride_request'
      and p.prosecdef
      and pg_catalog.pg_get_userbyid(p.proowner) = 'postgres'
      and p.proconfig @> array['search_path=""']
  ),
  1,
  'The RPC is postgres-owned SECURITY DEFINER with an empty search_path'
);
select ok(
  not has_table_privilege('authenticated', 'public.rides', 'INSERT')
  and not has_table_privilege('authenticated', 'public.rides', 'UPDATE'),
  'Authenticated clients cannot directly insert or update rides'
);
select ok(
  (select relrowsecurity from pg_class where oid = 'public.rides'::regclass),
  'RLS remains enabled on rides'
);
select ok(
  exists (
    select 1
    from pg_indexes
    where schemaname = 'public'
      and tablename = 'rides'
      and indexname = 'idx_rides_one_active_per_passenger'
  ),
  'A unique index enforces one active ride per passenger'
);
select ok(
  exists (
    select 1
    from pg_constraint
    where conrelid = 'public.service_zones'::regclass
      and conname = 'chk_service_zones_boundary_valid'
  ),
  'Service-zone boundaries must be valid and non-empty'
);
select ok(
  not exists (
    select 1
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname = 'create_ride_request'
      and 'p_passenger_id' = any (p.proargnames)
  ),
  'The RPC has no client-supplied passenger ID parameter'
);

select pg_temp.act_as('anon', null);
select throws_ok(
  $$select pg_temp.make_request()$$,
  '42501',
  null,
  'Unauthenticated callers cannot create ride requests'
);
reset role;

select pg_temp.act_as('authenticated', '61000000-0000-0000-0000-000000000001');
select lives_ok(
  $$select pg_temp.make_request(
    p_idempotency_key => 'ride-request-key-001',
    p_payment_method => 'digital'
  )$$,
  'An approved passenger can create a ride request while active_role is driver'
);
select is(
  (
    select status::text
    from public.rides
    where passenger_id = auth.uid()
      and idempotency_key = 'ride-request-key-001'
  ),
  'REQUESTED',
  'A new ride starts in REQUESTED status'
);
select is(
  (
    select passenger_id
    from public.rides
    where passenger_id = auth.uid()
      and idempotency_key = 'ride-request-key-001'
  ),
  auth.uid(),
  'The passenger ID is derived from auth.uid()'
);
select is(
  (
    select payment_method::text
    from public.rides
    where passenger_id = auth.uid()
      and idempotency_key = 'ride-request-key-001'
  ),
  'digital',
  'The requested digital payment preference is stored without processing payment'
);
select ok(
  exists (
    select 1
    from public.rides r
    where r.passenger_id = auth.uid()
      and r.idempotency_key = 'ride-request-key-001'
      and r.assigned_driver_id is null
      and r.vehicle_id is null
      and r.final_fare_paisa is null
      and r.cancelled_at is null
      and r.cancelled_by is null
      and r.cancellation_reason is null
      and r.requested_at = transaction_timestamp()
      and r.created_at = transaction_timestamp()
      and r.updated_at = transaction_timestamp()
  ),
  'Assignment, final fare, cancellation fields, and timestamps are server controlled'
);
select is(
  (
    select count(*)::integer
    from public.ride_events e
    join public.rides r on r.id = e.ride_id
    where r.passenger_id = auth.uid()
      and r.idempotency_key = 'ride-request-key-001'
      and e.actor_id = auth.uid()
      and e.event_type = 'ride_created'
      and e.from_status is null
      and e.to_status = 'REQUESTED'
  ),
  1,
  'Ride creation writes one transactional ride_created event'
);
select is(
  pg_temp.make_request(
    p_idempotency_key => 'ride-request-key-001',
    p_payment_method => 'digital'
  ),
  (
    select id
    from public.rides
    where passenger_id = auth.uid()
      and idempotency_key = 'ride-request-key-001'
  ),
  'A retry with the same key and payload returns the existing ride'
);
select is(
  (
    select count(*)::integer
    from public.rides
    where passenger_id = auth.uid()
      and idempotency_key = 'ride-request-key-001'
  ),
  1,
  'An idempotent retry does not create a duplicate ride'
);
select throws_ok(
  $$select pg_temp.make_request(
    p_idempotency_key => 'ride-request-key-001',
    p_proposed_fare_paisa => 11000,
    p_payment_method => 'digital'
  )$$,
  '23505',
  null,
  'Reusing an idempotency key with a different payload is rejected'
);
select throws_ok(
  $$select pg_temp.make_request(p_idempotency_key => 'ride-request-key-002')$$,
  '55000',
  null,
  'A passenger cannot create a second active request with another key'
);
select throws_ok(
  $$
    insert into public.rides (
      passenger_id, service_zone_id, requested_vehicle_type,
      pickup_location, pickup_address, dropoff_location, dropoff_address,
      proposed_fare_paisa, status, idempotency_key
    )
    values (
      '61000000-0000-0000-0000-000000000002',
      (select id from public.service_zones where code = 'isb-core'),
      'car',
      extensions.ST_SetSRID(extensions.ST_MakePoint(73.0479, 33.6844), 4326)::extensions.geography,
      'F-7 Markaz, Islamabad',
      extensions.ST_SetSRID(extensions.ST_MakePoint(73.0650, 33.6950), 4326)::extensions.geography,
      'Blue Area, Islamabad',
      10000,
      'PAYMENT_SETTLED',
      'spoofed-passenger-key'
    )
  $$,
  '42501',
  null,
  'Direct INSERT cannot spoof passenger identity or initial status'
);
select throws_ok(
  $$
    update public.rides
    set status = 'PAYMENT_SETTLED'
    where passenger_id = auth.uid()
      and idempotency_key = 'ride-request-key-001'
  $$,
  '42501',
  null,
  'Direct UPDATE cannot manipulate protected ride status'
);
reset role;

select pg_temp.act_as('authenticated', '61000000-0000-0000-0000-000000000009');
select throws_ok(
  $$select pg_temp.make_request(p_pickup_longitude => 181)$$,
  '22023',
  null,
  'Longitude outside the valid range is rejected'
);
select throws_ok(
  $$select pg_temp.make_request(p_pickup_latitude => 91)$$,
  '22023',
  null,
  'Latitude outside the valid range is rejected'
);
select throws_ok(
  $$select pg_temp.make_request(p_pickup_longitude => 'NaN'::double precision)$$,
  '22023',
  null,
  'NaN coordinates are rejected'
);
select throws_ok(
  $$select pg_temp.make_request(p_pickup_longitude => 'Infinity'::double precision)$$,
  '22023',
  null,
  'Infinite coordinates are rejected'
);
select throws_ok(
  $$select pg_temp.make_request(p_pickup_longitude => null::double precision)$$,
  '22023',
  null,
  'Missing coordinates are rejected'
);
select throws_ok(
  $$
    select pg_temp.make_request(
      p_pickup_longitude => 73.0479,
      p_pickup_latitude => 33.6844,
      p_dropoff_longitude => 73.0479,
      p_dropoff_latitude => 33.6844
    )
  $$,
  '22023',
  null,
  'Identical pickup and dropoff points are rejected'
);
select throws_ok(
  $$
    select pg_temp.make_request(
      p_pickup_longitude => 73.0479,
      p_pickup_latitude => 33.6844,
      p_dropoff_longitude => 73.0479,
      p_dropoff_latitude => 33.6845
    )
  $$,
  '22023',
  null,
  'Pickup and dropoff less than 50 metres apart are rejected'
);
select throws_ok(
  $$
    select pg_temp.make_request(
      p_idempotency_key => 'outside-active-zones-key',
      p_pickup_longitude => 74.3587,
      p_pickup_latitude => 31.5204
    )
  $$,
  '23514',
  null,
  'Pickup outside all active service zones is rejected'
);
select throws_ok(
  $$select pg_temp.make_request(p_proposed_fare_paisa => 0)$$,
  '22023',
  null,
  'Zero proposed fare is rejected'
);
select throws_ok(
  $$select pg_temp.make_request(p_proposed_fare_paisa => -1)$$,
  '22023',
  null,
  'Negative proposed fare is rejected'
);
select throws_ok(
  $$select pg_temp.make_request(p_proposed_fare_paisa => 9223372036854775807)$$,
  '22023',
  null,
  'Proposed fare above the configured distance-based ceiling is rejected'
);
select throws_ok(
  $$select pg_temp.make_request(p_requested_vehicle_type => 'scooter'::public.vehicle_type)$$,
  '22P02',
  null,
  'Unsupported vehicle preference is rejected by the vehicle enum'
);
select throws_ok(
  $$select pg_temp.make_request(p_payment_method => 'crypto'::public.payment_method)$$,
  '22P02',
  null,
  'Unsupported payment preference is rejected by the payment enum'
);
select lives_ok(
  $$
    select pg_temp.make_request(
      p_idempotency_key => 'ride-fare-at-limit',
      p_proposed_fare_paisa => (
        10000 + 10000 * (
          (
            pg_catalog.ceil(
              extensions.ST_Distance(
                extensions.ST_SetSRID(extensions.ST_MakePoint(73.0479, 33.6844), 4326)::extensions.geography,
                extensions.ST_SetSRID(extensions.ST_MakePoint(73.0650, 33.6950), 4326)::extensions.geography
              )
            )::bigint + 999
          ) / 1000
        )
      )
    )
  $$,
  'A fare exactly at the configured ceiling is accepted'
);
reset role;

select pg_temp.act_as('authenticated', '61000000-0000-0000-0000-000000000006');
select lives_ok(
  $$
    select pg_temp.make_request(
      p_idempotency_key => 'ride-boundary-key',
      p_pickup_longitude => 72.9500,
      p_pickup_latitude => 33.7000,
      p_dropoff_longitude => 72.9510,
      p_dropoff_latitude => 33.7000
    )
  $$,
  'A pickup exactly on the active service-zone boundary is accepted'
);
select is(
  (
    select sz.code
    from public.rides r
    join public.service_zones sz on sz.id = r.service_zone_id
    where r.passenger_id = auth.uid()
      and r.idempotency_key = 'ride-boundary-key'
  ),
  'isb-core',
  'The boundary pickup is assigned to the containing active service zone'
);
reset role;

update public.service_zones
set is_active = false
where code = 'isb-core';
select pg_temp.act_as('authenticated', '61000000-0000-0000-0000-000000000007');
select throws_ok(
  $$select pg_temp.make_request(p_idempotency_key => 'inactive-zone-key')$$,
  '23514',
  null,
  'Pickup in an inactive service zone is rejected'
);
reset role;
update public.service_zones
set is_active = true
where code = 'isb-core';

update public.platform_settings
set value = '{}'::jsonb
where key = 'ride_fare_tariffs';
select pg_temp.act_as('authenticated', '61000000-0000-0000-0000-000000000008');
select throws_ok(
  $$select pg_temp.make_request(p_idempotency_key => 'missing-tariff-key')$$,
  '55000',
  null,
  'Ride creation fails closed when the city and vehicle tariff is missing'
);
reset role;
update public.platform_settings
set value = '{
  "Islamabad": {
    "car": {"base_fare_paisa": 10000, "per_kilometer_fare_paisa": 10000},
    "motorcycle": {"base_fare_paisa": 5000, "per_kilometer_fare_paisa": 5000}
  },
  "Rawalpindi": {
    "car": {"base_fare_paisa": 12000, "per_kilometer_fare_paisa": 11000},
    "motorcycle": {"base_fare_paisa": 6000, "per_kilometer_fare_paisa": 6000}
  }
}'::jsonb
where key = 'ride_fare_tariffs';

select pg_temp.act_as('authenticated', '61000000-0000-0000-0000-000000000002');
select throws_ok(
  $$select pg_temp.make_request(p_idempotency_key => 'suspended-passenger-key')$$,
  '42501',
  null,
  'Suspended passengers cannot create ride requests'
);
reset role;

select pg_temp.act_as('authenticated', '61000000-0000-0000-0000-000000000003');
select throws_ok(
  $$select pg_temp.make_request(p_idempotency_key => 'unverified-passenger-key')$$,
  '42501',
  null,
  'Passengers without approved verification cannot create ride requests'
);
reset role;

select pg_temp.act_as('authenticated', '61000000-0000-0000-0000-000000000004');
select throws_ok(
  $$select pg_temp.make_request(p_idempotency_key => 'missing-profile-key')$$,
  '42501',
  null,
  'An authenticated user without a passenger profile cannot create a ride'
);
reset role;

select pg_temp.act_as('authenticated', '61000000-0000-0000-0000-000000000005');
select throws_ok(
  $$select pg_temp.make_request(p_idempotency_key => 'driver-only-key')$$,
  '42501',
  null,
  'A verified driver without approved passenger verification cannot request a ride'
);
reset role;

select pg_temp.act_as('authenticated', '61000000-0000-0000-0000-000000000010');
select lives_ok(
  $$
    select pg_temp.make_request(
      p_idempotency_key => 'motorcycle-fare-key',
      p_requested_vehicle_type => 'motorcycle',
      p_proposed_fare_paisa => 5000
    )
  $$,
  'An approved passenger can request a motorcycle with its configured tariff'
);
select is(
  (
    select requested_vehicle_type::text
    from public.rides
    where passenger_id = auth.uid()
      and idempotency_key = 'motorcycle-fare-key'
  ),
  'motorcycle',
  'The motorcycle preference is stored'
);
reset role;

select pg_temp.act_as('authenticated', '61000000-0000-0000-0000-000000000011');
select lives_ok(
  $$
    select pg_temp.make_request(
      p_idempotency_key => 'rawalpindi-fare-key',
      p_pickup_longitude => 73.0650,
      p_pickup_latitude => 33.6000,
      p_dropoff_longitude => 73.0750,
      p_dropoff_latitude => 33.6100,
      p_proposed_fare_paisa => 12000
    )
  $$,
  'Rawalpindi requests use the Rawalpindi car tariff'
);
select is(
  (
    select sz.code
    from public.rides r
    join public.service_zones sz on sz.id = r.service_zone_id
    where r.passenger_id = auth.uid()
      and r.idempotency_key = 'rawalpindi-fare-key'
  ),
  'rwp-core',
  'The Rawalpindi pickup is assigned to rwp-core'
);
reset role;

select * from finish();
rollback;
