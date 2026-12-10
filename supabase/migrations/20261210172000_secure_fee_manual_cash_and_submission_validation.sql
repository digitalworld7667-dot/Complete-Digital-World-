-- Harden fee collection: cash is recorded directly by school staff;
-- online UPI/bank transfers must be submitted by parents and reviewed.
create or replace function public.record_fee_payment(p_fee_id uuid,p_amount_paid numeric,p_payment_method text,p_payment_date timestamptz default now(),p_transaction_reference text default null)
returns table(payment_id uuid,receipt_number text)
language plpgsql security definer set search_path=''
as $function$
declare
 v_fee public.fees%rowtype; v_actor uuid:=auth.uid(); v_receipt text; v_payment_id uuid;
 v_paid numeric; v_reserved numeric; v_payable numeric;
begin
 if v_actor is null then raise exception 'Authentication required'; end if;
 if p_fee_id is null then raise exception 'Select a fee record'; end if;
 if p_amount_paid is null or p_amount_paid<=0 then raise exception 'Payment amount must be greater than zero'; end if;
 if lower(btrim(coalesce(p_payment_method,'')))<>'cash' then
  raise exception 'School staff can directly record cash payments only. Online transfers must be submitted by the parent for verification.';
 end if;
 select * into v_fee from public.fees where id=p_fee_id for update;
 if not found then raise exception 'Fee record not found or access denied'; end if;
 if not (private.is_super_admin() or private.has_school_role(v_fee.school_id,array['school_admin']::text[])) then
  raise exception 'Only an authorized school administrator can record payments';
 end if;
 if v_fee.status='waived' then raise exception 'This fee has been waived'; end if;
 v_payable:=greatest(0,coalesce(v_fee.amount,0)-coalesce(v_fee.discount_amount,0)+coalesce(v_fee.late_fee_amount,0));
 select coalesce(sum(amount_paid),0) into v_paid from public.fee_payments where fee_id=v_fee.id;
 select coalesce(sum(amount),0) into v_reserved from public.fee_payment_submissions where fee_id=v_fee.id and status='pending';
 if p_amount_paid>greatest(0,v_payable-v_paid-v_reserved) then raise exception 'Payment amount exceeds the remaining available fee balance'; end if;
 v_receipt:='MSDT-'||to_char(coalesce(p_payment_date::date,current_date),'YYYY')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10));
 insert into public.fee_payments(school_id,fee_id,student_id,amount_paid,payment_method,transaction_reference,receipt_number,payment_date,received_by)
 values(v_fee.school_id,v_fee.id,v_fee.student_id,p_amount_paid,'cash',nullif(btrim(p_transaction_reference),''),v_receipt,coalesce(p_payment_date,now()),v_actor)
 returning id into v_payment_id;
 return query select v_payment_id,v_receipt;
end;$function$;

create or replace function public.school_admin_receive_advance_and_allocate(p_student_id uuid,p_amount numeric,p_payment_method text,p_payment_date timestamptz default now(),p_reference text default null,p_notes text default null,p_auto_apply boolean default true)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
 v_school uuid; v_actor uuid:=auth.uid(); v_advance_id uuid; v_fee record;
 v_paid numeric; v_reserved numeric; v_due numeric; v_apply numeric; v_remaining numeric;
 v_receipt text; v_payment uuid; v_allocated_count integer:=0; v_allocated_total numeric:=0; v_wallet_balance numeric:=0;
begin
 if v_actor is null then raise exception 'Authentication required'; end if;
 if p_amount is null or p_amount<=0 then raise exception 'Advance amount must be greater than zero'; end if;
 if lower(btrim(coalesce(p_payment_method,'')))<>'cash' then raise exception 'School staff can directly record cash advances only. Online transfers must be submitted for verification.'; end if;
 select s.school_id into v_school from public.students s where s.id=p_student_id and s.student_status='active' for update;
 if v_school is null then raise exception 'Active student not found'; end if;
 if not (private.is_super_admin() or private.has_school_role(v_school,array['school_admin']::text[])) then raise exception 'Only an authorized school administrator can receive student advance'; end if;
 insert into public.student_fee_wallet_transactions(school_id,student_id,amount,transaction_type,payment_method,reference,notes,created_by,created_at)
 values(v_school,p_student_id,p_amount,'advance_received','cash',nullif(btrim(p_reference),''),nullif(btrim(p_notes),''),v_actor,coalesce(p_payment_date,now())) returning id into v_advance_id;
 v_remaining:=p_amount;
 if coalesce(p_auto_apply,true) then
  for v_fee in select f.id,f.amount,f.discount_amount,f.late_fee_amount,f.status,f.due_date,f.period from public.fees f
   where f.school_id=v_school and f.student_id=p_student_id and f.status<>'waived'
   order by f.due_date asc nulls last,f.created_at asc,f.id asc for update
  loop
   exit when v_remaining<=0;
   select coalesce(sum(fp.amount_paid),0) into v_paid from public.fee_payments fp where fp.fee_id=v_fee.id;
   select coalesce(sum(s.amount),0) into v_reserved from public.fee_payment_submissions s where s.fee_id=v_fee.id and s.status='pending';
   v_due:=greatest(0,coalesce(v_fee.amount,0)-coalesce(v_fee.discount_amount,0)+coalesce(v_fee.late_fee_amount,0)-v_paid-v_reserved);
   if v_due>0 then
    v_apply:=least(v_remaining,v_due);
    v_receipt:='MSDT-ADV-'||to_char(coalesce(p_payment_date::date,current_date),'YYYY')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10));
    insert into public.fee_payments(school_id,fee_id,student_id,amount_paid,payment_method,transaction_reference,receipt_number,payment_date,received_by)
    values(v_school,v_fee.id,p_student_id,v_apply,'cash',coalesce(nullif(btrim(p_reference),''),'Advance wallet allocation'),v_receipt,coalesce(p_payment_date,now()),v_actor) returning id into v_payment;
    insert into public.student_fee_wallet_transactions(school_id,student_id,amount,transaction_type,payment_method,reference,notes,related_fee_id,related_payment_id,created_by,created_at)
    values(v_school,p_student_id,-v_apply,'fee_adjustment','cash',v_receipt,'Advance automatically allocated to fee period '||coalesce(v_fee.period,''),v_fee.id,v_payment,v_actor,coalesce(p_payment_date,now()));
    v_remaining:=v_remaining-v_apply; v_allocated_total:=v_allocated_total+v_apply; v_allocated_count:=v_allocated_count+1;
   end if;
  end loop;
 end if;
 select coalesce(sum(w.amount),0) into v_wallet_balance from public.student_fee_wallet_transactions w where w.school_id=v_school and w.student_id=p_student_id;
 insert into public.activity_logs(school_id,actor_profile_id,action,entity_table,entity_id,new_data)
 values(v_school,v_actor,'student_advance_received_and_allocated','student_fee_wallet_transactions',v_advance_id::text,
 jsonb_build_object('student_id',p_student_id,'received_amount',p_amount,'allocated_amount',v_allocated_total,'allocations_count',v_allocated_count,'wallet_balance',v_wallet_balance,'auto_apply',coalesce(p_auto_apply,true)));
 return jsonb_build_object('success',true,'transaction_id',v_advance_id,'received_amount',p_amount,'allocated_amount',v_allocated_total,'allocations_count',v_allocated_count,'wallet_balance',v_wallet_balance);
