#!/usr/bin/env bash
set -euo pipefail

PROJECT_ID="women-ride"
DB_CONTAINER="$(docker ps \
  --filter "label=com.supabase.cli.project=${PROJECT_ID}" \
  --format '{{.Names}}' | grep '^supabase_db_' | head -n 1)"

if [[ -z "$DB_CONTAINER" ]]; then
  echo "Local Supabase database container for ${PROJECT_ID} is not running." >&2
  exit 1
fi

db() {
  docker exec -i "$DB_CONTAINER" psql -X -q -A -t \
    -v ON_ERROR_STOP=1 -U postgres -d postgres "$@"
}

new_uuid() {
  uuidgen | tr '[:upper:]' '[:lower:]'
}

USER_ID="$(new_uuid)"
ADMIN_A_ID="$(new_uuid)"
ADMIN_B_ID="$(new_uuid)"
TMP_DIR="$(mktemp -d)"
POLICY_STATE=""
CLEANUP_READY=0

cleanup() {
  local result=0
  if [[ "$CLEANUP_READY" == "1" ]]; then
    db \
      -v user_id="$USER_ID" \
      -v admin_a_id="$ADMIN_A_ID" \
      -v admin_b_id="$ADMIN_B_ID" \
      -v policy_state="$POLICY_STATE" <<'SQL' || result=$?
begin;
alter table public.admin_audit_logs
  disable trigger trg_admin_audit_logs_append_only;
delete from public.admin_audit_logs
where actor_id in (:'user_id'::uuid, :'admin_a_id'::uuid, :'admin_b_id'::uuid)
   or target_id in (
     select id
     from public.identity_verifications
     where user_id = :'user_id'::uuid
       and target_role = 'passenger'
   );
alter table public.admin_audit_logs
  enable trigger trg_admin_audit_logs_append_only;
delete from storage.objects
where owner in (:'user_id'::uuid, :'admin_a_id'::uuid, :'admin_b_id'::uuid);
delete from auth.users
where id in (:'user_id'::uuid, :'admin_a_id'::uuid, :'admin_b_id'::uuid);
update app_security.passenger_verification_policy policy
set enabled = saved.enabled,
    policy_version = saved.policy_version,
    required_document_types = array(
      select jsonb_array_elements_text(saved.required_document_types)
    ),
    retention_policy_version = saved.retention_policy_version,
    retention_interval = saved.retention_interval::interval
from jsonb_to_record(:'policy_state'::jsonb) as saved(
  enabled boolean,
  policy_version text,
  required_document_types jsonb,
  retention_policy_version text,
  retention_interval text
)
where policy.singleton;
commit;
SQL
  fi

  rm -r "$TMP_DIR"
  return "$result"
}
trap cleanup EXIT

INITIAL_POLICY_ENABLED="$(db -c \
  "select enabled from app_security.passenger_verification_policy where singleton")"
if [[ "$INITIAL_POLICY_ENABLED" != "f" ]]; then
  echo "Concurrency test requires the passenger policy to be disabled initially." >&2
  exit 1
fi

POLICY_STATE="$(db -c \
  "select jsonb_build_object(
     'enabled', enabled,
     'policy_version', policy_version,
     'required_document_types', required_document_types,
     'retention_policy_version', retention_policy_version,
     'retention_interval', retention_interval::text
   )
   from app_security.passenger_verification_policy
   where singleton")"
CLEANUP_READY=1

db <<'SQL'
update app_security.passenger_verification_policy
set enabled = true,
    policy_version = 'synthetic-concurrency-v1',
    required_document_types = array['synthetic_identity_document'],
    retention_policy_version = 'synthetic-concurrency-retention-v1',
    retention_interval = interval '1 day'
where singleton;
SQL

db \
  -v user_id="$USER_ID" \
  -v admin_a_id="$ADMIN_A_ID" \
  -v admin_b_id="$ADMIN_B_ID" <<'SQL'
insert into auth.users (id, email)
values
  (:'user_id'::uuid, :'user_id' || '@passenger-verification.test.local'),
  (:'admin_a_id'::uuid, :'admin_a_id' || '@passenger-verification.test.local'),
  (:'admin_b_id'::uuid, :'admin_b_id' || '@passenger-verification.test.local');
