-- Phase 2.4: Secure, manual passenger verification.

create table app_security.passenger_verification_policy (
  singleton boolean primary key default true check (singleton),
  enabled boolean not null default false,
  policy_version text,
  required_document_types text[] not null default '{}'::text[],
  retention_policy_version text,
  retention_interval interval,
  constraint chk_passenger_verification_policy_complete
    check (
      not enabled
      or (
        nullif(pg_catalog.btrim(policy_version), '') is not null
        and pg_catalog.cardinality(required_document_types) > 0
        and pg_catalog.array_position(required_document_types, null) is null
        and nullif(pg_catalog.btrim(retention_policy_version), '') is not null
        and retention_interval is not null
        and retention_interval > interval '0'
      )
    ),
  constraint chk_passenger_verification_policy_retention
    check (retention_interval is null or retention_interval > interval '0')
);

insert into app_security.passenger_verification_policy (singleton)
values (true)
on conflict (singleton) do nothing;

alter table app_security.passenger_verification_policy enable row level security;
revoke all on table app_security.passenger_verification_policy
  from public, anon, authenticated, service_role;

-- This transaction-scoped capability lets only the private workflow move a
-- passenger profile into pending or under_review. Clients cannot issue it.
create table app_security.passenger_profile_status_changes (
  backend_pid integer not null,
  transaction_id bigint not null,
  profile_id uuid not null,
  new_status public.verification_status not null
    check (new_status in ('pending', 'under_review')),
  primary key (backend_pid, transaction_id, profile_id)
);

alter table app_security.passenger_profile_status_changes enable row level security;
revoke all on table app_security.passenger_profile_status_changes
  from public, anon, authenticated, service_role;

create table app_security.passenger_document_validation_receipts (
  id uuid primary key default gen_random_uuid(),
  passenger_id uuid not null references public.profiles(id) on delete cascade,
  verification_id uuid not null references public.identity_verifications(id) on delete cascade,
  document_type text not null,
  storage_path text not null unique,
  mime_type text not null
    check (mime_type in ('image/jpeg', 'image/png', 'image/webp', 'application/pdf')),
  byte_size integer not null check (byte_size > 0 and byte_size <= 10485760),
  content_sha256 text not null check (content_sha256 ~ '^[0-9a-f]{64}$'),
  validated_at timestamptz not null default pg_catalog.now(),
  expires_at timestamptz not null default (pg_catalog.now() + interval '5 minutes'),
  constraint chk_passenger_validation_receipt_expiry
    check (expires_at > validated_at)
);

alter table app_security.passenger_document_validation_receipts enable row level security;
revoke all on table app_security.passenger_document_validation_receipts
  from public, anon, authenticated, service_role;

create table public.passenger_documents (
  id uuid primary key default gen_random_uuid(),
  passenger_id uuid not null references public.profiles(id) on delete cascade,
  verification_id uuid not null references public.identity_verifications(id) on delete cascade,
  document_type text not null
    check (document_type ~ '^[a-z][a-z0-9_]{1,63}$'),
  storage_bucket text not null default 'identity-documents'
    check (storage_bucket = 'identity-documents'),
  storage_path text not null unique check (
    storage_path ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/passenger/[a-z][a-z0-9_]{1,63}/[A-Za-z0-9._-]{1,128}$'
    and storage_path !~ '(^|/)\.\.(/|$)'
  ),
  mime_type text not null
    check (mime_type in ('image/jpeg', 'image/png', 'image/webp', 'application/pdf')),
  byte_size integer not null check (byte_size > 0 and byte_size <= 10485760),
  status public.verification_status not null default 'pending',
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz,
  rejection_reason text,
  retention_delete_after timestamptz not null,
  created_at timestamptz not null default pg_catalog.now(),
  updated_at timestamptz not null default pg_catalog.now(),
  constraint uq_passenger_documents_verification_type
    unique (verification_id, document_type)
);

create index idx_passenger_documents_passenger_created
  on public.passenger_documents (passenger_id, created_at desc);
create index idx_passenger_documents_verification_status
  on public.passenger_documents (verification_id, status);

create trigger trg_passenger_documents_updated_at
before update on public.passenger_documents
for each row execute function public.set_updated_at();

