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
