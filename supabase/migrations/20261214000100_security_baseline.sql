-- Khabare security baseline
-- Apply in Supabase SQL Editor after backing up the database.
-- Assumes the five public tables and columns supplied for Khabare already exist.

begin;

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

create table if not exists private.profile_search_rate_limits (
  user_id uuid primary key references auth.users(id) on delete cascade,
  window_started_at timestamptz not null,
  request_count integer not null check (request_count >= 0)
);
revoke all on table private.profile_search_rate_limits from public, anon, authenticated;

create index if not exists chat_members_chat_user_idx on public.chat_members (chat_id, user_id);
create index if not exists chat_members_user_chat_idx on public.chat_members (user_id, chat_id);
create index if not exists messages_chat_created_idx on public.messages (chat_id, created_at);
create index if not exists statuses_user_expires_idx on public.statuses (user_id, expires_at);

create or replace function private.is_chat_member(p_chat_id uuid, p_user_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.chat_members cm
    where cm.chat_id = p_chat_id and cm.user_id = p_user_id
  );
$$;

create or replace function private.shares_chat_with(p_other_user_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.chat_members mine
    join public.chat_members theirs on theirs.chat_id = mine.chat_id
    where mine.user_id = (select auth.uid())
      and theirs.user_id = p_other_user_id
  );
$$;

revoke all on function private.is_chat_member(uuid, uuid) from public, anon;
revoke all on function private.shares_chat_with(uuid) from public, anon;
grant execute on function private.is_chat_member(uuid, uuid) to authenticated;
grant execute on function private.shares_chat_with(uuid) to authenticated;

