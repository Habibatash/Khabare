-- Khabare: opt-in native contacts discovery.
-- Apply after 20261214000200_phase_two_social_security.sql.
-- Contact names and emails are never uploaded or stored by this feature.
-- Only normalized phone strings are submitted temporarily for matching.

begin;

create table if not exists private.contact_sync_rate_limits (
  user_id uuid primary key references auth.users(id) on delete cascade,
  window_started_at timestamptz not null,
  request_count integer not null check (request_count >= 0)
);
revoke all on table private.contact_sync_rate_limits from public, anon, authenticated;

create or replace function public.match_contacts(p_phone_numbers text[])
returns table (
  id uuid,
  phone text,
  name text,
  avatar_url text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_count integer;
begin
  if v_user_id is null then
    raise exception 'Authentication required';
  end if;

  if coalesce(cardinality(p_phone_numbers), 0) > 200 then
    raise exception 'A contact lookup batch can contain at most 200 phone numbers';
  end if;

  insert into private.contact_sync_rate_limits as rate_limit
    (user_id, window_started_at, request_count)
  values (v_user_id, clock_timestamp(), 1)
  on conflict (user_id) do update
    set window_started_at =
      case
        when rate_limit.window_started_at <= clock_timestamp() - interval '1 minute'
          then clock_timestamp()
        else rate_limit.window_started_at
      end,
      request_count =
      case
        when rate_limit.window_started_at <= clock_timestamp() - interval '1 minute'
          then 1
        else rate_limit.request_count + 1
      end
  returning request_count into v_count;

  if v_count > 10 then
    raise exception 'Contact matching rate limit exceeded. Try again in one minute.';
  end if;

  return query
  with submitted as (
    select distinct regexp_replace(coalesce(value, ''), '[^0-9]', '', 'g') as digits
    from unnest(coalesce(p_phone_numbers, array[]::text[])) as item(value)
  )
  select p.id, p.phone, p.name, p.avatar_url
  from public.profiles p
  join submitted s
    on regexp_replace(coalesce(p.phone, ''), '[^0-9]', '', 'g') = s.digits
  where p.id <> v_user_id
    and char_length(s.digits) between 7 and 15
    and not exists (
      select 1
      from public.user_blocks b
      where (b.blocker_id = v_user_id and b.blocked_id = p.id)
         or (b.blocker_id = p.id and b.blocked_id = v_user_id)
    )
  order by p.name nulls last
  limit 200;
end;
$$;

revoke all on function public.match_contacts(text[]) from public, anon;
grant execute on function public.match_contacts(text[]) to authenticated;

commit;
