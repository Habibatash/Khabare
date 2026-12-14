-- Khabare: communities with sub-groups backed by real chat membership.
-- Apply after security baseline 001 and Phase 2 social security migration 002.

begin;

create table if not exists public.communities (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 2 and 80),
  description text not null default '' check (char_length(description) <= 500),
  avatar_url text,
  is_public boolean not null default true,
  created_at timestamptz not null default now()
);
create index if not exists communities_public_created_idx
  on public.communities(is_public, created_at desc);
create index if not exists communities_owner_created_idx
  on public.communities(owner_id, created_at desc);

create table if not exists public.community_members (
  community_id uuid not null references public.communities(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'member' check (role in ('owner','admin','member')),
  joined_at timestamptz not null default now(),
  primary key (community_id, user_id)
);
create index if not exists community_members_user_idx
  on public.community_members(user_id, joined_at desc);

create table if not exists public.community_groups (
  community_id uuid not null references public.communities(id) on delete cascade,
  chat_id uuid not null references public.chats(id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 2 and 80),
  added_by uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (community_id, chat_id)
);
create index if not exists community_groups_chat_idx
  on public.community_groups(chat_id);

-- chat_members must uniquely identify one user's membership in a chat.
-- If older data contains duplicates, this index intentionally fails rather
-- than silently deleting or merging membership records.
create unique index if not exists chat_members_chat_user_unique_idx
  on public.chat_members(chat_id, user_id);

alter table public.communities enable row level security;
alter table public.community_members enable row level security;
alter table public.community_groups enable row level security;

revoke all on table public.communities, public.community_members, public.community_groups
  from public, anon, authenticated;
grant select on table public.communities, public.community_members, public.community_groups
  to authenticated;

create or replace function private.is_community_member(
  p_community_id uuid,
  p_user_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as 'select exists (
  select 1
  from public.community_members cm
  where cm.community_id = p_community_id
    and cm.user_id = p_user_id
)';

create or replace function private.is_community_admin(
  p_community_id uuid,
  p_user_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as 'select exists (
  select 1
  from public.community_members cm
  where cm.community_id = p_community_id
    and cm.user_id = p_user_id
    and cm.role in (''owner'', ''admin'')
)';

revoke all on function private.is_community_member(uuid, uuid) from public, anon;
revoke all on function private.is_community_admin(uuid, uuid) from public, anon;
grant execute on function private.is_community_member(uuid, uuid) to authenticated;
grant execute on function private.is_community_admin(uuid, uuid) to authenticated;

drop policy if exists communities_select_public_or_member on public.communities;
create policy communities_select_public_or_member on public.communities
for select to authenticated
using (
  is_public
  or owner_id = (select auth.uid())
  or private.is_community_member(id, (select auth.uid()))
);

drop policy if exists community_members_select_self_or_admin on public.community_members;
create policy community_members_select_self_or_admin on public.community_members
for select to authenticated
using (
  user_id = (select auth.uid())
  or private.is_community_admin(community_id, (select auth.uid()))
);

drop policy if exists community_groups_select_members on public.community_groups;
create policy community_groups_select_members on public.community_groups
for select to authenticated
using (private.is_community_member(community_id, (select auth.uid())));

create or replace function public.create_community(
  p_title text,
  p_description text default '',
  p_avatar_url text default null,
  p_is_public boolean default true
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_id uuid;
  v_title text := btrim(coalesce(p_title, ''));
  v_description text := btrim(coalesce(p_description, ''));
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  if char_length(v_title) < 2 or char_length(v_title) > 80 then
    raise exception 'Community title must contain 2 to 80 characters';
  end if;
  if char_length(v_description) > 500 then
    raise exception 'Community description is too long';
  end if;

  insert into public.communities(owner_id, title, description, avatar_url, is_public)
  values (v_user_id, v_title, v_description, p_avatar_url, coalesce(p_is_public, true))
  returning id into v_id;

  insert into public.community_members(community_id, user_id, role)
  values (v_id, v_user_id, 'owner');

  return v_id;
end;
$$;

create or replace function public.join_community(p_community_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_public boolean;
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  select c.is_public into v_public
  from public.communities c where c.id = p_community_id;
  if not found or not coalesce(v_public, false) then
    raise exception 'This community is private or does not exist';
  end if;

  insert into public.community_members(community_id, user_id, role)
  values (p_community_id, v_user_id, 'member')
  on conflict (community_id, user_id) do nothing;
end;
$$;

create or replace function public.leave_community(p_community_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  delete from public.community_members
  where community_id = p_community_id
    and user_id = auth.uid()
    and role <> 'owner';
  if not found then
    raise exception 'Community owner cannot leave; transfer ownership first';
  end if;
end;
$$;

create or replace function public.create_community_group(
  p_community_id uuid,
  p_title text,
  p_member_ids uuid[] default array[]::uuid[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_title text := btrim(coalesce(p_title, ''));
  v_chat_id uuid;
  v_member_id uuid;
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  if not private.is_community_admin(p_community_id, v_user_id) then
    raise exception 'Only community owners and admins can create sub-groups';
  end if;
  if char_length(v_title) < 2 or char_length(v_title) > 80 then
    raise exception 'Sub-group title must contain 2 to 80 characters';
  end if;

  v_chat_id := public.create_group_chat(v_title, coalesce(p_member_ids, array[]::uuid[]));

  insert into public.community_groups(community_id, chat_id, title, added_by)
  values (p_community_id, v_chat_id, v_title, v_user_id);

  insert into public.community_members(community_id, user_id, role)
  select p_community_id, invited.user_id, 'member'
  from (
    select distinct unnest(coalesce(p_member_ids, array[]::uuid[])) as user_id
    union
    select v_user_id
  ) invited
  where invited.user_id is not null
  on conflict (community_id, user_id) do nothing;

  return v_chat_id;
end;
$$;

create or replace function public.join_community_group(
  p_community_id uuid,
  p_chat_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not private.is_community_member(p_community_id, auth.uid()) then
    raise exception 'Community membership required';
  end if;
  if not exists (
    select 1 from public.community_groups cg
    where cg.community_id = p_community_id and cg.chat_id = p_chat_id
  ) then
    raise exception 'Sub-group not found in this community';
  end if;

  insert into public.chat_members(chat_id, user_id, is_pinned, is_archived, is_muted)
  values (p_chat_id, auth.uid(), false, false, false)
  on conflict (chat_id, user_id) do nothing;

  return p_chat_id;
end;
$$;

revoke all on function public.create_community(text, text, text, boolean) from public, anon;
revoke all on function public.join_community(uuid) from public, anon;
revoke all on function public.leave_community(uuid) from public, anon;
revoke all on function public.create_community_group(uuid, text, uuid[]) from public, anon;
revoke all on function public.join_community_group(uuid, uuid) from public, anon;

grant execute on function public.create_community(text, text, text, boolean) to authenticated;
grant execute on function public.join_community(uuid) to authenticated;
grant execute on function public.leave_community(uuid) to authenticated;
grant execute on function public.create_community_group(uuid, text, uuid[]) to authenticated;
grant execute on function public.join_community_group(uuid, uuid) to authenticated;

commit;
