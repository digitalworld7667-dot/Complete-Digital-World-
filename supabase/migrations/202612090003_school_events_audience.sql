alter table public.school_events
  add column if not exists class_name text,
  add column if not exists section text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.school_events'::regclass
      and conname='school_events_audience_check'
  ) then
    alter table public.school_events
      add constraint school_events_audience_check
      check (audience in ('all','students','parents','teachers'));
  end if;
end $$;

create or replace function private.can_read_school_event(
  p_school_id uuid,
  p_audience text,
  p_class_name text,
  p_section text
) returns boolean
language sql stable security definer set search_path=''
as $function$
  select case
    when private.is_super_admin() then true
    when private.has_school_role(p_school_id,array['school_admin']::text[]) then true
    when exists (
      select 1 from public.profiles p
      where p.id=(select auth.uid()) and p.school_id=p_school_id
        and p.role='teacher' and p.account_status='active'
        and private.is_school_subscription_current(p_school_id)
    ) then p_audience in ('all','teachers')
    when exists (
      select 1 from public.students s
      join public.profiles p on p.id=s.profile_id
      where s.school_id=p_school_id and p.id=(select auth.uid())
        and p.role='student' and p.account_status='active'
        and private.is_school_subscription_current(p_school_id)
        and (p_class_name is null or s.class_name=p_class_name)
        and (p_section is null or coalesce(s.section,'')=p_section)
    ) then p_audience in ('all','students')
    when p_audience in ('all','parents') then exists (
      select 1 from public.parents pa
      join public.students s on s.id=pa.student_id
      join public.profiles p on p.id=pa.profile_id
      where s.school_id=p_school_id and p.id=(select auth.uid())
        and p.role='parent' and p.account_status='active'
        and private.is_school_subscription_current(p_school_id)
        and (p_class_name is null or s.class_name=p_class_name)
        and (p_section is null or coalesce(s.section,'')=p_section)
    )
    else false
  end
$function$;

revoke all on function private.can_read_school_event(uuid,text,text,text) from public;
grant execute on function private.can_read_school_event(uuid,text,text,text) to authenticated;

drop policy if exists school_events_read on public.school_events;
create policy school_events_read on public.school_events
for select to authenticated
using (
  (
    private.can_read_school_event(school_id,audience,class_name,section)
    and event_date>=current_date
  )
  or private.is_super_admin()
  or private.has_school_role(school_id,array['school_admin']::text[])
);
