create table if not exists public.student_bus_assignments (
 id uuid primary key default gen_random_uuid(),
 school_id uuid not null references public.schools(id) on delete cascade,
 student_id uuid not null references public.students(id) on delete cascade,
 bus_id uuid not null references public.buses(id) on delete cascade,
 pickup_point text, pickup_time time, dropoff_point text, dropoff_time time,
 starts_on date not null default current_date, ends_on date,
 is_active boolean not null default true, notes text,
 assigned_by uuid references public.profiles(id), created_at timestamptz not null default now(),
 constraint student_bus_assignment_dates_check check (ends_on is null or ends_on >= starts_on)
);
create unique index if not exists student_bus_one_active_assignment_idx on public.student_bus_assignments(student_id) where is_active=true;
create index if not exists student_bus_assignments_school_bus_idx on public.student_bus_assignments(school_id,bus_id) where is_active=true;
alter table public.student_bus_assignments enable row level security;
drop policy if exists student_bus_assignments_read on public.student_bus_assignments;
create policy student_bus_assignments_read on public.student_bus_assignments for select to authenticated using (
 private.is_super_admin()
 or private.has_school_role(student_bus_assignments.school_id, ARRAY['school_admin']::text[])
 or exists (select 1 from public.students s where s.id=student_bus_assignments.student_id and s.profile_id=auth.uid())
 or private.is_parent_of_student(student_bus_assignments.student_id)
 or private.is_assigned_bus_driver(student_bus_assignments.bus_id)
);
drop policy if exists student_bus_assignments_insert on public.student_bus_assignments;
create policy student_bus_assignments_insert on public.student_bus_assignments for insert to authenticated with check (
 (private.is_super_admin() or private.has_school_role(student_bus_assignments.school_id, ARRAY['school_admin']::text[]))
 and exists (select 1 from public.students s where s.id=student_bus_assignments.student_id and s.school_id=student_bus_assignments.school_id)
 and exists (select 1 from public.buses b where b.id=student_bus_assignments.bus_id and b.school_id=student_bus_assignments.school_id)
);
drop policy if exists student_bus_assignments_update on public.student_bus_assignments;
create policy student_bus_assignments_update on public.student_bus_assignments for update to authenticated using (
 private.is_super_admin() or private.has_school_role(student_bus_assignments.school_id, ARRAY['school_admin']::text[])
) with check (
 (private.is_super_admin() or private.has_school_role(student_bus_assignments.school_id, ARRAY['school_admin']::text[]))
 and exists (select 1 from public.students s where s.id=student_bus_assignments.student_id and s.school_id=student_bus_assignments.school_id)
 and exists (select 1 from public.buses b where b.id=student_bus_assignments.bus_id and b.school_id=student_bus_assignments.school_id)
);
drop policy if exists student_bus_assignments_delete on public.student_bus_assignments;
create policy student_bus_assignments_delete on public.student_bus_assignments for delete to authenticated using (
 private.is_super_admin() or private.has_school_role(student_bus_assignments.school_id, ARRAY['school_admin']::text[])
);
