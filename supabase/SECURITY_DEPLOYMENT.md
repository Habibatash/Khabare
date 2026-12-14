# Khabare — Phase 1 security deployment

This phase hardens the current Supabase schema without requiring a paid service.

## Before you start

1. Do not install a build that expects the new RPC functions until the SQL migration completes successfully.
2. In Supabase Dashboard, make a database backup/export if available. At minimum, export the five tables before changing policies.
3. This migration intentionally removes existing RLS policies on these five tables and replaces them. It does not delete rows or change the supplied table definitions. Review any custom policies first.

## Apply the migration manually

1. Open https://supabase.com/dashboard/project/pzasuknwbrgccrlmjtep
2. Choose **SQL Editor** from the left menu.
3. Select **New query**.
4. Open the migration in GitHub:
   https://github.com/Habibatash/Khabare/blob/main/supabase/migrations/20261214000100_security_baseline.sql
5. Copy the entire SQL file into the Supabase SQL Editor.
6. Press **Run** once and wait for the success message.
7. If any error appears, stop. Do not install the new APK; send the exact error text or a screenshot.

## Verify Row Level Security

In Supabase, open **Table Editor** and inspect profiles, chats, chat_members, messages and statuses. Confirm RLS is enabled for all five.

Run this read-only check in SQL Editor:

    select
      c.relname as table_name,
      c.relrowsecurity as rls_enabled
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relname in ('profiles', 'chats', 'chat_members', 'messages', 'statuses')
    order by c.relname;

All five rows should show rls_enabled = true.

## Functional security test (use two test accounts)

1. Create or use two Khabare test accounts, A and B, with different email addresses and phone numbers.
2. From A, search for B using at least three characters of the display name or phone number, then start a direct chat.
3. Confirm B can see the same chat and messages sent in it.
4. Create a group with A and B; confirm both members can see it.
5. Confirm a non-member account cannot see either chat or its messages.
6. Confirm a user can pin, archive and mute their own chat without changing another member's preferences.
7. Confirm a user can mark messages as read but cannot soft-delete another user's message.

Do not test access control using a production account with private conversations.

## What this migration changes

- Enables RLS on the five supplied tables and replaces their existing policies.
- Makes profiles private by default; users can read themselves and people sharing a chat.
- Adds rate-limited search_profiles RPC: at least 3 search characters, at most 20 results and 25 requests/minute per signed-in user.
- Creates direct/group chats through scoped RPCs instead of direct client-side inserts.
- Routes chat preferences, read receipts, message flags and disappearing-message settings through scoped RPCs.
- Allows active statuses to be viewed by their owner and people sharing at least one chat. This is not yet a contacts-only audience selector.

## Manual tasks still required from the owner

- Keep Supabase Email Auth and Confirm Email enabled, with SMTP working. Email OTP verifies the email address, not phone ownership.
- Rotate credentials exposed in the earlier config.php screenshot: old Gmail App Password, old database password, old Cloudinary API secret and old LiveKit secret. Do not paste replacements into chat or GitHub.
- Keep Supabase service-role keys, SMTP passwords, Firebase service-account private keys and Cloudinary API secrets out of Flutter and the repository.
- For Phase 2 FCM, create a Firebase Android app with package ID com.khabare.app. Keep private service-account keys out of the repository.

## Not in Phase 1

Push notifications, native contacts import, per-user starred-message storage, end-to-end encryption, real voice/video calls, linked-device synchronization and a production-grade report/block moderation system are planned for Phase 2.


## Phase 2 database migration

After Phase 1 is successfully applied and verified, back up the database again and apply:
`supabase/migrations/20261214000200_phase_two_social_security.sql`

1. Open the same Supabase project → SQL Editor → New query.
2. Copy the entire Phase 2 migration from:
   https://github.com/Habibatash/Khabare/blob/main/supabase/migrations/20261214000200_phase_two_social_security.sql
3. Run it once. It adds per-user message receipts, server-side block/report records, privacy preference storage, presence RPCs, and membership-scoped delivery/read functions.
4. Verify that `message_receipts`, `user_blocks`, `user_reports`, and `user_privacy_settings` exist and have RLS enabled.
5. Test with two non-production accounts: send a message, open the recipient chat, verify delivery/read receipt rows; block the other account and confirm new direct messages are rejected; submit a test report and confirm it appears only to the reporting account.

The app's online/last-seen updates are best-effort and depend on network connectivity. The privacy preference values are persisted, but field-level enforcement for hiding profile photos/last-seen is not yet complete. Do not treat these preferences as a security boundary.

## Phase 2 implementation status

Implemented in the app/database code: device app lock, per-recipient delivery receipt records, read receipt records, presence updates, real server-backed direct-chat blocking, and server-backed user reports. Existing email OTP, profile, chat, media and group creation remain.

Still requires owner setup or further engineering: Firebase project configuration and FCM credentials for push delivery; native contacts permission and matching; full group-admin/member-management tools; a complete account data export/delete workflow; verified end-to-end encryption; real LiveKit voice/video calls; and cryptographically authenticated linked-device synchronization. These must not be represented as live features until implemented and tested.
