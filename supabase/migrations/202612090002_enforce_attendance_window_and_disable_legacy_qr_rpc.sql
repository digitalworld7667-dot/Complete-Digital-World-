revoke all on function public.mark_attendance_by_student_qr(uuid) from public,anon,authenticated;

create or replace function private.enforce_attendance_window()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare v_settings public.school_settings%rowtype; v_date date; v_now time; v_open time; v_close time;
begin
  -- Scheduled database closure runs without an end-user JWT and may insert Absent rows.
  if auth.uid() is null then return new; end if;
  select * into v_settings from public.school_settings where school_id=new.school_id;
  v_date := (now() at time zone coalesce(v_settings.timezone,'Asia/Kolkata'))::date;
  v_now := (now() at time zone coalesce(v_settings.timezone,'Asia/Kolkata'))::time;
  v_open := nullif(v_settings.settings->>'attendance_open_time','')::time;
  v_close := nullif(v_settings.settings->>'attendance_close_time','')::time;
  if v_open is null or v_close is null then raise exception 'The school attendance window has not been configured'; end if;
  if new.attendance_date <> v_date then raise exception 'Attendance can only be recorded for the current school date'; end if;
  if v_now < v_open or v_now >= v_close then raise exception 'Attendance entry is closed for today'; end if;
  return new;
end;
$$;
revoke all on function private.enforce_attendance_window() from public,anon,authenticated;
drop trigger if exists enforce_student_attendance_window on public.attendance;
create trigger enforce_student_attendance_window before insert or update on public.attendance
for each row execute function private.enforce_attendance_window();
drop trigger if exists enforce_teacher_attendance_window on public.teacher_attendance;
create trigger enforce_teacher_attendance_window before insert or update on public.teacher_attendance
for each row execute function private.enforce_attendance_window();