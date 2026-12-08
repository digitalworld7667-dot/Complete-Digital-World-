-- Attendance windows, teacher QR identity, and automatic end-of-window closure.
create schema if not exists private;

create table if not exists public.teacher_attendance_qr_tokens (
  id uuid primary key default gen_random_uuid(),
  school_id uuid not null references public.schools(id) on delete cascade,
  teacher_id uuid not null references public.teachers(id) on delete cascade,
  token uuid not null unique default gen_random_uuid(),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  revoked_at timestamptz,
  unique (teacher_id)
);
alter table public.teacher_attendance_qr_tokens enable row level security;
revoke all on public.teacher_attendance_qr_tokens from anon, authenticated;
grant select, insert, update on public.teacher_attendance_qr_tokens to authenticated;
drop policy if exists teacher_attendance_qr_admin_read on public.teacher_attendance_qr_tokens;
create policy teacher_attendance_qr_admin_read on public.teacher_attendance_qr_tokens
for select to authenticated using (
  private.is_super_admin() or private.has_school_role(school_id, array['school_admin']::text[])
);
drop policy if exists teacher_attendance_qr_admin_write on public.teacher_attendance_qr_tokens;
create policy teacher_attendance_qr_admin_write on public.teacher_attendance_qr_tokens
for all to authenticated using (
  private.is_super_admin() or private.has_school_role(school_id, array['school_admin']::text[])
) with check (
  private.is_super_admin() or private.has_school_role(school_id, array['school_admin']::text[])
);

