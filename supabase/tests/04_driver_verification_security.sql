create extension if not exists pgtap with schema extensions;

begin;
set local search_path = public, extensions;

select plan(69);

create or replace function pg_temp.act_as(
  p_user_id uuid,
  p_app_metadata jsonb default '{}'::jsonb,
  p_user_metadata jsonb default '{}'::jsonb
)
returns void
language plpgsql
as $$
begin
  perform set_config(
    'request.jwt.claims',
    jsonb_build_object(
      'sub', p_user_id::text,
      'role', 'authenticated',
      'app_metadata', p_app_metadata,
      'user_metadata', p_user_metadata
    )::text,
    true
  );
  execute 'set local role authenticated';
end;
$$;

create or replace function pg_temp.attach_required_mock_documents()
returns void
language plpgsql
as $$
declare
  v_user_id uuid := auth.uid();
  v_verification_id uuid;
  v_path text;
  v_document record;
begin
  select iv.id
  into v_verification_id
  from public.identity_verifications iv
  where iv.user_id = v_user_id
    and iv.target_role = 'driver'
    and iv.status = 'pending'
  order by iv.created_at desc
  limit 1;

  if v_verification_id is null then
    raise exception 'Pending test application not found';
  end if;

  for v_document in
    select *
    from (values
      ('cnic_front', 'cnic-front.mock', 'image/jpeg', 2048),
      ('cnic_back', 'cnic-back.mock', 'image/jpeg', 2048),
      ('driving_license', 'driving-license.mock', 'application/pdf', 4096),
      ('vehicle_registration', 'vehicle-registration.mock', 'image/png', 3072)
    ) as docs(document_type, file_name, mime_type, byte_size)
  loop
    v_path := v_user_id::text || '/' || v_verification_id::text || '/' || v_document.file_name;

    insert into storage.objects (bucket_id, name, owner)
    values ('identity-documents', v_path, v_user_id);

    perform public.attach_driver_document(
      v_verification_id,
      v_document.document_type,
      v_path,
      v_document.mime_type,
      v_document.byte_size
    );
  end loop;
end;
$$;

select ok(
  (select relrowsecurity from pg_class where oid = 'public.identity_verifications'::regclass),
  'RLS remains enabled on identity_verifications'
);
select ok(
  (select relrowsecurity from pg_class where oid = 'public.driver_documents'::regclass),
  'RLS remains enabled on driver_documents'
);
select is(
  (select public from storage.buckets where id = 'identity-documents'),
  false,
  'Identity documents remain in a private bucket'
);
select ok(
  not has_table_privilege('authenticated', 'public.identity_verifications', 'INSERT'),
  'Authenticated clients cannot insert verification rows directly'
);
select ok(
  not has_table_privilege('authenticated', 'public.identity_verifications', 'UPDATE'),
  'Authenticated clients cannot update verification rows directly'
);
select ok(
  not has_table_privilege('authenticated', 'public.driver_documents', 'INSERT'),
  'Authenticated clients cannot insert document metadata directly'
);
select ok(
  not has_table_privilege('authenticated', 'public.driver_documents', 'UPDATE'),
  'Authenticated clients cannot update document metadata directly'
);
select ok(
  has_function_privilege('authenticated', 'public.start_driver_application()', 'EXECUTE'),
  'Authenticated users can start an application through the RPC'
);
select ok(
  has_function_privilege('authenticated', 'public.attach_driver_document(uuid,text,text,text,integer)', 'EXECUTE'),
  'Authenticated users can attach owned document metadata through the RPC'
);
select ok(
  has_function_privilege('authenticated', 'public.submit_driver_application(uuid)', 'EXECUTE'),
  'Authenticated users can submit a complete application through the RPC'
);
select ok(
  has_function_privilege('authenticated', 'public.review_driver_application(uuid,public.verification_status,text)', 'EXECUTE'),
  'Authenticated admins can use the decision RPC'
);
select ok(
  not has_function_privilege('anon', 'public.review_driver_application(uuid,public.verification_status,text)', 'EXECUTE')
  and not has_function_privilege('service_role', 'public.review_driver_application(uuid,public.verification_status,text)', 'EXECUTE'),
  'Anonymous and service-role callers cannot execute the admin decision RPC'
);
select is(
  (
    select count(*)::integer
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in (
        'start_driver_application',
        'attach_driver_document',
        'submit_driver_application',
        'review_driver_application'
      )
      and p.prosecdef
      and pg_catalog.pg_get_userbyid(p.proowner) = 'postgres'
      and p.proconfig @> array['search_path=""']
  ),
  4,
  'Workflow RPCs are postgres-owned SECURITY DEFINER functions with an empty search_path'
);

