-- Allow any active teacher in an institution to view students and record student attendance
-- This supports substitute coverage when the assigned class teacher is absent.
drop policy if exists students_read on public.students;
create policy students_read on public.students
for select to authenticated
using (
  private.is_super_admin()
  or private.has_school_role(school_id, array['school_admin']::text[])
  or private.has_school_role(school_id, array['teacher']::text[])
  or private.is_student_self(id)
  or private.is_parent_of_student(id)
);

drop policy if exists attendance_read on public.attendance;
create policy attendance_read on public.attendance
for select to authenticated
using (
  private.is_super_admin()
  or private.has_school_role(school_id, array['school_admin']::text[])
  or private.has_school_role(school_id, array['teacher']::text[])
  or private.is_student_self(student_id)
  or private.is_parent_of_student(student_id)
);

drop policy if exists attendance_insert on public.attendance;
create policy attendance_insert on public.attendance
for insert to authenticated
with check (
  private.is_super_admin()
  or private.has_school_role(school_id, array['school_admin']::text[])
  or (
    private.has_school_role(school_id, array['teacher']::text[])
    and exists (
      select 1 from public.students s
      where s.id = attendance.student_id
        and s.school_id = attendance.school_id
    )
  )
);

drop policy if exists attendance_update on public.attendance;
create policy attendance_update on public.attendance
for update to authenticated
using (
  private.is_super_admin()
  or private.has_school_role(school_id, array['school_admin']::text[])
  or (
    private.has_school_role(school_id, array['teacher']::text[])
    and exists (
      select 1 from public.students s
      where s.id = attendance.student_id
        and s.school_id = attendance.school_id
    )
  )
)
with check (
  private.is_super_admin()
  or private.has_school_role(school_id, array['school_admin']::text[])
  or (
    private.has_school_role(school_id, array['teacher']::text[])
    and exists (
      select 1 from public.students s
      where s.id = attendance.student_id
        and s.school_id = attendance.school_id
    )
  )
);
