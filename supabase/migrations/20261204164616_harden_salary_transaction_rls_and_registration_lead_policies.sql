-- Restrict salary transaction reads to signed-in users and avoid per-row auth function evaluation.
drop policy if exists staff_salary_transactions_admin_read on public.staff_salary_transactions;
create policy staff_salary_transactions_admin_read
on public.staff_salary_transactions
for select
to authenticated
using (
  (select private.is_super_admin())
  or (select private.has_school_role(school_id, array['school_admin']::text[]))
);

drop policy if exists staff_salary_transactions_teacher_read on public.staff_salary_transactions;
create policy staff_salary_transactions_teacher_read
on public.staff_salary_transactions
for select
to authenticated
using (
  (select private.is_active_user())
  and exists (
    select 1
    from public.teachers t
    where t.id = staff_salary_transactions.teacher_id
      and t.profile_id = (select auth.uid())
      and t.school_id = staff_salary_transactions.school_id
  )
);

-- Cache auth.uid() once per statement in Super Admin-only registration lead policies.
drop policy if exists "Super admins view registration leads" on public.registration_leads;
create policy "Super admins view registration leads"
on public.registration_leads
for select
to authenticated
using (
  exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid())
      and p.role = 'super_admin'
      and coalesce(p.account_status, 'active') = 'active'
  )
);

drop policy if exists "Super admins update registration lead support status" on public.registration_leads;
create policy "Super admins update registration lead support status"
on public.registration_leads
for update
to authenticated
using (
  exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid())
      and p.role = 'super_admin'
      and coalesce(p.account_status, 'active') = 'active'
  )
)
with check (
  exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid())
      and p.role = 'super_admin'
      and coalesce(p.account_status, 'active') = 'active'
  )
);