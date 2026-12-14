-- Khabare Phase 2: per-user delivery receipts, presence, blocks and reports.
-- Apply after 20261214000100_security_baseline.sql. Does not delete existing data.
begin;

create table if not exists public.message_receipts (
  message_id uuid not null references public.messages(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  delivered_at timestamptz,
  read_at timestamptz,
  primary key (message_id, user_id)
);
create index if not exists message_receipts_user_read_idx
  on public.message_receipts(user_id, read_at);

create table if not exists public.user_blocks (
  blocker_id uuid not null references auth.users(id) on delete cascade,
  blocked_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  constraint user_blocks_no_self check (blocker_id <> blocked_id)
);
create index if not exists user_blocks_blocked_idx on public.user_blocks(blocked_id, blocker_id);

create table if not exists public.user_reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references auth.users(id) on delete cascade,
  reported_user_id uuid not null references auth.users(id) on delete cascade,
  chat_id uuid references public.chats(id) on delete set null,
  reason text not null check (reason in ('spam','harassment','impersonation','scam','other')),
  details text not null default '',
  created_at timestamptz not null default now(),
  status text not null default 'pending' check (status in ('pending','reviewing','resolved','rejected')),
  constraint user_reports_no_self check (reporter_id <> reported_user_id),
  constraint user_reports_details_length check (char_length(details) <= 1000)
);
create index if not exists user_reports_pending_idx on public.user_reports(status, created_at);

create table if not exists public.user_privacy_settings (
  user_id uuid primary key references auth.users(id) on delete cascade,
  last_seen_visible boolean not null default true,
  profile_photo_visible boolean not null default true,
  read_receipts_enabled boolean not null default true,
  updated_at timestamptz not null default now()
);

alter table public.message_receipts enable row level security;
alter table public.user_blocks enable row level security;
alter table public.user_reports enable row level security;
alter table public.user_privacy_settings enable row level security;

revoke all on table public.message_receipts, public.user_blocks,
  public.user_reports, public.user_privacy_settings from public, anon, authenticated;
grant select on table public.message_receipts to authenticated;
grant select, insert, delete on table public.user_blocks to authenticated;
grant select, insert on table public.user_reports to authenticated;
grant select, insert, update on table public.user_privacy_settings to authenticated;

drop policy if exists message_receipts_select_participant on public.message_receipts;
create policy message_receipts_select_participant on public.message_receipts
for select to authenticated using (
  user_id = (select auth.uid())
  or exists (
    select 1 from public.messages m
    where m.id = message_id and m.sender_id = (select auth.uid())
  )
);

drop policy if exists user_blocks_select_own on public.user_blocks;
create policy user_blocks_select_own on public.user_blocks
for select to authenticated using (blocker_id = (select auth.uid()));
drop policy if exists user_blocks_insert_own on public.user_blocks;
create policy user_blocks_insert_own on public.user_blocks
for insert to authenticated with check (blocker_id = (select auth.uid()));
drop policy if exists user_blocks_delete_own on public.user_blocks;
create policy user_blocks_delete_own on public.user_blocks
for delete to authenticated using (blocker_id = (select auth.uid()));

drop policy if exists user_reports_select_own on public.user_reports;
create policy user_reports_select_own on public.user_reports
for select to authenticated using (reporter_id = (select auth.uid()));
drop policy if exists user_reports_insert_own on public.user_reports;
create policy user_reports_insert_own on public.user_reports
for insert to authenticated with check (
  reporter_id = (select auth.uid())
  and reported_user_id <> (select auth.uid())
  and (chat_id is null or private.is_chat_member(chat_id, (select auth.uid())))
);

drop policy if exists user_privacy_select_own on public.user_privacy_settings;
create policy user_privacy_select_own on public.user_privacy_settings
for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists user_privacy_insert_own on public.user_privacy_settings;
create policy user_privacy_insert_own on public.user_privacy_settings
for insert to authenticated with check (user_id = (select auth.uid()));
drop policy if exists user_privacy_update_own on public.user_privacy_settings;
create policy user_privacy_update_own on public.user_privacy_settings
for update to authenticated using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()));

create or replace function private.is_direct_chat_blocked(p_chat_id uuid, p_user_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.chats c
    join public.chat_members other_member on other_member.chat_id = c.id
    join public.user_blocks b
      on (b.blocker_id = p_user_id and b.blocked_id = other_member.user_id)
      or (b.blocker_id = other_member.user_id and b.blocked_id = p_user_id)
    where c.id = p_chat_id
      and c.is_group = false
      and other_member.user_id <> p_user_id
  );
$$;
revoke all on function private.is_direct_chat_blocked(uuid, uuid) from public, anon;
grant execute on function private.is_direct_chat_blocked(uuid, uuid) to authenticated;

drop policy if exists messages_insert_as_self_in_chat on public.messages;
create policy messages_insert_as_self_in_chat on public.messages
for insert to authenticated with check (
  sender_id = (select auth.uid())
  and private.is_chat_member(chat_id, (select auth.uid()))
  and not private.is_direct_chat_blocked(chat_id, (select auth.uid()))
);

