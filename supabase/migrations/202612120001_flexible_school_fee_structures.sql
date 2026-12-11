-- Flexible, school-specific fee plans with immutable generated dues.
alter table public.fee_structures
  add column if not exists pricing_scope text not null default 'class',
  add column if not exists target_student_id uuid references public.students(id) on delete cascade,
  add column if not exists effective_from date not null default current_date,
  add column if not exists effective_until date,
  add column if not exists discount_type text not null default 'none',
  add column if not exists discount_value numeric(12,2) not null default 0,
  add column if not exists is_admission_free boolean not null default false,
  add column if not exists first_payment_timing text not null default 'after_first_cycle';

do $$
begin
  if not exists (select 1 from pg_constraint where conname='fee_structures_pricing_scope_check') then
    alter table public.fee_structures add constraint fee_structures_pricing_scope_check
      check (pricing_scope in ('class','all_classes','student')) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname='fee_structures_discount_type_check') then
    alter table public.fee_structures add constraint fee_structures_discount_type_check
      check (discount_type in ('none','fixed','percent')) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname='fee_structures_discount_value_check') then
    alter table public.fee_structures add constraint fee_structures_discount_value_check
      check (discount_value >= 0 and (discount_type <> 'percent' or discount_value <= 100)) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname='fee_structures_effective_dates_check') then
    alter table public.fee_structures add constraint fee_structures_effective_dates_check
      check (effective_until is null or effective_until >= effective_from) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname='fee_structures_student_scope_check') then
    alter table public.fee_structures add constraint fee_structures_student_scope_check
      check ((pricing_scope = 'student' and target_student_id is not null) or (pricing_scope <> 'student' and target_student_id is null)) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname='fee_structures_fixed_discount_check') then
    alter table public.fee_structures add constraint fee_structures_fixed_discount_check
      check (discount_type <> 'fixed' or discount_value <= amount) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname='fee_structures_admission_free_check') then
    alter table public.fee_structures add constraint fee_structures_admission_free_check
      check (not is_admission_free or fee_type ilike '%admission%') not valid;
  end if;
end $;

alter table public.fee_structures validate constraint fee_structures_pricing_scope_check;
alter table public.fee_structures validate constraint fee_structures_discount_type_check;
alter table public.fee_structures validate constraint fee_structures_discount_value_check;
alter table public.fee_structures validate constraint fee_structures_effective_dates_check;
alter table public.fee_structures validate constraint fee_structures_student_scope_check;
alter table public.fee_structures validate constraint fee_structures_fixed_discount_check;
alter table public.fee_structures validate constraint fee_structures_admission_free_check;

create index if not exists fee_structures_school_scope_active_idx
  on public.fee_structures (school_id, pricing_scope, is_active, effective_from);
create index if not exists fee_structures_target_student_idx
  on public.fee_structures (target_student_id) where target_student_id is not null;

create or replace function public.validate_fee_structure_target()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_student_school uuid;
begin
  if new.pricing_scope = 'all_classes' then
    new.class_name := '*';
    new.target_student_id := null;
  elsif new.pricing_scope = 'student' then
    select s.school_id into v_student_school
    from public.students s
    where s.id = new.target_student_id;
    if v_student_school is null or v_student_school <> new.school_id then
      raise exception 'The selected student must belong to the same institution as this fee plan';
    end if;
  else
    new.target_student_id := null;
  end if;
  return new;
end;
$function$;

drop trigger if exists fee_structure_target_school_guard on public.fee_structures;
create trigger fee_structure_target_school_guard
before insert or update of school_id, pricing_scope, target_student_id, class_name
on public.fee_structures
for each row execute function public.validate_fee_structure_target();

alter table public.fee_structures enable row level security;
grant select, insert, update, delete on public.fee_structures to authenticated;

drop policy if exists fee_structures_school_scope_select on public.fee_structures;
create policy fee_structures_school_scope_select on public.fee_structures
for select to authenticated
using (private.is_super_admin() or private.has_school_role(school_id, array['school_admin']::text[]));

drop policy if exists fee_structures_school_scope_insert on public.fee_structures;
create policy fee_structures_school_scope_insert on public.fee_structures
for insert to authenticated
with check (private.is_super_admin() or private.has_school_role(school_id, array['school_admin']::text[]));

drop policy if exists fee_structures_school_scope_update on public.fee_structures;
create policy fee_structures_school_scope_update on public.fee_structures
for update to authenticated
using (private.is_super_admin() or private.has_school_role(school_id, array['school_admin']::text[]))
with check (private.is_super_admin() or private.has_school_role(school_id, array['school_admin']::text[]));

drop policy if exists fee_structures_school_scope_delete on public.fee_structures;
create policy fee_structures_school_scope_delete on public.fee_structures
for delete to authenticated
using (private.is_super_admin() or private.has_school_role(school_id, array['school_admin']::text[]));

create table if not exists public.fee_structure_change_history (
  id uuid primary key default gen_random_uuid(),
  school_id uuid not null references public.schools(id) on delete cascade,
  fee_structure_id uuid references public.fee_structures(id) on delete set null,
  action text not null check (action in ('created','updated','deactivated')),
  old_data jsonb,
  new_data jsonb,
  changed_by uuid references public.profiles(id) on delete set null,
  changed_at timestamptz not null default now()
);
create index if not exists fee_structure_change_history_school_date_idx
  on public.fee_structure_change_history (school_id, changed_at desc);
alter table public.fee_structure_change_history enable row level security;
grant select on public.fee_structure_change_history to authenticated;

