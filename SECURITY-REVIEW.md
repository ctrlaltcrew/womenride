# Women Ride SQL Security Review

**Review date:** 2026-12-04  
**Scope:** Initial read-only inspection of the uncommitted Supabase migrations and security isolation tests, followed by the approved fix for Finding 1.

## Worktree and local database

- At initial inspection, the SQL project files and `apps/mobile/devtools_options.yaml` were untracked; there was no staged or tracked-file diff. No project files were modified during that inspection.
- No matching `supabase db reset --local` command was found in shell history during initial inspection. After approval to fix Finding 1, `supabase db reset --local` completed successfully and applied migrations `20261204000100` through `20261204000400`.
- During initial inspection, `supabase migration list --local` showed migrations `20261204000100` through `20261204000400` applied; the local database was healthy, while `imgproxy` and `pooler` were stopped. The later successful reset reapplied all four migrations and completed its container restart.
- No database tests had been run at initial inspection. After the fix, all 69/69 pgTAP assertions passed across both SQL test files, and schema lint passed with no errors. Static review did not identify a separate SQL syntax error.

## Hardening observed

- RLS is enabled and broad table/sequence privileges are revoked across 19 public tables.
- Security helpers and triggers protect privileged fields and append-only audit/event records; admin changes are audited.
- Identity documents use a private storage bucket with owner-folder and admin access policies.
- Driver-location reads are limited to the driver, active-ride passenger, or safety staff.
- Schema constraints cover money, ride/offer invariants, and a driver's active-ride limit.

## Finding 1 — FIXED (original vulnerability; resolved in the current working tree)

| # | Severity | File | Lines | Vulnerability | Confidence |
|---|----------|------|-------|---------------|------------|
| 1 | 🟡 MEDIUM | `supabase/migrations/20261204000300_security_helpers_triggers_and_storage.sql`; `supabase/migrations/20261204000400_rls_policies.sql` | 00300: 7–15, 364, 433; 00400: 239–247, 276–278 | Original vulnerability: `is_service_or_postgres()` used `current_user` inside `SECURITY DEFINER` triggers. Under the usual migration/function owner, authenticated calls could be treated as privileged and skip trigger checks, potentially allowing suspended or out-of-zone ride inserts and invalid offer inserts or edits. The helper was corrected; the out-of-zone regression test passed in the final suite. | 9/10 |

**Remediation:** The `current_user` trust check was removed; the helper now distinguishes signed service-role requests and direct database-owner sessions without an API role claim.

## Approved fix and verification

- Removed the `current_user` check. The helper now trusts the signed `service_role` JWT role, or a direct `postgres`/`supabase_admin` database session only when no API JWT role is present. This prevents a `SECURITY DEFINER` owner from turning authenticated requests into trusted service calls.
- Revoked direct `EXECUTE` on the helper from `PUBLIC`, `anon`, `authenticated`, and `service_role`; callers use it only through owner-controlled security functions and triggers.
- Added regression cases for suspended passengers and drivers, out-of-zone ride creation, expired offers, cross-driver offer updates, internal-helper privileges, and a valid trusted service-role ride/offer operation.
- Catalog inspection confirmed all eight functions containing helper calls are owned by `postgres`; their security-definer callers have `search_path=""`. `authenticated`, `anon`, and `service_role` cannot directly execute the helper.
- The first pgTAP attempt failed on an existing availability test expecting SQLSTATE `23514` where the corrected trigger returned `42501`, and on a nested data-modifying CTE rejected by pgTAP. The expectation and test form were corrected; the final run passed all 69/69 assertions.
- `supabase db lint --local --schema public,app_security` passed with `No schema errors found`.
- The reset, tests, and lint were run locally only. No commit, push, Flutter change, or Milestone 2 work was performed.

## Incomplete workflows and verification limits

The reviewed SQL does not implement a trusted ride-transition/offer-selection workflow, payment-provider verification, or SOS delivery and escalation. These remain unimplemented in this scope; the presence of base tables does not establish those controls. The pgTAP results do not validate those missing workflows.

## Commands checked

