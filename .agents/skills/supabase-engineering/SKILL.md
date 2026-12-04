---
name: supabase-engineering
description: Designs and implements Supabase Auth, PostgreSQL integration, Row Level Security, Storage, Realtime and Edge Functions for the Women Ride platform. Use for backend workflows, policies, migrations and provider webhooks.
---

# Supabase Engineering

## Required approach
- Read `AGENTS.md` and `docs/PRODUCT-ARCHITECTURE.md`.
- Inspect the current Supabase CLI/configuration and migration history before changing anything.
- Make schema changes through version-controlled SQL migrations; do not rely on dashboard-only manual edits.
- Never run reset, destructive migration, production deployment or data mutation without explicit approval.

## Security
- Enable RLS on every table exposed through the Data API.
- Use default-deny policies and least privilege.
- Test policies using distinct passenger, driver, support and admin identities.
- Never expose service-role keys in client code.
- Keep identity documents in private buckets; restrict upload/read/delete paths and validate ownership, MIME type and size.
- Do not expose full driver-location tables to all authenticated users.
- Use server-side functions for privileged operations and admin actions.
- Do not trust user-editable role, verification, fare, payment or ride-status fields.

## Trusted workflows
Implement ride creation, offer submission/acceptance, driver assignment, ride transitions and payment confirmation through trusted database functions or Edge Functions.
- Validate actor, role, verification, vehicle approval, ride state and service zone.
- Use transactions/locking/constraints to prevent double assignment and race conditions.
- Use idempotency keys for retryable operations and webhooks.
- Record state changes in ride_events and privileged actions in audit logs.
- Verify payment webhook signatures and provider transaction status server-side.

## Realtime
- Subscribe only to channels the user is authorized to receive.
- Send the minimum data needed; avoid broadcasting identity documents, phone numbers or unrelated user data.
- Re-check authorization on reconnect and after ride state changes.
- Do not treat realtime messages as the source of truth; re-fetch authoritative database state.

## Edge Functions
- Validate request bodies and authentication.
- Keep provider secrets in server-side secrets.
- Apply rate limits/abuse controls where appropriate.
- Return safe error messages without leaking internal details.
- Add tests or reproducible verification steps.

## Completion checklist
- Migration included.
- RLS and storage policies included.
- Authorization tests included.
- Concurrency/idempotency considered.
- No secrets committed.
- Deployment steps and rollback risks documented.
