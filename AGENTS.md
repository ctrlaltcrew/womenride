# Women-for-Women Ride Platform — Agent Instructions

## Mission
Build a women-only ride-hailing platform for Islamabad and Rawalpindi. Both passengers and drivers are women; drivers must be verified before they can accept rides. Support cars and motorcycles, negotiated fares, cash and provider-verified digital payments, and safety-focused operations.

## Product decisions (do not silently change)
- Market: Islamabad and Rawalpindi, Pakistan; launch by configured service zones.
- Users: women passengers and women drivers only, subject to a lawful, respectful, documented eligibility and verification policy.
- Verification: automated checks where an authorized provider is available, plus manual review. Never claim direct NADRA access without an authorized agreement.
- Vehicles: cars and motorcycles.
- Pricing: passenger proposes a fare; eligible drivers may accept or counteroffer; passenger selects one; final fare is locked before trip start.
- Payments: cash and digital. Digital payment success must be verified server-side using the payment provider's authenticated callback/API.
- Initial stack: Flutter/Dart; Supabase Auth, PostgreSQL/PostGIS, Realtime, Storage and Edge Functions; Next.js admin; OpenStreetMap-compatible map display and a routing/geocoding provider selected after checking commercial terms and usage limits; Resend email; Firebase Cloud Messaging push.
- Start as a modular Supabase-backed system. Do not add NestJS, microservices, Redis, Kubernetes or paid infrastructure without a documented need and approval.

## Non-negotiable engineering rules
1. Inspect the existing repository before changing it. Preserve working code and conventions.
2. Do not invent credentials, API keys, provider integrations, legal approvals, test results or completed work.
3. Never place secrets, Supabase service-role keys, payment secrets or private provider credentials in Flutter, web client code, Git, logs or screenshots.
4. Enforce authorization server-side. Client-side role checks are UX only, not security.
5. Enable and test Row Level Security for every exposed table. Default-deny sensitive data.
6. Keep CNIC/identity files in private storage. Minimize collection, restrict access, use short-lived signed URLs, define retention/deletion and audit privileged access.
7. Restrict precise driver location to operationally necessary contexts, especially active ride participants and authorized safety staff. Do not expose a public driver-location directory.
8. Validate ride transitions and fare acceptance atomically on the server. Prevent double assignment, stale offers, overlapping rides and replayed payment callbacks.
9. Record important state changes in append-only or access-restricted audit/event records.
10. SOS is an operational workflow, not a decorative button. Do not claim emergency response is guaranteed until staffing, escalation, delivery monitoring and tests exist.
11. Use provider APIs and public map services only within their current terms, rate limits and commercial-use rules. Do not treat public OSM demo tiles, public Nominatim or public OSRM servers as unlimited production infrastructure.
12. Do not infer a person's gender from a name, photo or AI model. Verification policy must be lawful, respectful, proportionate and reviewed by the product owner and qualified local counsel.
13. Write tests for authorization, state transitions, fare negotiation, location access and payment verification.
14. Keep changes small. Explain files changed, migrations, commands run, test results and known limitations.
15. Never run destructive database commands, reset projects, deploy, spend money, or modify production data without explicit approval.

## Architecture boundaries
- Flutter app: presentation, local state, user interaction, device permissions and API/realtime client. No privileged business rules or secrets.
- Supabase: source of truth for users, verification states, rides, offers, vehicles, payments and authorization.
- Edge Functions / PostgreSQL functions: privileged workflows, validation, matching coordination and payment webhook verification.
- PostgreSQL/PostGIS: durable data and spatial queries.
- Realtime: publish only the minimum information each authorized subscriber needs.
- Next.js admin: administrative workflows protected by server-side authorization and audit logging.
- External providers: maps/routing, email, push, identity verification and payment. Keep behind adapters so providers can be replaced.

## Required workflow for every task
1. Read this file and the relevant skill(s).
2. Inspect repository state, existing files, package versions and current implementation.
3. State a short plan and identify assumptions or blockers.
4. Implement only the requested scope.
5. Add/update tests and migrations where applicable.
6. Run formatter, analyzer, tests and relevant security checks.
7. Review the diff for secrets, insecure RLS, broad location exposure, unvalidated state changes and unrelated edits.
8. Report exact files changed, commands run, test outcomes, migration/deployment steps and remaining risks.

## Code conventions
- Prefer typed models, explicit error handling and small modules.
- Use UTC timestamps in storage; render local time in the UI.
- Store money as integer minor units (PKR paisa) or a documented fixed-precision numeric strategy; never use floating point for financial calculations.
- Use UUID primary keys unless an existing schema convention requires otherwise.
- Add database constraints and indexes for invariants; do not rely only on UI validation.
- Never log passwords, OTPs, tokens, identity documents, full payment credentials or unnecessary precise location data.
- Document any deviation from this architecture before implementing it.

## Current project status
The product requirements and initial architecture are specified, but no implementation should be assumed to exist. Confirm actual repository state before coding.
