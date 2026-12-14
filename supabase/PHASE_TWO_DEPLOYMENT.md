# Khabare Phase 2 — Supabase setup

The first security baseline has already been applied. This setup adds the Phase 2 security tables and real channel features.

## Run in this exact order

1. Back up the Supabase database/export the affected tables.
2. Open the project SQL Editor:
   https://supabase.com/dashboard/project/pzasuknwbrgccrlmjtep
3. Open migration 20261214000200_phase_two_social_security.sql in GitHub, copy the entire file, paste into a New Query, and Run:
   https://github.com/Habibatash/Khabare/blob/main/supabase/migrations/20261214000200_phase_two_social_security.sql
4. Wait for the SQL Editor success message. If it displays any error, stop and share the exact error.
5. In a second New Query, run migration 20261214000300_channels.sql:
   https://github.com/Habibatash/Khabare/blob/main/supabase/migrations/20261214000300_channels.sql
6. Wait for the success message.
7. In a third New Query, run migration 20261214000400_contact_discovery.sql:
   https://github.com/Habibatash/Khabare/blob/main/supabase/migrations/20261214000400_contact_discovery.sql
8. Wait for the success message.
9. In a fourth New Query, run migration 20261214000500_communities.sql:
   https://github.com/Habibatash/Khabare/blob/main/supabase/migrations/20261214000500_communities.sql
10. Wait for the success message.

## What migration 002 adds

- Per-recipient message delivery/read receipt rows.
- User block and report tables and secured RPC functions.
- Per-user privacy setting storage.
- Online/offline presence RPC.
- Membership checks and prevention of new direct messages when either person has blocked the other.

The app's block/report/privacy/read-receipt operations require this migration. The first migration alone does not create these Phase 2 tables/functions.

## What migration 003 adds

- Public channels, channel followers and channel posts.
- Only the channel owner can publish channel posts.
- Authenticated users can browse public channels, follow and unfollow them.
- Channel creation, follow/unfollow and publishing are performed through authenticated RPC functions.
- RLS is enabled on all three channel tables.

## Verify RLS

Run:

    select
      c.relname as table_name,
      c.relrowsecurity as rls_enabled
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relname in (
        'message_receipts',
        'user_blocks',
        'user_reports',
        'user_privacy_settings',
        'channels',
        'channel_members',
        'channel_posts',
        'communities',
        'community_members',
        'community_groups'
      )
    order by c.relname;

All ten public tables must show true. The contact lookup rate-limit table is in the private schema and is not exposed through the Data API.

## What migration 004 adds

- A `match_contacts(text[])` RPC that accepts at most 200 phone numbers per batch.
- A per-account limit of 10 lookup batches per minute.
- Exact normalized-number matching against registered profiles.
- Blocked users are excluded from contact-match results.
- The RPC does not store submitted contact numbers or contact names in a permanent address-book table. The client keeps names on the phone and sends only phone numbers after the user explicitly consents.

The mobile app asks the user before it reads contacts. Contact names and emails are not sent. Phone numbers are transmitted to Supabase for matching, so the permission dialog discloses this.

## What migration 005 adds

- Separate communities, community membership and community sub-group tables.
- Public/private community visibility.
- Community owner/admin roles.
- Real sub-groups linked to actual chats.
- Authenticated RPCs for create/join/leave community, create sub-group and join a sub-group.
- A unique index on chat_members(chat_id,user_id); existing duplicate memberships are not silently deleted. If the index fails because duplicate rows already exist, stop and inspect them before retrying.

Only a community owner or admin can create sub-groups. Community members can choose to join a sub-group; joining adds the user to that actual Supabase chat.

## Test with two non-production accounts

1. Create a public channel using account A.
2. From account B, find and follow that channel.
3. Confirm B can view channel posts but cannot publish to A's channel.
4. From A, publish a text post and an image post.
5. From B, unfollow; confirm the channel is no longer in B's followed list.
6. From A, create a community and add a sub-group; invite B to that sub-group.
7. From B, open the community and confirm that B can join the sub-group and then see its real messages.
8. Create a direct chat, block the other account, and confirm the blocked account cannot send new direct messages.
9. Test block/unblock and report only with test accounts.

## Important limits still requiring owner/provider setup

- Push notifications: a Firebase Android app for com.khabare.app, google-services.json, FCM client setup and a protected server-side Firebase service-account secret are required. Do not commit the service-account JSON or FCM private key.
- Real voice/video calling: requires a new LiveKit API secret or a maintained WebRTC signalling backend plus TURN service. Any secret exposed in the earlier screenshot must be rotated and must not be reused.
- Linked-device pairing: still requires a secure one-time pairing backend and server-side session exchange. The app deliberately does not show a fake QR code.
- End-to-End Encryption: not yet implemented. Current Supabase message records are not end-to-end encrypted. Do not market the app as E2EE until authenticated key exchange, multi-device key management, encrypted attachments, recovery and an independent security review are complete.
- Passkeys / server-side 2-step verification: the app lock uses Android's local biometric/device credential only. It is not account-level MFA or a passkey.
- Phone ownership: email OTP verifies the email address, not the phone number. Phone ownership needs a separate phone OTP or an equivalent verification flow.

Credentials that appeared in screenshots are considered compromised. Rotate them before production use; keep SMTP, database, Cloudinary API and LiveKit secrets on a protected server or GitHub Actions secrets, not in app_config.dart.
