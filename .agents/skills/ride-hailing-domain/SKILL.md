---
name: ride-hailing-domain
description: Implements ride-hailing domain workflows including women-only eligibility, driver matching, fare negotiation, ride lifecycle, availability and safety operations. Use for business rules and ride orchestration.
---

# Ride-Hailing Domain Engineering

## Product invariants
- The service is for women passengers and women drivers.
- Drivers must pass the configured verification and vehicle approval workflow before accepting rides.
- Do not infer gender from a name, image or AI classifier. Eligibility policy and verification must be lawful, respectful, proportionate and approved by the product owner with qualified local counsel.
- Initial geography is Islamabad and Rawalpindi through configurable service zones.
- Vehicle types: car and motorcycle.
- Fare negotiation: passenger proposes; drivers accept or counteroffer; passenger selects one; final fare locks before trip start.
- Payments: cash and digital; digital success is confirmed server-side.

## Ride lifecycle
REQUESTED -> SEARCHING_DRIVERS -> OFFERS_RECEIVED -> DRIVER_SELECTED -> DRIVER_EN_ROUTE -> DRIVER_ARRIVED -> RIDE_STARTED -> RIDE_COMPLETED -> PAYMENT_SETTLED

Exception/terminal states include CANCELLED, EXPIRED, NO_DRIVER_FOUND and DISPUTED. Define permitted transitions, actor permissions, timeouts and cancellation rules explicitly.

## Matching
Filter candidates by:
- verified active driver status,
- approved vehicle and requested vehicle type,
- online/available status,
- supported service zone,
- proximity and location freshness,
- no conflicting active ride,
- any product-approved operational constraints.

Do not reveal passenger destination or sensitive profile data to every nearby driver. Expose only what is needed to make an offer; reveal additional details only after selection as required.

## Fare offers
- Validate fare bounds and currency.
- Record every offer and counteroffer.
- Expire offers consistently.
- Accept one offer atomically.
- Notify other drivers that the request is closed without exposing unnecessary user details.
- Lock accepted fare and prevent client edits after confirmation.

## Safety and operations
- SOS must create an incident with delivery status, timestamps, ride/user context and escalation owner.
- Do not claim an emergency service is staffed or guaranteed unless operationally verified.
- Trip sharing must be consent-based, scoped and expire.
- Build cancellation, no-show, dispute, support and incident workflows, not just happy paths.
- Record auditable events for critical actions.