drop policy if exists fee_structure_change_history_school_read on public.fee_structure_change_history;
create policy fee_structure_change_history_school_read on public.fee_structure_change_history
for select to authenticated
using (private.is_super_admin() or private.has_school_role(school_id, array['school_admin']::text[]));

create or replace function public.audit_fee_structure_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'INSERT' then
    insert into public.fee_structure_change_history(school_id, fee_structure_id, action, new_data, changed_by)
    values (new.school_id, new.id, 'created', to_jsonb(new), auth.uid());
    return new;
  elsif tg_op = 'UPDATE' then
    insert into public.fee_structure_change_history(school_id, fee_structure_id, action, old_data, new_data, changed_by)
    values (new.school_id, new.id,
      case when old.is_active and not new.is_active then 'deactivated' else 'updated' end,
      to_jsonb(old), to_jsonb(new), auth.uid());
    return new;
  end if;
  return new;
end;
$function$;

drop trigger if exists fee_structure_audit_changes on public.fee_structures;
create trigger fee_structure_audit_changes
after insert or update on public.fee_structures
for each row execute function public.audit_fee_structure_change();

create or replace function public.generate_fees_from_structure(
  p_fee_structure_id uuid,
  p_period text,
  p_due_date date default null
)
returns integer
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_structure public.fee_structures%rowtype;
  v_inserted integer := 0;
  v_period_start date;
  v_apply_date date;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_fee_structure_id is null or nullif(btrim(p_period), '') is null then
    raise exception 'Fee structure and billing period are required';
  end if;
  if p_period !~ '^[0-9]{4}-[0-9]{2}$' then
    raise exception 'Billing period must use YYYY-MM format';
  end if;

  v_period_start := to_date(p_period || '-01', 'YYYY-MM-DD');
  v_apply_date := greatest(v_period_start, current_date);

  select * into v_structure
  from public.fee_structures
  where id = p_fee_structure_id
  for share;

  if not found then
    raise exception 'Fee structure not found or access denied';
  end if;
  if not (private.is_super_admin() or private.has_school_role(v_structure.school_id, array['school_admin']::text[])) then
    raise exception 'Only School Admin or Super Admin can generate fees';
  end if;
  if not v_structure.is_active then
    raise exception 'Cannot generate fees from an inactive fee structure';
  end if;
  if v_apply_date < v_structure.effective_from
     or (v_structure.effective_until is not null and v_apply_date > v_structure.effective_until) then
    raise exception 'This fee structure is not effective for the selected billing period';
  end if;
  if v_structure.billing_frequency <> 'monthly' and p_due_date is null then
    raise exception 'A due date is required for non-monthly fees';
  end if;

  insert into public.fees (
    school_id, student_id, fee_type, period, amount, due_date,
    status, created_by, fee_structure_id, discount_amount, late_fee_amount, notes
  )
  select
    v_structure.school_id,
    s.id,
    v_structure.fee_type,
    btrim(p_period),
    v_structure.amount,
    case
      when v_structure.billing_frequency = 'monthly' then coalesce(
        p_due_date,
        make_date(
          extract(year from v_period_start)::integer,
          extract(month from v_period_start)::integer,
          least(
            coalesce(v_structure.due_day, 1),
            extract(day from (date_trunc('month', v_period_start) + interval '1 month - 1 day'))::integer
          )
        )
      )
      else p_due_date
    end,
    case
      when v_structure.is_admission_free or v_structure.amount = 0
        or (v_structure.discount_type = 'percent' and v_structure.discount_value = 100)
        or (v_structure.discount_type = 'fixed' and v_structure.discount_value >= v_structure.amount and v_structure.late_fee_amount = 0)
      then 'waived'
      when (
        case
          when v_structure.billing_frequency = 'monthly' then coalesce(
            p_due_date,
            make_date(
              extract(year from v_period_start)::integer,
              extract(month from v_period_start)::integer,
              least(
                coalesce(v_structure.due_day, 1),
                extract(day from (date_trunc('month', v_period_start) + interval '1 month - 1 day'))::integer
              )
            )
          )
          else p_due_date
        end
      ) < current_date then 'overdue'
      else 'pending'
    end,
    auth.uid(),
    v_structure.id,
    case
      when v_structure.is_admission_free then v_structure.amount
      when v_structure.discount_type = 'fixed' then least(v_structure.amount, v_structure.discount_value)
      when v_structure.discount_type = 'percent' then round(v_structure.amount * v_structure.discount_value / 100, 2)
      else 0
    end,
    v_structure.late_fee_amount,
    nullif(v_structure.notes, '')
  from public.students s
  where s.school_id = v_structure.school_id
    and (
      v_structure.pricing_scope = 'all_classes'
      or (v_structure.pricing_scope = 'class' and s.class_name = v_structure.class_name
          )
      or (v_structure.pricing_scope = 'student' and s.id = v_structure.target_student_id)
    )
    and not exists (
      select 1 from public.fees existing
      where existing.school_id = v_structure.school_id
        and existing.student_id = s.id
        and existing.period = btrim(p_period)
        and lower(existing.fee_type) = lower(v_structure.fee_type)
    )
  on conflict (school_id, student_id, fee_structure_id, period)
    where fee_structure_id is not null
    do nothing;

  get diagnostics v_inserted = row_count;
  return v_inserted;
end;
$function$;

revoke all on function public.generate_fees_from_structure(uuid, text, date) from public, anon;
grant execute on function public.generate_fees_from_structure(uuid, text, date) to authenticated;
