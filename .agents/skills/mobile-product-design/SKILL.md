---
name: mobile-product-design
description: Designs accessible, clear and trustworthy passenger and driver mobile experiences for the Women Ride platform. Use for user flows, wireframes, design systems, Flutter UI and interaction design.
---

# Mobile Product Design

## Product tone
Design a trustworthy, calm, modern mobility product. Avoid stereotypes, excessive pink, decorative safety claims or clutter. Prioritize clarity, legibility, confidence and fast task completion.

## Separate user journeys
Passenger journey: onboarding -> account/verification -> pickup/destination -> vehicle -> fare proposal -> driver offers -> driver selection -> live trip -> payment -> review/support.

Driver journey: onboarding -> identity/documents -> vehicle approval -> online availability -> incoming request -> offer/counteroffer -> pickup navigation -> arrival -> start trip -> complete -> payment/earnings.

## Design requirements
- Show verification state and explain next steps.
- Display driver name, vehicle details, verification status and rating only when the data is verified and relevant.
- Make pickup and destination visually distinct.
- Clearly show proposed fare, counteroffers and final agreed fare.
- Make ride state and next action obvious.
- Provide accessible SOS and trusted-contact entry points without implying guaranteed rescue.
- Include permission-denied, no-driver, offline, stale-location, cancellation, payment-failed and support states.
- Use accessible contrast, scalable text, adequate touch targets and screen-reader labels.
- Prepare English strings for localization; keep Urdu support possible.
- Do not hardcode prices, service zones, commissions or provider availability into UI.

## Deliverables
For a new feature, define user story, entry point, screen states, validation, errors, accessibility and acceptance criteria before implementing UI.
