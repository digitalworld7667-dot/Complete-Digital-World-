-- Teacher salary setup, advance ledger, monthly payroll generation and manual payment history.
alter table public.teachers
  add column if not exists joining_date date,
  add column if not exists monthly_salary numeric(12,2),
  add column if not exists salary_enabled boolean not null default true;
update public.teachers set joining_date=coalesce(joining_date,created_at::date,current_date) where joining_date is null;
alter table public.teachers alter column joining_date set default (timezone('Asia/Kolkata',now()))::date;
alter table public.teachers add constraint teachers_monthly_salary_nonnegative check(monthly_salary is null or monthly_salary>=0);

alter table public.staff_salary_records
  add column if not exists advance_deduction numeric(12,2) not null default 0 check(advance_deduction>=0),
  add column if not exists amount_paid numeric(12,2) not null default 0 check(amount_paid>=0);
alter table public.staff_salary_records add column if not exists balance_due numeric(12,2)
  generated always as (greatest(basic_salary+allowances-deductions-amount_paid,0)) stored;
update public.staff_salary_records set amount_paid=net_salary where status='paid' and amount_paid=0;
alter table public.staff_salary_records drop constraint if exists staff_salary_records_status_check;
alter table public.staff_salary_records add constraint staff_salary_records_status_check
  check(status=any(array['pending','approved','partially_paid','paid','cancelled']::text[]));
alter table public.staff_salary_records drop constraint if exists staff_salary_paid_fields;
alter table public.staff_salary_records add constraint staff_salary_paid_fields
  check(status<>'paid' or (payment_date is not null and amount_paid>=net_salary));
create unique index if not exists staff_salary_records_teacher_month_unique
  on public.staff_salary_records(teacher_id,salary_month) where teacher_id is not null;

create table if not exists public.staff_salary_transactions(
  id uuid primary key default gen_random_uuid(),
  school_id uuid not null references public.schools(id) on delete cascade,
  teacher_id uuid not null references public.teachers(id) on delete cascade,
  salary_record_id uuid references public.staff_salary_records(id) on delete set null,
  transaction_type text not null check(transaction_type in ('advance','advance_recovery','salary_payment')),
  amount numeric(12,2) not null check(amount>0),
  transaction_date date not null default (timezone('Asia/Kolkata',now()))::date,
  payment_method text not null default 'cash',
  transaction_reference text,
  notes text,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  constraint staff_salary_transaction_record_type check(
    (transaction_type='advance' and salary_record_id is null)
    or (transaction_type in ('advance_recovery','salary_payment') and salary_record_id is not null)
  )
);
create index if not exists staff_salary_transactions_teacher_date_idx on public.staff_salary_transactions(teacher_id,transaction_date,created_at);
create index if not exists staff_salary_transactions_record_idx on public.staff_salary_transactions(salary_record_id,transaction_type);
alter table public.staff_salary_transactions enable row level security;
drop policy if exists staff_salary_transactions_admin_read on public.staff_salary_transactions;
create policy staff_salary_transactions_admin_read on public.staff_salary_transactions for select using(
  private.is_super_admin() or private.has_school_role(school_id,array['school_admin']::text[])
);
drop policy if exists staff_salary_transactions_teacher_read on public.staff_salary_transactions;
create policy staff_salary_transactions_teacher_read on public.staff_salary_transactions for select using(
  private.is_active_user() and exists(select 1 from public.teachers t where t.id=staff_salary_transactions.teacher_id
    and t.profile_id=auth.uid() and t.school_id=staff_salary_transactions.school_id)
);

create or replace function public.record_staff_salary_transaction(
  p_school_id uuid,p_teacher_id uuid,p_transaction_type text,p_amount numeric,
  p_transaction_date date default (timezone('Asia/Kolkata',now()))::date,
  p_salary_record_id uuid default null,p_payment_method text default 'cash',
  p_transaction_reference text default null,p_notes text default null
) returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
declare v_teacher public.teachers%rowtype; v_record public.staff_salary_records%rowtype;
  v_paid numeric(12,2); v_tx public.staff_salary_transactions%rowtype;
