-- MS Digital Tech: employee self-registration and founder approval workflow
-- Apply this migration to the linked Supabase project before deploying the Edge Functions.

alter table public.profiles
  drop constraint if exists profiles_login_id_format_check;

alter table public.profiles
  drop constraint if exists profiles_role_check;

alter table public.profiles
  add constraint profiles_role_check
  check (role in ('super_admin','school_admin','teacher','parent','student','bus_driver','field_executive'));

alter table public.profiles
  add constraint profiles_login_id_format_check
  check (login_id is null or login_id ~ '^MSD-(STD|TCH|PAR|DRV|ADM|FE)-[0-9]{4,10}$');

create table if not exists public.employee_applications (
  id uuid primary key default gen_random_uuid(),
  application_code text not null unique default (
    'MSD-APP-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8))
  ),
  full_name text not null check (char_length(trim(full_name)) between 2 and 120),
  email text not null check (char_length(email) <= 320),
  phone text not null check (char_length(phone) between 8 and 20),
  address text,
  education text,
  emergency_contact text,
  position text not null default 'Field Executive',
  status text not null default 'submitted'
    check (status in ('submitted','under_review','correction_required','approved','rejected')),
  correction_note text,
  rejection_reason text,
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists employee_applications_status_created_idx
  on public.employee_applications(status, created_at desc);
create index if not exists employee_applications_email_idx
  on public.employee_applications(lower(email));
create unique index if not exists employee_applications_one_active_email_idx
  on public.employee_applications(lower(email))
  where status in ('submitted','under_review','correction_required','approved');

create table if not exists public.employees (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null unique references public.profiles(id) on delete cascade,
  application_id uuid unique references public.employee_applications(id) on delete set null,
  employee_code text not null unique,
  full_name text not null,
  email text not null,
  phone text not null,
  address text,
  education text,
  emergency_contact text,
  job_title text not null default 'Field Executive',
  joining_date date not null default current_date,
  monthly_salary numeric(12,2),
  employment_status text not null default 'active'
    check (employment_status in ('active','inactive','on_leave','resigned')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.employee_training (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employees(id) on delete cascade,
  day_number integer not null check (day_number between 1 and 7),
  title text not null,
  description text not null,
  status text not null default 'pending' check (status in ('pending','completed')),
  completed_at timestamptz,
  completed_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  unique(employee_id, day_number)
);

create table if not exists public.employee_audit_logs (
  id uuid primary key default gen_random_uuid(),
  actor_profile_id uuid references public.profiles(id) on delete set null,
  employee_id uuid references public.employees(id) on delete set null,
  application_id uuid references public.employee_applications(id) on delete set null,
  action text not null,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

alter table public.employee_applications enable row level security;
alter table public.employees enable row level security;
alter table public.employee_training enable row level security;
alter table public.employee_audit_logs enable row level security;

drop policy if exists "Super Admin can read employee applications" on public.employee_applications;
create policy "Super Admin can read employee applications"
  on public.employee_applications for select to authenticated
  using (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'super_admin' and p.account_status = 'active'
  ));

drop policy if exists "Super Admin can update employee applications" on public.employee_applications;
create policy "Super Admin can update employee applications"
  on public.employee_applications for update to authenticated
  using (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'super_admin' and p.account_status = 'active'
  ))
  with check (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'super_admin' and p.account_status = 'active'
  ));

drop policy if exists "Super Admin can manage employees" on public.employees;
create policy "Super Admin can manage employees"
  on public.employees for all to authenticated
  using (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'super_admin' and p.account_status = 'active'
  ))
  with check (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'super_admin' and p.account_status = 'active'
  ));

drop policy if exists "Employees can read their own employee record" on public.employees;
create policy "Employees can read their own employee record"
  on public.employees for select to authenticated
  using (profile_id = (select auth.uid()));

drop policy if exists "Super Admin can manage employee training" on public.employee_training;
create policy "Super Admin can manage employee training"
  on public.employee_training for all to authenticated
  using (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'super_admin' and p.account_status = 'active'
  ))
  with check (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'super_admin' and p.account_status = 'active'
  ));

drop policy if exists "Employees can read their own training" on public.employee_training;
create policy "Employees can read their own training"
  on public.employee_training for select to authenticated
  using (exists (
    select 1 from public.employees e
    where e.id = employee_training.employee_id and e.profile_id = (select auth.uid())
  ));

drop policy if exists "Employees can complete their own training" on public.employee_training;
create policy "Employees can complete their own training"
  on public.employee_training for update to authenticated
  using (exists (
    select 1 from public.employees e
    where e.id = employee_training.employee_id and e.profile_id = (select auth.uid())
  ))
  with check (
    status = 'completed'
    and completed_by = (select auth.uid())
    and completed_at is not null
    and exists (
      select 1 from public.employees e
      where e.id = employee_training.employee_id and e.profile_id = (select auth.uid())
    )
  );

drop policy if exists "Super Admin can read employee audit logs" on public.employee_audit_logs;
create policy "Super Admin can read employee audit logs"
  on public.employee_audit_logs for select to authenticated
  using (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'super_admin' and p.account_status = 'active'
  ));

revoke all on public.employee_applications from anon, authenticated;
grant select, update on public.employee_applications to authenticated;
revoke all on public.employees from anon, authenticated;
grant select on public.employees to authenticated;
revoke all on public.employee_training from anon, authenticated;
grant select on public.employee_training to authenticated;
grant update(status, completed_at, completed_by) on public.employee_training to authenticated;
revoke all on public.employee_audit_logs from anon, authenticated;
grant select on public.employee_audit_logs to authenticated;
