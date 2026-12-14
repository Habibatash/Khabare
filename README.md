# خبرې (Khabare)

Flutter Android messaging app. Pashto (RTL) is the default language, with English (LTR) available in Settings.

## Current app foundations

- Email OTP sign-up/sign-in with a phone number stored in the profile; email verification does not prove phone-number ownership.
- Profile setup and avatar upload to Cloudinary.
- Chats, Updates, Communities and Calls tabs.
- Supabase profiles, chats, chat_members, messages and statuses integration.
- Realtime message stream, text/image/file/voice message types, replies, starring, soft deletion, copy and forwarding.
- Image and audio recording uploads through the configured Cloudinary unsigned preset.
- Group chat, broadcast, profile lookup, starred messages, chat info and linked-device preview.
- WhatsApp-inspired light/dark themes and selectable chat wallpapers.
- GitHub Actions release APK build on every push to main; artifact name: app-release.

## Required database security setup

Before installing a build that uses the hardened database operations, apply:
supabase/migrations/20261214000100_security_baseline.sql

Follow supabase/SECURITY_DEPLOYMENT.md. The migration enables RLS on the five application tables, replaces existing policies on those tables, installs membership-based policies, limits profile discovery through a rate-limited RPC, and routes chat/message mutations through narrowly-scoped RPC functions.

**Back up the database before running the migration.** It replaces existing RLS policies on profiles, chats, chat_members, messages and statuses. It does not delete table data.

## Backend configuration and secrets

Configuration values are in lib/config/app_config.dart. The mobile client uses only the Supabase publishable/anon key; never put a Supabase service-role key, Cloudinary API secret, LiveKit secret, SMTP password, or Firebase service-account private key in the Flutter app or Git repository.

Email OTP delivery requires Email Auth and a working SMTP configuration in Supabase. The app accepts six- and eight-digit email codes.

The Cloudinary unsigned preset should be restricted by allowed formats, file size and upload types. Unsigned client uploads are convenient but are not a substitute for server-side moderation or abuse controls.

## Remaining limitations

The supplied schema has no dedicated tables for calls, community metadata, linked devices, broadcast lists, or block lists. Calls and device linking remain simulations/previews; communities are represented by group chats; block/report controls are backed by the Phase 2 database migration once it is applied. Push notifications, device contacts integration and end-to-end encryption are not yet implemented.

The current messages.is_starred column is a shared boolean, not a per-user star relation. A separate per-user star table is needed for WhatsApp-like behavior.

## Build

flutter pub get
dart run flutter_launcher_icons
flutter analyze
flutter test
flutter build apk --release


## Phase 2 — device security and sign-in usability

- **Device App Lock:** the app can require Android biometrics or the device's secure screen credential when opened and after returning from the background. This is local device protection; it is not server-side two-factor authentication.
- **OTP resend cooldown:** the verification screen shows a 15-second countdown before allowing another email code request. It clears the previous code when a resend succeeds and explains that only the latest email code should be used.
- **AMOLED-style dark theme:** new installs use the dark green/black theme shown in the visual reference. The user can still switch to Light mode in Settings.
- Android biometric integration requires Android API 24 or newer and a secure device lock configured in Android Settings.

### Enable App Lock on Android

1. On the phone, open Android Settings → Security / Biometrics and set a screen PIN, pattern, fingerprint or face unlock.
2. Open Khabare → Settings → Account.
3. Turn on **App lock** and approve the Android system authentication prompt.
4. Move Khabare to the background and reopen it. It should request the device authentication again.

The app's local App Lock does not encrypt chat rows on Supabase, and it must not be described as End-to-End Encryption. E2EE, server-enforced privacy controls, push notifications, real linked devices and real voice/video calls remain separate Phase 2/3 engineering tasks.

### Credential handling

Only public client configuration belongs in the Flutter app: Supabase project URL + anon/publishable key, Cloudinary cloud name, and a restricted unsigned upload preset. SMTP passwords, database passwords, Cloudinary API secrets, LiveKit API secrets and Firebase service-account private keys must remain server-side. Credentials previously shown in screenshots are considered exposed and must be rotated before use.
