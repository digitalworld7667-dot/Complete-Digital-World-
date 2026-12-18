-- Attendance mode-specific auto-absence behaviour.
-- Simple mode is manual-only; QR and biometric modes auto-mark unrecorded students Absent at close.

create or replace function private.close_attendance_windows()
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  r record;
  v_date date;
  v_now time;
  v_close time;
  v_mode text;
begin
  for r in
    select ss.school_id, ss.timezone, ss.settings
    from public.school_settings ss
    where nullif(ss.settings->>'attendance_open_time','') is not null
      and nullif(ss.settings->>'attendance_close_time','') is not null
  loop
    v_date := (now() at time zone coalesce(r.timezone,'Asia/Kolkata'))::date;
    v_now := (now() at time zone coalesce(r.timezone,'Asia/Kolkata'))::time;
    v_close := (r.settings->>'attendance_close_time')::time;
    v_mode := coalesce(nullif(r.settings->>'attendance_mode',''),'simple');

    if v_now >= v_close
       and coalesce(r.settings->>'attendance_last_closed_date','') <> v_date::text then

      if v_mode in ('qr','machine') then
        insert into public.attendance(school_id,student_id,attendance_date,status)
        select s.school_id,s.id,v_date,'absent'
        from public.students s
        where s.school_id=r.school_id
          and s.student_status='active'
        on conflict(student_id,attendance_date) do nothing;
      end if;

      -- Preserve the existing teacher-attendance closing behaviour.
      insert into public.teacher_attendance(school_id,teacher_id,attendance_date,status,method,check_in_time)
      select t.school_id,t.id,v_date,'absent','manual',now()
      from public.teachers t
      where t.school_id=r.school_id
      on conflict(teacher_id,attendance_date) do nothing;

      update public.school_settings
      set settings=settings||jsonb_build_object('attendance_last_closed_date',v_date::text),
          updated_at=now()
      where school_id=r.school_id;
    end if;
  end loop;
end
$function$;

-- Remove scheduler-created Absent rows from the currently manual-only school.
-- Records marked by a user are deliberately retained.
delete from public.attendance a
where a.school_id='82e8fac9-cde7-42c2-acd4-f8f57629f70f'::uuid
  and a.status='absent'
  and a.marked_by is null
  and a.created_at::time between time '06:29:00' and time '06:32:00'
  and exists (
    select 1
    from public.school_settings ss
    where ss.school_id=a.school_id
      and coalesce(nullif(ss.settings->>'attendance_mode',''),'simple')='simple'
  );
