---
name: qa-security-review
description: Tests and reviews Women Ride features for correctness, privacy, authorization, security, reliability and regression risks. Use before merging or releasing changes.
---

# QA and Security Review

## Review scope
Read `AGENTS.md`, the relevant skill and the implementation diff. Understand the acceptance criteria before testing.

## Mandatory security checks
- No secrets, tokens, service-role keys or private credentials in source, logs or artifacts.
- RLS enabled and tested for all exposed tables.
- Passenger cannot read another passenger's private data.
- Driver cannot read other drivers' documents or location.
- Unassigned drivers cannot access full passenger details or trip destination unless explicitly required for an offer.
- Only assigned ride participants and authorized staff can access active-trip location.
- Admin/support privileges are enforced server-side and audited.
- Private document storage cannot be enumerated or publicly downloaded.
- No client-side authority over verification, fare, driver assignment, ride completion or digital payment success.

## Domain tests
- Only verified drivers with approved vehicles can accept.
- Correct vehicle category is enforced.
- Driver cannot accept two active rides.
- Two drivers racing to accept cannot both win.
- Expired/rejected offers cannot be accepted.
- Passenger selection closes competing offers.
- Ride transitions reject invalid or repeated actions.
- Payment callbacks are signature-verified and idempotent.
- Cash payment confirmation follows the defined actor and policy.
- SOS creates a trackable incident and delivery/escalation status.
- Location updates stop when no longer needed.

## Mobile tests
Test permission denied, GPS disabled, offline mode, reconnect, stale coordinates, app background/foreground, notification not delivered, cancellation and payment failure.

## Reporting
Classify findings as Critical, High, Medium or Low. For each finding include affected file/flow, exploit or failure scenario, impact and recommended fix. Do not claim a test passed unless it was actually run. Run relevant formatter, analyzer, unit, widget, integration and database policy tests where available.