create or replace function public.get_or_create_teacher_attendance_qr(p_teacher_id uuid)
returns table(token uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare v_teacher public.teachers%rowtype; v_token uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select * into v_teacher from public.teachers where id=p_teacher_id;
  if not found then raise exception 'Teacher not found'; end if;
  if not (private.is_super_admin() or private.has_school_role(v_teacher.school_id,array['school_admin']::text[])) then
    raise exception 'Only the institution administrator can generate teacher QR cards';
  end if;
  insert into public.teacher_attendance_qr_tokens(school_id,teacher_id,created_by)
  values(v_teacher.school_id,v_teacher.id,auth.uid())
  on conflict (teacher_id) do update set revoked_at=null
  returning public.teacher_attendance_qr_tokens.token into v_token;
  return query select v_token;
end;
$$;
revoke all on function public.get_or_create_teacher_attendance_qr(uuid) from public, anon;
grant execute on function public.get_or_create_teacher_attendance_qr(uuid) to authenticated;

create or replace function public.mark_attendance_by_qr(p_token uuid)
returns table(person_name text, person_type text, attendance_status text, already_marked boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_student public.students%rowtype;
  v_teacher public.teachers%rowtype;
  v_settings public.school_settings%rowtype;
  v_date date;
  v_now time;
  v_open time;
  v_close time;
  v_inserted boolean := false;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;

  select s.* into v_student
  from public.student_attendance_qr_tokens q
  join public.students s on s.id=q.student_id and s.school_id=q.school_id
  where q.token=p_token and q.revoked_at is null and s.student_status='active';
  if found then
    if not (private.is_super_admin() or private.has_school_role(v_student.school_id,array['school_admin','teacher']::text[])) then
      raise exception 'Not authorized to scan attendance for this student';
    end if;
    select * into v_settings from public.school_settings where school_id=v_student.school_id;
    v_date := (now() at time zone coalesce(v_settings.timezone,'Asia/Kolkata'))::date;
    v_now := (now() at time zone coalesce(v_settings.timezone,'Asia/Kolkata'))::time;
    v_open := nullif(v_settings.settings->>'attendance_open_time','')::time;
    v_close := nullif(v_settings.settings->>'attendance_close_time','')::time;
    if v_open is null or v_close is null then raise exception 'The school attendance window has not been configured'; end if;
    if v_now < v_open or v_now >= v_close then raise exception 'Attendance scanning is currently closed'; end if;
    insert into public.attendance(school_id,student_id,attendance_date,status,marked_by)
    values(v_student.school_id,v_student.id,v_date,'present',auth.uid())
    on conflict (student_id,attendance_date) do nothing returning true into v_inserted;
    return query select v_student.student_name,'student'::text,'present'::text,not coalesce(v_inserted,false);
    return;
  end if;

  select t.* into v_teacher
  from public.teacher_attendance_qr_tokens q
  join public.teachers t on t.id=q.teacher_id and t.school_id=q.school_id
  where q.token=p_token and q.revoked_at is null;
  if found then
    if not (private.is_super_admin() or private.has_school_role(v_teacher.school_id,array['school_admin','teacher']::text[])) then
      raise exception 'Not authorized to scan teacher attendance';
    end if;
    select * into v_settings from public.school_settings where school_id=v_teacher.school_id;
    v_date := (now() at time zone coalesce(v_settings.timezone,'Asia/Kolkata'))::date;
    v_now := (now() at time zone coalesce(v_settings.timezone,'Asia/Kolkata'))::time;
    v_open := nullif(v_settings.settings->>'attendance_open_time','')::time;
    v_close := nullif(v_settings.settings->>'attendance_close_time','')::time;
    if v_open is null or v_close is null then raise exception 'The school attendance window has not been configured'; end if;
    if v_now < v_open or v_now >= v_close then raise exception 'Attendance scanning is currently closed'; end if;
    insert into public.teacher_attendance(school_id,teacher_id,attendance_date,status,method,check_in_time)
    values(v_teacher.school_id,v_teacher.id,v_date,'present','qr',now())
    on conflict (teacher_id,attendance_date) do nothing returning true into v_inserted;
    return query select v_teacher.teacher_name,'teacher'::text,'present'::text,not coalesce(v_inserted,false);
    return;
  end if;
  raise exception 'Invalid or revoked attendance QR code';
end;
$$;
revoke all on function public.mark_attendance_by_qr(uuid) from public, anon;
grant execute on function public.mark_attendance_by_qr(uuid) to authenticated;

create or replace function private.close_attendance_windows()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare r record; v_date date; v_now time; v_close time;
begin
  for r in
    select ss.school_id,ss.timezone,ss.settings
    from public.school_settings ss
    where nullif(ss.settings->>'attendance_open_time','') is not null
      and nullif(ss.settings->>'attendance_close_time','') is not null
  loop
    v_date := (now() at time zone coalesce(r.timezone,'Asia/Kolkata'))::date;
    v_now := (now() at time zone coalesce(r.timezone,'Asia/Kolkata'))::time;
    v_close := (r.settings->>'attendance_close_time')::time;
    if v_now >= v_close and coalesce(r.settings->>'attendance_last_closed_date','') <> v_date::text then
      insert into public.attendance(school_id,student_id,attendance_date,status)
      select s.school_id,s.id,v_date,'absent'
      from public.students s
      where s.school_id=r.school_id and s.student_status='active'
      on conflict (student_id,attendance_date) do nothing;

      insert into public.teacher_attendance(school_id,teacher_id,attendance_date,status,method,check_in_time)
      select t.school_id,t.id,v_date,'absent','manual',now()
      from public.teachers t where t.school_id=r.school_id
      on conflict (teacher_id,attendance_date) do nothing;

      update public.school_settings
      set settings=settings || jsonb_build_object('attendance_last_closed_date',v_date::text),
          updated_at=now()
      where school_id=r.school_id;
    end if;
  end loop;
end;
$$;
revoke all on function private.close_attendance_windows() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from cron.job where jobname='msdt-close-attendance-windows') then
    perform cron.unschedule(jobid) from cron.job where jobname='msdt-close-attendance-windows';
  end if;
  perform cron.schedule('msdt-close-attendance-windows','* * * * *','select private.close_attendance_windows();');
end $$;
