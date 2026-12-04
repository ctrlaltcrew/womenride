-- Phase 2.2: Trusted manual driver verification workflow.

create unique index idx_identity_verifications_one_active_driver
  on public.identity_verifications (user_id)
  where target_role = 'driver'
    and status in ('pending', 'under_review', 'approved', 'suspended');

create unique index idx_driver_documents_verification_type
  on public.driver_documents (verification_id, document_type)
  where verification_id is not null;

-- Application and document writes must use the validated RPCs below.
revoke insert, update on public.identity_verifications from authenticated;
revoke insert, update on public.driver_documents from authenticated;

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
  and exists (
    select 1
    from public.identity_verifications iv
    where iv.user_id = auth.uid()
      and iv.target_role = 'driver'
      and iv.status = 'pending'
      and iv.id::text = (storage.foldername(name))[2]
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
    app_security.is_admin()
    or (
      (storage.foldername(name))[1] = auth.uid()::text
      and (owner is null or owner = auth.uid())
      and not exists (
        select 1
        from public.driver_documents dd
        join public.identity_verifications iv on iv.id = dd.verification_id
        where dd.storage_bucket = storage.objects.bucket_id
          and dd.storage_path = storage.objects.name
          and iv.status in ('under_review', 'approved', 'suspended')
      )
    )
  )
);

-- Branch by table before touching table-specific trigger fields.
create or replace function app_security.audit_privileged_status_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_role text;
begin
  if v_actor is null then
    return new;
  end if;

  v_role := nullif(app_security.staff_role(), '');
  if v_role is null then
    return new;
  end if;

  if tg_table_name = 'profiles' then
    if new.passenger_verification_status is distinct from old.passenger_verification_status
       or new.driver_verification_status is distinct from old.driver_verification_status
       or new.is_suspended is distinct from old.is_suspended then
      insert into public.admin_audit_logs (actor_id, actor_role, action, target_table, target_id, metadata)
      values (
        v_actor,
        v_role,
        'profile_privileged_update',
        'profiles',
        new.id,
        pg_catalog.jsonb_build_object(
          'passenger_verification_status', new.passenger_verification_status,
          'driver_verification_status', new.driver_verification_status,
          'is_suspended', new.is_suspended
        )
      );
    end if;
  elsif tg_table_name = 'vehicles' then
    if new.approval_status is distinct from old.approval_status then
      insert into public.admin_audit_logs (actor_id, actor_role, action, target_table, target_id, metadata)
      values (
        v_actor,
        v_role,
        'vehicle_approval_update',
        'vehicles',
        new.id,
        pg_catalog.jsonb_build_object('from', old.approval_status, 'to', new.approval_status)
      );
    end if;
  elsif tg_table_name = 'identity_verifications' then
    if new.status is distinct from old.status then
      insert into public.admin_audit_logs (actor_id, actor_role, action, target_table, target_id, metadata)
      values (
        v_actor,
        v_role,
        'identity_verification_update',
        'identity_verifications',
        new.id,
        pg_catalog.jsonb_build_object('from', old.status, 'to', new.status)
      );
    end if;
  elsif tg_table_name = 'driver_documents' then
    if new.status is distinct from old.status then
      insert into public.admin_audit_logs (actor_id, actor_role, action, target_table, target_id, metadata)
      values (
        v_actor,
        v_role,
        'driver_document_update',
        'driver_documents',
        new.id,
        pg_catalog.jsonb_build_object('from', old.status, 'to', new.status)
      );
    end if;
  end if;

  return new;
end;
$$;

create or replace function public.start_driver_application()
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver_status public.verification_status;
  v_is_suspended boolean;
  v_verification_id uuid;
begin
  if v_user_id is null or coalesce(auth.role(), '') <> 'authenticated' then
    raise exception 'Authenticated driver account required' using errcode = '42501';
  end if;

  select p.driver_verification_status, p.is_suspended
  into v_driver_status, v_is_suspended
  from public.profiles p
  where p.id = v_user_id
  for update;

  if not found or v_is_suspended then
    raise exception 'Driver application is not available for this account' using errcode = '42501';
  end if;

  if v_driver_status not in ('unverified', 'rejected') then
    raise exception 'Driver is not eligible to start an application' using errcode = '55000';
  end if;

  if exists (
    select 1
    from public.identity_verifications iv
    where iv.user_id = v_user_id
      and iv.target_role = 'driver'
      and iv.status in ('pending', 'under_review', 'approved', 'suspended')
  ) then
    raise exception 'An active driver application already exists' using errcode = '23505';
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
    'driver',
    'pending',
    'manual_review',
    'manual-review-v1'
  )
  returning id into v_verification_id;

  return v_verification_id;
end;
$$;