SQL

start_application() {
  local user_id="$1"
  db -v user_id="$user_id" <<'SQL'
begin;
select set_config(
  'request.jwt.claims',
  jsonb_build_object(
    'sub', :'user_id',
    'role', 'authenticated',
    'app_metadata', '{}'::jsonb,
    'user_metadata', '{}'::jsonb
  )::text,
  true
) \g /dev/null
set local role authenticated;
select public.start_passenger_verification();
commit;
SQL
}

start_application "$USER_ID" >"${TMP_DIR}/start-a.out" 2>&1 &
START_A_PID=$!
start_application "$USER_ID" >"${TMP_DIR}/start-b.out" 2>&1 &
START_B_PID=$!
wait "$START_A_PID"
wait "$START_B_PID"

START_A_ID="$(grep -Eo '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' \
  "${TMP_DIR}/start-a.out" | tail -n 1)"
START_B_ID="$(grep -Eo '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' \
  "${TMP_DIR}/start-b.out" | tail -n 1)"
if [[ -z "$START_A_ID" || "$START_A_ID" != "$START_B_ID" ]]; then
  echo "Concurrent starts did not return the same application ID." >&2
  exit 1
fi

VALIDATED_OBJECT_ID="$(new_uuid)"
VALIDATED_PATH="${USER_ID}/${START_A_ID}/passenger/synthetic_identity_document/validated-${VALIDATED_OBJECT_ID}.pdf"

db -v user_id="$USER_ID" -v verification_id="$START_A_ID" -v validated_path="$VALIDATED_PATH" <<'SQL'
begin;
select set_config(
  'request.jwt.claims',
  '{"role":"service_role"}',
  true
) \g /dev/null
set local role service_role;
select public.reserve_passenger_document_validation(
  :'user_id'::uuid,
  :'verification_id'::uuid,
  'synthetic_identity_document',
  :'validated_path'
) \g /dev/null
commit;
SQL

db -v user_id="$USER_ID" -v verification_id="$START_A_ID" -v validated_path="$VALIDATED_PATH" <<'SQL'
begin;
insert into storage.objects (bucket_id, name, owner, metadata)
values (
  'identity-documents',
  :'validated_path',
  :'user_id'::uuid,
  '{"mimetype":"application/pdf","size":"8"}'::jsonb
);
select set_config(
  'request.jwt.claims',
  '{"role":"service_role"}',
  true
) \g /dev/null
set local role service_role;
select public.record_passenger_document_validation(
  :'user_id'::uuid,
  :'verification_id'::uuid,
  'synthetic_identity_document',
  :'validated_path',
  'application/pdf',
  8,
  'b3cc0475bb78a5026098858e9889acf666d31062d513d303314eca31d36e72f2'
) \g /dev/null
commit;
SQL

db -v user_id="$USER_ID" -v verification_id="$START_A_ID" -v validated_path="$VALIDATED_PATH" <<'SQL'
begin;
select set_config(
  'request.jwt.claims',
  jsonb_build_object(
    'sub', :'user_id',
    'role', 'authenticated',
    'app_metadata', '{}'::jsonb,
    'user_metadata', '{}'::jsonb
  )::text,
  true
) \g /dev/null
set local role authenticated;
select public.attach_passenger_document(
  :'verification_id'::uuid,
  'synthetic_identity_document',
  :'validated_path',
  'application/pdf',
  8
) \g /dev/null
commit;
SQL

submit_application() {
  local user_id="$1"
  local verification_id="$2"
  db -v user_id="$user_id" -v verification_id="$verification_id" <<'SQL'
begin;
select set_config(
  'request.jwt.claims',
  jsonb_build_object(
    'sub', :'user_id',
    'role', 'authenticated',
    'app_metadata', '{}'::jsonb,
    'user_metadata', '{}'::jsonb
  )::text,
  true
) \g /dev/null
set local role authenticated;
select public.submit_passenger_verification(:'verification_id'::uuid);
commit;
SQL
}