alter table public.passenger_documents enable row level security;
revoke all on public.passenger_documents from public, anon, authenticated, service_role;
grant select on public.passenger_documents to authenticated;

create policy passenger_documents_select_owner_or_admin
on public.passenger_documents
for select to authenticated
using (passenger_id = auth.uid() or app_security.is_admin());

create unique index idx_identity_verifications_one_active_passenger
  on public.identity_verifications (user_id)
  where target_role = 'passenger'
    and status in ('pending', 'under_review', 'approved', 'suspended');

create or replace function app_security.is_passenger_document_object(p_object_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_object_name is not null
    and pg_catalog.array_length(pg_catalog.string_to_array(p_object_name, '/'), 1) = 5
    and pg_catalog.split_part(p_object_name, '/', 3) = 'passenger'
    and not exists (
      select 1
      from public.identity_verifications iv
      where iv.id::text = pg_catalog.split_part(p_object_name, '/', 2)
        and iv.user_id::text = pg_catalog.split_part(p_object_name, '/', 1)
        and iv.target_role = 'driver'
    );
$$;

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
      from app_security.passenger_document_validation_receipts receipt
      where receipt.storage_path = p_object_name
        and receipt.expires_at > pg_catalog.now()
    );
$$;

alter function app_security.is_passenger_document_object(text) owner to postgres;
alter function app_security.can_upload_passenger_document(uuid, uuid, text) owner to postgres;
alter function app_security.can_delete_passenger_document(uuid, text) owner to postgres;

revoke all on function app_security.is_passenger_document_object(text)
  from public, anon, authenticated, service_role;
revoke all on function app_security.can_upload_passenger_document(uuid, uuid, text)
  from public, anon, authenticated, service_role;
revoke all on function app_security.can_delete_passenger_document(uuid, text)
  from public, anon, authenticated, service_role;

create or replace function app_security.protect_profile_privileged_fields()
returns trigger
language plpgsql
security definer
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
     and new.driver_verification_status is not distinct from old.driver_verification_status
     and new.is_suspended is not distinct from old.is_suspended then
    delete from app_security.passenger_profile_status_changes token
    where token.backend_pid = pg_catalog.pg_backend_pid()
      and token.transaction_id = pg_catalog.txid_current()
      and token.profile_id = new.id
      and token.new_status = new.passenger_verification_status;

    if found then
      return new;
    end if;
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

alter function app_security.protect_profile_privileged_fields() owner to postgres;
revoke all on function app_security.protect_profile_privileged_fields()
  from public, anon, authenticated, service_role;

create or replace function app_security.set_passenger_verification_profile_status(
  p_profile_id uuid,
  p_status public.verification_status
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_status not in ('pending', 'under_review') then
    raise exception 'Unsupported applicant profile status'
      using errcode = '22023';
  end if;

  insert into app_security.passenger_profile_status_changes (
    backend_pid,
    transaction_id,
    profile_id,
    new_status
  )
  values (
    pg_catalog.pg_backend_pid(),
    pg_catalog.txid_current(),
    p_profile_id,
    p_status
  );

  update public.profiles
  set passenger_verification_status = p_status
  where id = p_profile_id;

  if not found then
    raise exception 'Passenger profile not found'
      using errcode = '42501';
  end if;
end;
$$;

alter function app_security.set_passenger_verification_profile_status(uuid, public.verification_status)
  owner to postgres;
revoke all on function app_security.set_passenger_verification_profile_status(uuid, public.verification_status)
  from public, anon, authenticated, service_role;

create or replace function app_security.is_passenger_verification_policy_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from app_security.passenger_verification_policy p
    where p.singleton
      and p.enabled
      and nullif(pg_catalog.btrim(p.policy_version), '') is not null
      and pg_catalog.cardinality(p.required_document_types) > 0
      and nullif(pg_catalog.btrim(p.retention_policy_version), '') is not null
      and p.retention_interval > interval '0'
  );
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
    and policy.enabled;

  if not found
     or not app_security.is_passenger_verification_policy_enabled()
     or p_document_type <> all (v_required_document_types)
     or v_application_policy_version is distinct from v_policy_version then
    raise exception 'Passenger document policy is not enabled for this document type'
      using errcode = '55000';
  end if;

  delete from app_security.passenger_document_validation_receipts receipt
  where receipt.expires_at <= pg_catalog.now();

  if not exists (
    select 1
    from public.identity_verifications iv
    where iv.id = p_verification_id
      and iv.eligibility_policy_version = v_policy_version
  ) then
    raise exception 'Passenger application uses a different eligibility policy'
      using errcode = '55000';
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
end;
$$;

