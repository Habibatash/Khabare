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

The supplied schema has no dedicated tables for calls, community metadata, linked devices, broadcast lists, or block lists. Calls and device linking remain simulations/previews; communities are represented by group chats; block/report controls are not yet backed by a secure server-side moderation system. Push notifications, device contacts integration and end-to-end encryption are not yet implemented.

The current messages.is_starred column is a shared boolean, not a per-user star relation. A separate per-user star table is needed for WhatsApp-like behavior.

## Build

flutter pub get
dart run flutter_launcher_icons
flutter analyze
flutter test
flutter build apk --release
