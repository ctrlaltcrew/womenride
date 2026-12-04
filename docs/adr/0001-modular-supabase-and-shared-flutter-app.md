# ADR 0001: Modular Supabase Backend and Shared Flutter Client

- **Status:** Accepted
- **Date:** 2026-12-04

## Context
Women Ride targets Islamabad and Rawalpindi with women-only passenger and driver workflows, negotiated fares, verification-gated drivers, cash and server-verified digital payments, and safety operations. Early-stage engineering requires fast iteration, strong security guarantees, and minimal operational overhead.

## Decision
1. **Single Modular Supabase Backend:** Use Supabase Auth, PostgreSQL + PostGIS, Row Level Security (RLS), private Storage, Realtime, and Edge Functions as the authoritative backend. Avoid NestJS, microservices, Redis, or Kubernetes unless future measured bottlenecks justify them.
2. **Single Shared Flutter Mobile Codebase (`apps/mobile`):** Maintain one Flutter/Dart app (`women_ride`, Android & iOS) with feature-first modules and role-based navigation (`go_router` + `flutter_riverpod`) separating passenger and driver journeys while sharing theme, localization, and core types.
3. **Server-Side Authority:** Client-side role switching controls UI navigation only. Eligibility, verification approval, ride state transitions, fare locking, location visibility, and payment settlement are enforced exclusively server-side.

## Toolchain & Baseline Versions (Milestone 0)
- Flutter: `3.35.4` (`stable`)
- Dart SDK: `3.9.2` (DevTools `2.48.0`)
- Supabase CLI: `2.58.5`
- Direct mobile dependencies: `go_router` (`17.2.3`), `flutter_riverpod` (`3.3.2`), `cupertino_icons` (`1.0.9`), `flutter_localizations` (SDK), `flutter_lints` (`5.0.0`)

## Consequences
- Positive: Lower deployment complexity, shared design system and models, single CI pipeline for mobile, and strict separation between UI shells and privileged server logic.
- Negative: Passenger and driver features share one binary initially, requiring careful feature-level separation and role-gated navigation tests.