insert into auth.users (id, email)
values
  ('52000000-0000-0000-0000-000000000001', 'driver_applicant_a@test.local'),
  ('52000000-0000-0000-0000-000000000002', 'driver_applicant_b@test.local'),
  ('52000000-0000-0000-0000-000000000003', 'verification_admin@test.local');

select pg_temp.act_as('52000000-0000-0000-0000-000000000001');
select lives_ok(
  $$select public.start_driver_application()$$,
  'An eligible authenticated user can start a driver application'
);
select is(
  (select active_role::text from public.profiles where id = auth.uid()),
  'passenger',
  'Starting a driver application does not grant or change a profile role'
);
select is(
  (select status::text from public.identity_verifications where user_id = auth.uid() and target_role = 'driver'),
  'pending',
  'A new driver application starts pending'
);
select is(
  (select method from public.identity_verifications where user_id = auth.uid() and target_role = 'driver'),
  'manual_review',
  'Applications use manual review without claiming provider integration'
);
select is(
  (select eligibility_policy_version from public.identity_verifications where user_id = auth.uid() and target_role = 'driver'),
  'manual-review-v1',
  'The approved manual-review version label is recorded server-side'
);
select is(
  app_security.is_verified_driver(auth.uid()),
  false,
  'A pending applicant is not an eligible driver'
);
select throws_ok(
  $$update public.identity_verifications set status = 'approved' where user_id = auth.uid()$$,
  '42501',
  null,
  'A driver cannot directly approve their own verification row'
);
select throws_ok(
  $$update public.profiles set driver_verification_status = 'approved' where id = auth.uid()$$,
  '42501',
  null,
  'A driver cannot directly approve their profile status'
);
select lives_ok(
  $$select pg_temp.attach_required_mock_documents()$$,
  'A pending applicant can upload and attach the required mock documents to their own application'
);
select is(
  (select count(*)::integer from public.driver_documents where driver_id = auth.uid()),
  4,
  'The applicant can read metadata for the four attached documents'
);
select is(
  (
    select count(distinct document_type)::integer
    from public.driver_documents
    where driver_id = auth.uid()
      and document_type in ('cnic_front', 'cnic_back', 'driving_license', 'vehicle_registration')
  ),
  4,
  'The attached metadata covers the required document categories'
);
select lives_ok(
  $$
    select public.submit_driver_application(
      (select id from public.identity_verifications where user_id = auth.uid() and target_role = 'driver')
    )
  $$,
  'The driver can submit the application after all required documents are attached'
);
select is(
  (select status::text from public.identity_verifications where user_id = auth.uid() and target_role = 'driver'),
  'under_review',
  'Submission moves the application into review'
);
select is(
  (select driver_verification_status::text from public.profiles where id = auth.uid()),
  'unverified',
  'Submission does not grant driver verification'
);
select is(
  app_security.is_verified_driver(auth.uid()),
  false,
  'A driver under review remains ineligible'
);
select throws_ok(
  $$
    select public.submit_driver_application(
      (select id from public.identity_verifications where user_id = auth.uid() and target_role = 'driver')
    )
  $$,
  '42501',
  null,
  'A submitted application cannot be submitted a second time'
);
select lives_ok(
  $$
    delete from storage.objects
    where bucket_id = 'identity-documents'
      and name like auth.uid()::text || '/%'
  $$,
  'Owner deletion query does not expose a reviewed document as writable'
);
select is(
  (select count(*)::integer from storage.objects where bucket_id = 'identity-documents'),
  4,
  'The owner cannot delete document objects after submission'
);
select throws_ok(
  $$
    insert into storage.objects (bucket_id, name, owner)
    values (
      'identity-documents',
      auth.uid()::text || '/' ||
        (select id::text from public.identity_verifications where user_id = auth.uid() and target_role = 'driver') ||
        '/late-upload.mock',
      auth.uid()
    )
  $$,
  '42501',
  null,
  'A driver cannot upload additional objects after submission'
);
select throws_ok(
  $$select public.start_driver_application()$$,
  '23505',
  null,
  'A driver cannot create a duplicate active application'
);
reset role;

