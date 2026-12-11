-- Phase 2.3: Passenger ride requests are created through a trusted RPC.

alter table public.service_zones
  add constraint chk_service_zones_boundary_valid
  check (
    not extensions.ST_IsEmpty(boundary::extensions.geometry)
    and extensions.ST_IsValid(boundary::extensions.geometry)
  );

insert into public.platform_settings (key, value, is_public, description)
values (
  'ride_fare_tariffs',
  '{}'::jsonb,
  false,
  'Server-managed base and per-kilometre fare ceilings by city and vehicle type; configure approved integer-paisa rates before accepting requests.'
)
on conflict (key) do nothing;

-- A passenger may have only one request or active ride at a time.
create unique index idx_rides_one_active_per_passenger
  on public.rides (passenger_id)
  where status in (
    'REQUESTED',
    'SEARCHING_DRIVERS',
    'OFFERS_RECEIVED',
    'DRIVER_SELECTED',
    'DRIVER_EN_ROUTE',
    'DRIVER_ARRIVED',
    'RIDE_STARTED'
  );

revoke insert, update on public.rides from public, anon, authenticated;
drop policy if exists rides_insert_passenger on public.rides;
drop policy if exists rides_update_admin_only on public.rides;
grant select on public.rides to authenticated;

create or replace function app_security.protect_ride_integrity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_passenger_active boolean;
  v_zone_valid boolean;
begin
  if app_security.is_service_or_postgres() or app_security.is_admin() then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if auth.uid() is null
       or coalesce(auth.role(), '') <> 'authenticated'
       or new.passenger_id is distinct from auth.uid() then
      raise exception 'Ride requests must belong to the authenticated passenger'
        using errcode = '42501';
    end if;

    if new.status <> 'REQUESTED'
       or new.assigned_driver_id is not null
       or new.vehicle_id is not null
       or new.final_fare_paisa is not null
       or new.driver_selected_at is not null
       or new.driver_arrived_at is not null
       or new.started_at is not null
       or new.completed_at is not null
       or new.cancelled_at is not null
       or new.cancelled_by is not null
       or new.cancellation_reason is not null
       or new.currency <> 'PKR'
       or new.requested_at is distinct from pg_catalog.now()
       or new.created_at is distinct from pg_catalog.now()
       or new.updated_at is distinct from pg_catalog.now() then
      raise exception 'New rides must use server-controlled request fields and timestamps'
        using errcode = '42501';
    end if;

    select exists (
      select 1
      from public.profiles p
      where p.id = new.passenger_id
        and p.passenger_verification_status = 'approved'
        and p.is_suspended = false
    ) into v_passenger_active;

    if not v_passenger_active then
      raise exception 'An approved, active passenger account is required'
        using errcode = '42501';
    end if;

    select exists (
      select 1
      from public.service_zones sz
      where sz.id = new.service_zone_id
        and sz.is_active = true
        and extensions.ST_Intersects(sz.boundary, new.pickup_location)
    ) into v_zone_valid;

    if not v_zone_valid then
      raise exception 'Ride pickup must lie within an active service zone'
        using errcode = '23514';
    end if;

    return new;
  end if;

  raise exception 'Direct client updates to rides are forbidden; use trusted server workflows'
    using errcode = '42501';
end;
$$;

