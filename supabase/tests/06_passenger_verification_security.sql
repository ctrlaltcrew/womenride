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
    return;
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
end;
$$;

create or replace function pg_temp.prepare_passenger_document(
  p_user_id uuid,
  p_verification_id uuid
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_source_path text := p_user_id::text || '/' || p_verification_id::text
    || '/passenger/synthetic_identity_document/source.pdf';
  v_path text := p_user_id::text || '/' || p_verification_id::text
    || '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000003.pdf';
  v_previous_claims text := current_setting('request.jwt.claims', true);
begin
  insert into storage.objects (bucket_id, name, owner, metadata)
  values (
    'identity-documents',
    v_source_path,
    p_user_id,
    pg_catalog.jsonb_build_object('mimetype', 'application/pdf', 'size', '8')
  );

  perform set_config(
    'request.jwt.claims',
    pg_catalog.jsonb_build_object('role', 'service_role')::text,
    true
  );
  perform public.reserve_passenger_document_validation(
    p_user_id,
    p_verification_id,
    'synthetic_identity_document',
    v_path
  );
  insert into storage.objects (bucket_id, name, owner, metadata)
  values (
    'identity-documents',
    v_path,
    null,
    pg_catalog.jsonb_build_object('mimetype', 'application/pdf', 'size', '8')
  );
  perform public.record_passenger_document_validation(
    p_user_id,
    p_verification_id,
    'synthetic_identity_document',
    v_path,
    'application/pdf',
    8,
    'b3cc0475bb78a5026098858e9889acf666d31062d513d303314eca31d36e72f2'
  );

  perform set_config(
    'request.jwt.claims',
    pg_catalog.jsonb_build_object(
      'sub', p_user_id::text,
      'role', 'authenticated',
      'app_metadata', '{}'::jsonb,
      'user_metadata', '{}'::jsonb
    )::text,
    true
  );
  perform public.attach_passenger_document(
    p_verification_id,
    'synthetic_identity_document',
    v_path,
    'application/pdf',
    8
  );
  delete from storage.objects
  where bucket_id = 'identity-documents'
    and name = v_source_path;
  perform set_config('request.jwt.claims', coalesce(v_previous_claims, ''), true);

  return v_path;
end;
$$;

insert into auth.users (id, email)
values
  ('63000000-0000-4000-8000-000000000001', 'passenger_verification_a@test.local'),
  ('63000000-0000-4000-8000-000000000002', 'passenger_verification_b@test.local'),
  ('63000000-0000-4000-8000-000000000003', 'passenger_verification_suspended@test.local'),
  ('63000000-0000-4000-8000-000000000004', 'passenger_verification_admin@test.local'),
  ('63000000-0000-4000-8000-000000000005', 'passenger_verification_driver@test.local');

select pg_temp.act_as('authenticated', '63000000-0000-4000-8000-000000000001');
select throws_ok(
  $$select public.start_passenger_verification()$$,
  '55000',
  null,
  'Passenger verification fails closed while the policy is not configured'
);
reset role;
select set_config('request.jwt.claims', '{}', true);

update public.profiles
set driver_verification_status = 'approved'
where id in (
  '63000000-0000-4000-8000-000000000001',
  '63000000-0000-4000-8000-000000000005'
);

update app_security.passenger_verification_policy
set enabled = true,
    policy_version = 'synthetic-test-v1',
    required_document_types = array['synthetic_identity_document'],
    retention_policy_version = 'synthetic-test-retention-v1',
    retention_interval = interval '1 day'
where singleton;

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
  'Synthetic tariff fixture for passenger verification tests'
)
on conflict (key) do update
set value = excluded.value,
    is_public = excluded.is_public,
    description = excluded.description;

