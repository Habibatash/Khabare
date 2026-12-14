# خبرې (Khabare)

Native Flutter messaging application. Pashto (RTL) is the default language; English (LTR) is available in Settings.

## Current implementation

- WhatsApp-inspired dark/light home layout with Chats, Updates, Communities and Calls navigation.
- Search, All/Unread/Favorites/Groups filters, Archived chats, per-device Locked chats, chat pin/archive/mute actions.
- Email OTP sign-in with six- and eight-digit codes, profile setup and Cloudinary avatar/media uploads.
- Supabase chat membership and message RLS, realtime text/image/file/voice messages, replies, forwards, soft delete and message flags.
- Per-user privacy settings, block/report operations, presence and read/delivery receipt RPCs (requires Phase 2 SQL setup).
- Status text/image posts with a timed viewer and 24-hour expiry.
- Public channels: create, follow/unfollow and publish text/image posts (requires channel SQL migration).
- Opt-in native Contacts discovery: phone-only matching, with contact names retained locally (requires contacts SQL migration).
- Separate communities, owner/admin roles and real chat sub-groups with join/leave flows (requires communities SQL migration).
- Device App Lock using Android biometric or secure device credential.
- Temporary cache size measurement and clear-cache action.
- GitHub Actions Android release APK build on pushes to main.

## Database setup

The first security baseline must already be applied:
- supabase/migrations/20261214000100_security_baseline.sql

For Phase 2 social security, execute in this order:
1. supabase/migrations/20261214000200_phase_two_social_security.sql
2. supabase/migrations/20261214000300_channels.sql
3. supabase/migrations/20261214000400_contact_discovery.sql
4. supabase/migrations/20261214000500_communities.sql

Follow supabase/SECURITY_DEPLOYMENT.md and supabase/PHASE_TWO_DEPLOYMENT.md. Contact matching asks for permission and explicit consent; only normalized phone numbers are submitted for matching, while contact names remain on the device. Back up the database before applying migrations. These scripts create new tables and replace selected policies/functions; review them before running in production.

## Configuration and secret handling

The Flutter app includes only public client configuration: Supabase URL + anon/publishable key, Cloudinary cloud name and a restricted unsigned upload preset.

Never embed Supabase service-role keys, database passwords, SMTP passwords, Cloudinary API secrets, LiveKit API secrets or Firebase service-account private keys in the app or repository. Secrets previously shown in screenshots are considered compromised and must be rotated before production use. Put new private values in a protected server environment or GitHub Actions secrets.

## Important production gaps

These items are not yet complete and must not be presented as working features:

- **Push notifications:** requires the Firebase project for package com.khabare.app, google-services.json, FCM client configuration and a protected server-side FCM sender.
- **Real voice/video calls:** not connected. It needs a new LiveKit API secret or a complete WebRTC signalling backend and TURN service. The UI now explains this rather than showing a simulated active call.
- **Linked-device pairing:** not connected. A secure one-time pairing endpoint, device registry and server-side session exchange are required. The app no longer displays a fake QR pairing screen.
- **End-to-End Encryption:** not implemented. Messages currently travel to and are stored by Supabase without E2EE. Do not advertise E2EE until authenticated key exchange, encrypted attachment handling, multi-device key management, recovery and an independent security review are completed.
- **Passkeys/account MFA:** App Lock is local device authentication only. It is not account-level two-step verification or a passkey.
- **Verified phone ownership:** email OTP confirms the email address, not the phone number. A separate phone verification flow is needed for verified phone-number claims.
- **Community hierarchy and broadcast lists:** Communities currently use group chats; the provided schema does not define separate community/subgroup and broadcast entities.
- **Per-user starred messages:** the current messages.is_starred flag is shared in the message row. Full per-user starring requires a separate per-user relation.

## Build

    flutter pub get
    dart run flutter_launcher_icons
    flutter analyze
    flutter test
    flutter build apk --release