create or replace function public.search_profiles(p_query text)
returns table (id uuid, phone text, name text, avatar_url text, is_online boolean, last_seen timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_query text := btrim(coalesce(p_query, ''));
  v_phone_query text;
  v_request_count integer;
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  v_query := btrim(regexp_replace(v_query, '[%_]', ' ', 'g'));
  if char_length(v_query) < 3 then return; end if;

  insert into private.profile_search_rate_limits as rate_limit
    (user_id, window_started_at, request_count)
  values (v_user_id, clock_timestamp(), 1)
  on conflict (user_id) do update
    set window_started_at =
      case when rate_limit.window_started_at <= clock_timestamp() - interval '1 minute'
        then clock_timestamp() else rate_limit.window_started_at end,
      request_count =
      case when rate_limit.window_started_at <= clock_timestamp() - interval '1 minute'
        then 1 else rate_limit.request_count + 1 end
  returning request_count into v_request_count;

  if v_request_count > 25 then
    raise exception 'Profile search rate limit exceeded. Try again in one minute.';
  end if;

  v_phone_query := regexp_replace(v_query, '[^0-9]', '', 'g');

  return query
  select p.id, p.phone, p.name, p.avatar_url, p.is_online, p.last_seen
  from public.profiles p
  where p.id <> v_user_id
    and (
      p.name ilike '%' || v_query || '%'
      or (
        v_phone_query <> ''
        and regexp_replace(coalesce(p.phone, ''), '[^0-9]', '', 'g') like '%' || v_phone_query || '%'
      )
    )
  order by p.name nulls last
  limit 20;
end;
$$;

create or replace function public.create_direct_chat(p_other_user_id uuid)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_chat_id uuid;
  v_other_name text;
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  if p_other_user_id is null or p_other_user_id = v_user_id then
    raise exception 'Choose another registered user';
  end if;

  select p.name into v_other_name from public.profiles p where p.id = p_other_user_id;
  if not found then raise exception 'The selected profile does not exist'; end if;

  select c.id into v_chat_id
  from public.chats c
  where coalesce(c.is_group, false) = false
    and exists (select 1 from public.chat_members a where a.chat_id = c.id and a.user_id = v_user_id)
    and exists (select 1 from public.chat_members b where b.chat_id = c.id and b.user_id = p_other_user_id)
  limit 1;

  if v_chat_id is not null then return v_chat_id; end if;

  insert into public.chats (is_group, name)
  values (false, coalesce(nullif(btrim(v_other_name), ''), 'Chat'))
  returning id into v_chat_id;

  insert into public.chat_members (chat_id, user_id, is_pinned, is_archived, is_muted)
  values
    (v_chat_id, v_user_id, false, false, false),
    (v_chat_id, p_other_user_id, false, false, false);

  return v_chat_id;
end;
$$;

create or replace function public.create_group_chat(p_name text, p_member_ids uuid[] default array[]::uuid[])
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_chat_id uuid;
  v_name text := btrim(coalesce(p_name, ''));
  v_missing integer;
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  if char_length(v_name) < 2 or char_length(v_name) > 80 then
    raise exception 'Group name must contain between 2 and 80 characters';
  end if;
  if cardinality(coalesce(p_member_ids, array[]::uuid[])) > 255 then
    raise exception 'A group can contain at most 256 members including its creator';
  end if;

  select count(*) into v_missing
  from (
    select distinct requested.user_id
    from unnest(coalesce(p_member_ids, array[]::uuid[])) as requested(user_id)
    where requested.user_id is not null and requested.user_id <> v_user_id
  ) requested
  where not exists (select 1 from public.profiles p where p.id = requested.user_id);

  if v_missing > 0 then
    raise exception 'One or more selected group members do not exist';
  end if;

  insert into public.chats (is_group, name) values (true, v_name) returning id into v_chat_id;

  insert into public.chat_members (chat_id, user_id, is_pinned, is_archived, is_muted)
  select v_chat_id, members.user_id, false, false, false
  from (
    select v_user_id as user_id
    union
    select unnest(coalesce(p_member_ids, array[]::uuid[]))
  ) members
  where members.user_id is not null;

  return v_chat_id;
end;
$$;

create or replace function public.set_chat_preferences(
  p_chat_id uuid, p_is_pinned boolean default null,
  p_is_archived boolean default null, p_is_muted boolean default null
)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_is_pinned is null and p_is_archived is null and p_is_muted is null then
    raise exception 'No chat preference was supplied';
  end if;
  update public.chat_members cm
  set is_pinned = coalesce(p_is_pinned, cm.is_pinned),
      is_archived = coalesce(p_is_archived, cm.is_archived),
      is_muted = coalesce(p_is_muted, cm.is_muted)
  where cm.chat_id = p_chat_id and cm.user_id = auth.uid();
  if not found then raise exception 'Chat membership not found'; end if;
end;
$$;

create or replace function public.mark_chat_read(p_chat_id uuid)
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_updated integer;
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  if not private.is_chat_member(p_chat_id, v_user_id) then
    raise exception 'You are not a member of this chat';
  end if;
  update public.messages m
  set status = 'read'
  where m.chat_id = p_chat_id and m.sender_id <> v_user_id and m.status <> 'read';
  get diagnostics v_updated = row_count;
  return v_updated;
end;
$$;

create or replace function public.set_message_flags(
  p_message_id uuid, p_is_starred boolean default null, p_is_deleted boolean default null
)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_chat_id uuid;
  v_sender_id uuid;
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  if p_is_starred is null and p_is_deleted is null then
    raise exception 'No message change was supplied';
  end if;
  select m.chat_id, m.sender_id into v_chat_id, v_sender_id
  from public.messages m where m.id = p_message_id;
  if not found or not private.is_chat_member(v_chat_id, v_user_id) then
    raise exception 'Message not found or access denied';
  end if;
  if p_is_deleted is not null and v_sender_id <> v_user_id then
    raise exception 'You can only delete your own messages';
  end if;
  update public.messages m
  set is_starred = coalesce(p_is_starred, m.is_starred),
      is_deleted = coalesce(p_is_deleted, m.is_deleted)
  where m.id = p_message_id;
end;
$$;

create or replace function public.set_chat_disappear_duration(p_chat_id uuid, p_duration text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_duration is not null and p_duration not in ('24 hours', '7 days', '90 days') then
    raise exception 'Unsupported disappearing-message duration';
  end if;
  if not private.is_chat_member(p_chat_id, auth.uid()) then
    raise exception 'You are not a member of this chat';
  end if;
  update public.chats set disappear_duration = p_duration where id = p_chat_id;
end;
$$;

revoke all on function public.search_profiles(text) from public, anon;
revoke all on function public.create_direct_chat(uuid) from public, anon;
revoke all on function public.create_group_chat(text, uuid[]) from public, anon;
revoke all on function public.set_chat_preferences(uuid, boolean, boolean, boolean) from public, anon;
revoke all on function public.mark_chat_read(uuid) from public, anon;
revoke all on function public.set_message_flags(uuid, boolean, boolean) from public, anon;
revoke all on function public.set_chat_disappear_duration(uuid, text) from public, anon;

grant execute on function public.search_profiles(text) to authenticated;
grant execute on function public.create_direct_chat(uuid) to authenticated;
grant execute on function public.create_group_chat(text, uuid[]) to authenticated;
grant execute on function public.set_chat_preferences(uuid, boolean, boolean, boolean) to authenticated;
grant execute on function public.mark_chat_read(uuid) to authenticated;
grant execute on function public.set_message_flags(uuid, boolean, boolean) to authenticated;
grant execute on function public.set_chat_disappear_duration(uuid, text) to authenticated;

do $$
declare policy_row record;
begin
  for policy_row in
    select schemaname, tablename, policyname
    from pg_policies
    where schemaname = 'public'
      and tablename in ('profiles', 'chats', 'chat_members', 'messages', 'statuses')
  loop
    execute format('drop policy if exists %I on %I.%I',
      policy_row.policyname, policy_row.schemaname, policy_row.tablename);
  end loop;
end;
$$;

alter table public.profiles enable row level security;
alter table public.chats enable row level security;
alter table public.chat_members enable row level security;
alter table public.messages enable row level security;
alter table public.statuses enable row level security;

revoke all on table public.profiles, public.chats, public.chat_members,
  public.messages, public.statuses from anon, authenticated;

grant select, insert, update on public.profiles to authenticated;
grant select on public.chats to authenticated;
grant select, delete on public.chat_members to authenticated;
grant select, insert on public.messages to authenticated;
grant select, insert, delete on public.statuses to authenticated;

create policy profiles_select_self_or_chat_contact on public.profiles
for select to authenticated
using (id = (select auth.uid()) or private.shares_chat_with(id));

create policy profiles_insert_own on public.profiles
for insert to authenticated
with check (id = (select auth.uid()));

create policy profiles_update_own on public.profiles
for update to authenticated
using (id = (select auth.uid()))
with check (id = (select auth.uid()));

create policy chats_select_members on public.chats
for select to authenticated
using (private.is_chat_member(id, (select auth.uid())));

create policy chat_members_select_same_chat on public.chat_members
for select to authenticated
using (private.is_chat_member(chat_id, (select auth.uid())));

create policy chat_members_delete_self on public.chat_members
for delete to authenticated
using (user_id = (select auth.uid()));

create policy messages_select_chat_members on public.messages
for select to authenticated
using (private.is_chat_member(chat_id, (select auth.uid())));

create policy messages_insert_as_self_in_chat on public.messages
for insert to authenticated
with check (
  sender_id = (select auth.uid())
  and private.is_chat_member(chat_id, (select auth.uid()))
);

create policy statuses_select_owner_or_chat_contacts on public.statuses
for select to authenticated
using (
  expires_at > statement_timestamp()
  and (user_id = (select auth.uid()) or private.shares_chat_with(user_id))
);

create policy statuses_insert_own on public.statuses
for insert to authenticated
with check (user_id = (select auth.uid()));

create policy statuses_delete_own on public.statuses
for delete to authenticated
using (user_id = (select auth.uid()));

commit;