select ok(
  (select relrowsecurity from pg_class where oid = 'public.passenger_documents'::regclass),
  'RLS is enabled on passenger document metadata'
);
select is(
  (select public from storage.buckets where id = 'identity-documents'),
  false,
  'Identity documents remain in a private bucket'
);
select ok(
  not has_table_privilege('authenticated', 'public.passenger_documents', 'INSERT')
  and not has_table_privilege('authenticated', 'public.passenger_documents', 'UPDATE'),
  'Clients cannot directly create or alter passenger document metadata'
);
select ok(
  not has_table_privilege('authenticated', 'public.identity_verifications', 'INSERT')
  and not has_table_privilege('authenticated', 'public.identity_verifications', 'UPDATE'),
  'Clients cannot directly create or alter verification applications'
);
select ok(
  not has_table_privilege('authenticated', 'app_security.passenger_document_validation_receipts', 'SELECT'),
  'Clients cannot read server-only document validation receipts'
);
select ok(
  not has_function_privilege(
    'authenticated',
    'public.record_passenger_document_validation(uuid,uuid,text,text,text,integer,text)',
    'EXECUTE'
  ),
  'Authenticated clients cannot forge trusted document validation receipts'
);
select ok(
  not has_table_privilege(
    'authenticated',
    'app_security.passenger_document_validation_reservations',
    'SELECT,INSERT,UPDATE,DELETE'
  ),
  'Clients cannot read or manipulate server-side validation reservations'
);
select ok(
  has_function_privilege(
    'service_role',
    'public.reserve_passenger_document_validation(uuid,uuid,text,text)',
    'EXECUTE'
  )
  and not has_function_privilege(
    'authenticated',
    'public.reserve_passenger_document_validation(uuid,uuid,text,text)',
    'EXECUTE'
  ),
  'Only the trusted validation service can reserve an immutable document path'
);
select ok(
  not has_function_privilege(
    'anon',
    'public.start_passenger_verification()',
    'EXECUTE'
  ),
  'Anonymous clients cannot execute passenger verification RPCs'
);
select is(
  (select enabled from app_security.passenger_verification_policy where singleton),
  true,
  'Synthetic fixture policy is enabled only inside this rolled-back test'
);

select pg_temp.act_as('anon', null);
select throws_ok(
  $$select public.start_passenger_verification()$$,
  '42501',
  null,
  'Anonymous application start is rejected'
);
reset role;

select pg_temp.act_as('authenticated', '63000000-0000-4000-8000-000000000001');
select is(
  (select passenger_verification_status::text from public.profiles where id = auth.uid()),
  'unverified',
  'New passenger profiles begin unverified'
);
select throws_ok(
  $$update public.profiles set passenger_verification_status = 'approved' where id = auth.uid()$$,
  '42501',
  null,
  'Applicants cannot directly set their passenger verification status'
);
select lives_ok(
  $$select public.start_passenger_verification()$$,
  'An authenticated passenger can start an application when policy is enabled'
);
select is(
  (select passenger_verification_status::text from public.profiles where id = auth.uid()),
  'pending',
  'Starting an application sets the profile status to pending'
);
select is(
  (select status::text from public.identity_verifications
   where user_id = auth.uid() and target_role = 'passenger'),
  'pending',
  'The application is created pending and role-specific'
);
select is(
  (select method from public.identity_verifications
   where user_id = auth.uid() and target_role = 'passenger'),
  'manual_review',
  'The application records manual review without claiming official verification'
);
select throws_ok(
  $$
    select public.submit_passenger_verification(
      (select id from public.identity_verifications
       where user_id = auth.uid() and target_role = 'passenger')
    )
  $$,
  '23514',
  null,
  'Submission is rejected when required evidence is missing'
);
select throws_ok(
  $$insert into public.passenger_documents
    (passenger_id, verification_id, document_type, storage_path, mime_type,
     byte_size, retention_delete_after)
    values (auth.uid(), gen_random_uuid(), 'synthetic_identity_document',
      'forged/path', 'application/pdf', 8, now() + interval '1 day')$$,
  '42501',
  null,
  'Applicants cannot insert document metadata directly'
);
select throws_ok(
  $$update public.identity_verifications
    set status = 'approved'
    where user_id = auth.uid() and target_role = 'passenger'$$,
  '42501',
  null,
  'Applicants cannot approve their own verification application'
);