create or replace function private.is_user_blocked_between(p_user_id uuid, p_other_user_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $
  select exists (
    select 1 from public.user_blocks b
    where (b.blocker_id = p_user_id and b.blocked_id = p_other_user_id)
       or (b.blocker_id = p_other_user_id and b.blocked_id = p_user_id)
  );
$;
revoke all on function private.is_user_blocked_between(uuid, uuid) from public, anon;
grant execute on function private.is_user_blocked_between(uuid, uuid) to authenticated;

drop policy if exists profiles_select_self_or_chat_contact on public.profiles;
create policy profiles_select_self_or_chat_contact on public.profiles
for select to authenticated using (
  id = (select auth.uid())
  or (
    private.shares_chat_with(id)
    and not private.is_user_blocked_between((select auth.uid()), id)
  )
);

create or replace function public.set_user_block(p_user_id uuid, p_blocked boolean)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_user_id is null or p_user_id = auth.uid() then raise exception 'Invalid user'; end if;
  if not exists (select 1 from public.profiles p where p.id = p_user_id) then
    raise exception 'User not found';
  end if;
  if p_blocked then
    insert into public.user_blocks(blocker_id, blocked_id)
    values (auth.uid(), p_user_id) on conflict do nothing;
  else
    delete from public.user_blocks
    where blocker_id = auth.uid() and blocked_id = p_user_id;
  end if;
end;
$$;

create or replace function public.report_user(
  p_reported_user_id uuid, p_chat_id uuid, p_reason text, p_details text default ''
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_reported_user_id is null or p_reported_user_id = auth.uid() then
    raise exception 'Invalid reported user';
  end if;
  if p_reason not in ('spam','harassment','impersonation','scam','other') then
    raise exception 'Invalid report reason';
  end if;
  if char_length(coalesce(p_details,'')) > 1000 then raise exception 'Details too long'; end if;
  if p_chat_id is not null and not private.is_chat_member(p_chat_id, auth.uid()) then
    raise exception 'Chat access denied';
  end if;
  if p_chat_id is not null and not exists (
    select 1 from public.chat_members cm
    where cm.chat_id = p_chat_id and cm.user_id = p_reported_user_id
  ) then
    raise exception 'Reported user is not a member of this chat';
  end if;
  insert into public.user_reports(reporter_id, reported_user_id, chat_id, reason, details)
  values (auth.uid(), p_reported_user_id, p_chat_id, p_reason, coalesce(p_details,''))
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.set_my_presence(p_is_online boolean)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  update public.profiles
  set is_online = coalesce(p_is_online, false),
      last_seen = case when coalesce(p_is_online, false) then last_seen else now() end
  where id = auth.uid();
end;
$$;

create or replace function public.set_my_privacy_settings(
  p_last_seen_visible boolean, p_profile_photo_visible boolean, p_read_receipts_enabled boolean
)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  insert into public.user_privacy_settings(user_id, last_seen_visible, profile_photo_visible, read_receipts_enabled, updated_at)
  values (auth.uid(), p_last_seen_visible, p_profile_photo_visible, p_read_receipts_enabled, now())
  on conflict (user_id) do update set
    last_seen_visible = excluded.last_seen_visible,
    profile_photo_visible = excluded.profile_photo_visible,
    read_receipts_enabled = excluded.read_receipts_enabled,
    updated_at = now();
end;
$$;

create or replace function private.create_message_receipts()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.message_receipts(message_id, user_id)
  select new.id, cm.user_id
  from public.chat_members cm
  where cm.chat_id = new.chat_id and cm.user_id <> new.sender_id
  on conflict do nothing;
  return new;
end;
$$;
drop trigger if exists messages_create_receipts on public.messages;
create trigger messages_create_receipts after insert on public.messages
for each row execute function private.create_message_receipts();

create or replace function public.mark_chat_delivered(p_chat_id uuid)
returns integer language plpgsql security definer set search_path = ''
as $$
declare v_count integer;
begin
  if auth.uid() is null or not private.is_chat_member(p_chat_id, auth.uid()) then
    raise exception 'Chat membership required';
  end if;
  update public.message_receipts r
  set delivered_at = coalesce(r.delivered_at, now())
  from public.messages m
  where r.message_id = m.id and m.chat_id = p_chat_id
    and r.user_id = auth.uid() and m.sender_id <> auth.uid();
  get diagnostics v_count = row_count;
  update public.messages m set status = 'delivered'
  where m.chat_id = p_chat_id and m.sender_id <> auth.uid() and m.status = 'sent'
    and exists (select 1 from public.chats c where c.id = p_chat_id and c.is_group = false);
  return v_count;
end;
$;

create or replace function public.mark_chat_read(p_chat_id uuid)
returns integer language plpgsql security definer set search_path = ''
as $$
declare v_user_id uuid := auth.uid(); v_updated integer;
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  if not private.is_chat_member(p_chat_id, v_user_id) then
    raise exception 'You are not a member of this chat';
  end if;
  update public.message_receipts r
  set delivered_at = coalesce(r.delivered_at, now()), read_at = coalesce(r.read_at, now())
  from public.messages m
  where r.message_id = m.id and m.chat_id = p_chat_id
    and r.user_id = v_user_id and m.sender_id <> v_user_id
    and r.read_at is null;
  get diagnostics v_updated = row_count;
  update public.messages m set status = 'read'
  where m.chat_id = p_chat_id and m.sender_id <> v_user_id and m.status <> 'read'
    and exists (select 1 from public.chats c where c.id = p_chat_id and c.is_group = false);
  return v_updated;
end;
$$;

revoke all on function public.set_user_block(uuid, boolean) from public, anon;
revoke all on function public.report_user(uuid, uuid, text, text) from public, anon;
revoke all on function public.set_my_presence(boolean) from public, anon;
revoke all on function public.set_my_privacy_settings(boolean, boolean, boolean) from public, anon;
revoke all on function public.mark_chat_delivered(uuid) from public, anon;
grant execute on function public.set_user_block(uuid, boolean) to authenticated;
grant execute on function public.report_user(uuid, uuid, text, text) to authenticated;
grant execute on function public.set_my_presence(boolean) to authenticated;
grant execute on function public.set_my_privacy_settings(boolean, boolean, boolean) to authenticated;
grant execute on function public.mark_chat_delivered(uuid) to authenticated;
grant execute on function public.mark_chat_read(uuid) to authenticated;

commit;