select pg_temp.act_as('52000000-0000-0000-0000-000000000002');
select is(
  (select count(*)::integer from public.identity_verifications),
  0,
  'Another driver cannot read the first driver application'
);
select is(
  (select count(*)::integer from public.driver_documents),
  0,
  'Another driver cannot read the first driver document metadata'
);
select is(
  (select count(*)::integer from storage.objects where bucket_id = 'identity-documents'),
  0,
  'Another driver cannot read the first driver private objects'
);
select throws_ok(
  $$
    select public.attach_driver_document(
      (select id from public.identity_verifications where user_id = '52000000-0000-0000-0000-000000000001' and target_role = 'driver'),
      'cnic_front',
      '52000000-0000-0000-0000-000000000001/00000000-0000-0000-0000-000000000001/foreign.mock',
      'image/jpeg',
      1024
    )
  $$,
  '42501',
  null,
  'A driver cannot attach a document to another user application'
);
select lives_ok(
  $$select public.start_driver_application()$$,
  'A second eligible driver can start an independent application'
);
select throws_ok(
  $$
    select public.submit_driver_application(
      (select id from public.identity_verifications where user_id = auth.uid() and target_role = 'driver')
    )
  $$,
  '23514',
  null,
  'An application missing required documents cannot be submitted'
);
select throws_ok(
  $$
    insert into storage.objects (bucket_id, name, owner)
    values (
      'identity-documents',
      auth.uid()::text || '/00000000-0000-0000-0000-000000000001/invalid-application.mock',
      auth.uid()
    )
  $$,
  '42501',
  null,
  'An applicant cannot upload into an application they do not own'
);
select throws_ok(
  $$
    insert into public.identity_verifications (user_id, target_role, method, eligibility_policy_version)
    values (auth.uid(), 'driver', 'manual_review', 'manual-review-v1')
  $$,
  '42501',
  null,
  'Authenticated clients cannot bypass the application RPC'
);
select lives_ok(
  $$select pg_temp.attach_required_mock_documents()$$,
  'The second driver can attach their own required mock documents'
);
select lives_ok(
  $$
    select public.submit_driver_application(
      (select id from public.identity_verifications where user_id = auth.uid() and target_role = 'driver')
    )
  $$,
  'The second driver can submit a complete application'
);
select throws_ok(
  $$
    select public.review_driver_application(
      (select id from public.identity_verifications where user_id = auth.uid() and target_role = 'driver'),
      'approved',
      'unauthorized decision'
    )
  $$,
  '42501',
  null,
  'A non-admin driver cannot make verification decisions'
);
reset role;

select pg_temp.act_as(
  '52000000-0000-0000-0000-000000000003',
  '{}'::jsonb,
  '{"staff_role":"admin"}'::jsonb
);
select is(
  app_security.is_admin(),
  false,
  'A forged user_metadata admin claim does not authorize verification decisions'
);
select throws_ok(
  $$
    select public.review_driver_application(
      (select id from public.identity_verifications where user_id = '52000000-0000-0000-0000-000000000002' and target_role = 'driver'),
      'rejected',
      'forged admin decision'
    )
  $$,
  '42501',
  null,
  'A forged user_metadata admin claim cannot reject an application'
);
reset role;

select pg_temp.act_as(
  '52000000-0000-0000-0000-000000000003',
  '{"staff_role":"admin"}'::jsonb
);
select is(
  (select count(*)::integer from storage.objects where bucket_id = 'identity-documents'),
  8,
  'An authorized admin can read both applicants private mock objects'
);
select lives_ok(
  $$
    select public.review_driver_application(
      (select id from public.identity_verifications where user_id = '52000000-0000-0000-0000-000000000001' and target_role = 'driver'),
      'approved',
      'Mock documents reviewed and approved'
    )
  $$,
  'An admin can approve a complete application'
);
select is(
  (select driver_verification_status::text from public.profiles where id = '52000000-0000-0000-0000-000000000001'),
  'approved',
  'Approval updates the driver eligibility status'
);
select is(
  (select status::text from public.identity_verifications where user_id = '52000000-0000-0000-0000-000000000001' and target_role = 'driver'),
  'approved',
  'Approval updates the application status'
);
select is(
  (
    select count(*)::integer
    from public.driver_documents
    where driver_id = '52000000-0000-0000-0000-000000000001'
      and status = 'approved'
      and reviewed_by = auth.uid()
      and reviewed_at is not null
  ),
  4,
  'Approval records reviewer and timestamp on all document metadata'
);
select is(
  (
    select count(*)::integer
    from public.admin_audit_logs
    where action = 'driver_verification_approved'
      and target_id = (
        select id from public.identity_verifications
        where user_id = '52000000-0000-0000-0000-000000000001'
          and target_role = 'driver'
      )
      and metadata ->> 'reason' = 'Mock documents reviewed and approved'
  ),
  1,
  'Approval writes an append-only audit record including the decision reason'
);
reset role;

