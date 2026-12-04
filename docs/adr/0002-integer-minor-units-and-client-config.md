# ADR 0002: Integer Minor Units (PKR Paisa) and Compile-Time Client Config

- **Status:** Accepted
- **Date:** 2026-12-04

## Context
Ride fare proposals, counteroffers, locked trip fares, and digital payment callbacks require exact arithmetic without IEEE-754 floating-point rounding bugs. Additionally, mobile client configuration must never embed server secrets or accidentally bundle `.env` files into release assets.

## Decision
1. **Integer Minor Units (`PkrMoney`):** Represent all Pakistani Rupee (PKR) monetary values in Flutter and PostgreSQL as integer minor units (`paisa`, where `1 PKR = 100 paisa`) via `PkrMoney`, prohibiting floating-point currency math.
2. **UTC Timestamps & UUIDs:** Store all timestamps in UTC (`timestamptz`) and render local time in the UI; use UUID primary keys across backend entities.
3. **Compile-Time Public Configuration (`AppConfig`):** Read `APP_ENV`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `DEFAULT_LOCALE` via `String.fromEnvironment` (`--dart-define`) rather than bundling `.env` files as Flutter assets. Keep `.env.example` as a placeholder-only reference.

## Consequences
- Positive: Exact fare arithmetic, zero risk of accidentally shipping a local `.env` asset inside an `.apk`/`.ipa`, and explicit unconfigured state handling during Milestone 0.
- Negative: Local runs that connect to Supabase in Milestone 1+ must pass `--dart-define` (or `--dart-define-from-file=.env.local`) explicitly.