begin
  if not private.is_super_admin() and not private.has_school_role(p_school_id,array['school_admin']::text[]) then
    raise exception 'Only the school admin can manage salary transactions.';
  end if;
  if p_amount is null or p_amount<=0 then raise exception 'Amount must be greater than zero.'; end if;
  if p_transaction_type not in ('advance','salary_payment') then raise exception 'Unsupported salary transaction type.'; end if;
  select * into v_teacher from public.teachers where id=p_teacher_id and school_id=p_school_id and salary_enabled=true;
  if not found then raise exception 'Teacher not found or salary is disabled.'; end if;
  if p_transaction_type='advance' then
    insert into public.staff_salary_transactions(school_id,teacher_id,transaction_type,amount,transaction_date,payment_method,transaction_reference,notes,created_by)
    values(p_school_id,p_teacher_id,'advance',p_amount,coalesce(p_transaction_date,current_date),coalesce(nullif(p_payment_method,''),'cash'),
      nullif(trim(p_transaction_reference),''),nullif(trim(p_notes),''),auth.uid()) returning * into v_tx;
    return jsonb_build_object('transaction_id',v_tx.id,'type','advance','amount',v_tx.amount);
  end if;
  if p_salary_record_id is null then raise exception 'Select a pending salary month first.'; end if;
  select * into v_record from public.staff_salary_records where id=p_salary_record_id and school_id=p_school_id and teacher_id=p_teacher_id for update;
  if not found then raise exception 'Salary record not found for this teacher.'; end if;
  if v_record.status='cancelled' then raise exception 'Cancelled salary cannot be paid.'; end if;
  if p_amount>v_record.balance_due then raise exception 'Payment exceeds the remaining salary balance.'; end if;
  insert into public.staff_salary_transactions(school_id,teacher_id,salary_record_id,transaction_type,amount,transaction_date,payment_method,transaction_reference,notes,created_by)
  values(p_school_id,p_teacher_id,p_salary_record_id,'salary_payment',p_amount,coalesce(p_transaction_date,current_date),
    coalesce(nullif(p_payment_method,''),'cash'),nullif(trim(p_transaction_reference),''),nullif(trim(p_notes),''),auth.uid()) returning * into v_tx;
  select coalesce(sum(amount),0) into v_paid from public.staff_salary_transactions
    where salary_record_id=p_salary_record_id and transaction_type='salary_payment';
  update public.staff_salary_records set amount_paid=v_paid,
    status=case when v_paid>=net_salary then 'paid' when v_paid>0 then 'partially_paid' else 'pending' end,
    payment_date=case when v_paid>0 then (coalesce(p_transaction_date,current_date)::timestamp at time zone 'Asia/Kolkata') else null end,
    transaction_reference=coalesce(nullif(trim(p_transaction_reference),''),transaction_reference),
    payment_mode='manual',updated_at=now() where id=p_salary_record_id;
  return jsonb_build_object('transaction_id',v_tx.id,'type','salary_payment','amount_paid',v_paid,'balance_due',greatest(v_record.net_salary-v_paid,0));
end $$;
revoke all on function public.record_staff_salary_transaction(uuid,uuid,text,numeric,date,uuid,text,text,text) from public,anon;
grant execute on function public.record_staff_salary_transaction(uuid,uuid,text,numeric,date,uuid,text,text,text) to authenticated;

create or replace function public.generate_teacher_monthly_salary_records(
  p_as_of date default (timezone('Asia/Kolkata',now()))::date
) returns integer language plpgsql security definer set search_path=public,private,pg_temp as $$
declare t record; v_month date; v_last_month date:=(date_trunc('month',p_as_of)::date-interval '1 month')::date;
  v_outstanding numeric(12,2); v_recovery numeric(12,2); v_record_id uuid; v_created integer:=0;
begin
  for t in select id,school_id,teacher_name,subject,joining_date,monthly_salary from public.teachers
    where salary_enabled=true and monthly_salary is not null and monthly_salary>0 and joining_date is not null and joining_date<=v_last_month
  loop
    v_month:=date_trunc('month',t.joining_date)::date;
    while v_month<=v_last_month loop
      v_record_id:=null;
      select coalesce(sum(case when transaction_type='advance' then amount when transaction_type='advance_recovery' then -amount else 0 end),0)
        into v_outstanding from public.staff_salary_transactions
        where teacher_id=t.id and transaction_date<(v_month+interval '1 month')::date;
      v_outstanding:=greatest(v_outstanding,0); v_recovery:=least(t.monthly_salary,v_outstanding);
      insert into public.staff_salary_records(school_id,teacher_id,staff_name,staff_role,salary_month,basic_salary,allowances,deductions,advance_deduction,status,payment_mode,notes)
      values(t.school_id,t.id,t.teacher_name,'Teacher',v_month,t.monthly_salary,0,v_recovery,v_recovery,'pending','manual',
        'Automatically generated after completed salary month.')
      on conflict(teacher_id,salary_month) where teacher_id is not null do nothing returning id into v_record_id;
      if v_record_id is not null then
        v_created:=v_created+1;
        if v_recovery>0 then
          insert into public.staff_salary_transactions(school_id,teacher_id,salary_record_id,transaction_type,amount,transaction_date,payment_method,notes)
          values(t.school_id,t.id,v_record_id,'advance_recovery',v_recovery,(v_month+interval '1 month - 1 day')::date,'internal',
            'Automatically adjusted against completed month salary.');
        end if;
      end if;
      v_month:=(v_month+interval '1 month')::date;
    end loop;
  end loop;
  return v_created;
end $$;
revoke all on function public.generate_teacher_monthly_salary_records(date) from public,anon,authenticated;
grant execute on function public.generate_teacher_monthly_salary_records(date) to postgres,service_role;
do $$ begin
  if exists(select 1 from cron.job where jobname='teacher-monthly-payroll-daily') then perform cron.unschedule('teacher-monthly-payroll-daily'); end if;
  perform cron.schedule('teacher-monthly-payroll-daily','35 18 * * *','select public.generate_teacher_monthly_salary_records();');
end $$;
comment on table public.staff_salary_transactions is 'Auditable teacher salary advances, monthly advance recoveries, and salary payment transactions.';
comment on function public.generate_teacher_monthly_salary_records(date) is 'Idempotently creates full monthly salary records for completed months from teacher joining month, then automatically applies outstanding advances.';
