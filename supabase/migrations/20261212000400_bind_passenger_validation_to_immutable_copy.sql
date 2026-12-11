create table app_security.passenger_document_validation_reservations (
  id uuid primary key default gen_random_uuid(),
  passenger_id uuid not null references public.profiles(id) on delete cascade,
  verification_id uuid not null references public.identity_verifications(id) on delete cascade,
  document_type text not null,
  storage_path text not null unique,
  created_at timestamptz not null default pg_catalog.now(),
  expires_at timestamptz not null default (pg_catalog.now() + interval '5 minutes'),
  constraint uq_passenger_document_validation_reservation_type
    unique (verification_id, document_type),
  constraint chk_passenger_document_validation_reservation_expiry
    check (expires_at > created_at)
);

alter table app_security.passenger_document_validation_reservations enable row level security;
revoke all on table app_security.passenger_document_validation_reservations
  from public, anon, authenticated, service_role;

create or replace function app_security.can_upload_passenger_document(
  p_user_id uuid,
  p_verification_id uuid,
  p_object_name text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() = p_user_id
    and coalesce(auth.role(), '') = 'authenticated'
    and p_object_name is not null
    and pg_catalog.array_length(pg_catalog.string_to_array(p_object_name, '/'), 1) = 5
    and pg_catalog.split_part(p_object_name, '/', 1) = p_user_id::text
    and pg_catalog.split_part(p_object_name, '/', 2) = p_verification_id::text
    and pg_catalog.split_part(p_object_name, '/', 3) = 'passenger'
    and pg_catalog.split_part(p_object_name, '/', 5) <> ''
    and p_object_name !~ '(^|/)\.\.(/|$)'
    and p_object_name !~ '/$'
    and not exists (
      select 1
      from app_security.passenger_document_validation_reservations reservation
      where reservation.storage_path = p_object_name
        and reservation.expires_at > pg_catalog.now()
    )
    and exists (
      select 1
      from app_security.passenger_verification_policy p
      join public.identity_verifications iv
        on iv.id = p_verification_id
      join public.profiles profile
        on profile.id = p_user_id
      where p.singleton
        and p.enabled
        and pg_catalog.split_part(p_object_name, '/', 4) = any (p.required_document_types)
        and iv.user_id = p_user_id
        and iv.target_role = 'passenger'
        and iv.status = 'pending'
        and profile.passenger_verification_status = 'pending'
        and profile.is_suspended = false
    );
$$;

create or replace function app_security.can_delete_passenger_document(
  p_user_id uuid,
  p_object_name text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() = p_user_id
    and coalesce(auth.role(), '') = 'authenticated'
    and app_security.is_passenger_document_object(p_object_name)
    and exists (
      select 1
      from public.identity_verifications iv
      join public.profiles profile on profile.id = iv.user_id
      where iv.id::text = pg_catalog.split_part(p_object_name, '/', 2)
        and iv.user_id = p_user_id
        and iv.target_role = 'passenger'
        and iv.status = 'pending'
        and profile.passenger_verification_status = 'pending'
        and profile.is_suspended = false
    )
    and not exists (
      select 1
      from public.passenger_documents pd
      where pd.storage_bucket = 'identity-documents'
        and pd.storage_path = p_object_name
    )
    and not exists (
      select 1
      from app_security.passenger_document_validation_reservations reservation
      where reservation.storage_path = p_object_name
        and reservation.expires_at > pg_catalog.now()
    )
    and not exists (
      select 1
      from app_security.passenger_document_validation_receipts receipt
      where receipt.storage_path = p_object_name
        and receipt.expires_at > pg_catalog.now()
    );
$$;

alter function app_security.can_upload_passenger_document(uuid, uuid, text)
  owner to postgres;
alter function app_security.can_delete_passenger_document(uuid, text)
  owner to postgres;
revoke all on function app_security.can_upload_passenger_document(uuid, uuid, text)
  from public, anon, authenticated, service_role;
revoke all on function app_security.can_delete_passenger_document(uuid, text)
  from public, anon, authenticated, service_role;
grant execute on function app_security.can_upload_passenger_document(uuid, uuid, text)
  to authenticated;
grant execute on function app_security.can_delete_passenger_document(uuid, text)
  to authenticated;

create or replace function public.reserve_passenger_document_validation(
  p_passenger_id uuid,
  p_verification_id uuid,
  p_document_type text,
  p_storage_path text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_application_policy_version text;
  v_policy_version text;
  v_required_document_types text[];
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted document validation service required'
      using errcode = '42501';
  end if;

  if p_passenger_id is null
     or p_verification_id is null
     or p_document_type is null
     or p_storage_path is null
     or pg_catalog.array_length(pg_catalog.string_to_array(p_storage_path, '/'), 1) <> 5
     or pg_catalog.split_part(p_storage_path, '/', 1) <> p_passenger_id::text
     or pg_catalog.split_part(p_storage_path, '/', 2) <> p_verification_id::text
     or pg_catalog.split_part(p_storage_path, '/', 3) <> 'passenger'
     or pg_catalog.split_part(p_storage_path, '/', 4) <> p_document_type
     or pg_catalog.split_part(p_storage_path, '/', 5) !~
       '^validated-[0-9a-f-]{36}\.(jpg|png|webp|pdf)$'
     or p_storage_path ~ '(^|/)\.\.(/|$)' then
    raise exception 'Passenger document validation reservation is invalid'
      using errcode = '22023';
  end if;

  perform 1
  from public.profiles profile
  where profile.id = p_passenger_id
    and profile.passenger_verification_status = 'pending'
    and profile.is_suspended = false
  for update;

  if not found then
    raise exception 'Pending passenger profile not found'
      using errcode = '42501';
  end if;

  select iv.eligibility_policy_version
  into v_application_policy_version
  from public.identity_verifications iv
  where iv.id = p_verification_id
    and iv.user_id = p_passenger_id
    and iv.target_role = 'passenger'
    and iv.status = 'pending'
  for update;

  if not found then
    raise exception 'Pending passenger application not found'
      using errcode = '42501';
  end if;

  select policy.policy_version, policy.required_document_types
  into v_policy_version, v_required_document_types
  from app_security.passenger_verification_policy policy
  where policy.singleton
    and policy.enabled
    and app_security.is_passenger_verification_policy_enabled();

  if not found
     or v_application_policy_version is distinct from v_policy_version
     or p_document_type <> all (v_required_document_types) then
    raise exception 'Passenger document policy is not enabled for this document type'
      using errcode = '55000';
  end if;

  delete from app_security.passenger_document_validation_reservations reservation
  where reservation.verification_id = p_verification_id
    and reservation.document_type = p_document_type
    and reservation.expires_at <= pg_catalog.now();

  if exists (
    select 1
    from storage.objects so
    where so.bucket_id = 'identity-documents'
      and so.name = p_storage_path
  ) then
    raise exception 'Reserved passenger document path is already occupied'
      using errcode = '23505';
  end if;

  if exists (
    select 1
    from app_security.passenger_document_validation_receipts receipt
    where receipt.verification_id = p_verification_id
      and receipt.document_type = p_document_type
      and receipt.expires_at > pg_catalog.now()
  ) or exists (
    select 1
    from public.passenger_documents document
    where document.verification_id = p_verification_id
      and document.document_type = p_document_type
  ) then
    raise exception 'A validation or attachment already exists for this document type'
      using errcode = '23505';
  end if;

  insert into app_security.passenger_document_validation_reservations (
    passenger_id,
    verification_id,
    document_type,
    storage_path
  )
  values (
    p_passenger_id,
    p_verification_id,
    p_document_type,
    p_storage_path
  );
end;
$$;

create or replace function public.record_passenger_document_validation(
  p_passenger_id uuid,
  p_verification_id uuid,
  p_document_type text,
  p_storage_path text,
  p_mime_type text,
  p_byte_size integer,
  p_content_sha256 text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_application_policy_version text;
  v_policy_version text;
  v_required_document_types text[];
  v_reservation app_security.passenger_document_validation_reservations%rowtype;
  v_metadata jsonb;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted document validation service required'
      using errcode = '42501';
  end if;

  if p_passenger_id is null
     or p_verification_id is null
     or p_document_type is null
     or p_storage_path is null
     or p_mime_type is null
     or p_mime_type not in ('image/jpeg', 'image/png', 'image/webp', 'application/pdf')
     or p_byte_size is null
     or p_byte_size <= 0
     or p_byte_size > 10485760
     or p_content_sha256 is null
     or p_content_sha256 !~ '^[0-9a-f]{64}$'
     or pg_catalog.array_length(pg_catalog.string_to_array(p_storage_path, '/'), 1) <> 5
     or pg_catalog.split_part(p_storage_path, '/', 1) <> p_passenger_id::text
     or pg_catalog.split_part(p_storage_path, '/', 2) <> p_verification_id::text
     or pg_catalog.split_part(p_storage_path, '/', 3) <> 'passenger'
     or pg_catalog.split_part(p_storage_path, '/', 4) <> p_document_type
     or pg_catalog.split_part(p_storage_path, '/', 5) = ''
     or p_storage_path ~ '(^|/)\.\.(/|$)'
     or p_storage_path ~ '/$' then
    raise exception 'Validated document metadata is invalid'
      using errcode = '22023';
  end if;

  perform 1
  from public.profiles profile
  where profile.id = p_passenger_id
    and profile.passenger_verification_status = 'pending'
    and profile.is_suspended = false
  for update;

  if not found then
    raise exception 'Pending passenger profile not found'
      using errcode = '42501';
  end if;

  select iv.eligibility_policy_version
  into v_application_policy_version
  from public.identity_verifications iv
  where iv.id = p_verification_id
    and iv.user_id = p_passenger_id
    and iv.target_role = 'passenger'
    and iv.status = 'pending'
  for update;

  if not found then
    raise exception 'Pending passenger application not found'
      using errcode = '42501';
  end if;

  select policy.policy_version, policy.required_document_types
  into v_policy_version, v_required_document_types
  from app_security.passenger_verification_policy policy
  where policy.singleton
    and policy.enabled
    and app_security.is_passenger_verification_policy_enabled();

  if not found
     or not app_security.is_passenger_verification_policy_enabled()
     or p_document_type <> all (v_required_document_types)
     or v_application_policy_version is distinct from v_policy_version then
    raise exception 'Passenger document policy is not enabled for this document type'
      using errcode = '55000';
  end if;

  select reservation.*
  into v_reservation
  from app_security.passenger_document_validation_reservations reservation
  where reservation.passenger_id = p_passenger_id
    and reservation.verification_id = p_verification_id
    and reservation.document_type = p_document_type
    and reservation.storage_path = p_storage_path
    and reservation.expires_at > pg_catalog.now()
  for update;

  if not found then
    raise exception 'Active server-side document reservation not found'
      using errcode = '42501';
  end if;

  select so.metadata
  into v_metadata
  from storage.objects so
  where so.bucket_id = 'identity-documents'
    and so.name = p_storage_path
    and (so.owner is null or so.owner = p_passenger_id);

  if not found
     or v_metadata ->> 'mimetype' is distinct from p_mime_type
     or v_metadata ->> 'size' !~ '^[0-9]+$'
     or (v_metadata ->> 'size')::bigint is distinct from p_byte_size::bigint then
    raise exception 'Stored object metadata does not match server-validated content'
      using errcode = '42501';
  end if;

  insert into app_security.passenger_document_validation_receipts (
    passenger_id,
    verification_id,
    document_type,
    storage_path,
    mime_type,
    byte_size,
    content_sha256
  )
  values (
    p_passenger_id,
    p_verification_id,
    p_document_type,
    p_storage_path,
    p_mime_type,
    p_byte_size,
    p_content_sha256
  );

  delete from app_security.passenger_document_validation_reservations
  where id = v_reservation.id;
end;
$$;

alter function public.reserve_passenger_document_validation(uuid, uuid, text, text)
  owner to postgres;
alter function public.record_passenger_document_validation(
  uuid, uuid, text, text, text, integer, text
) owner to postgres;
revoke all on function public.reserve_passenger_document_validation(uuid, uuid, text, text)
  from public, anon, authenticated, service_role;
revoke all on function public.record_passenger_document_validation(
  uuid, uuid, text, text, text, integer, text
) from public, anon, authenticated, service_role;
grant execute on function public.reserve_passenger_document_validation(uuid, uuid, text, text)
  to service_role;
grant execute on function public.record_passenger_document_validation(
  uuid, uuid, text, text, text, integer, text
) to service_role;