select pg_temp.prepare_passenger_document(
  '63000000-0000-4000-8000-000000000001',
  (select id from public.identity_verifications
   where user_id = '63000000-0000-4000-8000-000000000001'
     and target_role = 'passenger')
);
select is(
  (select count(*)::integer from public.passenger_documents
   where passenger_id = auth.uid()),
  1,
  'The owner can read only attached document metadata for their application'
);
select lives_ok(
  $$
    select public.submit_passenger_verification(
      (select id from public.identity_verifications
       where user_id = auth.uid() and target_role = 'passenger')
    )
  $$,
  'A passenger can submit after the required synthetic evidence is attached'
);
select is(
  (select passenger_verification_status::text from public.profiles where id = auth.uid()),
  'under_review',
  'Submission advances the profile to under_review'
);
select is(
  (select status::text from public.identity_verifications
   where user_id = auth.uid() and target_role = 'passenger'),
  'under_review',
  'Submission advances the application to under_review'
);
select throws_ok(
  $$
    insert into storage.objects (bucket_id, name, owner, metadata)
    values (
      'identity-documents',
      auth.uid()::text || '/' ||
        (select id::text from public.identity_verifications
         where user_id = auth.uid() and target_role = 'passenger') ||
        '/passenger/synthetic_identity_document/replacement.pdf',
      auth.uid(),
      '{"mimetype":"application/pdf","size":"8"}'::jsonb
    )
  $$,
  '42501',
  null,
  'Submitted applicants cannot upload replacement evidence'
);
select lives_ok(
  $$
    delete from storage.objects
    where bucket_id = 'identity-documents'
      and name = '63000000-0000-4000-8000-000000000001/' ||
        (select id::text from public.identity_verifications
         where user_id = auth.uid() and target_role = 'passenger') ||
        '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000003.pdf'
  $$,
  'A passenger cannot delete a submitted document'
);
select is(
  (select count(*)::integer from storage.objects
   where bucket_id = 'identity-documents'
     and name = '63000000-0000-4000-8000-000000000001/' ||
       (select id::text from public.identity_verifications
        where user_id = '63000000-0000-4000-8000-000000000001'
          and target_role = 'passenger') ||
       '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000003.pdf'),
  1,
  'Submitted document remains available to the authorized workflow'
);
select throws_ok(
  $$
    select public.create_ride_request(
      73.0479, 33.6844, 'Synthetic pickup', 73.0650, 33.6950,
      'Synthetic destination', 'car', 10000, 'cash', 'passenger-not-approved'
    )
  $$,
  '42501',
  null,
  'Phase 2.3 ride creation rejects a passenger before approval'
);
reset role;

select pg_temp.act_as('anon', null);
select is(
  (select count(*)::integer from storage.objects
   where bucket_id = 'identity-documents'
     and name like '63000000-0000-4000-8000-000000000001/%'),
  0,
  'Anonymous users cannot access passenger documents'
);
reset role;

select pg_temp.act_as(
  'authenticated',
  '63000000-0000-4000-8000-000000000001',
  '{}'::jsonb,
  '{"staff_role":"admin"}'::jsonb
);
select is(
  app_security.is_admin(),
  false,
  'A forged user_metadata administrator claim grants no authority'
);
select throws_ok(
  $$
    select public.review_passenger_verification(
      (select id from public.identity_verifications where user_id = auth.uid()),
      'approved',
      'forged review'
    )
  $$,
  '42501',
  null,
  'Forged user_metadata cannot authorize an administrator decision'
);
reset role;

