-- Preserve the application policy version in every administrator decision audit event.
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

    if v_application_policy_version is distinct from v_policy_version then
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

alter function public.review_passenger_verification(
  uuid, public.verification_status, text
) owner to postgres;
revoke all on function public.review_passenger_verification(
  uuid, public.verification_status, text
) from public, anon, service_role, authenticated;
grant execute on function public.review_passenger_verification(
  uuid, public.verification_status, text
) to authenticated;