submit_application "$USER_ID" "$START_A_ID" >"${TMP_DIR}/submit-a.out" 2>&1 &
SUBMIT_A_PID=$!
submit_application "$USER_ID" "$START_A_ID" >"${TMP_DIR}/submit-b.out" 2>&1 &
SUBMIT_B_PID=$!
SUBMIT_A_STATUS=0
SUBMIT_B_STATUS=0
wait "$SUBMIT_A_PID" || SUBMIT_A_STATUS=$?
wait "$SUBMIT_B_PID" || SUBMIT_B_STATUS=$?
if [[
  ( "$SUBMIT_A_STATUS" -eq 0 && "$SUBMIT_B_STATUS" -eq 0 ) ||
  ( "$SUBMIT_A_STATUS" -ne 0 && "$SUBMIT_B_STATUS" -ne 0 )
]]; then
  echo "Concurrent submissions did not produce exactly one success." >&2
  exit 1
fi

review_application() {
  local admin_id="$1"
  local verification_id="$2"
  local decision="$3"
  db \
    -v admin_id="$admin_id" \
    -v verification_id="$verification_id" \
    -v decision="$decision" <<'SQL'
begin;
select set_config(
  'request.jwt.claims',
  jsonb_build_object(
    'sub', :'admin_id',
    'role', 'authenticated',
    'app_metadata', '{"staff_role":"admin"}'::jsonb,
    'user_metadata', '{}'::jsonb
  )::text,
  true
) \g /dev/null
set local role authenticated;
select public.review_passenger_verification(
  :'verification_id'::uuid,
  :'decision'::public.verification_status,
  'Synthetic concurrent review'
);
commit;
SQL
}

review_application "$ADMIN_A_ID" "$START_A_ID" approved \
  >"${TMP_DIR}/review-a.out" 2>&1 &
REVIEW_A_PID=$!
review_application "$ADMIN_B_ID" "$START_A_ID" rejected \
  >"${TMP_DIR}/review-b.out" 2>&1 &
REVIEW_B_PID=$!
REVIEW_A_STATUS=0
REVIEW_B_STATUS=0
wait "$REVIEW_A_PID" || REVIEW_A_STATUS=$?
wait "$REVIEW_B_PID" || REVIEW_B_STATUS=$?
if [[
  ( "$REVIEW_A_STATUS" -eq 0 && "$REVIEW_B_STATUS" -eq 0 ) ||
  ( "$REVIEW_A_STATUS" -ne 0 && "$REVIEW_B_STATUS" -ne 0 )
]]; then
  echo "Conflicting admin decisions did not produce exactly one success." >&2
  exit 1
fi

RESULT="$(db \
  -v user_id="$USER_ID" \
  -v verification_id="$START_A_ID" <<'SQL'
select
        (iv.status = profile.passenger_verification_status) as status_consistent,
        (select count(*) from public.identity_verifications active
         where active.user_id = :'user_id'::uuid
           and active.target_role = 'passenger'
           and active.status in ('pending', 'under_review', 'approved', 'suspended')),
        (select count(*) from public.admin_audit_logs
         where actor_id = :'user_id'::uuid
           and action = 'passenger_verification_started'),
        (select count(*) from public.admin_audit_logs
         where actor_id = :'user_id'::uuid
           and action = 'passenger_verification_submitted'),
        (select count(*) from public.admin_audit_logs
         where target_id = :'verification_id'::uuid
           and action in ('passenger_verification_approved', 'passenger_verification_rejected'))
      from public.identity_verifications iv
      join public.profiles profile on profile.id = iv.user_id
      where iv.id = :'verification_id'::uuid;
SQL
)"
IFS='|' read -r STATUS_CONSISTENT ACTIVE_COUNT START_EVENTS SUBMISSION_EVENTS DECISION_EVENTS \
  <<<"$RESULT"
if [[ "$STATUS_CONSISTENT" != "t" ||
  "$ACTIVE_COUNT" != "1" ||
  "$START_EVENTS" != "1" ||
  "$SUBMISSION_EVENTS" != "1" ||
  "$DECISION_EVENTS" != "1"
]]; then
  echo "Concurrent invariants failed: ${RESULT}" >&2
  exit 1
fi

echo "PASS: concurrent starts, submissions, conflicting reviews, active-app uniqueness, status consistency, and audit idempotency."