select pg_temp.act_as('52000000-0000-0000-0000-000000000001');
select is(
  app_security.is_verified_driver(auth.uid()),
  true,
  'An approved, non-suspended driver is eligible'
);
reset role;

select pg_temp.act_as(
  '52000000-0000-0000-0000-000000000003',
  '{"staff_role":"admin"}'::jsonb
);
select lives_ok(
  $$
    select public.review_driver_application(
      (select id from public.identity_verifications where user_id = '52000000-0000-0000-0000-000000000001' and target_role = 'driver'),
      'suspended',
      'Mock suspension decision'
    )
  $$,
  'An admin can suspend an approved driver'
);
select is(
  (select driver_verification_status::text from public.profiles where id = '52000000-0000-0000-0000-000000000001'),
  'suspended',
  'Suspension changes driver verification status without account-wide suspension'
);
select is(
  (select is_suspended from public.profiles where id = '52000000-0000-0000-0000-000000000001'),
  false,
  'Driver-only suspension preserves passenger account access'
);
select is(
  (
    select count(*)::integer
    from public.admin_audit_logs
    where action = 'driver_verification_suspended'
      and target_id = (
        select id from public.identity_verifications
        where user_id = '52000000-0000-0000-0000-000000000001'
          and target_role = 'driver'
      )
      and metadata ->> 'reason' = 'Mock suspension decision'
  ),
  1,
  'Suspension writes an append-only audit record including the decision reason'
);
reset role;

select pg_temp.act_as('52000000-0000-0000-0000-000000000001');
select is(
  app_security.is_verified_driver(auth.uid()),
  false,
  'A suspended driver is ineligible'
);
select throws_ok(
  $$select public.start_driver_application()$$,
  '55000',
  null,
  'A suspended driver cannot submit another application'
);
reset role;

select pg_temp.act_as(
  '52000000-0000-0000-0000-000000000003',
  '{"staff_role":"admin"}'::jsonb
);
select lives_ok(
  $$
    select public.review_driver_application(
      (select id from public.identity_verifications where user_id = '52000000-0000-0000-0000-000000000001' and target_role = 'driver'),
      'approved',
      'Mock reinstatement decision'
    )
  $$,
  'An admin can explicitly reinstate a suspended driver'
);
select is(
  (
    select count(*)::integer
    from public.admin_audit_logs
    where action = 'driver_verification_reinstated'
      and target_id = (
        select id from public.identity_verifications
        where user_id = '52000000-0000-0000-0000-000000000001'
          and target_role = 'driver'
      )
      and metadata ->> 'reason' = 'Mock reinstatement decision'
  ),
  1,
  'Reinstatement writes an append-only audit record including the decision reason'
);
select lives_ok(
  $$
    select public.review_driver_application(
      (select id from public.identity_verifications where user_id = '52000000-0000-0000-0000-000000000002' and target_role = 'driver'),
      'rejected',
      'Mock document rejection'
    )
  $$,
  'An admin can reject a complete application'
);
select is(
  (select driver_verification_status::text from public.profiles where id = '52000000-0000-0000-0000-000000000002'),
  'rejected',
  'Rejection updates the driver profile status'
);
select is(
  (
    select count(*)::integer
    from public.driver_documents
    where driver_id = '52000000-0000-0000-0000-000000000002'
      and status = 'rejected'
      and rejection_reason = 'Mock document rejection'
  ),
  4,
  'Rejection reason and review status are recorded for each document'
);
select is(
  (
    select count(*)::integer
    from public.admin_audit_logs
    where action = 'driver_verification_rejected'
      and target_id = (
        select id from public.identity_verifications
        where user_id = '52000000-0000-0000-0000-000000000002'
          and target_role = 'driver'
      )
      and metadata ->> 'reason' = 'Mock document rejection'
  ),
  1,
  'Rejection writes an append-only audit record including the decision reason'
);
reset role;

select pg_temp.act_as('52000000-0000-0000-0000-000000000002');
select lives_ok(
  $$select public.start_driver_application()$$,
  'A rejected applicant can start a new application'
);
select is(
  (select count(*)::integer from public.identity_verifications where user_id = auth.uid() and target_role = 'driver'),
  2,
  'Reapplication preserves the rejected history and creates a new application'
);
select throws_ok(
  $$select public.start_driver_application()$$,
  '23505',
  null,
  'Only one active application can exist for the driver'
);
select is(
  app_security.is_verified_driver(auth.uid()),
  false,
  'A rejected applicant remains ineligible while reapplying'
);
reset role;

select * from finish();
rollback;