end;$function$;

create or replace function public.parent_submit_fee_payment(p_fee_id uuid,p_amount numeric,p_payment_date timestamptz,p_payment_method text,p_transaction_reference text)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid(); v_parent public.parents%rowtype; v_fee public.fees%rowtype;
 v_payable numeric; v_paid numeric; v_reserved numeric; v_id uuid; v_method text:=lower(btrim(coalesce(p_payment_method,'')));
begin
 if v_actor is null then raise exception 'Authentication required'; end if;
 select * into v_parent from public.parents where profile_id=v_actor limit 1;
 if not found then raise exception 'Parent account is not linked to a student'; end if;
 if p_fee_id is null or p_amount is null or p_amount<=0 then raise exception 'Enter a valid fee and amount'; end if;
 if length(btrim(coalesce(p_transaction_reference,'')))<3 then raise exception 'Enter UPI transaction reference / UTR'; end if;
 if v_method not in ('upi','bank_transfer') then raise exception 'Unsupported online payment method'; end if;
 select * into v_fee from public.fees where id=p_fee_id and student_id=v_parent.student_id and school_id=v_parent.school_id for update;
 if not found then raise exception 'Fee record not found for your linked child'; end if;
 if v_fee.status='waived' then raise exception 'This fee has been waived'; end if;
 if exists(select 1 from public.school_payment_settings s where s.school_id=v_fee.school_id and s.verification_mode='automatic') then raise exception 'Manual submissions are disabled because this school selected automatic verification'; end if;
 if v_method='upi' and not exists(select 1 from public.school_payment_settings s where s.school_id=v_fee.school_id and s.upi_enabled and 'upi'=any(coalesce(s.enabled_methods,'{}'::text[]))) then raise exception 'UPI payment is not enabled by your school'; end if;
 if v_method='bank_transfer' and not exists(select 1 from public.school_payment_settings s where s.school_id=v_fee.school_id and s.bank_transfer_enabled and 'bank_transfer'=any(coalesce(s.enabled_methods,'{}'::text[]))) then raise exception 'Bank transfer is not enabled by your school'; end if;
 v_payable:=greatest(0,coalesce(v_fee.amount,0)-coalesce(v_fee.discount_amount,0)+coalesce(v_fee.late_fee_amount,0));
 select coalesce(sum(amount_paid),0) into v_paid from public.fee_payments where fee_id=v_fee.id;
 select coalesce(sum(amount),0) into v_reserved from public.fee_payment_submissions where fee_id=v_fee.id and status='pending';
 if p_amount>greatest(0,v_payable-v_paid-v_reserved) then raise exception 'Amount exceeds the remaining unsubmitted balance'; end if;
 insert into public.fee_payment_submissions(school_id,fee_id,student_id,submitted_by,amount,payment_date,payment_method,transaction_reference)
 values(v_fee.school_id,v_fee.id,v_fee.student_id,v_actor,p_amount,coalesce(p_payment_date,now()),v_method,btrim(p_transaction_reference)) returning id into v_id;
 return v_id;
end;$function$;

revoke all on function public.record_fee_payment(uuid,numeric,text,timestamptz,text) from public,anon;
grant execute on function public.record_fee_payment(uuid,numeric,text,timestamptz,text) to authenticated;
revoke all on function public.school_admin_receive_advance_and_allocate(uuid,numeric,text,timestamptz,text,text,boolean) from public,anon;
grant execute on function public.school_admin_receive_advance_and_allocate(uuid,numeric,text,timestamptz,text,text,boolean) to authenticated;
revoke all on function public.parent_submit_fee_payment(uuid,numeric,timestamptz,text,text) from public,anon;
grant execute on function public.parent_submit_fee_payment(uuid,numeric,timestamptz,text,text) to authenticated;
