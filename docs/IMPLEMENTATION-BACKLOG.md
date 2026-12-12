# Initial Engineering Backlog

## Milestone 0 — Repository and tooling
- Create Git repository and Flutter project.
- Record Flutter/Dart versions and target platforms.
- Add formatter, analyzer, lint rules and CI.
- Add environment variable templates with placeholders only.
- Add architecture decision log.

## Milestone 1 — Supabase foundation
- Create development Supabase project.
- Enable PostGIS.
- Create migrations for profiles, roles, verification, vehicles and service zones.
- Configure Auth and profile creation.
- Enable RLS and add tests for passenger/driver/admin access.
- Create private storage buckets and policies.

## Milestone 2 — Identity and driver onboarding
- Build passenger and driver registration flows.
- Build document submission and manual review queue.
- Add provider adapter interface for automated checks; do not hardwire an unapproved provider.
- Add driver/vehicle approval gating.

### Phase 2.2 — Driver verification backend
- Implement local-only manual application submission, private document metadata, and audited admin decisions through database workflows.
- Use mock documents only; defer real identity documents, eligibility-policy approval, provider integration, retention operations, and client/admin UI.
- Keep driver approval separate from vehicle approval; both are required for matching.

## Milestone 3 — Ride request and offers
- Define ride state machine and database constraints.
- Implement request creation and service-zone validation.
- Implement driver eligibility and proximity matching.
- Implement offer creation, expiry, counteroffers and atomic passenger selection.
- Add concurrency and authorization tests.

### Phase 2.3 — Secure ride-request creation
- Create passenger ride requests through an authenticated, narrowly scoped database RPC; remove direct client ride writes.
- Require approved passenger verification and a non-suspended account; verified drivers may request rides when also passenger-approved.
- Validate coordinates, a 50-metre minimum separation, active service-zone membership (including its boundary), and the configured city/vehicle fare ceiling.
- Calculate the ceiling from PostGIS straight-line distance and server-configured base/per-kilometre integer-paisa tariffs; fail closed until approved rates are configured.
- Store cash or digital payment preference only; payment processing and driver matching remain out of scope.
- Enforce idempotent retries and one active ride/request per passenger; write the creation event transactionally.

### Phase 2.4 — Secure passenger verification
- Implemented a manual passenger-verification lifecycle with separate passenger and driver status, preserved application history, admin decisions, and transactional audit events.
- Added private passenger-document metadata and ownership-aware Storage paths, trusted byte-signature/size validation bound to a reserved server-side copy, and an audited 60-second administrator download URL workflow.
- Added database and concurrency security tests. The passenger policy remains disabled by default; real-document collection is blocked until eligibility, evidence requirements, privacy notice, retention/deletion policy, and operational handling are approved.
- Added a small follow-up migration to preserve the originating policy version on all administrator decision audit events; applied incrementally without a reset.
- Added a follow-up hardening migration and Edge Function tests after an independent review identified a validation/attachment race. The migration has been applied incrementally to the local database.
- Resolved the M-1 recovery finding with service-role-only `abort_passenger_document_validation`: it locks the profile and application consistently with attach/record operations, validates the complete server-generated path, preserves attached objects, and clears only a matching reservation/receipt. Failed upload, receipt recording, or attachment now aborts database state before attempting validated-object deletion; unconfirmed cleanup returns HTTP 503.
- Latest local validation: all 6 pgTAP files passed (283 assertions), database lint passed, the concurrency harness passed, Node shared tests passed (11), and both Deno Edge Function suites passed (7 total). Deno type-check and formatting passed for all 8 Edge Function files. The policy remained disabled and all synthetic records and objects were removed after tests.
- No government identity verification, AI-based identity/gender inference, paid provider, Flutter verification flow, or admin UI is implemented.
- Remaining before launch: approve lawful eligibility and minimum evidence requirements; implement and test automated retention/deletion; complete live Edge Runtime integration tests, rate limiting, and a non-wildcard CORS policy; implement Flutter and authorized admin workflows; close the remaining conditional security-review and operational readiness items.

### Phase 2.5 — Mobile account onboarding
- Implement email/password registration and sign-in, session-aware role routing, sign-out, and read-only display of the authenticated user's profile and verification status.
- Keep passenger document collection disabled; this phase does not create verification applications or call verification-start workflows.
- Local Flutter analysis and widget/unit tests pass. Production email-delivery configuration remains pending.

## Milestone 4 — Live trip
- Add driver availability and privacy-preserving location updates.
- Add authorized realtime subscriptions.
- Add arrival/start/complete workflows.
- Add location permission and battery/network behavior.

## Milestone 5 — Payments and safety
- Cash payment recording.
- Digital payment provider adapter and verified webhook.
- Idempotent payment handling.
- SOS incident workflow, support queue and escalation testing.
- Trusted contact sharing with consent and expiry.

## Milestone 6 — Pilot readiness
- Admin dashboard and audit trail.
- Operational runbooks and support staffing.
- Privacy/retention policy and legal review.
- Security review and penetration testing.
- Device testing, network failure tests and pilot acceptance tests.
- Verify mapping/payment/identity provider commercial terms and production limits.

## Definition of done for each task
- Acceptance criteria met.
- Tests added or updated.
- Formatter and analyzer pass.
- Security and RLS implications reviewed.
- Migration is reversible where practical and has a tested rollback plan.
- No secrets or unrelated changes.
- Agent reports changed files, commands, results and open risks.
