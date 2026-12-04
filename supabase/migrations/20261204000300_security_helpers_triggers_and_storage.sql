-- Milestone 1: Security helpers, anti-escalation triggers, spatial query helpers, and private storage.

grant usage on schema app_security to authenticated;
revoke all on schema app_security from anon;

-- Trust only signed service-role JWTs or direct owner sessions without an API role claim.
-- current_user is unsafe here because SECURITY DEFINER functions change it to their owner.
create or replace function app_security.is_service_or_postgres()
returns boolean
language sql
stable
security invoker
set search_path = ''
as $$
  select
    coalesce(auth.role(), '') = 'service_role'
    or (
      session_user in ('postgres', 'supabase_admin')
      and coalesce(auth.role(), '') = ''
    );
$$;

-- Reads server-managed staff_role strictly from JWT app_metadata (never user_metadata).
create or replace function app_security.staff_role()
returns text
language sql
stable
set search_path = ''
as $$
  select coalesce(auth.jwt() -> 'app_metadata' ->> 'staff_role', '');
$$;

create or replace function app_security.is_admin()
returns boolean
language sql
stable
set search_path = ''
as $$
  select auth.uid() is not null and app_security.staff_role() = 'admin';
$$;

create or replace function app_security.is_safety_staff()
returns boolean
language sql
stable
set search_path = ''
as $$
  select auth.uid() is not null and app_security.staff_role() in ('admin', 'safety');
$$;

create or replace function app_security.is_support_staff()
returns boolean
language sql
stable
set search_path = ''
as $$
  select auth.uid() is not null and app_security.staff_role() in ('admin', 'support', 'safety');
$$;

