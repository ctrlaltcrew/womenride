create extension if not exists pgtap with schema extensions;

begin;
set local search_path = public, extensions;

select plan(20);

create or replace function pg_temp.act_as(p_user_id uuid)
returns void
language plpgsql
as $$
begin
  perform set_config(
    'request.jwt.claims',
    jsonb_build_object(
      'sub', p_user_id::text,
      'role', 'authenticated',
      'app_metadata', '{}'::jsonb,
      'user_metadata', '{}'::jsonb
    )::text,
    true
  );
  execute 'set local role authenticated';
end;
$$;

-- Signup metadata may populate the display name but cannot grant a role or privileges.
insert into auth.users (id, email, raw_user_meta_data)
values
  (
    '51000000-0000-0000-0000-000000000001',
    'profile_owner@test.local',
    '{
      "full_name": "Profile Owner",
      "active_role": "driver",
      "passenger_verification_status": "approved",
      "driver_verification_status": "approved",
      "is_suspended": true
    }'::jsonb
  ),
  (
    '51000000-0000-0000-0000-000000000002',
    'profile_other@test.local',
    '{"full_name":"Other Passenger"}'::jsonb
  );

select is(
  (select full_name from public.profiles where id = '51000000-0000-0000-0000-000000000001'),
  'Profile Owner',
  'Signup creates a profile using the submitted display name'
);
select is(
  (select active_role::text from public.profiles where id = '51000000-0000-0000-0000-000000000001'),
  'passenger',
  'User metadata cannot set the initial active role'
);
select is(
  (select passenger_verification_status::text from public.profiles where id = '51000000-0000-0000-0000-000000000001'),
  'unverified',
  'User metadata cannot set passenger verification status'
);
select is(
  (select driver_verification_status::text from public.profiles where id = '51000000-0000-0000-0000-000000000001'),
  'unverified',
  'User metadata cannot set driver verification status'
);
select is(
  (select is_suspended from public.profiles where id = '51000000-0000-0000-0000-000000000001'),
  false,
  'User metadata cannot suspend the created profile'
);

select ok(
  has_column_privilege('authenticated', 'public.profiles', 'full_name', 'INSERT'),
  'Authenticated users can provide their profile name'
);
select ok(
  not has_column_privilege('authenticated', 'public.profiles', 'created_at', 'INSERT'),
  'Authenticated users cannot supply profile creation timestamps'
);
select ok(
  not has_column_privilege('authenticated', 'public.profiles', 'driver_verification_status', 'INSERT'),
  'Authenticated users cannot supply driver verification status on insert'
);
select ok(
  has_column_privilege('authenticated', 'public.profiles', 'full_name', 'UPDATE'),
  'Authenticated users can update their profile name'
);
select ok(
  not has_column_privilege('authenticated', 'public.profiles', 'id', 'UPDATE'),
  'Authenticated users cannot update profile ownership'
);
select ok(
  not has_column_privilege('authenticated', 'public.profiles', 'created_at', 'UPDATE'),
  'Authenticated users cannot update profile creation timestamps'
);
select ok(
  not has_column_privilege('authenticated', 'public.profiles', 'updated_at', 'UPDATE'),
  'Authenticated users cannot directly update profile modification timestamps'
);

select pg_temp.act_as('51000000-0000-0000-0000-000000000001');
select lives_ok(
  $$
    update public.profiles
    set full_name = 'Updated Profile Owner',
        phone_e164 = '+923001112233',
        preferred_locale = 'ur',
        active_role = 'driver'
    where id = auth.uid()
  $$,
  'Authenticated user can update permitted profile fields'
);
select is(
  (
    select concat_ws(
      ':',
      full_name,
      phone_e164,
      preferred_locale,
      active_role::text,
      driver_verification_status::text,
      is_suspended::text
    )
    from public.profiles
    where id = auth.uid()
  ),
  'Updated Profile Owner:+923001112233:ur:driver:unverified:false',
  'Profile edits preserve verification and suspension protections'
);
select throws_ok(
  $$update public.profiles set full_name = '  ' where id = auth.uid()$$,
  '23514',
  null,
  'Profile name cannot be blank'
);
select throws_ok(
  $$update public.profiles set phone_e164 = 'not-a-phone' where id = auth.uid()$$,
  '23514',
  null,
  'Profile phone must satisfy the E.164 constraint'
);
select throws_ok(
  $$update public.profiles set driver_verification_status = 'approved' where id = auth.uid()$$,
  '42501',
  null,
  'User cannot approve their own driver verification'
);
select throws_ok(
  $$update public.profiles set is_suspended = true where id = auth.uid()$$,
  '42501',
  null,
  'User cannot suspend or unsuspend themselves'
);

select pg_temp.act_as('51000000-0000-0000-0000-000000000002');
select lives_ok(
  $$
    update public.profiles
    set full_name = 'Unauthorized Change'
    where id = '51000000-0000-0000-0000-000000000001'
  $$,
  'Cross-user profile update is safely filtered by RLS'
);
reset role;
select is(
  (select full_name from public.profiles where id = '51000000-0000-0000-0000-000000000001'),
  'Updated Profile Owner',
  'Cross-user profile update leaves the owner profile unchanged'
);

select * from finish();
rollback;
