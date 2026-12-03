-- Explicitly label salary months fully offset by an advance as settled, not unpaid.
alter table public.staff_salary_records drop constraint if exists staff_salary_records_status_check;
alter table public.staff_salary_records add constraint staff_salary_records_status_check
  check(status=any(array['pending','approved','partially_paid','paid','settled_by_advance','cancelled']::text[]));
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
      values(t.school_id,t.id,t.teacher_name,'Teacher',v_month,t.monthly_salary,0,v_recovery,v_recovery,
        case when v_recovery>=t.monthly_salary then 'settled_by_advance' else 'pending' end,
        'manual','Automatically generated after completed salary month.')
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
