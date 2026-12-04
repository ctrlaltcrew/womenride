# Product and Technical Architecture Baseline

## Confirmed product decisions
- Women passengers and women drivers only.
- Initial market: Islamabad and Rawalpindi, using configurable service zones.
- Driver/passenger verification: automated provider checks where lawfully available plus manual review.
- Vehicles: cars and motorcycles.
- Fare model: passenger proposal, driver accept/counteroffer, passenger selects one, final fare locked before trip.
- Payments: cash and digital; digital settlement verified server-side.
- Safety: identity checks, trip tracking, trusted contacts, SOS workflow, incident reporting and support escalation.

## System components
1. Flutter mobile client(s): shared codebase initially, role-based passenger and driver experiences.
2. Supabase Auth: authentication and session management.
3. PostgreSQL + PostGIS: source of truth and spatial queries.
4. Supabase Realtime: narrowly scoped ride and location updates.
5. Supabase Storage: private identity and vehicle documents.
6. Supabase Edge Functions / database functions: trusted business operations and provider webhooks.
7. Next.js admin portal: verification, support, rides, safety reports and audit.
8. Provider adapters: maps/routing/geocoding, email, push, identity checks and payment processing.

## Suggested domain entities
- profiles
- identity_verifications
- driver_documents
- vehicles
- driver_availability
- rides
- ride_offers
- driver_locations (latest location only, access-controlled)
- ride_events
- payments
- payment_transactions
- emergency_contacts
- safety_reports
- reviews
- notifications / device_tokens
- support_tickets
- admin_audit_logs
- service_zones
- platform_settings

## Ride state machine
REQUESTED -> SEARCHING_DRIVERS -> OFFERS_RECEIVED -> DRIVER_SELECTED -> DRIVER_EN_ROUTE -> DRIVER_ARRIVED -> RIDE_STARTED -> RIDE_COMPLETED -> PAYMENT_SETTLED

Terminal/exception states: CANCELLED, EXPIRED, NO_DRIVER_FOUND, DISPUTED.

Implement transitions in trusted server-side functions. Define allowed transitions, actor permissions, timestamps, idempotency and audit events. Prevent concurrent acceptance of multiple drivers.

## Important data design notes
- Store money using integer minor units (paisa) or a documented fixed-precision numeric representation; never float.
- Store timestamps in UTC.
- Use PostGIS geography(Point, 4326) for coordinates and spatial indexes for proximity queries.
- Keep driver location access private; expose only the minimum necessary data to the assigned passenger during an active trip and authorized safety personnel.
- Do not store continuous GPS trails indefinitely by default. Define purpose, retention and access policy.
- Store document object paths and verification metadata separately; documents belong in private storage.
- Use payment provider references and webhook verification. Never trust a client-side "paid" flag.
- Enforce uniqueness and consistency constraints in PostgreSQL.

## Security model
- Default deny.
- RLS enabled for all exposed tables.
- Passenger can read only own profile and permitted rides.
- Driver can read only own profile/documents and ride details required for assigned or eligible offers.
- Admin actions require server-side role authorization and audit logging.
- Supabase service-role key only in trusted server environments.
- Private storage with short-lived signed access and document retention/deletion policy.
- Test policies with separate passenger, driver, support and admin identities.

## External provider caveats
- Resend handles email, not SMS OTP.
- FCM push delivery is not a guaranteed emergency channel.
- OpenStreetMap is map data, not unlimited free production tile hosting.
- Public Nominatim and OSRM demo infrastructure have usage policies and are not guaranteed commercial production services.
- Verify current provider pricing, quotas, terms, Pakistan availability and payment onboarding before choosing production vendors.
- Do not claim NADRA integration unless a legitimate authorized integration is obtained.

## Architecture evolution
Begin with a modular Supabase-backed application. Add a dedicated backend service only when justified by measured requirements, operational complexity or provider integration needs. Avoid premature microservices.