- `git status --short --branch`
- `git diff --stat`
- `git diff --no-ext-diff --no-renames`
- `git diff --cached --stat`
- `supabase status`
- `supabase migration list --local`
- `docker ps -a --no-trunc`
- `supabase db reset --local`
- `supabase test db --local` — passed, 69/69 pgTAP assertions
- `supabase db lint --local --schema public,app_security` — passed, no schema errors

## Phase 2.3 — Secure ride-request creation

**Finding 2 — FIXED (in the current working tree):** authenticated clients previously had direct `INSERT` and `UPDATE` privileges on `public.rides`. The passenger insert policy and trigger validated only part of the row and did not require approved passenger verification, allowing callers to bypass trusted request creation and supply fields such as timestamps.

**Remediation:** direct authenticated ride writes and their RLS write policies were removed. The new authenticated-only `SECURITY DEFINER` RPC derives the passenger from `auth.uid()`, locks and checks the approved/non-suspended profile, validates coordinates, distance and active service-zone membership, validates the requested vehicle and payment enums, and creates the `REQUESTED` ride plus its append-only creation event in one transaction. Idempotency retries return the existing ride only for an identical payload. A partial unique index enforces one nonterminal active request/ride per passenger.

Fare ceilings use PostGIS straight-line distance rounded up to whole kilometres and integer-paisa base/per-kilometre rates per city and vehicle type. The migration creates the private `ride_fare_tariffs` setting with an empty object; **no real rates are configured**. Ride creation intentionally fails closed until approved Islamabad and Rawalpindi rates are entered. This distance is not a road-route estimate.

**Local verification:**
- `supabase migration up --local` applied `20261212000100_secure_ride_request_creation.sql`; no database reset was run.
- `supabase test db --local` passed all five pgTAP files (206 assertions).
- `supabase db lint --local --schema public,app_security` passed with no schema errors.
- Two separate local sessions making the same request concurrently returned the same ride UUID and persisted one ride. Two sessions using different keys for one passenger produced one ride and rejected the other request with SQLSTATE `55000`.
- The synthetic concurrency users, rides and event rows were removed; the append-only trigger was restored and the tariff setting returned to `{}`.

## Phase 2.4 — Secure passenger verification

**Status:** Work-in-progress checkpoint on `feature/phase-2.4-passenger-verification`; not merged or deployed. The Phase 2.4 migrations were applied incrementally to the local Supabase database; no reset was run. `apps/mobile/devtools_options.yaml` was excluded and left untouched. Recovery follow-up verification was completed locally on 2026-12-12; passenger document collection remains disabled.

### Controls implemented

- Passenger verification uses the role-specific `profiles.passenger_verification_status`; driver verification and global `profiles.is_suspended` remain independent.
- Authenticated RPCs derive the passenger from `auth.uid()`, lock the profile/application in a consistent order, enforce allowed transitions, preserve application history after rejection, and write lifecycle/audit records transactionally. Administrator decisions use trusted `app_metadata` authorization and reject self-review.
- A follow-up migration preserves the application’s original eligibility-policy version in approval, rejection, suspension, and reinstatement audit metadata; it was applied incrementally because the initial Phase 2.4 migration was already recorded locally.
- The policy is disabled by default and requires explicit eligibility, evidence, and retention policy versions before applications can start. No identity document requirements or real collection policy are selected by this migration.
- Passenger document metadata is RLS-protected. Files remain in the private `identity-documents` bucket under a passenger-specific path. Passenger uploads require an active pending application and configured document type; bytes are downloaded and checked server-side for allowed signatures, size, and SHA-256 before attachment. Submitted files cannot be replaced or deleted through the passenger workflow.
- Administrator access to a reviewable document is authorized and audited in the database before the Edge Function creates a 60-second signed download URL. Responses are `no-store`; signed URLs and document bytes are not logged. The service-role key is used only server-side.
- pgTAP covers role/metadata spoofing, direct-write restrictions, ownership isolation, missing evidence, status transitions, rejection/resubmission, suspension/reinstatement, audit writes, Storage access, and Phase 2.3 ride eligibility.
- A local concurrency script covers concurrent application starts, submissions, conflicting admin decisions, active-application uniqueness, profile/application consistency, and audit counts using synthetic fixtures. It reserves a server-generated document path before recording the validation receipt and removes only its own local rows while restoring the initially disabled policy.

### Verification

