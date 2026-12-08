create index if not exists idx_attendance_school_date_report on public.attendance (school_id, attendance_date desc);
create index if not exists idx_attendance_school_student_date_report on public.attendance (school_id, student_id, attendance_date desc);
create index if not exists idx_teacher_attendance_school_date_report on public.teacher_attendance (school_id, attendance_date desc);
create index if not exists idx_teacher_attendance_school_teacher_date_report on public.teacher_attendance (school_id, teacher_id, attendance_date desc);