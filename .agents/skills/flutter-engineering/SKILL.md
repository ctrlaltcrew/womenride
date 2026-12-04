---
name: flutter-engineering
description: Builds and reviews Flutter/Dart mobile features for the Women Ride passenger and driver apps. Use for screens, navigation, state management, forms, permissions, API integration, accessibility and mobile architecture.
---

# Flutter Engineering

## Before implementation
- Read repository `AGENTS.md` and `docs/PRODUCT-ARCHITECTURE.md`.
- Inspect existing Flutter version, package choices, folder structure and state-management approach. Do not replace established choices without approval.
- If the app does not exist, propose a maintainable feature-first structure before generating files.

## Architecture
- Keep presentation, application/state, domain models and data/repository layers separated.
- Use typed models and repository abstractions for Supabase and external providers.
- Keep passenger and driver journeys separate at the feature/navigation level while sharing design tokens, common widgets and infrastructure.
- Treat client-side role checks as navigation/UI only. The backend is authoritative.
- Keep secrets and service-role credentials out of the app.
- Make loading, empty, offline, permission-denied and error states explicit.

## Mobile-specific requirements
- Request location permission only when the user invokes a location-dependent feature; explain why.
- Handle denied, permanently denied, approximate and disabled location states.
- Minimize background location use. Track driver location only while online/working or on an active trip as defined by product policy.
- Stop location updates when no longer operationally required.
- Handle app backgrounding, network loss, reconnects and stale location timestamps.
- Do not assume push notifications are delivered; fetch authoritative ride state after notification/deep-link.
- Ensure SOS interaction is accessible and has a clear confirmation/cancel flow that avoids accidental activation without obstructing urgent use.
- Use accessible touch targets, readable contrast, localization-ready strings and responsive layouts.

## Quality
- Add unit tests for state/controllers and widget tests for key flows.
- Test passenger and driver roles independently.
- Avoid giant widgets, duplicated business logic and untyped dynamic JSON.
- Run `dart format`, `flutter analyze` and relevant `flutter test` commands when available.
- Report commands and results honestly.
