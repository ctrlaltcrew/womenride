# Women Ride — Copilot Project Instructions

Follow the repository-root `AGENTS.md` as the canonical project instruction file. The product is a women-only ride-hailing platform for Islamabad and Rawalpindi, with women passengers and verified women drivers, cars and motorcycles, negotiated fares, cash and provider-verified digital payments.

Do not change product decisions or architecture without documenting the proposal and receiving approval. Use Flutter/Dart, Supabase/PostgreSQL/PostGIS/Realtime/Edge Functions, Next.js admin, and provider adapters for maps, routing, email, push, identity verification and payments.

Security requirements:
- Never expose secrets or service-role keys in client code.
- Enforce authorization server-side and test RLS on every exposed table.
- Keep identity documents private and minimize retention.
- Restrict precise location to authorized operational contexts.
- Validate ride-state transitions, fare selection and payment callbacks server-side.
- Do not present SOS as guaranteed emergency response without a staffed, tested response process.
- Do not infer gender from names/photos/AI. Use a lawful, respectful verification process approved by the product owner and qualified local counsel.

Before coding, inspect the repository and report a plan. After coding, run relevant formatting, analysis and tests; report exact commands, outcomes, changed files and remaining risks. Never perform destructive migrations, production deployments or paid actions without explicit approval.
