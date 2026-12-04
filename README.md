# Women Ride

Women-only ride-hailing platform for **Islamabad and Rawalpindi** supporting cars and motorcycles, negotiated fares, cash and server-verified digital payments, and safety-focused operations.

> **Current Stage:** Milestone 0 (Repository & Flutter Mobile Foundation). Backend services, authentication, maps/GPS, payments, and SOS operations are not yet implemented.

---

## Repository Structure

```text
women-ride/
├── AGENTS.md                        # Canonical project engineering rules
├── .agents/skills/                  # Six project-specific agent skills
├── .github/
│   ├── copilot-instructions.md      # Copilot baseline instructions
│   └── workflows/flutter-ci.yml     # Formatting, static analysis, and tests CI
├── apps/
│   └── mobile/                      # Shared Flutter app (passenger & driver shells)
├── docs/
│   ├── PRODUCT-ARCHITECTURE.md      # Product & technical architecture baseline
│   ├── IMPLEMENTATION-BACKLOG.md    # Phased milestones (0–6)
│   └── adr/                         # Architecture Decision Records
└── .env.example                     # Non-secret & server placeholder env template
```

---

## Verified Toolchain & Dependencies

| Component | Verified Version |
|---|---|
| Flutter SDK | `3.35.4` (`stable`) |
| Dart SDK | `3.9.2` (DevTools `2.48.0`) |
| Xcode / CocoaPods | Xcode `26.5` (`17F42`) / CocoaPods `1.16.2` |
| Android Toolchain | Android SDK `36.1.0`, Homebrew OpenJDK `21.0.9` |
| Supabase CLI | `2.58.5` |
| Node.js / npm | `v24.14.1` / `11.11.0` |

### Flutter Direct Dependencies (`apps/mobile/pubspec.yaml`)
- `go_router` (`17.2.3`) — declarative role-based routing and redirect guards
- `flutter_riverpod` (`3.3.2`) — compile-safe dependency injection and state management
- `flutter_localizations` (Flutter SDK) — localization delegate foundation (English + Urdu-ready)
- `cupertino_icons` (`1.0.9`) — iOS icon set
- `flutter_lints` (`5.0.0`, dev) — strict static analysis baseline

---

## Local Setup & Verification

### 1. Environment Check
```bash
flutter doctor -v
```
*(If running on iOS Simulator, ensure an iOS Simulator runtime is installed in Xcode → Settings → Components.)*

### 2. Install Flutter Packages, Format, Analyze, and Test
```bash
cd apps/mobile
flutter pub get
dart format --output=none --set-exit-if-changed .
flutter analyze --fatal-infos
flutter test
```

### 3. Running with Public Client Configuration (Milestone 1+)
Copy `.env.example` for reference only—never commit `.env` or pass service-role/private keys into Flutter:
```bash
cd apps/mobile
flutter run \
  --dart-define=APP_ENV=development \
  --dart-define=SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=YOUR_SUPABASE_ANON_PUBLIC_KEY
```

---

## Agent Skills & Instructions
- Canonical rules: `AGENTS.md`
- Project skills (`.agents/skills/`): `flutter-engineering`, `supabase-engineering`, `postgres-postgis`, `ride-hailing-domain`, `mobile-product-design`, `qa-security-review`.
- Keep `.agents/skills/` as the canonical source; review and adapt instructions as the implementation evolves.
