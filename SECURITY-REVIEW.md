# Women Ride SQL Security Review

**Review date:** 2026-12-04  
**Scope:** Read-only inspection of the uncommitted Supabase migrations and security isolation tests.

## Worktree and local database

- The SQL project files and `apps/mobile/devtools_options.yaml` are untracked; there is no staged or tracked-file diff. No project files were modified during inspection.
- No matching `supabase db reset --local` command was found in the checked shell history, so the exact latest reset command's exit status cannot be certified.
- `supabase migration list --local` shows migrations `20261204000100` through `20261204000400` applied locally. `supabase status` reports the local stack running, and Docker reports the database healthy. Supabase reports `imgproxy` and `pooler` stopped. This confirms current migration state, but not whether a reset completed all post-migration steps.
- No database tests were run. The RLS test file contains 41 assertions. Static review did not identify a separate SQL syntax error; application state is supported by the local migration history.

## Hardening observed

- RLS is enabled and broad table/sequence privileges are revoked across 19 public tables.
- Security helpers and triggers protect privileged fields and append-only audit/event records; admin changes are audited.
- Identity documents use a private storage bucket with owner-folder and admin access policies.
- Driver-location reads are limited to the driver, active-ride passenger, or safety staff.
- Schema constraints cover money, ride/offer invariants, and a driver's active-ride limit.

## Finding

| # | Severity | File | Lines | Vulnerability | Confidence |
|---|----------|------|-------|---------------|------------|
| 1 | 🟡 MEDIUM | `supabase/migrations/20261204000300_security_helpers_triggers_and_storage.sql`; `supabase/migrations/20261204000400_rls_policies.sql` | 00300: 7–15, 364, 433; 00400: 239–247, 276–278 | `is_service_or_postgres()` checks `current_user` from `SECURITY DEFINER` triggers. Under the usual migration/function owner, authenticated calls can be treated as privileged and skip trigger checks. This can allow suspended or out-of-zone ride inserts, as well as invalid offer inserts or owner-controlled offer edits. The isolation test expecting out-of-zone rejection may fail; this was not executed. | 9/10 |

**Recommendation:** Do not rely on `current_user` to distinguish trusted callers inside `SECURITY DEFINER` functions. Keep caller eligibility, offer validation, and transition checks effective for authenticated writes using a trustworthy authorization mechanism.

## Incomplete workflows and verification limits

The reviewed SQL does not implement a trusted ride-transition/offer-selection workflow, payment-provider verification, or SOS delivery and escalation. These remain unimplemented in this scope; the presence of base tables does not establish those controls. No test result is claimed.

## Commands checked

- `git status --short --branch`
- `git diff --stat`
- `git diff --no-ext-diff --no-renames`
- `git diff --cached --stat`
- `supabase status`
- `supabase migration list --local`
- `docker ps -a --no-trunc`