- `supabase migration up --local` — passed; local database reported up to date, including migration `20261212000500_passenger_validation_failure_recovery.sql`. No reset was run.
- `supabase test db --local` — passed, all 6 pgTAP files and 283 assertions.
- `bash supabase/tests/passenger_verification_concurrency.sh` — passed concurrent starts, submissions, conflicting reviews, active-application uniqueness, status consistency, and audit idempotency.
- `node --test supabase/functions/_shared/passenger_documents.test.mjs` — passed, 11 tests.
- `denoland/deno:2.9.9` ran both Edge Function suites — passed, 7 tests total. Deno type-check and formatting checks passed for all 8 Edge Function files.
- `supabase db lint --local --schema public,app_security` — passed, no schema errors.
- `git diff --check` — passed.

### Remaining risks and launch blockers

- **Critical launch blocker — no approved identity policy:** Manual review is not government authentication and must not be presented as NADRA or official verification. Do not collect real documents until the product owner and qualified local counsel approve lawful eligibility criteria, minimum evidence, privacy notice, purpose, access roles, and retention/deletion policy.
- The implementation stores the configured `retention_delete_after` deadline, but no deletion worker or verified deletion process is included. The default-disabled gate must remain off until retention operations are implemented and tested.
- Live Edge Runtime integration tests, rate limiting, and replacement of wildcard CORS remain outstanding before production.
- No Flutter submission UX or admin dashboard is included. Do not enable collection until the authorized workflows, notice/consent, and support operations are ready.
- Storage upload MIME/size metadata is not accepted as proof: the validation function reads stored bytes and checks file signatures and actual length. Signature detection does not establish that a document is authentic or belongs to the applicant; human review remains required.
- Signed URLs are bearer credentials valid for 60 seconds and may be used by their holder until expiry. Limit issuance, protect responses, and assess rate limiting and access monitoring before production.
- The synthetic policy and fixtures are rolled back by pgTAP; the local database policy was restored to disabled after concurrency testing. No remote project was linked or modified.

### Independent review follow-up — validation/attachment race

The independent review found a **Medium** integrity issue: the original validator attached the same client-controlled Storage key it had downloaded. A passenger could delete and replace that object between the download and receipt/attachment calls while preserving Storage MIME/size metadata.

The source correction now validates bytes in memory, reserves a random server-generated destination, uploads those exact bytes with the service client, records validation against the reserved copy, attaches only that copy, and removes the original client upload. The reservation and receipt both deny passenger insert/delete operations for the destination; the reserved path is inaccessible to client upload, and no client update policy exists. Retrying after a successful attachment returns the existing document and retries source cleanup.

Added a forward migration at `supabase/migrations/20261212000400_bind_passenger_validation_to_immutable_copy.sql` and regression coverage for the reservation/storage boundaries and endpoint race, authentication, ownership, failure paths, and idempotent cleanup. The migration has now been applied incrementally to the local database and the database suite passed. Passenger document collection remains disabled; do not enable it or deploy until the policy and operational launch blockers below are resolved.

### Independent review follow-up — M-1 failure recovery

The independent review identified a **Medium** issue: partial validation failures could leave validated objects in Storage and the server-side reservation active, blocking a retry until expiry. Migration `supabase/migrations/20261212000500_passenger_validation_failure_recovery.sql` adds the service-role-only `abort_passenger_document_validation` RPC. It locks the profile and application in the same order as reservation, receipt recording, and attachment; validates the full generated object path; returns false for an already-attached object; and clears only a matching reservation and receipt.

The validation Edge Function now invokes abort after upload, receipt-recording, or attachment failures, including rejected asynchronous operations. It deletes the validated Storage object only after the database confirms abort; failures or uncertain cleanup return HTTP 503. Tests cover strict path validation, retry isolation, attached-object preservation, cleanup ordering, rejected service operations, and confirmed cleanup failures.

Final local verification: all 6 pgTAP files passed (283 assertions), database lint passed, the concurrency harness passed, Node shared tests passed (11), and both Deno Edge Function suites passed (7 total). Deno type-check and formatting passed for all 8 Edge Function files. The policy remained disabled and no synthetic users, applications, documents, reservations, receipts, or Storage objects remained. This remains local-only work and is not production approval.
