-- Khabare: real public channels, followers and channel posts.
-- Apply after 20261214000100_security_baseline.sql and 20261214000200_phase_two_social_security.sql.
-- Idempotent setup; existing tables and rows are not deleted.

begin;

create table if not exists public.channels (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 2 and 80),
  description text not null default '' check (char_length(description) <= 500),
  avatar_url text,
  is_public boolean not null default true,
  created_at timestamptz not null default now()
);

create index if not exists channels_public_created_idx
  on public.channels(is_public, created_at desc);
create index if not exists channels_owner_created_idx
  on public.channels(owner_id, created_at desc);

create table if not exists public.channel_members (
  channel_id uuid not null references public.channels(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'follower' check (role in ('owner','follower')),
  joined_at timestamptz not null default now(),
  primary key (channel_id, user_id)
);
create index if not exists channel_members_user_joined_idx
  on public.channel_members(user_id, joined_at desc);

create table if not exists public.channel_posts (
  id uuid primary key default gen_random_uuid(),
  channel_id uuid not null references public.channels(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  content text not null default '' check (char_length(content) <= 4000),
  media_url text,
  media_type text not null default 'text'
    check (media_type in ('text','image','file')),
  created_at timestamptz not null default now(),
  constraint channel_post_has_content_or_media
    check (char_length(btrim(content)) > 0 or media_url is not null)
);
create index if not exists channel_posts_feed_idx
  on public.channel_posts(channel_id, created_at desc);

alter table public.channels enable row level security;
alter table public.channel_members enable row level security;
alter table public.channel_posts enable row level security;

revoke all on table public.channels, public.channel_members, public.channel_posts
  from public, anon, authenticated;
grant select on table public.channels, public.channel_members, public.channel_posts
  to authenticated;

create or replace function private.is_channel_member(
  p_channel_id uuid,
  p_user_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $
  select exists (
    select 1
    from public.channel_members cm
    where cm.channel_id = p_channel_id
      and cm.user_id = p_user_id
  );
$;

create or replace function private.is_channel_owner(
  p_channel_id uuid,
  p_user_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $
  select exists (
    select 1
    from public.channels c
    where c.id = p_channel_id
      and c.owner_id = p_user_id
  );
$;

revoke all on function private.is_channel_member(uuid, uuid) from public, anon;
revoke all on function private.is_channel_owner(uuid, uuid) from public, anon;
grant execute on function private.is_channel_member(uuid, uuid) to authenticated;
grant execute on function private.is_channel_owner(uuid, uuid) to authenticated;

drop policy if exists channels_select_public_or_owner on public.channels;
create policy channels_select_public_or_owner on public.channels
for select to authenticated
using (
  is_public
  or owner_id = (select auth.uid())
  or private.is_channel_member(id, (select auth.uid()))
);

drop policy if exists channel_members_select_self_or_owner on public.channel_members;
create policy channel_members_select_self_or_owner on public.channel_members
for select to authenticated
using (
  user_id = (select auth.uid())
  or private.is_channel_owner(channel_id, (select auth.uid()))
);

drop policy if exists channel_posts_select_public_or_member on public.channel_posts;
create policy channel_posts_select_public_or_member on public.channel_posts
for select to authenticated
using (
  exists (
    select 1 from public.channels c
    where c.id = channel_id
      and (
        c.is_public
        or c.owner_id = (select auth.uid())
        or private.is_channel_member(c.id, (select auth.uid()))
      )
  )
);

create or replace function public.create_channel(
  p_title text,
  p_description text default '',
  p_avatar_url text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_channel_id uuid;
  v_title text := btrim(coalesce(p_title, ''));
  v_description text := btrim(coalesce(p_description, ''));
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  if char_length(v_title) < 2 or char_length(v_title) > 80 then
    raise exception 'Channel title must contain 2 to 80 characters';
  end if;
  if char_length(v_description) > 500 then
    raise exception 'Channel description is too long';
  end if;

  insert into public.channels(owner_id, title, description, avatar_url, is_public)
  values (v_user_id, v_title, v_description, p_avatar_url, true)
  returning id into v_channel_id;

  insert into public.channel_members(channel_id, user_id, role)
  values (v_channel_id, v_user_id, 'owner');

  return v_channel_id;
end;
$$;

create or replace function public.follow_channel(p_channel_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_owner_id uuid;
  v_is_public boolean;
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  select c.owner_id, c.is_public into v_owner_id, v_is_public
  from public.channels c where c.id = p_channel_id;
  if not found or not v_is_public then raise exception 'Channel not found'; end if;
  if v_owner_id = v_user_id then return; end if;

  insert into public.channel_members(channel_id, user_id, role)
  values (p_channel_id, v_user_id, 'follower')
  on conflict (channel_id, user_id) do nothing;
end;
$$;

create or replace function public.unfollow_channel(p_channel_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  delete from public.channel_members
  where channel_id = p_channel_id
    and user_id = auth.uid()
    and role = 'follower';
end;
$$;

create or replace function public.publish_channel_post(
  p_channel_id uuid,
  p_content text default '',
  p_media_url text default null,
  p_media_type text default 'text'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_post_id uuid;
  v_content text := coalesce(p_content, '');
begin
  if v_user_id is null then raise exception 'Authentication required'; end if;
  if p_media_type not in ('text','image','file') then
    raise exception 'Unsupported channel media type';
  end if;
  if char_length(v_content) > 4000 then
    raise exception 'Channel post is too long';
  end if;
  if char_length(btrim(v_content)) = 0 and p_media_url is null then
    raise exception 'Post text or media is required';
  end if;
  if not exists (
    select 1 from public.channels c
    where c.id = p_channel_id and c.owner_id = v_user_id
  ) then
    raise exception 'Only the channel owner can publish posts';
  end if;

  insert into public.channel_posts(channel_id, sender_id, content, media_url, media_type)
  values (p_channel_id, v_user_id, v_content, p_media_url, p_media_type)
  returning id into v_post_id;
  return v_post_id;
end;
$$;

revoke all on function public.create_channel(text, text, text) from public, anon;
revoke all on function public.follow_channel(uuid) from public, anon;
revoke all on function public.unfollow_channel(uuid) from public, anon;
revoke all on function public.publish_channel_post(uuid, text, text, text) from public, anon;
grant execute on function public.create_channel(text, text, text) to authenticated;
grant execute on function public.follow_channel(uuid) to authenticated;
grant execute on function public.unfollow_channel(uuid) to authenticated;
grant execute on function public.publish_channel_post(uuid, text, text, text) to authenticated;

commit;