select pg_temp.act_as(
  'authenticated',
  '63000000-0000-4000-8000-000000000004',
  '{"staff_role":"admin"}'::jsonb
);
select lives_ok(
  $$select public.start_passenger_verification()$$,
  'An administrator account may also hold a separate passenger application'
);
select throws_ok(
  $$
    select public.review_passenger_verification(
      (select id from public.identity_verifications
       where user_id = auth.uid() and target_role = 'passenger'),
      'approved',
      'self review'
    )
  $$,
  '42501',
  null,
  'An administrator cannot review their own application'
);
select is(
  (select count(*)::integer from storage.objects
   where bucket_id = 'identity-documents'
     and name = '63000000-0000-4000-8000-000000000001/' ||
       (select id::text from public.identity_verifications
        where user_id = '63000000-0000-4000-8000-000000000001'
          and target_role = 'passenger') ||
       '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000003.pdf'),
  0,
  'An administrator cannot directly read a passenger document through Storage RLS'
);
select lives_ok(
  $$
    select public.record_passenger_document_access(
      (select id from public.passenger_documents
       where passenger_id = '63000000-0000-4000-8000-000000000001')
    )
  $$,
  'An authorized administrator can record access to a reviewable document'
);
select lives_ok(
  $$
    select public.review_passenger_verification(
      (select id from public.identity_verifications
       where user_id = '63000000-0000-4000-8000-000000000001'
         and target_role = 'passenger'),
      'approved',
      'Synthetic manual review approved'
    )
  $$,
  'An administrator can approve a complete application'
);
select is(
  (select passenger_verification_status::text from public.profiles
   where id = '63000000-0000-4000-8000-000000000001'),
  'approved',
  'Approval updates the passenger eligibility source of truth'
);
select is(
  (select status::text from public.passenger_documents
   where passenger_id = '63000000-0000-4000-8000-000000000001'),
  'approved',
  'Approval records the document decision'
);
select is(
  (select driver_verification_status::text from public.profiles
   where id = '63000000-0000-4000-8000-000000000001'),
  'approved',
  'Passenger verification does not alter independent driver verification'
);
select lives_ok(
  $$
    select public.review_passenger_verification(
      (select id from public.identity_verifications
       where user_id = '63000000-0000-4000-8000-000000000001'
         and target_role = 'passenger'),
      'suspended',
      'Synthetic passenger-only suspension'
    )
  $$,
  'An administrator can suspend passenger verification independently'
);
select is(
  (select passenger_verification_status::text from public.profiles
   where id = '63000000-0000-4000-8000-000000000001'),
  'suspended',
  'Passenger verification suspension updates only the passenger status'
);
select is(
  (select is_suspended from public.profiles
   where id = '63000000-0000-4000-8000-000000000001'),
  false,
  'Passenger verification suspension does not set global account suspension'
);
select lives_ok(
  $$
    select public.review_passenger_verification(
      (select id from public.identity_verifications
       where user_id = '63000000-0000-4000-8000-000000000001'
         and target_role = 'passenger'),
      'approved',
      'Synthetic passenger reinstatement'
    )
  $$,
  'An administrator can reinstate a passenger after passenger-only suspension'
);
select is(
  (select passenger_verification_status::text from public.profiles
   where id = '63000000-0000-4000-8000-000000000001'),
  'approved',
  'Reinstatement restores passenger eligibility'
);
select is(
  (select driver_verification_status::text from public.profiles
   where id = '63000000-0000-4000-8000-000000000001'),
  'approved',
  'Passenger reinstatement preserves independent driver verification'
);
select ok(
  exists (
    select 1 from public.admin_audit_logs
    where target_table = 'identity_verifications'
      and target_id = (
        select id from public.identity_verifications
        where user_id = '63000000-0000-4000-8000-000000000001'
          and target_role = 'passenger'
      )
      and action = 'passenger_verification_approved'
      and metadata ->> 'reason' = 'Synthetic manual review approved'
      and metadata ->> 'eligibility_policy_version' = 'synthetic-test-v1'
  ),
  'Approval, reason, and application policy version are transactionally audited'
);
reset role;

select pg_temp.act_as('authenticated', '63000000-0000-4000-8000-000000000001');
select lives_ok(
  $$
    select public.create_ride_request(
      73.0479, 33.6844, 'Synthetic pickup', 73.0650, 33.6950,
      'Synthetic destination', 'car', 10000, 'cash', 'passenger-approved-ride'
    )
  $$,
  'Phase 2.3 ride creation accepts the passenger after approval'
);
reset role;

select set_config('request.jwt.claims', '{}', true);
insert into auth.users (id, email)
values ('63000000-0000-4000-8000-000000000006', 'passenger_verification_missing_profile@test.local');
delete from public.profiles where id = '63000000-0000-4000-8000-000000000006';
select pg_temp.act_as('authenticated', '63000000-0000-4000-8000-000000000006');
select throws_ok(
  $$select public.start_passenger_verification()$$,
  '42501',
  null,
  'An authenticated account without a passenger profile cannot apply'
);
reset role;

select set_config('request.jwt.claims', '{}', true);
update public.profiles
set is_suspended = true
where id = '63000000-0000-4000-8000-000000000003';
select pg_temp.act_as('authenticated', '63000000-0000-4000-8000-000000000003');
select throws_ok(
  $$select public.start_passenger_verification()$$,
  '42501',
  null,
  'A globally suspended account cannot start passenger verification'
);
reset role;