create or replace function public.attach_driver_document(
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
  v_document_id uuid;
begin
  if v_user_id is null or coalesce(auth.role(), '') <> 'authenticated' then
    raise exception 'Authenticated driver account required' using errcode = '42501';
  end if;

  if p_document_type is null
     or p_document_type not in ('cnic_front', 'cnic_back', 'driving_license', 'vehicle_registration') then
    raise exception 'Unsupported driver document type' using errcode = '22023';
  end if;

  if p_mime_type is null
     or p_mime_type not in ('image/jpeg', 'image/png', 'image/webp', 'application/pdf')
     or p_byte_size is null
     or p_byte_size <= 0
     or p_byte_size > 10485760 then
    raise exception 'Invalid document metadata' using errcode = '22023';
  end if;

  if p_storage_path is null
     or p_verification_id is null
     or pg_catalog.left(
       p_storage_path,
       pg_catalog.char_length(v_user_id::text || '/' || p_verification_id::text || '/')
     ) <> (v_user_id::text || '/' || p_verification_id::text || '/')
     or nullif(split_part(p_storage_path, '/', 3), '') is null
     or p_storage_path ~ '(^|/)\.\.(/|$)'
     or p_storage_path ~ '/$' then
    raise exception 'Document path is not scoped to this application' using errcode = '42501';
  end if;

  perform 1
  from public.identity_verifications iv
  where iv.id = p_verification_id
    and iv.user_id = v_user_id
    and iv.target_role = 'driver'
    and iv.status = 'pending'
  for update;

  if not found then
    raise exception 'Pending driver application not found' using errcode = '42501';
  end if;

  if not exists (
    select 1
    from storage.objects so
    where so.bucket_id = 'identity-documents'
      and so.name = p_storage_path
      and (so.owner is null or so.owner = v_user_id)
  ) then
    raise exception 'Owned private document object not found' using errcode = '42501';
  end if;

  insert into public.driver_documents as existing (
    driver_id,
    verification_id,
    document_type,
    storage_bucket,
    storage_path,
    mime_type,
    byte_size,
    status
  )
  values (
    v_user_id,
    p_verification_id,
    p_document_type,
    'identity-documents',
    p_storage_path,
    p_mime_type,
    p_byte_size,
    'pending'
  )
  on conflict (verification_id, document_type) where verification_id is not null
  do update set
    storage_path = excluded.storage_path,
    mime_type = excluded.mime_type,
    byte_size = excluded.byte_size,
    status = 'pending',
    reviewed_by = null,
    reviewed_at = null,
    rejection_reason = null
  where existing.status = 'pending'
  returning existing.id into v_document_id;

  if v_document_id is null then
    raise exception 'Document cannot be changed after review begins' using errcode = '55000';
  end if;

  return v_document_id;
end;
$$;

create or replace function public.submit_driver_application(p_verification_id uuid)
returns public.verification_status
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_document_count integer;
begin
  if v_user_id is null or coalesce(auth.role(), '') <> 'authenticated' then
    raise exception 'Authenticated driver account required' using errcode = '42501';
  end if;

  perform 1
  from public.identity_verifications iv
  where iv.id = p_verification_id
    and iv.user_id = v_user_id
    and iv.target_role = 'driver'
    and iv.status = 'pending'
  for update;

  if not found then
    raise exception 'Pending driver application not found' using errcode = '42501';
  end if;

  select count(*)
  into v_document_count
  from public.driver_documents dd
  where dd.verification_id = p_verification_id
    and dd.driver_id = v_user_id
    and dd.status = 'pending'
    and dd.document_type = any (
      array['cnic_front', 'cnic_back', 'driving_license', 'vehicle_registration']::text[]
    )
    and exists (
      select 1
      from storage.objects so
      where so.bucket_id = dd.storage_bucket
        and so.name = dd.storage_path
        and (so.owner is null or so.owner = v_user_id)
    );

  if v_document_count <> 4 then
    raise exception 'All required owned document objects must be attached before submission'
      using errcode = '23514';
  end if;

  update public.identity_verifications
  set status = 'under_review'
  where id = p_verification_id
    and user_id = v_user_id;

  return 'under_review'::public.verification_status;
end;
$$;

create or replace function public.review_driver_application(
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
  v_driver_id uuid;
  v_old_status public.verification_status;
  v_profile_status public.verification_status;
  v_is_suspended boolean;
  v_required_document_status public.verification_status;
  v_document_count integer;
  v_action text;
  v_reason text := nullif(pg_catalog.btrim(p_reason), '');
begin
  if v_actor_id is null
     or coalesce(auth.role(), '') <> 'authenticated'
     or not app_security.is_admin() then
    raise exception 'Admin authorization required' using errcode = '42501';
  end if;

  if p_decision is null or p_decision not in ('approved', 'rejected', 'suspended') then
    raise exception 'Unsupported verification decision' using errcode = '22023';
  end if;

  if v_reason is null or pg_catalog.char_length(v_reason) > 1000 then
    raise exception 'A decision reason of at most 1000 characters is required'
      using errcode = '22023';
  end if;

  select iv.user_id
  into v_driver_id
  from public.identity_verifications iv
  where iv.id = p_verification_id
    and iv.target_role = 'driver';

  if not found then
    raise exception 'Driver application not found' using errcode = '42501';
  end if;

  if v_driver_id = v_actor_id then
    raise exception 'Administrators cannot review their own driver application'
      using errcode = '42501';
  end if;

  select p.driver_verification_status, p.is_suspended
  into v_profile_status, v_is_suspended
  from public.profiles p
  where p.id = v_driver_id
  for update;

  select iv.status
  into v_old_status
  from public.identity_verifications iv
  where iv.id = p_verification_id
    and iv.user_id = v_driver_id
    and iv.target_role = 'driver'
  for update;

  if not found then
    raise exception 'Driver application not found' using errcode = '42501';
  end if;

  if not (
    (v_old_status = 'under_review' and p_decision in ('approved', 'rejected'))
    or (v_old_status = 'approved' and p_decision = 'suspended')
    or (v_old_status = 'suspended' and p_decision = 'approved')
  ) then
    raise exception 'Invalid driver verification state transition' using errcode = '55000';
  end if;

  if (v_old_status = 'under_review' and v_profile_status not in ('unverified', 'rejected'))
     or (v_old_status = 'approved' and v_profile_status <> 'approved')
     or (v_old_status = 'suspended' and v_profile_status <> 'suspended') then
    raise exception 'Driver profile and application statuses are inconsistent'
      using errcode = '55000';
  end if;

  if p_decision = 'approved' then
    if v_is_suspended then
      raise exception 'An account-suspended user cannot be approved as a driver'
        using errcode = '55000';
    end if;

    v_required_document_status := case
      when v_old_status = 'under_review' then 'pending'::public.verification_status
      else 'approved'::public.verification_status
    end;

    select count(*)
    into v_document_count
    from public.driver_documents dd
    where dd.verification_id = p_verification_id
      and dd.driver_id = v_driver_id
      and dd.status = v_required_document_status
      and dd.document_type = any (
        array['cnic_front', 'cnic_back', 'driving_license', 'vehicle_registration']::text[]
      )
      and exists (
        select 1
        from storage.objects so
        where so.bucket_id = dd.storage_bucket
          and so.name = dd.storage_path
          and (so.owner is null or so.owner = v_driver_id)
      );

    if v_document_count <> 4 then
      raise exception 'Required private document objects are missing or incomplete'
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
    update public.driver_documents
    set status = p_decision,
        reviewed_by = v_actor_id,
        reviewed_at = pg_catalog.now(),
        rejection_reason = case when p_decision = 'rejected' then v_reason else null end
    where verification_id = p_verification_id;
  end if;

  update public.profiles
  set driver_verification_status = p_decision
  where id = v_driver_id;

  v_action := case
    when v_old_status = 'suspended' and p_decision = 'approved'
      then 'driver_verification_reinstated'
    else 'driver_verification_' || p_decision::text
  end;

  insert into public.admin_audit_logs (
    actor_id,
    actor_role,
    action,
    target_table,
    target_id,
    metadata
  )
  values (
    v_actor_id,
    app_security.staff_role(),
    v_action,
    'identity_verifications',
    p_verification_id,
    jsonb_build_object(
      'from', v_old_status::text,
      'to', p_decision::text,
      'reason', v_reason,
      'eligibility_policy_version', 'manual-review-v1'
    )
  );
end;
$$;

alter function public.start_driver_application() owner to postgres;
alter function public.attach_driver_document(uuid, text, text, text, integer) owner to postgres;
alter function public.submit_driver_application(uuid) owner to postgres;
alter function public.review_driver_application(uuid, public.verification_status, text) owner to postgres;

revoke all on function public.start_driver_application() from public, anon, service_role;
revoke all on function public.attach_driver_document(uuid, text, text, text, integer)
  from public, anon, service_role;
revoke all on function public.submit_driver_application(uuid) from public, anon, service_role;
revoke all on function public.review_driver_application(uuid, public.verification_status, text)
  from public, anon, service_role;

grant execute on function public.start_driver_application() to authenticated;
grant execute on function public.attach_driver_document(uuid, text, text, text, integer)
  to authenticated;
grant execute on function public.submit_driver_application(uuid) to authenticated;
grant execute on function public.review_driver_application(uuid, public.verification_status, text)
  to authenticated;