alter function public.record_passenger_document_validation(
  uuid, uuid, text, text, text, integer, text
) owner to postgres;
revoke all on function public.record_passenger_document_validation(
  uuid, uuid, text, text, text, integer, text
) from public, anon, authenticated, service_role;
grant execute on function public.record_passenger_document_validation(
  uuid, uuid, text, text, text, integer, text
) to service_role;

create or replace function public.start_passenger_verification()
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile_status public.verification_status;
  v_is_suspended boolean;
  v_policy_version text;
  v_verification_id uuid;
begin
  if v_user_id is null or coalesce(auth.role(), '') <> 'authenticated' then
    raise exception 'Authenticated passenger account required'
      using errcode = '42501';
  end if;

  select profile.passenger_verification_status, profile.is_suspended
  into v_profile_status, v_is_suspended
  from public.profiles profile
  where profile.id = v_user_id
  for update;

  if not found or v_is_suspended then
    raise exception 'Passenger verification is unavailable for this account'
      using errcode = '42501';
  end if;

  select policy.policy_version
  into v_policy_version
  from app_security.passenger_verification_policy policy
  where policy.singleton
    and policy.enabled
    and nullif(pg_catalog.btrim(policy.policy_version), '') is not null
    and pg_catalog.cardinality(policy.required_document_types) > 0
    and nullif(pg_catalog.btrim(policy.retention_policy_version), '') is not null
    and policy.retention_interval > interval '0';

  if not found then
    raise exception 'Passenger verification is disabled until eligibility and retention policies are approved'
      using errcode = '55000';
  end if;

  if v_profile_status = 'pending' then
    select iv.id
    into v_verification_id
    from public.identity_verifications iv
    where iv.user_id = v_user_id
      and iv.target_role = 'passenger'
      and iv.status = 'pending'
    order by iv.created_at desc
    limit 1;

    if found then
      return v_verification_id;
    end if;
    raise exception 'Passenger profile and application state are inconsistent'
      using errcode = '55000';
  end if;

  if v_profile_status not in ('unverified', 'rejected') then
    raise exception 'Passenger is not eligible to start an application'
      using errcode = '55000';
  end if;

  insert into public.identity_verifications (
    user_id,
    target_role,
    status,
    method,
    eligibility_policy_version
  )
  values (
    v_user_id,
    'passenger',
    'pending',
    'manual_review',
    v_policy_version
  )
  returning id into v_verification_id;

  perform app_security.set_passenger_verification_profile_status(
    v_user_id,
    'pending'
  );

  insert into public.admin_audit_logs (
    actor_id, actor_role, action, target_table, target_id, metadata
  )
  values (
    v_user_id,
    'passenger',
    'passenger_verification_started',
    'identity_verifications',
    v_verification_id,
    pg_catalog.jsonb_build_object('eligibility_policy_version', v_policy_version)
  );

  return v_verification_id;
end;
$$;

