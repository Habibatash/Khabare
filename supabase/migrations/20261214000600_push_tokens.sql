-- Khabare: FCM device token registration.
-- The Firebase service-account private key is NOT stored in this database or app.
-- It belongs in Supabase Edge Function secrets.

begin;

create table if not exists public.device_push_tokens (
  token text primary key check (char_length(token) between 20 and 4096),
  user_id uuid not null references auth.users(id) on delete cascade,
  platform text not null check (platform in ('android','ios')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists device_push_tokens_user_idx
  on public.device_push_tokens(user_id);

alter table public.device_push_tokens enable row level security;
revoke all on table public.device_push_tokens from public, anon, authenticated;
grant select on table public.device_push_tokens to authenticated;

drop policy if exists device_push_tokens_select_own on public.device_push_tokens;
create policy device_push_tokens_select_own on public.device_push_tokens
for select to authenticated
using (user_id = (select auth.uid()));

create or replace function public.register_device_push_token(
  p_token text,
  p_platform text default 'android'
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_token is null or char_length(p_token) < 20 or char_length(p_token) > 4096 then
    raise exception 'Invalid device push token';
  end if;
  if p_platform not in ('android','ios') then
    raise exception 'Unsupported device platform';
  end if;

  insert into public.device_push_tokens(token, user_id, platform, created_at, updated_at)
  values (p_token, auth.uid(), p_platform, now(), now())
  on conflict (token) do update
    set user_id = excluded.user_id,
        platform = excluded.platform,
        updated_at = now();
end;
$$;

create or replace function public.unregister_device_push_token(p_token text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_token is null or p_token = '' then
    raise exception 'A device token is required';
  end if;

  delete from public.device_push_tokens
  where token = p_token and user_id = auth.uid();
end;
$$;

revoke all on function public.register_device_push_token(text, text) from public, anon;
revoke all on function public.unregister_device_push_token(text) from public, anon;
grant execute on function public.register_device_push_token(text, text) to authenticated;
grant execute on function public.unregister_device_push_token(text) to authenticated;

commit;
