-- Live platform usage monitoring for the Super Admin workspace.
-- Stores only a heartbeat per authenticated browser session; no IP address or page history.

create table if not exists public.platform_user_sessions (
  session_id uuid primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null check (role in ('super_admin','school_admin','teacher','parent','student','bus_driver')),
  school_id uuid references public.schools(id) on delete cascade,
  started_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  constraint platform_user_sessions_school_role_check
    check ((role = 'super_admin' and school_id is null) or role <> 'super_admin')
);

create index if not exists platform_user_sessions_last_seen_idx
  on public.platform_user_sessions (last_seen_at desc);
create index if not exists platform_user_sessions_role_last_seen_idx
  on public.platform_user_sessions (role, last_seen_at desc);

alter table public.platform_user_sessions enable row level security;

drop policy if exists platform_user_sessions_read_own_or_super_admin on public.platform_user_sessions;
create policy platform_user_sessions_read_own_or_super_admin
on public.platform_user_sessions
for select
to authenticated
using (user_id = (select auth.uid()) or (select private.is_super_admin()));

drop policy if exists platform_user_sessions_insert_own on public.platform_user_sessions;
create policy platform_user_sessions_insert_own
on public.platform_user_sessions
for insert
to authenticated
with check (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid())
      and coalesce(p.account_status, 'active') = 'active'
      and p.role = platform_user_sessions.role
      and p.school_id is not distinct from platform_user_sessions.school_id
  )
);

drop policy if exists platform_user_sessions_update_own on public.platform_user_sessions;
create policy platform_user_sessions_update_own
on public.platform_user_sessions
for update
to authenticated
using (user_id = (select auth.uid()))
with check (
  user_id = (select auth.uid())
  and exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid())
      and coalesce(p.account_status, 'active') = 'active'
      and p.role = platform_user_sessions.role
      and p.school_id is not distinct from platform_user_sessions.school_id
  )
);

drop policy if exists platform_user_sessions_delete_own on public.platform_user_sessions;
create policy platform_user_sessions_delete_own
on public.platform_user_sessions
for delete
to authenticated
using (user_id = (select auth.uid()));

grant select, insert, update, delete on public.platform_user_sessions to authenticated;

-- Return aggregate counts only; Super Admin never receives other users' identity details.
create or replace function public.get_platform_live_usage()
returns jsonb
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_active_users integer := 0;
  v_active_sessions integer := 0;
  v_by_role jsonb := '{}'::jsonb;
begin
  if not private.is_super_admin() then
    raise exception 'Only Super Admin can view platform usage';
  end if;

  select count(distinct s.user_id)::integer, count(*)::integer
    into v_active_users, v_active_sessions
  from public.platform_user_sessions s
  where s.last_seen_at >= now() - interval '2 minutes';

  select coalesce(jsonb_object_agg(r.role, r.user_count), '{}'::jsonb)
    into v_by_role
  from (
    select s.role, count(distinct s.user_id)::integer as user_count
    from public.platform_user_sessions s
    where s.last_seen_at >= now() - interval '2 minutes'
    group by s.role
  ) r;

  return jsonb_build_object(
    'active_users', coalesce(v_active_users, 0),
    'active_sessions', coalesce(v_active_sessions, 0),
    'by_role', v_by_role,
    'sampled_at', now()
  );
end;
$$;

revoke all on function public.get_platform_live_usage() from public;
grant execute on function public.get_platform_live_usage() to authenticated;

create table if not exists public.platform_usage_peaks (
  bucket_start timestamptz primary key,
  peak_active_users integer not null default 0 check (peak_active_users >= 0),
  peak_active_sessions integer not null default 0 check (peak_active_sessions >= 0),
  peak_by_role jsonb not null default '{}'::jsonb,
  sampled_at timestamptz not null default now()
);

alter table public.platform_usage_peaks enable row level security;

drop policy if exists platform_usage_peaks_super_admin_all on public.platform_usage_peaks;
create policy platform_usage_peaks_super_admin_all
on public.platform_usage_peaks
for all
to authenticated
using ((select private.is_super_admin()))
with check ((select private.is_super_admin()));

grant select, insert, update on public.platform_usage_peaks to authenticated;
