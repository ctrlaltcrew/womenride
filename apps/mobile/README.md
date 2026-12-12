# Women Ride mobile app

Flutter passenger and driver experiences for Islamabad and Rawalpindi.

## Supabase configuration

The app reads client configuration from Dart defines:

- `APP_ENV`: `development`, `staging`, or `production` (defaults to
  `development` when omitted; unsupported values fail explicitly).
- `SUPABASE_URL`: the Supabase project URL.
- `SUPABASE_ANON_KEY`: the public anon/publishable client key only.
- `DEFAULT_LOCALE`: defaults to `en` but is not currently applied; app-authored
  copy remains in English.

Production Supabase URLs must use HTTPS. Development and staging may use HTTP
for local environments. Never put service-role keys, payment credentials, or
other private provider secrets in Flutter configuration.

## Android release signing

Release builds require a keystore and all four values below, supplied as
protected environment variables by the local build environment or CI secret
store:

- `WOMENRIDE_ANDROID_KEYSTORE_PATH`
- `WOMENRIDE_ANDROID_KEYSTORE_PASSWORD`
- `WOMENRIDE_ANDROID_KEY_ALIAS`
- `WOMENRIDE_ANDROID_KEY_PASSWORD`

The keystore path must name an existing keystore file. Release packaging fails
with a diagnostic if a value is missing or the file is unavailable. Debug
builds continue to use Android's debug signing configuration. Do not commit
keystores, signing properties, or passwords.

## Workspace selection

Passenger/driver selection is currently in-memory navigation state. A future
preference may remember only the last selected workspace; it must never grant
authorization, bypass session restoration or sign-in, or replace server-side
verification checks. The proposed behavior is to restore that navigation
preference only after auth restoration, clear it on sign-out, and discard
unknown stored values. Persistence is not implemented in this phase; restart,
unauthenticated, invalid-value, sign-out, and role-switch behavior must be
specified and tested before a follow-up implementation.
