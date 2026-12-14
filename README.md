# خبرې (Khabare)

Flutter Android messaging app. Pashto (RTL) is the default language, with English (LTR) available in Settings.

## Included

- Welcome, Afghanistan-first phone entry, Supabase SMS OTP and demo-mode fallback.
- Profile setup and avatar upload to Cloudinary.
- Chats, Updates, Communities and Calls tabs.
- Supabase profiles, chats, chat_members, messages and statuses integration.
- Realtime message stream, text/image/file/voice message types, replies, starring, soft deletion, copy and forwarding.
- Image and audio recording uploads through the configured Cloudinary unsigned preset.
- Group chat, broadcast, contact lookup, starred messages, chat info and linked-device preview.
- WhatsApp-inspired light/dark themes and six selectable chat wallpapers.
- GitHub Actions release APK build on every push to main; artifact name: app-release.

## Backend configuration

Configuration values are in `lib/config/app_config.dart`. The mobile client uses only the supplied Supabase anon key. Never put a Supabase service-role key in a client app. Before production launch, enable Phone Auth, configure a supported SMS provider, and set suitable row-level security policies for all five tables.

The Cloudinary unsigned preset should be restricted by allowed formats, file size and upload types. Unsigned client uploads are convenient but are not a substitute for server-side moderation or abuse controls.

## Supplied schema limitations

The requested schema has no dedicated tables for calls, community metadata, linked devices, broadcast lists, or block lists. Calls and device linking therefore remain clearly labelled simulations/previews; communities are represented by group chats; some UI preferences and block toggles are stored locally. Favorites use pinned chats. Group membership and realtime messages require correct Supabase foreign keys and RLS policies.

## Build

```sh
flutter pub get
dart run flutter_launcher_icons
flutter analyze
flutter test
flutter build apk --release
```