select pg_temp.act_as('authenticated', '63000000-0000-4000-8000-000000000002');
select lives_ok(
  $$select public.start_passenger_verification()$$,
  'A separate passenger can start a distinct application'
);
select is(
  (select count(*)::integer from public.passenger_documents
   where passenger_id = '63000000-0000-4000-8000-000000000001'),
  0,
  'A passenger cannot read another passenger document metadata'
);
select lives_ok(
  $$
    insert into storage.objects (bucket_id, name, owner, metadata)
    values (
      'identity-documents',
      '63000000-0000-4000-8000-000000000002/' ||
        (select id::text from public.identity_verifications
         where user_id = '63000000-0000-4000-8000-000000000002'
           and target_role = 'passenger') ||
        '/passenger/synthetic_identity_document/upload-probe.pdf',
      auth.uid(),
      '{"mimetype":"application/pdf","size":"8"}'::jsonb
    )
  $$,
  'A passenger can upload only into their own pending application namespace'
);
select throws_ok(
  $$
    insert into storage.objects (bucket_id, name, owner, metadata)
    values (
      'identity-documents',
      '63000000-0000-4000-8000-000000000001/' ||
        (select id::text from public.identity_verifications
         where user_id = '63000000-0000-4000-8000-000000000001'
           and target_role = 'passenger') ||
        '/passenger/synthetic_identity_document/forged.pdf',
      '63000000-0000-4000-8000-000000000001',
      '{"mimetype":"application/pdf","size":"8"}'::jsonb
    )
  $$,
  '42501',
  null,
  'A passenger cannot upload into another passenger namespace'
);
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
set local role service_role;
select public.reserve_passenger_document_validation(
  '63000000-0000-4000-8000-000000000002',
  (select id from public.identity_verifications
   where user_id = '63000000-0000-4000-8000-000000000002'
     and target_role = 'passenger'),
  'synthetic_identity_document',
  '63000000-0000-4000-8000-000000000002/' ||
    (select id::text from public.identity_verifications
     where user_id = '63000000-0000-4000-8000-000000000002'
       and target_role = 'passenger') ||
    '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000004.pdf'
);
reset role;
select pg_temp.act_as('authenticated', '63000000-0000-4000-8000-000000000002');
select is(
  app_security.can_upload_passenger_document(
    auth.uid(),
    (select id from public.identity_verifications
     where user_id = auth.uid() and target_role = 'passenger'),
    auth.uid()::text || '/' ||
      (select id::text from public.identity_verifications
       where user_id = auth.uid() and target_role = 'passenger') ||
      '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000004.pdf'
  ),
  false,
  'A passenger cannot upload to a service-reserved validation path'
);
select is(
  app_security.can_delete_passenger_document(
    auth.uid(),
    auth.uid()::text || '/' ||
      (select id::text from public.identity_verifications
       where user_id = auth.uid() and target_role = 'passenger') ||
      '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000004.pdf'
  ),
  false,
  'A passenger cannot delete a service-reserved validation path'
);
select throws_ok(
  $$
    insert into storage.objects (bucket_id, name, owner, metadata)
    values (
      'identity-documents',
      auth.uid()::text || '/' ||
        (select id::text from public.identity_verifications
         where user_id = auth.uid() and target_role = 'passenger') ||
        '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000004.pdf',
      auth.uid(),
      '{"mimetype":"application/pdf","size":"8"}'::jsonb
    )
  $$,
  '42501',
  null,
  'Storage RLS rejects a passenger upload to a reserved validation path'
);
reset role;
select set_config('request.jwt.claims', '{}', true);
insert into storage.objects (bucket_id, name, owner, metadata)
values (
  'identity-documents',
  '63000000-0000-4000-8000-000000000002/' ||
    (select id::text from public.identity_verifications
     where user_id = '63000000-0000-4000-8000-000000000002'
       and target_role = 'passenger') ||
    '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000004.pdf',
  '63000000-0000-4000-8000-000000000002',
  '{"mimetype":"application/pdf","size":"8"}'::jsonb
);
select pg_temp.act_as('authenticated', '63000000-0000-4000-8000-000000000002');
select lives_ok(
  $$
    delete from storage.objects
    where bucket_id = 'identity-documents'
      and name = auth.uid()::text || '/' ||
        (select id::text from public.identity_verifications
         where user_id = auth.uid() and target_role = 'passenger') ||
        '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000004.pdf'
  $$,
  'Storage RLS rejects deletion of a reserved validation object'
);
select is(
  (select count(*)::integer from storage.objects
   where bucket_id = 'identity-documents'
     and name = '63000000-0000-4000-8000-000000000002/' ||
       (select id::text from public.identity_verifications
        where user_id = '63000000-0000-4000-8000-000000000002'
          and target_role = 'passenger') ||
       '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000004.pdf'),
  1,
  'Reserved validation object remains in storage after a passenger delete attempt'
);
reset role;
select set_config('request.jwt.claims', '{}', true);
delete from storage.objects
where bucket_id = 'identity-documents'
  and name = '63000000-0000-4000-8000-000000000002/' ||
    (select id::text from public.identity_verifications
     where user_id = '63000000-0000-4000-8000-000000000002'
       and target_role = 'passenger') ||
    '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000004.pdf';