create or replace function public.create_ride_request(
  p_pickup_longitude double precision,
  p_pickup_latitude double precision,
  p_pickup_address text,
  p_dropoff_longitude double precision,
  p_dropoff_latitude double precision,
  p_dropoff_address text,
  p_requested_vehicle_type public.vehicle_type,
  p_proposed_fare_paisa bigint,
  p_payment_method public.payment_method,
  p_idempotency_key text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_passenger_id uuid := auth.uid();
  v_passenger_status public.verification_status;
  v_is_suspended boolean;
  v_pickup extensions.geography(Point, 4326);
  v_dropoff extensions.geography(Point, 4326);
  v_exact_distance_meters double precision;
  v_distance_meters bigint;
  v_billable_kilometers bigint;
  v_service_zone_id uuid;
  v_service_zone_city text;
  v_vehicle_tariff jsonb;
  v_base_fare_text text;
  v_per_kilometer_fare_text text;
  v_base_fare_paisa bigint;
  v_per_kilometer_fare_paisa bigint;
  v_max_fare_paisa numeric;
  v_normalized_idempotency_key text;
  v_existing public.rides%rowtype;
  v_ride_id uuid;
begin
  if v_passenger_id is null or coalesce(auth.role(), '') <> 'authenticated' then
    raise exception 'Authenticated passenger account required'
      using errcode = '42501';
  end if;

  select p.passenger_verification_status, p.is_suspended
  into v_passenger_status, v_is_suspended
  from public.profiles p
  where p.id = v_passenger_id
  for update;

  if not found
     or v_passenger_status <> 'approved'
     or v_is_suspended then
    raise exception 'An approved, active passenger account is required'
      using errcode = '42501';
  end if;

  if p_pickup_longitude is null
     or p_pickup_latitude is null
     or p_dropoff_longitude is null
     or p_dropoff_latitude is null
     or p_pickup_longitude not between -180 and 180
     or p_dropoff_longitude not between -180 and 180
     or p_pickup_latitude not between -90 and 90
     or p_dropoff_latitude not between -90 and 90 then
    raise exception 'Ride coordinates are invalid'
      using errcode = '22023';
  end if;

  if p_pickup_address is null
     or pg_catalog.char_length(pg_catalog.btrim(p_pickup_address)) < 3
     or p_dropoff_address is null
     or pg_catalog.char_length(pg_catalog.btrim(p_dropoff_address)) < 3 then
    raise exception 'Pickup and dropoff addresses must contain at least three characters'
      using errcode = '22023';
  end if;

  if p_requested_vehicle_type is null
     or p_requested_vehicle_type not in (
       'car'::public.vehicle_type,
       'motorcycle'::public.vehicle_type
     )
     or p_payment_method is null
     or p_payment_method not in (
       'cash'::public.payment_method,
       'digital'::public.payment_method
     ) then
    raise exception 'Unsupported vehicle type or payment preference'
      using errcode = '22023';
  end if;

  if p_proposed_fare_paisa is null or p_proposed_fare_paisa <= 0 then
    raise exception 'Proposed fare must be a positive integer number of paisa'
      using errcode = '22023';
  end if;

  v_normalized_idempotency_key := pg_catalog.btrim(p_idempotency_key);
  if v_normalized_idempotency_key is null
     or pg_catalog.char_length(v_normalized_idempotency_key) < 8 then
    raise exception 'Idempotency key must contain at least eight characters'
      using errcode = '22023';
  end if;

  v_pickup := extensions.ST_SetSRID(
    extensions.ST_MakePoint(p_pickup_longitude, p_pickup_latitude),
    4326
  )::extensions.geography;
  v_dropoff := extensions.ST_SetSRID(
    extensions.ST_MakePoint(p_dropoff_longitude, p_dropoff_latitude),
    4326
  )::extensions.geography;

  v_exact_distance_meters := extensions.ST_Distance(v_pickup, v_dropoff);
  if v_exact_distance_meters < 50 then
    raise exception 'Pickup and dropoff must be at least 50 metres apart'
      using errcode = '22023';
  end if;
  v_distance_meters := pg_catalog.ceil(v_exact_distance_meters)::bigint;

  select r.*
  into v_existing
  from public.rides r
  where r.passenger_id = v_passenger_id
    and r.idempotency_key = v_normalized_idempotency_key;

  if found then
    if extensions.ST_X(v_existing.pickup_location::extensions.geometry)
         is distinct from p_pickup_longitude
       or extensions.ST_Y(v_existing.pickup_location::extensions.geometry)
         is distinct from p_pickup_latitude
       or pg_catalog.btrim(v_existing.pickup_address)
         is distinct from pg_catalog.btrim(p_pickup_address)
       or extensions.ST_X(v_existing.dropoff_location::extensions.geometry)
         is distinct from p_dropoff_longitude
       or extensions.ST_Y(v_existing.dropoff_location::extensions.geometry)
         is distinct from p_dropoff_latitude
       or pg_catalog.btrim(v_existing.dropoff_address)
         is distinct from pg_catalog.btrim(p_dropoff_address)
       or v_existing.requested_vehicle_type is distinct from p_requested_vehicle_type
       or v_existing.proposed_fare_paisa is distinct from p_proposed_fare_paisa
       or v_existing.payment_method is distinct from p_payment_method then
      raise exception 'Idempotency key was already used with a different request'
        using errcode = '23505';
    end if;

    return v_existing.id;
  end if;

  if exists (
    select 1
    from public.rides r
    where r.passenger_id = v_passenger_id
      and r.status in (
        'REQUESTED',
        'SEARCHING_DRIVERS',
        'OFFERS_RECEIVED',
        'DRIVER_SELECTED',
        'DRIVER_EN_ROUTE',
        'DRIVER_ARRIVED',
        'RIDE_STARTED'
      )
  ) then
    raise exception 'Passenger already has an active ride request or ride'
      using errcode = '55000';
  end if;

  select sz.id, sz.city
  into v_service_zone_id, v_service_zone_city
  from public.service_zones sz
  where sz.is_active = true
    and extensions.ST_Intersects(sz.boundary, v_pickup)
  order by sz.code, sz.id
  limit 1
  for share;

  if not found then
    raise exception 'Pickup must lie within an active service zone'
      using errcode = '23514';
  end if;

  select ps.value #> array[v_service_zone_city, p_requested_vehicle_type::text]
  into v_vehicle_tariff
  from public.platform_settings ps
  where ps.key = 'ride_fare_tariffs';

  if pg_catalog.jsonb_typeof(v_vehicle_tariff) is distinct from 'object'
     or pg_catalog.jsonb_typeof(v_vehicle_tariff -> 'base_fare_paisa')
       is distinct from 'number'
     or pg_catalog.jsonb_typeof(v_vehicle_tariff -> 'per_kilometer_fare_paisa')
       is distinct from 'number' then
    raise exception 'Fare tariff is not configured for this service zone and vehicle type'
      using errcode = '55000';
  end if;

  v_base_fare_text := v_vehicle_tariff ->> 'base_fare_paisa';
  v_per_kilometer_fare_text := v_vehicle_tariff ->> 'per_kilometer_fare_paisa';
  if v_base_fare_text !~ '^(0|[1-9][0-9]*)$'
     or v_per_kilometer_fare_text !~ '^[1-9][0-9]*$'
     or pg_catalog.char_length(v_base_fare_text) > 19
     or pg_catalog.char_length(v_per_kilometer_fare_text) > 19
     or v_base_fare_text::numeric > 9223372036854775807
     or v_per_kilometer_fare_text::numeric > 9223372036854775807 then
    raise exception 'Fare tariff contains invalid integer-paisa values'
      using errcode = '55000';
  end if;

  v_base_fare_paisa := v_base_fare_text::bigint;
  v_per_kilometer_fare_paisa := v_per_kilometer_fare_text::bigint;
  v_billable_kilometers := (v_distance_meters + 999) / 1000;
  v_max_fare_paisa :=
    v_base_fare_paisa::numeric
    + v_per_kilometer_fare_paisa::numeric * v_billable_kilometers::numeric;

  if v_max_fare_paisa > 9223372036854775807 then
    raise exception 'Configured fare ceiling exceeds the supported paisa range'
      using errcode = '55000';
  end if;

  if p_proposed_fare_paisa::numeric > v_max_fare_paisa then
    raise exception 'Proposed fare exceeds the configured distance-based ceiling'
      using errcode = '22023';
  end if;

  insert into public.rides (
    passenger_id,
    service_zone_id,
    requested_vehicle_type,
    pickup_location,
    pickup_address,
    dropoff_location,
    dropoff_address,
    proposed_fare_paisa,
    payment_method,
    status,
    idempotency_key
  )
  values (
    v_passenger_id,
    v_service_zone_id,
    p_requested_vehicle_type,
    v_pickup,
    pg_catalog.btrim(p_pickup_address),
    v_dropoff,
    pg_catalog.btrim(p_dropoff_address),
    p_proposed_fare_paisa,
    p_payment_method,
    'REQUESTED',
    v_normalized_idempotency_key
  )
  returning id into v_ride_id;

  insert into public.ride_events (
    ride_id,
    actor_id,
    event_type,
    from_status,
    to_status,
    metadata
  )
  values (
    v_ride_id,
    v_passenger_id,
    'ride_created',
    null,
    'REQUESTED',
    pg_catalog.jsonb_build_object('service_zone_id', v_service_zone_id)
  );

  return v_ride_id;
end;
$$;

alter function public.create_ride_request(
  double precision,
  double precision,
  text,
  double precision,
  double precision,
  text,
  public.vehicle_type,
  bigint,
  public.payment_method,
  text
) owner to postgres;

revoke all on function public.create_ride_request(
  double precision,
  double precision,
  text,
  double precision,
  double precision,
  text,
  public.vehicle_type,
  bigint,
  public.payment_method,
  text
) from public, anon, service_role, authenticated;

grant execute on function public.create_ride_request(
  double precision,
  double precision,
  text,
  double precision,
  double precision,
  text,
  public.vehicle_type,
  bigint,
  public.payment_method,
  text
) to authenticated;