-- Verified driver check (never inferred from active_role).
-- Scoped against arbitrary cross-user oracle queries by non-staff callers.
create or replace function app_security.is_verified_driver(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select
    (
      p_user_id = auth.uid()
      or app_security.is_service_or_postgres()
      or app_security.is_support_staff()
    )
    and exists (
      select 1
      from public.profiles p
      where p.id = p_user_id
        and p.driver_verification_status = 'approved'
        and p.is_suspended = false
    );
$$;

-- Checks whether the passenger is on an active ride with the given assigned driver.
-- Scoped so non-safety callers can only evaluate their own active ride (auth.uid()).
create or replace function app_security.is_active_ride_passenger_for_driver(
  p_driver_id uuid,
  p_passenger_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select
    (
      p_passenger_id = auth.uid()
      or app_security.is_service_or_postgres()
      or app_security.is_safety_staff()
    )
    and exists (
      select 1
      from public.rides r
      where r.assigned_driver_id = p_driver_id
        and r.passenger_id = p_passenger_id
        and r.status in (
          'DRIVER_SELECTED',
          'DRIVER_EN_ROUTE',
          'DRIVER_ARRIVED',
          'RIDE_STARTED'
        )
    );
$$;

revoke all on function app_security.is_service_or_postgres() from public, anon, authenticated, service_role;
revoke all on function app_security.staff_role() from public, anon;
revoke all on function app_security.is_admin() from public, anon;
revoke all on function app_security.is_safety_staff() from public, anon;
revoke all on function app_security.is_support_staff() from public, anon;
revoke all on function app_security.is_verified_driver(uuid) from public, anon;
revoke all on function app_security.is_active_ride_passenger_for_driver(uuid, uuid) from public, anon;

grant execute on function app_security.staff_role() to authenticated;
grant execute on function app_security.is_admin() to authenticated;
grant execute on function app_security.is_safety_staff() to authenticated;
grant execute on function app_security.is_support_staff() to authenticated;
grant execute on function app_security.is_verified_driver(uuid) to authenticated;
grant execute on function app_security.is_active_ride_passenger_for_driver(uuid, uuid) to authenticated;

-- Auto-create safe default profile on auth.users signup (never reads roles/claims from user_metadata).
create or replace function app_security.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_name text;
begin
  v_name := nullif(trim(coalesce(new.raw_user_meta_data ->> 'full_name', '')), '');
  if v_name is null or char_length(v_name) < 2 then
    v_name := 'Women Ride User';
  elsif char_length(v_name) > 120 then
    v_name := left(v_name, 120);
  end if;

  insert into public.profiles (
    id,
    full_name,
    active_role,
    passenger_verification_status,
    driver_verification_status,
    is_suspended
  )
  values (
    new.id,
    v_name,
    'passenger',
    'unverified',
    'unverified',
    false
  )
  on conflict (id) do nothing;

  return new;
end;
$$;

create trigger on_auth_user_created
after insert on auth.users
for each row execute function app_security.handle_new_user();

-- Protect privileged columns on profiles against client escalation.
create or replace function app_security.protect_profile_privileged_fields()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if app_security.is_service_or_postgres() or app_security.is_admin() then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if new.passenger_verification_status <> 'unverified'
       or new.driver_verification_status <> 'unverified'
       or new.is_suspended <> false then
      raise exception 'Only authorized administrators may set verification or suspension fields'
        using errcode = '42501';
    end if;
    return new;
  end if;

  if new.passenger_verification_status is distinct from old.passenger_verification_status
     or new.driver_verification_status is distinct from old.driver_verification_status
     or new.is_suspended is distinct from old.is_suspended then
    raise exception 'Only authorized administrators may modify verification or suspension fields'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

create trigger trg_protect_profile_privileged_fields
before insert or update on public.profiles
for each row execute function app_security.protect_profile_privileged_fields();

-- Protect privileged approval columns on vehicles.
create or replace function app_security.protect_vehicle_privileged_fields()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if app_security.is_service_or_postgres() or app_security.is_admin() then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if new.approval_status <> 'pending'
       or new.is_active <> false
       or new.reviewed_by is not null
       or new.reviewed_at is not null then
      raise exception 'Only authorized administrators may approve or activate vehicles on creation'
        using errcode = '42501';
    end if;
    return new;
  end if;

  if new.driver_id is distinct from old.driver_id
     or new.approval_status is distinct from old.approval_status
     or new.reviewed_by is distinct from old.reviewed_by
     or new.reviewed_at is distinct from old.reviewed_at then
    raise exception 'Only authorized administrators may modify vehicle approval fields'
      using errcode = '42501';
  end if;

  -- Prevent drivers from mutating vehicle identity specs once no longer pending.
  if old.approval_status <> 'pending' and (
    new.vehicle_type is distinct from old.vehicle_type
    or new.make is distinct from old.make
    or new.model is distinct from old.model
    or new.color is distinct from old.color
    or new.model_year is distinct from old.model_year
    or new.plate_number is distinct from old.plate_number
    or new.seat_capacity is distinct from old.seat_capacity
  ) then
    raise exception 'Approved or reviewed vehicle details cannot be modified by driver'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

create trigger trg_protect_vehicle_privileged_fields
before insert or update on public.vehicles
for each row execute function app_security.protect_vehicle_privileged_fields();

-- Enforce driver, vehicle, and active service-zone approval before going online.
create or replace function app_security.enforce_driver_availability_eligibility()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_driver_verified boolean;
  v_vehicle_approved boolean;
  v_zone_active boolean;
begin
  if tg_op = 'UPDATE'
     and new.driver_id is distinct from old.driver_id
     and not (app_security.is_service_or_postgres() or app_security.is_admin()) then
    raise exception 'Cannot reassign availability owner' using errcode = '42501';
  end if;

  if new.is_online then
    select exists (
      select 1
      from public.profiles p
      where p.id = new.driver_id
        and p.driver_verification_status = 'approved'
        and p.is_suspended = false
    ) into v_driver_verified;

    if not v_driver_verified then
      raise exception 'Driver must be approved and active before going online'
        using errcode = '42501';
    end if;

    select exists (
      select 1
      from public.vehicles v
      where v.id = new.active_vehicle_id
        and v.driver_id = new.driver_id
        and v.approval_status = 'approved'
    ) into v_vehicle_approved;

    if not v_vehicle_approved then
      raise exception 'Active vehicle must be owned by driver and approved before going online'
        using errcode = '42501';
    end if;

    select exists (
      select 1
      from public.service_zones sz
      where sz.id = new.service_zone_id
        and sz.is_active = true
    ) into v_zone_active;

    if not v_zone_active then
      raise exception 'Online driver availability requires an active service zone'
        using errcode = '23514';
    end if;

    if new.last_online_at is null then
      new.last_online_at := pg_catalog.now();
    end if;
  end if;

  return new;
end;
$$;

create trigger trg_enforce_driver_availability_eligibility
before insert or update on public.driver_availability
for each row execute function app_security.enforce_driver_availability_eligibility();

-- Prevent unverified users from writing driver coordinates.
create or replace function app_security.enforce_driver_location_eligibility()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if app_security.is_service_or_postgres() or app_security.is_admin() then
    return new;
  end if;

  if not app_security.is_verified_driver(new.driver_id) then
    raise exception 'Only verified active drivers may publish driver location'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

create trigger trg_enforce_driver_location_eligibility
before insert or update on public.driver_locations
for each row execute function app_security.enforce_driver_location_eligibility();

-- Protect rides from unauthorized direct client assignment, fare edits, or state transitions.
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
       or new.cancellation_reason is not null then
      raise exception 'New rides must start in REQUESTED status without driver assignment, fare lock, or lifecycle timestamps'
        using errcode = '42501';
    end if;

    select exists (
      select 1
      from public.profiles p
      where p.id = new.passenger_id
        and p.is_suspended = false
    ) into v_passenger_active;

    if not v_passenger_active then
      raise exception 'Suspended users cannot request rides'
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
      raise exception 'Ride pickup must lie within the selected active service zone'
        using errcode = '23514';
    end if;

    return new;
  end if;

  raise exception 'Direct client updates to rides are forbidden; use trusted server workflows'
    using errcode = '42501';
end;
$$;

create trigger trg_protect_ride_integrity
before insert or update on public.rides
for each row execute function app_security.protect_ride_integrity();

-- Protect ride_offers against unverified drivers, mismatched vehicles, or self-acceptance.
create or replace function app_security.protect_ride_offer_integrity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ride record;
  v_vehicle_ok boolean;
  v_has_active_ride boolean;
begin
  if app_security.is_service_or_postgres() or app_security.is_admin() then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if new.status <> 'pending' or new.responded_at is not null then
      raise exception 'New offers must be created with pending status'
        using errcode = '42501';
    end if;

    if new.expires_at <= pg_catalog.now() then
      raise exception 'Offer expiration must be in the future'
        using errcode = '23514';
    end if;

    if not app_security.is_verified_driver(new.driver_id) then
      raise exception 'Only verified active drivers may submit offers'
        using errcode = '42501';
    end if;

    select id, passenger_id, requested_vehicle_type, status
      into v_ride
    from public.rides
    where id = new.ride_id;

    if v_ride.id is null or v_ride.status not in ('SEARCHING_DRIVERS', 'OFFERS_RECEIVED') then
      raise exception 'Ride is not open for offers'
        using errcode = '23514';
    end if;

    if v_ride.passenger_id = new.driver_id then
      raise exception 'Passenger cannot offer on their own ride'
        using errcode = '42501';
    end if;

    select exists (
      select 1
      from public.vehicles v
      where v.id = new.vehicle_id
        and v.driver_id = new.driver_id
        and v.approval_status = 'approved'
        and v.is_active = true
        and v.vehicle_type = v_ride.requested_vehicle_type
    ) into v_vehicle_ok;

    if not v_vehicle_ok then
      raise exception 'Driver must use an approved active vehicle matching requested type'
        using errcode = '42501';
    end if;

    select exists (
      select 1
      from public.rides r
      where r.assigned_driver_id = new.driver_id
        and r.status in ('DRIVER_SELECTED', 'DRIVER_EN_ROUTE', 'DRIVER_ARRIVED', 'RIDE_STARTED')
    ) into v_has_active_ride;

    if v_has_active_ride then
      raise exception 'Driver already has an active assigned ride'
        using errcode = '23514';
    end if;

    return new;
  end if;

  -- UPDATE: driver may only withdraw their own pending offer.
  if new.ride_id is distinct from old.ride_id
     or new.driver_id is distinct from old.driver_id
     or new.vehicle_id is distinct from old.vehicle_id
     or new.offer_type is distinct from old.offer_type
     or new.offered_fare_paisa is distinct from old.offered_fare_paisa
     or new.currency is distinct from old.currency
     or old.status <> 'pending'
     or new.status <> 'withdrawn' then
    raise exception 'Drivers may only withdraw their own pending offers'
      using errcode = '42501';
  end if;

  new.responded_at := coalesce(new.responded_at, pg_catalog.now());
  return new;
end;
$$;

create trigger trg_protect_ride_offer_integrity
before insert or update on public.ride_offers
for each row execute function app_security.protect_ride_offer_integrity();

-- Append-only guard for ride_events and admin_audit_logs.
create or replace function app_security.prevent_append_only_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Table % is append-only; % is not permitted', tg_table_name, tg_op
    using errcode = '42501';
end;
$$;

create trigger trg_ride_events_append_only
before update or delete on public.ride_events
for each row execute function app_security.prevent_append_only_mutation();

create trigger trg_admin_audit_logs_append_only
before update or delete on public.admin_audit_logs
for each row execute function app_security.prevent_append_only_mutation();

-- Automatically record admin JWT mutations on privileged status tables into admin_audit_logs.
-- Note: service_role operations with auth.uid() IS NULL must insert admin_audit_logs explicitly.
create or replace function app_security.audit_privileged_status_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid;
  v_role text;
begin
  v_actor := auth.uid();
  if v_actor is null then
    return new;
  end if;

  v_role := nullif(app_security.staff_role(), '');
  if v_role is null then
    return new;
  end if;

  if tg_table_name = 'profiles' and (
    new.passenger_verification_status is distinct from old.passenger_verification_status
    or new.driver_verification_status is distinct from old.driver_verification_status
    or new.is_suspended is distinct from old.is_suspended
  ) then
    insert into public.admin_audit_logs (actor_id, actor_role, action, target_table, target_id, metadata)
    values (
      v_actor,
      v_role,
      'profile_privileged_update',
      'profiles',
      new.id,
      jsonb_build_object(
        'passenger_verification_status', new.passenger_verification_status,
        'driver_verification_status', new.driver_verification_status,
        'is_suspended', new.is_suspended
      )
    );
  elsif tg_table_name = 'vehicles' and new.approval_status is distinct from old.approval_status then
    insert into public.admin_audit_logs (actor_id, actor_role, action, target_table, target_id, metadata)
    values (
      v_actor,
      v_role,
      'vehicle_approval_update',
      'vehicles',
      new.id,
      jsonb_build_object('from', old.approval_status, 'to', new.approval_status)
    );
  elsif tg_table_name = 'identity_verifications' and new.status is distinct from old.status then
    insert into public.admin_audit_logs (actor_id, actor_role, action, target_table, target_id, metadata)
    values (
      v_actor,
      v_role,
      'identity_verification_update',
      'identity_verifications',
      new.id,
      jsonb_build_object('from', old.status, 'to', new.status)
    );
  elsif tg_table_name = 'driver_documents' and new.status is distinct from old.status then
    insert into public.admin_audit_logs (actor_id, actor_role, action, target_table, target_id, metadata)
    values (
      v_actor,
      v_role,
      'driver_document_update',
      'driver_documents',
      new.id,
      jsonb_build_object('from', old.status, 'to', new.status)
    );
  end if;

  return new;
end;
$$;

create trigger trg_audit_profiles_privileged_update
after update on public.profiles
for each row execute function app_security.audit_privileged_status_change();

create trigger trg_audit_vehicles_approval_update
after update on public.vehicles
for each row execute function app_security.audit_privileged_status_change();

create trigger trg_audit_identity_verifications_update
after update on public.identity_verifications
for each row execute function app_security.audit_privileged_status_change();

create trigger trg_audit_driver_documents_update
after update on public.driver_documents
for each row execute function app_security.audit_privileged_status_change();

-- Geospatial helper 1: check whether a coordinate falls inside an active service zone.
create or replace function public.is_point_in_active_service_zone(
  p_lon double precision,
  p_lat double precision
)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select sz.id
  from public.service_zones sz
  where sz.is_active = true
    and p_lon between -180 and 180
    and p_lat between -90 and 90
    and extensions.ST_Intersects(
      sz.boundary,
      extensions.ST_SetSRID(extensions.ST_MakePoint(p_lon, p_lat), 4326)::extensions.geography
    )
  limit 1;
$$;

revoke all on function public.is_point_in_active_service_zone(double precision, double precision) from public, anon;
grant execute on function public.is_point_in_active_service_zone(double precision, double precision) to authenticated;

-- Geospatial helper 2: server-only nearby driver matching (never exposed directly to clients).
create or replace function app_security.find_nearby_available_drivers(
  p_pickup extensions.geography,
  p_vehicle_type public.vehicle_type,
  p_service_zone_id uuid,
  p_radius_meters double precision default 5000
)
returns table (
  driver_id uuid,
  vehicle_id uuid,
  distance_meters double precision
)
language sql
stable
security definer
set search_path = ''
as $$
  select
    da.driver_id,
    da.active_vehicle_id as vehicle_id,
    extensions.ST_Distance(dl.location, p_pickup) as distance_meters
  from public.driver_availability da
  join public.profiles p on p.id = da.driver_id
  join public.vehicles v on v.id = da.active_vehicle_id
  join public.driver_locations dl on dl.driver_id = da.driver_id
  where da.is_online = true
    and da.service_zone_id = p_service_zone_id
    and p.driver_verification_status = 'approved'
    and p.is_suspended = false
    and v.approval_status = 'approved'
    and v.is_active = true
    and v.vehicle_type = p_vehicle_type
    and dl.recorded_at >= pg_catalog.now() - interval '5 minutes'
    and not exists (
      select 1
      from public.rides r
      where r.assigned_driver_id = da.driver_id
        and r.status in ('DRIVER_SELECTED', 'DRIVER_EN_ROUTE', 'DRIVER_ARRIVED', 'RIDE_STARTED')
    )
    and extensions.ST_DWithin(dl.location, p_pickup, p_radius_meters)
  order by distance_meters asc;
$$;

revoke all on function app_security.find_nearby_available_drivers(
  extensions.geography,
  public.vehicle_type,
  uuid,
  double precision
) from public, anon, authenticated;

-- Private storage bucket for identity and vehicle verification documents.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'identity-documents',
  'identity-documents',
  false,
  10485760,
  array['image/jpeg', 'image/png', 'image/webp', 'application/pdf']
)
on conflict (id) do update
set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Private storage RLS policies (owner folder <uid>/... without path traversal, and admin read/delete only).
create policy "identity_docs_owner_insert"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'identity-documents'
  and (storage.foldername(name))[1] = auth.uid()::text
  and name !~ '(^|/)\.\.(/|$)'
  and name !~ '/$'
  and (owner is null or owner = auth.uid())
);

create policy "identity_docs_owner_or_admin_select"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'identity-documents'
  and (
    (storage.foldername(name))[1] = auth.uid()::text
    or app_security.is_admin()
  )
);

create policy "identity_docs_owner_or_admin_delete"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'identity-documents'
  and (
    (
      (storage.foldername(name))[1] = auth.uid()::text
      and (owner is null or owner = auth.uid())
    )
    or app_security.is_admin()
  )
);
