create table if not exists public.student_transport_qr_tokens (
  id uuid primary key default gen_random_uuid(),
  school_id uuid not null references public.schools(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  token uuid not null default gen_random_uuid() unique,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  revoked_at timestamptz,
  constraint student_transport_qr_tokens_student_key unique (student_id)
);
create index if not exists student_transport_qr_tokens_school_student_idx on public.student_transport_qr_tokens(school_id,student_id);
alter table public.student_transport_qr_tokens enable row level security;
revoke all on public.student_transport_qr_tokens from anon,authenticated;
grant select on public.student_transport_qr_tokens to authenticated;
drop policy if exists student_transport_qr_read on public.student_transport_qr_tokens;
create policy student_transport_qr_read on public.student_transport_qr_tokens for select to authenticated using (
 private.is_super_admin() or private.has_school_role(school_id,array['school_admin']::text[])
 or private.is_parent_of_student(student_id)
 or exists(select 1 from public.students s where s.id=student_id and s.profile_id=auth.uid())
);
create or replace function public.get_or_create_student_transport_qr(p_student_id uuid)
returns table(student_id uuid,student_name text,class_name text,roll_number text,token uuid)
language plpgsql security definer set search_path=''
as $$
declare v_school_id uuid;v_student_name text;v_class_name text;v_roll_number text;v_token uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required';end if;
 select s.school_id,s.student_name,s.class_name,s.roll_number into v_school_id,v_student_name,v_class_name,v_roll_number
 from public.students s where s.id=p_student_id and s.student_status='active';
 if not found then raise exception 'Active student not found';end if;
 if not(private.is_super_admin() or private.has_school_role(v_school_id,array['school_admin']::text[])
   or private.is_parent_of_student(p_student_id)
   or exists(select 1 from public.students s where s.id=p_student_id and s.profile_id=auth.uid()))
 then raise exception 'Not authorized to access this student QR';end if;
 insert into public.student_transport_qr_tokens(school_id,student_id,created_by) values(v_school_id,p_student_id,auth.uid())
 on conflict(student_id) do update set revoked_at=null where public.student_transport_qr_tokens.revoked_at is not null;
 select q.token into v_token from public.student_transport_qr_tokens q where q.student_id=p_student_id and q.revoked_at is null;
 return query select p_student_id,v_student_name,v_class_name,v_roll_number,v_token;
end;$$;
create or replace function public.confirm_student_transport_event(p_token uuid,p_bus_id uuid,p_event_type text)
returns table(event_id uuid,student_id uuid,student_name text,event_type text,event_time timestamptz,bus_number text)
language plpgsql security definer set search_path=''
as $$
declare v_school_id uuid;v_student_id uuid;v_student_name text;v_bus_number text;v_previous_event text;v_event_id uuid;v_event_time timestamptz:=now();v_parent record;
begin
 if auth.uid() is null then raise exception 'Authentication required';end if;
 if p_event_type not in('boarded','dropped') then raise exception 'Invalid transport event';end if;
 if not private.is_assigned_bus_driver(p_bus_id) then raise exception 'You are not assigned to this bus';end if;
 select q.school_id,q.student_id,s.student_name into v_school_id,v_student_id,v_student_name
 from public.student_transport_qr_tokens q join public.students s on s.id=q.student_id and s.school_id=q.school_id
 where q.token=p_token and q.revoked_at is null and s.student_status='active' for update of q;
 if not found then raise exception 'Invalid or revoked student transport QR';end if;
 select b.bus_number into v_bus_number from public.buses b where b.id=p_bus_id and b.school_id=v_school_id and b.driver_profile_id=auth.uid();
 if not found then raise exception 'This QR does not belong to your assigned school bus';end if;
 if not exists(select 1 from public.student_bus_assignments a where a.student_id=v_student_id and a.school_id=v_school_id and a.bus_id=p_bus_id and a.is_active=true and a.starts_on<=(v_event_time at time zone 'Asia/Kolkata')::date and(a.ends_on is null or a.ends_on>=(v_event_time at time zone 'Asia/Kolkata')::date))
 then raise exception 'This student is not assigned to your bus today';end if;
 select l.event_type into v_previous_event from public.bus_logs l where l.student_id=v_student_id and l.bus_id=p_bus_id order by l.event_time desc,l.id desc limit 1;
 if(p_event_type='boarded' and v_previous_event='boarded') or(p_event_type='dropped' and v_previous_event is distinct from 'boarded')
 then raise exception 'Transport status has changed. Refresh and try again.';end if;
 insert into public.bus_logs(school_id,student_id,bus_id,event_type,event_time,recorded_by) values(v_school_id,v_student_id,p_bus_id,p_event_type,v_event_time,auth.uid()) returning id into v_event_id;
 for v_parent in select distinct p.profile_id from public.parents p where p.student_id=v_student_id and p.school_id=v_school_id and p.profile_id is not null loop
  insert into public.user_notifications(school_id,recipient_profile_id,student_id,event_type,title,message)
  values(v_school_id,v_parent.profile_id,v_student_id,case when p_event_type='boarded' then 'bus_boarded' else 'bus_dropped' end,
  case when p_event_type='boarded' then 'Student Picked Up' else 'Student Dropped' end,
  case when p_event_type='boarded' then v_student_name||' has boarded bus '||v_bus_number||'.' else v_student_name||' has been dropped off from bus '||v_bus_number||'.' end);
 end loop;
 return query select v_event_id,v_student_id,v_student_name,p_event_type,v_event_time,v_bus_number;
end;$$;
revoke all on function public.get_or_create_student_transport_qr(uuid) from public,anon;
grant execute on function public.get_or_create_student_transport_qr(uuid) to authenticated;
revoke all on function public.confirm_student_transport_event(uuid,uuid,text) from public,anon;
grant execute on function public.confirm_student_transport_event(uuid,uuid,text) to authenticated;