select ok(
  has_function_privilege(
    'service_role',
    'public.abort_passenger_document_validation(uuid,uuid,text,text)',
    'EXECUTE'
  )
  and not has_function_privilege(
    'authenticated',
    'public.abort_passenger_document_validation(uuid,uuid,text,text)',
    'EXECUTE'
  )
  and not has_function_privilege(
    'anon',
    'public.abort_passenger_document_validation(uuid,uuid,text,text)',
    'EXECUTE'
  ),
  'Only the trusted validation service can abort an unattached validation reservation'
);

select set_config('request.jwt.claims', '{"role":"service_role"}', true);
set local role service_role;
select throws_ok(
  $$
    select public.abort_passenger_document_validation(
      '63000000-0000-4000-8000-000000000002',
      (select id from public.identity_verifications
       where user_id = '63000000-0000-4000-8000-000000000002'
         and target_role = 'passenger'),
      'synthetic_identity_document',
      '63000000-0000-4000-8000-000000000002/' ||
        (select id::text from public.identity_verifications
         where user_id = '63000000-0000-4000-8000-000000000002'
           and target_role = 'passenger') ||
        '/passenger/synthetic_identity_document/' ||
        'validated-ce000000-0000-4000-8000-000000000099.pdf/extra'
    )
  $$,
  '22023',
  null,
  'Abort rejects a path that does not match the complete generated object key'
);
select is(
  public.abort_passenger_document_validation(
    '63000000-0000-4000-8000-000000000002',
    (select id from public.identity_verifications
     where user_id = '63000000-0000-4000-8000-000000000002'
       and target_role = 'passenger'),
    'synthetic_identity_document',
    '63000000-0000-4000-8000-000000000002/' ||
      (select id::text from public.identity_verifications
       where user_id = '63000000-0000-4000-8000-000000000002'
         and target_role = 'passenger') ||
      '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000099.pdf'
  ),
  true,
  'Aborting a non-matching path is idempotent'
);
reset role;
select set_config('request.jwt.claims', '{}', true);
select is(
  (select count(*)::integer from app_security.passenger_document_validation_reservations
   where passenger_id = '63000000-0000-4000-8000-000000000002'),
  1,
  'Aborting a different path does not remove another active reservation'
);

select set_config('request.jwt.claims', '{"role":"service_role"}', true);
set local role service_role;
select is(
  public.abort_passenger_document_validation(
    '63000000-0000-4000-8000-000000000002',
    (select id from public.identity_verifications
     where user_id = '63000000-0000-4000-8000-000000000002'
       and target_role = 'passenger'),
    'synthetic_identity_document',
    '63000000-0000-4000-8000-000000000002/' ||
      (select id::text from public.identity_verifications
       where user_id = '63000000-0000-4000-8000-000000000002'
         and target_role = 'passenger') ||
      '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000004.pdf'
  ),
  true,
  'Aborting an unattached reservation releases it for immediate retry'
);
reset role;
select set_config('request.jwt.claims', '{}', true);
select is(
  (select count(*)::integer from app_security.passenger_document_validation_reservations
   where passenger_id = '63000000-0000-4000-8000-000000000002'),
  0,
  'Aborted unattached reservation is deleted'
);