create or replace function public.attach_passenger_document(
  p_verification_id uuid,
  p_document_type text,
  p_storage_path text,
  p_mime_type text,
  p_byte_size integer
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile_status public.verification_status;
  v_is_suspended boolean;
  v_receipt app_security.passenger_document_validation_receipts%rowtype;
  v_document_id uuid;
  v_policy_version text;
  v_application_policy_version text;
  v_retention_interval interval;
  v_storage_metadata jsonb;
begin
  if v_user_id is null or coalesce(auth.role(), '') <> 'authenticated' then
    raise exception 'Authenticated passenger account required'
      using errcode = '42501';
  end if;

  select profile.passenger_verification_status, profile.is_suspended
  into v_profile_status, v_is_suspended
  from public.profiles profile
  where profile.id = v_user_id
  for update;

  if not found or v_is_suspended or v_profile_status <> 'pending' then
    raise exception 'A pending passenger application is required'
      using errcode = '42501';
  end if;

  perform 1
  from public.identity_verifications iv
  where iv.id = p_verification_id
    and iv.user_id = v_user_id
    and iv.target_role = 'passenger'
    and iv.status = 'pending'
  for update;

  if not found then
    raise exception 'Pending passenger application not found'
      using errcode = '42501';
  end if;

  select receipt.*
  into v_receipt
  from app_security.passenger_document_validation_receipts receipt
  where receipt.passenger_id = v_user_id
    and receipt.verification_id = p_verification_id
    and receipt.document_type = p_document_type
    and receipt.storage_path = p_storage_path
    and receipt.mime_type = p_mime_type
    and receipt.byte_size = p_byte_size
    and receipt.expires_at > pg_catalog.now()
  for update;

  if not found then
    raise exception 'Document has not passed trusted content validation'
      using errcode = '42501';
  end if;

  select policy.policy_version, policy.retention_interval
  into v_policy_version, v_retention_interval
  from app_security.passenger_verification_policy policy
  where policy.singleton
    and policy.enabled;

  if not found
     or not app_security.is_passenger_verification_policy_enabled() then
    raise exception 'Passenger retention policy is not configured'
      using errcode = '55000';
  end if;

  select iv.eligibility_policy_version
  into v_application_policy_version
  from public.identity_verifications iv
  where iv.id = p_verification_id;

  if v_application_policy_version is distinct from v_policy_version then
    raise exception 'Passenger application uses a different eligibility policy'
      using errcode = '55000';
  end if;

  select so.metadata
  into v_storage_metadata
  from storage.objects so
  where so.bucket_id = 'identity-documents'
    and so.name = v_receipt.storage_path
    and (so.owner is null or so.owner = v_user_id);

  if not found
     or v_storage_metadata ->> 'mimetype' is distinct from v_receipt.mime_type
     or v_storage_metadata ->> 'size' !~ '^[0-9]+$'
     or (v_storage_metadata ->> 'size')::bigint is distinct from v_receipt.byte_size::bigint then
    raise exception 'Owned private document object no longer matches validated content'
      using errcode = '42501';
  end if;

  insert into public.passenger_documents (
    passenger_id,
    verification_id,
    document_type,
    storage_bucket,
    storage_path,
    mime_type,
    byte_size,
    status,
    retention_delete_after
  )
  values (
    v_user_id,
    p_verification_id,
    p_document_type,
    'identity-documents',
    v_receipt.storage_path,
    v_receipt.mime_type,
    v_receipt.byte_size,
    'pending',
    pg_catalog.now() + v_retention_interval
  )
  returning id into v_document_id;

  delete from app_security.passenger_document_validation_receipts
  where id = v_receipt.id;

  insert into public.admin_audit_logs (
    actor_id, actor_role, action, target_table, target_id, metadata
  )
  values (
    v_user_id,
    'passenger',
    'passenger_document_attached',
    'passenger_documents',
    v_document_id,
    pg_catalog.jsonb_build_object(
      'verification_id', p_verification_id,
      'document_type', p_document_type
    )
  );

  return v_document_id;
end;
$$;

create or replace function public.submit_passenger_verification(
  p_verification_id uuid
)
returns public.verification_status
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile_status public.verification_status;
  v_is_suspended boolean;
  v_policy_version text;
  v_required_document_types text[];
  v_document_count integer;
begin
  if v_user_id is null or coalesce(auth.role(), '') <> 'authenticated' then
    raise exception 'Authenticated passenger account required'
      using errcode = '42501';
  end if;

  select profile.passenger_verification_status, profile.is_suspended
  into v_profile_status, v_is_suspended
  from public.profiles profile
  where profile.id = v_user_id
  for update;

  if not found or v_is_suspended or v_profile_status <> 'pending' then
    raise exception 'A pending passenger application is required'
      using errcode = '42501';
  end if;

  perform 1
  from public.identity_verifications iv
  where iv.id = p_verification_id
    and iv.user_id = v_user_id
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
    and policy.enabled;

  if not found
     or not app_security.is_passenger_verification_policy_enabled()
     or not exists (
       select 1
       from public.identity_verifications iv
       where iv.id = p_verification_id
         and iv.eligibility_policy_version = v_policy_version
     ) then
    raise exception 'Passenger verification policy is disabled or has changed'
      using errcode = '55000';
  end if;

  select pg_catalog.count(*)
  into v_document_count
  from public.passenger_documents pd
  join storage.objects so
    on so.bucket_id = pd.storage_bucket
   and so.name = pd.storage_path
  where pd.verification_id = p_verification_id
    and pd.passenger_id = v_user_id
    and pd.status = 'pending'
    and (so.owner is null or so.owner = v_user_id)
    and pd.document_type = any (v_required_document_types);

  if v_document_count <> pg_catalog.cardinality(v_required_document_types)
     or exists (
       select required.document_type
       from pg_catalog.unnest(v_required_document_types) as required(document_type)
       except
       select pd.document_type
       from public.passenger_documents pd
       join storage.objects so
         on so.bucket_id = pd.storage_bucket
        and so.name = pd.storage_path
       where pd.verification_id = p_verification_id
         and pd.passenger_id = v_user_id
         and pd.status = 'pending'
         and (so.owner is null or so.owner = v_user_id)
     ) then
    raise exception 'All required, owned document objects must be validated and attached before submission'
      using errcode = '23514';
  end if;

  update public.identity_verifications
  set status = 'under_review'
  where id = p_verification_id
    and user_id = v_user_id
    and target_role = 'passenger';

  perform app_security.set_passenger_verification_profile_status(
    v_user_id,
    'under_review'
  );

  insert into public.admin_audit_logs (
    actor_id, actor_role, action, target_table, target_id, metadata
  )
  values (
    v_user_id,
    'passenger',
    'passenger_verification_submitted',
    'identity_verifications',
    p_verification_id,
    pg_catalog.jsonb_build_object('eligibility_policy_version', v_policy_version)
  );

  return 'under_review'::public.verification_status;
end;
$$;

create or replace function public.review_passenger_verification(
  p_verification_id uuid,
  p_decision public.verification_status,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_id uuid := auth.uid();
  v_passenger_id uuid;
  v_old_status public.verification_status;
  v_profile_status public.verification_status;
  v_is_suspended boolean;
  v_application_policy_version text;
  v_policy_version text;
  v_required_document_types text[];
  v_required_document_status public.verification_status;
  v_document_count integer;
  v_reason text := nullif(pg_catalog.btrim(p_reason), '');
  v_action text;
begin
  if v_actor_id is null
     or coalesce(auth.role(), '') <> 'authenticated'
     or not app_security.is_admin() then
    raise exception 'Admin authorization required'
      using errcode = '42501';
  end if;

  if p_decision is null or p_decision not in ('approved', 'rejected', 'suspended') then
    raise exception 'Unsupported verification decision'
      using errcode = '22023';
  end if;

  if v_reason is null or pg_catalog.char_length(v_reason) > 1000 then
    raise exception 'A decision reason of at most 1000 characters is required'
      using errcode = '22023';
  end if;

  select iv.user_id, iv.eligibility_policy_version
  into v_passenger_id, v_application_policy_version
  from public.identity_verifications iv
  where iv.id = p_verification_id
    and iv.target_role = 'passenger';

  if not found then
    raise exception 'Passenger application not found'
      using errcode = '42501';
  end if;

  if v_passenger_id = v_actor_id then
    raise exception 'Administrators cannot review their own passenger application'
      using errcode = '42501';
  end if;

  select profile.passenger_verification_status, profile.is_suspended
  into v_profile_status, v_is_suspended
  from public.profiles profile
  where profile.id = v_passenger_id
  for update;

  select iv.status
  into v_old_status
  from public.identity_verifications iv
  where iv.id = p_verification_id
    and iv.user_id = v_passenger_id
    and iv.target_role = 'passenger'
  for update;

  if not found then
    raise exception 'Passenger application not found'
      using errcode = '42501';
  end if;

  if not (
    (v_old_status = 'under_review' and p_decision in ('approved', 'rejected'))
    or (v_old_status = 'approved' and p_decision = 'suspended')
    or (v_old_status = 'suspended' and p_decision = 'approved')
  ) then
    raise exception 'Invalid passenger verification state transition'
      using errcode = '55000';
  end if;

  if (v_old_status = 'under_review' and v_profile_status <> 'under_review')
     or (v_old_status = 'approved' and v_profile_status <> 'approved')
     or (v_old_status = 'suspended' and v_profile_status <> 'suspended') then
    raise exception 'Passenger profile and application statuses are inconsistent'
      using errcode = '55000';
  end if;

  if p_decision = 'approved' then
    if v_is_suspended then
      raise exception 'An account-suspended user cannot be approved as a passenger'
        using errcode = '55000';
    end if;

    select policy.policy_version, policy.required_document_types
    into v_policy_version, v_required_document_types
    from app_security.passenger_verification_policy policy
    where policy.singleton
      and policy.enabled
      and app_security.is_passenger_verification_policy_enabled();

    if not found then
      raise exception 'Passenger verification policy is not enabled'
        using errcode = '55000';
    end if;

    if not exists (
      select 1
      from public.identity_verifications iv
      where iv.id = p_verification_id
        and iv.eligibility_policy_version = v_policy_version
    ) then
      raise exception 'Passenger application uses a different eligibility policy'
        using errcode = '55000';
    end if;

    v_required_document_status := case
      when v_old_status = 'under_review' then 'pending'::public.verification_status
      else 'approved'::public.verification_status
    end;

    select pg_catalog.count(*)
    into v_document_count
    from public.passenger_documents pd
    join storage.objects so
      on so.bucket_id = pd.storage_bucket
     and so.name = pd.storage_path
    where pd.verification_id = p_verification_id
      and pd.passenger_id = v_passenger_id
      and pd.status = v_required_document_status
      and pd.document_type = any (v_required_document_types)
      and (so.owner is null or so.owner = v_passenger_id);

    if v_document_count <> pg_catalog.cardinality(v_required_document_types) then
      raise exception 'Required private passenger documents are missing or incomplete'
        using errcode = '23514';
    end if;
  end if;

  update public.identity_verifications
  set status = p_decision,
      reviewed_by = v_actor_id,
      reviewed_at = pg_catalog.now(),
      rejection_reason = case when p_decision = 'rejected' then v_reason else null end
  where id = p_verification_id;

  if p_decision in ('approved', 'rejected') then
    update public.passenger_documents
    set status = p_decision,
        reviewed_by = v_actor_id,
        reviewed_at = pg_catalog.now(),
        rejection_reason = case when p_decision = 'rejected' then v_reason else null end
    where verification_id = p_verification_id;
  end if;

  update public.profiles
  set passenger_verification_status = p_decision
  where id = v_passenger_id;

  v_action := case
    when v_old_status = 'suspended' and p_decision = 'approved'
      then 'passenger_verification_reinstated'
    else 'passenger_verification_' || p_decision::text
  end;

  insert into public.admin_audit_logs (
    actor_id, actor_role, action, target_table, target_id, metadata
  )
  values (
    v_actor_id,
    app_security.staff_role(),
    v_action,
    'identity_verifications',
    p_verification_id,
    pg_catalog.jsonb_build_object(
      'from', v_old_status::text,
      'to', p_decision::text,
      'reason', v_reason,
      'eligibility_policy_version', v_application_policy_version
    )
  );
end;
$$;

create or replace function public.record_passenger_document_access(p_document_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_id uuid := auth.uid();
  v_passenger_id uuid;
  v_verification_id uuid;
  v_storage_bucket text;
  v_storage_path text;
begin
  if v_actor_id is null
     or coalesce(auth.role(), '') <> 'authenticated'
     or not app_security.is_admin() then
    raise exception 'Admin authorization required'
      using errcode = '42501';
  end if;

  select pd.passenger_id, pd.verification_id, pd.storage_bucket, pd.storage_path
  into v_passenger_id, v_verification_id, v_storage_bucket, v_storage_path
  from public.passenger_documents pd
  join public.identity_verifications iv
    on iv.id = pd.verification_id
  where pd.id = p_document_id
    and iv.target_role = 'passenger'
    and iv.status = 'under_review'
    and pd.status = 'pending';

  if not found then
    raise exception 'Reviewable passenger document not found'
      using errcode = '42501';
  end if;

  if v_actor_id = v_passenger_id then
    raise exception 'Administrators cannot access their own passenger document'
      using errcode = '42501';
  end if;

  if not exists (
    select 1
    from storage.objects so
    where so.bucket_id = v_storage_bucket
      and so.name = v_storage_path
      and (so.owner is null or so.owner = v_passenger_id)
  ) then
    raise exception 'Passenger document object is unavailable'
      using errcode = '42501';
  end if;

  insert into public.admin_audit_logs (
    actor_id, actor_role, action, target_table, target_id, metadata
  )
  values (
    v_actor_id,
    app_security.staff_role(),
    'passenger_document_access_authorized',
    'passenger_documents',
    p_document_id,
    pg_catalog.jsonb_build_object(
      'verification_id', v_verification_id,
      'purpose', 'verification_review',
      'signed_url_ttl_seconds', 60
    )
  );

  return pg_catalog.jsonb_build_object(
    'storage_bucket', v_storage_bucket,
    'storage_path', v_storage_path
  );
end;
$$;

alter function public.start_passenger_verification() owner to postgres;
alter function public.attach_passenger_document(uuid, text, text, text, integer) owner to postgres;
alter function public.submit_passenger_verification(uuid) owner to postgres;
alter function public.review_passenger_verification(uuid, public.verification_status, text)
  owner to postgres;
alter function public.record_passenger_document_access(uuid) owner to postgres;

revoke all on function public.start_passenger_verification()
  from public, anon, service_role, authenticated;
revoke all on function public.attach_passenger_document(uuid, text, text, text, integer)
  from public, anon, service_role, authenticated;
revoke all on function public.submit_passenger_verification(uuid)
  from public, anon, service_role, authenticated;
revoke all on function public.review_passenger_verification(uuid, public.verification_status, text)
  from public, anon, service_role, authenticated;
revoke all on function public.record_passenger_document_access(uuid)
  from public, anon, service_role, authenticated;

grant execute on function public.start_passenger_verification() to authenticated;
grant execute on function public.attach_passenger_document(uuid, text, text, text, integer)
  to authenticated;
grant execute on function public.submit_passenger_verification(uuid) to authenticated;
grant execute on function public.review_passenger_verification(uuid, public.verification_status, text)
  to authenticated;
grant execute on function public.record_passenger_document_access(uuid) to authenticated;

grant execute on function app_security.is_passenger_document_object(text)
  to authenticated;
grant execute on function app_security.can_upload_passenger_document(uuid, uuid, text)
  to authenticated;
grant execute on function app_security.can_delete_passenger_document(uuid, text)
  to authenticated;

revoke all on function app_security.is_passenger_verification_policy_enabled()
  from public, anon, authenticated, service_role;

drop policy if exists identity_docs_owner_insert on storage.objects;
create policy identity_docs_owner_insert
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'identity-documents'
  and (storage.foldername(name))[1] = auth.uid()::text
  and name !~ '(^|/)\.\.(/|$)'
  and name !~ '/$'
  and (owner is null or owner = auth.uid())
  and (
    exists (
      select 1
      from public.identity_verifications iv
      where iv.user_id = auth.uid()
        and iv.target_role = 'driver'
        and iv.status = 'pending'
        and iv.id::text = (storage.foldername(name))[2]
    )
    or app_security.can_upload_passenger_document(
      auth.uid(),
      nullif((storage.foldername(name))[2], '')::uuid,
      name
    )
  )
);

drop policy if exists "identity_docs_owner_or_admin_select" on storage.objects;
create policy identity_docs_owner_or_admin_select
on storage.objects
for select
to authenticated
using (
  bucket_id = 'identity-documents'
  and (
    (storage.foldername(name))[1] = auth.uid()::text
    or (
      app_security.is_admin()
      and not app_security.is_passenger_document_object(name)
    )
  )
);

drop policy if exists identity_docs_owner_or_admin_delete on storage.objects;
create policy identity_docs_owner_or_admin_delete
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'identity-documents'
  and (
    (
      app_security.is_admin()
      and not app_security.is_passenger_document_object(name)
    )
    or (
      (storage.foldername(name))[1] = auth.uid()::text
      and (owner is null or owner = auth.uid())
      and (
        (
          not app_security.is_passenger_document_object(name)
          and not exists (
            select 1
            from public.driver_documents dd
            join public.identity_verifications iv on iv.id = dd.verification_id
            where dd.storage_bucket = storage.objects.bucket_id
              and dd.storage_path = storage.objects.name
              and iv.status in ('under_review', 'approved', 'suspended')
          )
        )
        or app_security.can_delete_passenger_document(auth.uid(), name)
      )
    )
  )
);
