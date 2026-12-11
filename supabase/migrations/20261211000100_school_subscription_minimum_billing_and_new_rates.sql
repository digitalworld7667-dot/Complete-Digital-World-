-- MS Digital Tech subscription pricing and minimum monthly billing.
-- Basic ₹20, Advance ₹30, Premium ₹40 per active student/month.
-- Every selected plan has a ₹1,500 minimum monthly invoice.
alter table public.school_subscriptions
  alter column minimum_monthly_fee set default 1500;

create or replace function public.refresh_school_subscription_amount(p_school_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare v_count integer;
begin
  select count(*)::integer into v_count
  from public.students
  where school_id = p_school_id and student_status = 'active';

  update public.school_subscriptions
  set student_count = v_count,
      minimum_monthly_fee = 1500,
      monthly_amount = case when plan is null then 0
        else greatest(v_count * price_per_student, 1500) end,
      updated_at = now()
  where school_id = p_school_id;
end;
$function$;

create or replace function public.school_select_subscription_plan(
  p_school_id uuid, p_actor_id uuid, p_plan text
) returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare v_sub public.school_subscriptions%rowtype; v_rate numeric(10,2); v_amount numeric(12,2);
begin
  if p_plan not in ('basic','advanced','premium') then raise exception 'Invalid plan'; end if;
  if not exists(select 1 from public.profiles p where p.id=p_actor_id
    and p.role='school_admin' and p.school_id=p_school_id and p.account_status='active') then
    raise exception 'Active School Admin access required for this school';
  end if;
  select * into v_sub from public.school_subscriptions where school_id=p_school_id for update;
  if not found then raise exception 'School subscription not found'; end if;
  v_rate := case p_plan when 'basic' then 20 when 'advanced' then 30 else 40 end;
  v_amount := greatest(v_sub.student_count * v_rate,1500);
  update public.school_subscriptions set plan=p_plan,list_price_per_student=v_rate,
    price_per_student=v_rate,minimum_monthly_fee=1500,discount_type=null,discount_value=0,
    offer_label=null,offer_valid_until=null,custom_price_per_student=null,
    monthly_amount=v_amount,plan_selected_at=coalesce(plan_selected_at,now()),
    updated_at=now(),updated_by=p_actor_id where id=v_sub.id;
  insert into public.activity_logs(school_id,actor_profile_id,action,entity_table,entity_id,new_data)
  values(v_sub.school_id,p_actor_id,'SCHOOL_SUBSCRIPTION_PLAN_SELECTED','school_subscriptions',
    v_sub.id::text,jsonb_build_object('plan',p_plan,'price_per_student',v_rate,
    'minimum_monthly_fee',1500,'monthly_amount',v_amount));
  return jsonb_build_object('success',true,'plan',p_plan,'price_per_student',v_rate,
    'minimum_monthly_fee',1500,'student_count',v_sub.student_count,'monthly_amount',v_amount);
end;
$function$;

create or replace function public.super_admin_manage_subscription(
  p_actor_id uuid,p_school_id uuid,p_plan text,p_discount_type text default null,
  p_discount_value numeric default 0,p_offer_label text default null,
  p_custom_price_per_student numeric default null
) returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare v_sub public.school_subscriptions%rowtype; v_base numeric(10,2);
  v_final numeric(10,2); v_amount numeric(12,2);
begin
  if not exists(select 1 from public.profiles p where p.id=p_actor_id
    and p.role='super_admin' and p.account_status='active') then
    raise exception 'Active Super Admin access required';
  end if;
  if p_plan not in ('basic','advanced','premium') then raise exception 'Invalid plan'; end if;
  if p_discount_type is not null and p_discount_type not in ('percent','fixed_per_student') then
    raise exception 'Invalid discount type';
  end if;
  if coalesce(p_discount_value,0)<0 or (p_discount_type='percent' and p_discount_value>100) then
    raise exception 'Invalid discount value';
  end if;
  if p_custom_price_per_student is not null and p_custom_price_per_student<0 then
    raise exception 'Custom price cannot be negative';
  end if;
  select * into v_sub from public.school_subscriptions where school_id=p_school_id for update;
  if not found then raise exception 'School subscription not found'; end if;
  v_base := case p_plan when 'basic' then 20 when 'advanced' then 30 else 40 end;
  v_final := coalesce(p_custom_price_per_student,
    case p_discount_type
      when 'percent' then v_base-(v_base*coalesce(p_discount_value,0)/100)
      when 'fixed_per_student' then greatest(0,v_base-coalesce(p_discount_value,0))
      else v_base end);
  v_amount := greatest(v_sub.student_count*v_final,1500);
  update public.school_subscriptions set plan=p_plan,list_price_per_student=v_base,
    price_per_student=v_final,minimum_monthly_fee=1500,discount_type=p_discount_type,
    discount_value=coalesce(p_discount_value,0),offer_label=nullif(left(coalesce(p_offer_label,''),120),''),
    offer_valid_until=null,custom_price_per_student=p_custom_price_per_student,
    monthly_amount=v_amount,plan_selected_at=coalesce(plan_selected_at,now()),
    updated_at=now(),updated_by=p_actor_id where id=v_sub.id;
  insert into public.activity_logs(school_id,actor_profile_id,action,entity_table,entity_id,old_data,new_data)
  values(p_school_id,p_actor_id,'SUPER_ADMIN_SUBSCRIPTION_CONTROL','school_subscriptions',v_sub.id::text,
    jsonb_build_object('plan',v_sub.plan,'price_per_student',v_sub.price_per_student),
    jsonb_build_object('plan',p_plan,'list_price_per_student',v_base,'price_per_student',v_final,
      'minimum_monthly_fee',1500,'monthly_amount',v_amount,'discount_type',p_discount_type,
      'discount_value',p_discount_value,'offer_label',p_offer_label,
      'custom_price_per_student',p_custom_price_per_student));
  return jsonb_build_object('success',true,'plan',p_plan,'list_price_per_student',v_base,
    'price_per_student',v_final,'student_count',v_sub.student_count,
    'minimum_monthly_fee',1500,'monthly_amount',v_amount);
end;
$function$;

create or replace function public.review_school_request_atomic(
  p_request_id uuid,p_decision text,p_reviewer_id uuid,p_rejection_reason text default null
) returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare v_request public.school_requests%rowtype; v_school_id uuid:=null; v_days integer:=30;
begin
  if p_decision not in ('approved','rejected') then raise exception 'Decision must be approved or rejected'; end if;
  if not exists(select 1 from public.profiles p where p.id=p_reviewer_id
    and p.role='super_admin' and p.account_status='active') then
    raise exception 'Active Super Admin access required';
  end if;
  select * into v_request from public.school_requests where id=p_request_id for update;
  if not found then raise exception 'Registration request not found'; end if;
  if v_request.status<>'pending' then raise exception 'Request has already been reviewed'; end if;
  if p_decision='approved' then
    select default_trial_days into v_days from public.platform_trial_settings where singleton_id=1;
    v_days:=coalesce(v_days,30);
    insert into public.schools(name,school_code,city,address,phone,contact_email,approval_status,
      alternate_phone,website,state,district,pincode,school_type,board,affiliation_number,
      classes_offered,instruction_medium,academic_session,estimated_students,estimated_teachers,
      branches_count,logo_url,document_urls,institution_type,boards_supported,programs_offered)
    values(v_request.school_name,v_request.school_code,v_request.city,v_request.address,
      v_request.phone,v_request.contact_email,'approved',v_request.alternate_phone,v_request.website,
      v_request.state,v_request.district,v_request.pincode,v_request.school_type,v_request.board,
      v_request.affiliation_number,v_request.classes_offered,v_request.instruction_medium,
      v_request.academic_session,v_request.estimated_students,v_request.estimated_teachers,
      v_request.branches_count,v_request.logo_url,v_request.document_urls,v_request.institution_type,
      v_request.boards_supported,v_request.programs_offered)
    returning id into v_school_id;
    insert into public.school_subscriptions(school_id,plan,student_count,price_per_student,
      list_price_per_student,minimum_monthly_fee,monthly_amount,status,trial_started_at,
      trial_ends_at,trial_days,plan_selected_at)
    values(v_school_id,null,0,0,0,1500,0,'trialing',now(),
      now()+make_interval(days=>v_days),v_days,null);
  end if;
  update public.school_requests set status=p_decision,reviewed_by=p_reviewer_id,reviewed_at=now(),
    rejection_reason=case when p_decision='rejected' then left(coalesce(p_rejection_reason,''),1000) else null end
    where id=p_request_id;
  insert into public.activity_logs(school_id,actor_profile_id,action,entity_table,entity_id,old_data,new_data)
  values(v_school_id,p_reviewer_id,'INSTITUTION_REQUEST_'||upper(p_decision),'school_requests',
    p_request_id::text,jsonb_build_object('status','pending'),
    jsonb_build_object('status',p_decision,'school_id',v_school_id,
      'institution_type',v_request.institution_type,
      'trial_days',case when p_decision='approved' then v_days else null end));
  return jsonb_build_object('success',true,'request_id',p_request_id,'status',p_decision,
    'school_id',v_school_id,'institution_type',v_request.institution_type,
    'trial_days',case when p_decision='approved' then v_days else null end);
end;
$function$;

update public.school_subscriptions
set minimum_monthly_fee=1500,
    list_price_per_student=case plan when 'basic' then 20 when 'advanced' then 30 when 'premium' then 40 else 0 end,
    price_per_student=case
      when plan is null then 0
      when custom_price_per_student is not null then custom_price_per_student
      when discount_type='percent' then
        (case plan when 'basic' then 20 when 'advanced' then 30 else 40 end)
        - ((case plan when 'basic' then 20 when 'advanced' then 30 else 40 end)*coalesce(discount_value,0)/100)
      when discount_type='fixed_per_student' then greatest(0,
        (case plan when 'basic' then 20 when 'advanced' then 30 else 40 end)-coalesce(discount_value,0))
      else case plan when 'basic' then 20 when 'advanced' then 30 when 'premium' then 40 else 0 end
    end,
    updated_at=now();

update public.school_subscriptions
set monthly_amount=case when plan is null then 0 else greatest(student_count*price_per_student,1500) end,
    updated_at=now();

alter table public.school_subscriptions
  drop constraint if exists school_subscriptions_minimum_monthly_fee_nonnegative;
alter table public.school_subscriptions
  drop constraint if exists school_subscriptions_minimum_monthly_fee_fixed;
alter table public.school_subscriptions
  add constraint school_subscriptions_minimum_monthly_fee_fixed check (minimum_monthly_fee=1500);
