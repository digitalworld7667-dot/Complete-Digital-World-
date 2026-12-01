alter table public.students
  add column if not exists father_name text,
  add column if not exists mother_name text,
  add column if not exists guardian_name text,
  add column if not exists guardian_relation text,
  add column if not exists alternate_guardian_contact text;

comment on column public.students.father_name is 'Student father full name';
comment on column public.students.mother_name is 'Student mother full name';
comment on column public.students.guardian_name is 'Additional or alternate guardian full name';
comment on column public.students.guardian_relation is 'Relationship of additional guardian to student';
comment on column public.students.alternate_guardian_contact is 'Additional guardian phone contact';