select pg_temp.act_as('authenticated', '63000000-0000-4000-8000-000000000002');
select pg_temp.prepare_passenger_document(
  '63000000-0000-4000-8000-000000000002',
  (select id from public.identity_verifications
   where user_id = '63000000-0000-4000-8000-000000000002'
     and target_role = 'passenger')
);
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
set local role service_role;
select is(
  public.abort_passenger_document_validation(
    '63000000-0000-4000-8000-000000000002',
    (select id from public.identity_verifications
     where user_id = '63000000-0000-4000-8000-000000000002'
       and target_role = 'passenger'),
    'synthetic_identity_document',
    '63000000-0000-4000-8000-000000000002/' ||
      (select id::text from public.identity_verifications
       where user_id = '63000000-0000-4000-8000-000000000002'
         and target_role = 'passenger') ||
      '/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000003.pdf'
  ),
  false,
  'Aborting an already-attached validated document returns false without deleting it'
);
reset role;
select pg_temp.act_as('authenticated', '63000000-0000-4000-8000-000000000002');
select lives_ok(
  $$
    select public.submit_passenger_verification(
      (select id from public.identity_verifications
       where user_id = auth.uid() and target_role = 'passenger')
    )
  $$,
  'A second passenger can submit independently'
);
reset role;

select pg_temp.act_as(
  'authenticated',
  '63000000-0000-4000-8000-000000000004',
  '{"staff_role":"admin"}'::jsonb
);
select lives_ok(
  $$
    select public.review_passenger_verification(
      (select id from public.identity_verifications
       where user_id = '63000000-0000-4000-8000-000000000002'
         and target_role = 'passenger'),
      'rejected',
      'Synthetic evidence was insufficient'
    )
  $$,
  'An administrator can reject an application with a reason'
);
select is(
  (select passenger_verification_status::text from public.profiles
   where id = '63000000-0000-4000-8000-000000000002'),
  'rejected',
  'Rejection updates the passenger profile status'
);
select is(
  (select rejection_reason from public.identity_verifications
   where user_id = '63000000-0000-4000-8000-000000000002'
     and target_role = 'passenger'),
  'Synthetic evidence was insufficient',
  'The rejection reason is preserved in application history'
);
select is(
  (select count(*)::integer from public.passenger_documents
   where passenger_id = '63000000-0000-4000-8000-000000000002'
     and status = 'rejected'),
  1,
  'Rejection is recorded for the submitted document'
);
reset role;

select pg_temp.act_as('authenticated', '63000000-0000-4000-8000-000000000002');
select lives_ok(
  $$select public.start_passenger_verification()$$,
  'A rejected passenger can create a new application'
);
select is(
  (select count(*)::integer from public.identity_verifications
   where user_id = auth.uid() and target_role = 'passenger'),
  2,
  'Resubmission preserves the rejected application and creates a new history row'
);
reset role;

select pg_temp.act_as(
  'authenticated',
  '63000000-0000-4000-8000-000000000004',
  '{"staff_role":"admin"}'::jsonb
);
select throws_ok(
  $$
    select public.review_passenger_verification(
      (select id from public.identity_verifications
       where user_id = '63000000-0000-4000-8000-000000000002'
         and status = 'pending'),
      'approved',
      'invalid early approval'
    )
  $$,
  '55000',
  null,
  'An administrator cannot approve a pending unsubmitted application'
);
reset role;

select pg_temp.act_as('authenticated', '63000000-0000-4000-8000-000000000002');
select throws_ok(
  $$
    select public.review_passenger_verification(
      (select id from public.identity_verifications
       where user_id = auth.uid() and status = 'pending'),
      'approved',
      'invalid early approval'
    )
  $$,
  '42501',
  null,
  'A non-administrator cannot make a review decision'
);
reset role;

select ok(
  not has_table_privilege('authenticated', 'public.admin_audit_logs', 'UPDATE')
  and not has_table_privilege('authenticated', 'public.admin_audit_logs', 'DELETE'),
  'Clients cannot alter or delete verification audit history'
);
select ok(
  exists (
    select 1 from public.admin_audit_logs
    where action = 'passenger_verification_started'
      and target_table = 'identity_verifications'
  )
  and exists (
    select 1 from public.admin_audit_logs
    where action = 'passenger_verification_submitted'
      and target_table = 'identity_verifications'
  )
  and exists (
    select 1 from public.admin_audit_logs
    where action = 'passenger_verification_rejected'
      and target_table = 'identity_verifications'
  )
  and exists (
    select 1 from public.admin_audit_logs
    where action = 'passenger_document_access_authorized'
      and target_table = 'passenger_documents'
  ),
  'Application, submission, review, and document-access events are audited'
);

select * from finish();
rollback;
