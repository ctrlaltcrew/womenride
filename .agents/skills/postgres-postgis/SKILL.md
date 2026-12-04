---
name: postgres-postgis
description: Designs PostgreSQL schemas, SQL migrations, constraints, indexes, PostGIS spatial queries and data integrity for the Women Ride platform. Use when creating or reviewing database structures and queries.
---

# PostgreSQL and PostGIS Engineering

## Schema principles
- Read `AGENTS.md` and `docs/PRODUCT-ARCHITECTURE.md`.
- Use UUID primary keys and explicit foreign keys.
- Use UTC `timestamptz` for event times.
- Store PKR money as integer paisa or a clearly documented fixed-precision numeric type; never float/double for money.
- Use enums or constrained text for finite state values; document lifecycle changes.
- Add NOT NULL, CHECK, UNIQUE and FK constraints for invariants.
- Index foreign keys and common filters.
- Add PostGIS GiST indexes for geography columns used in proximity queries.
- Keep migrations small, ordered and version controlled.

## Ride-hailing integrity
- Define a finite ride state machine and allowed transitions.
- Ensure only one driver can be assigned to a ride.
- Prevent a driver from accepting overlapping active rides.
- Expire offers and prevent acceptance of stale offers.
- Ensure one accepted offer per ride.
- Enforce positive fare amounts and valid vehicle categories.
- Make payment and webhook processing idempotent.
- Use transactions and appropriate row locking for competing offer acceptance.

## Location and privacy
- Use `geography(Point, 4326)` where distance calculations in meters are needed.
- Validate longitude/latitude ranges.
- Use `ST_DWithin` with an appropriate spatial index for nearby-driver search.
- Restrict location reads to authorized operational use.
- Avoid indefinite storage of raw GPS trails; define retention and purpose.
- Do not use name-only or approximate coordinates for real dispatch.

## Review
- Explain query plans for expensive spatial queries when data volume warrants.
- Avoid N+1 queries and unbounded result sets.
- Include RLS implications for every new exposed table.
- Provide migration and rollback notes.
