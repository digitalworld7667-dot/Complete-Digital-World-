create or replace function public.get_or_create_student_attendance_qr(p_student_id uuid)
returns table(student_id uuid, student_name text, class_name text, section text, token uuid)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_school_id uuid;
  v_class_name text;
  v_student_name text;
  v_section text;
  v_token uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select s.school_id,s.class_name,s.student_name,s.section
    into v_school_id,v_class_name,v_student_name,v_section
    from public.students s
   where s.id=p_student_id and s.student_status='active';
  if not found then raise exception 'Active student not found'; end if;
  if not (
    private.is_super_admin()
    or private.has_school_role(v_school_id, array['school_admin']::text[])
    or (private.has_school_role(v_school_id, array['teacher']::text[])
        and private.is_teacher_assigned_to_class(v_school_id,v_class_name))
  ) then raise exception 'Not authorized to create this student QR'; end if;

  insert into public.student_attendance_qr_tokens(school_id,student_id,created_by)
  values(v_school_id,p_student_id,auth.uid())
  on conflict on constraint student_attendance_qr_tokens_school_id_student_id_key
  do update set revoked_at=null
  where public.student_attendance_qr_tokens.revoked_at is not null;

  select q.token into v_token
    from public.student_attendance_qr_tokens q
   where q.school_id=v_school_id and q.student_id=p_student_id and q.revoked_at is null;
  return query select p_student_id,v_student_name,v_class_name,v_section,v_token;
end;
$function$;

alter table public.student_attendance_qr_tokens
  alter column created_by drop not null;

create or replace function public.create_student_attendance_qr_on_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.student_status='active' then
    insert into public.student_attendance_qr_tokens(school_id,student_id,created_by)
    values(new.school_id,new.id,auth.uid())
    on conflict on constraint student_attendance_qr_tokens_school_id_student_id_key
    do nothing;
  end if;
  return new;
end;
$function$;

drop trigger if exists create_student_attendance_qr_after_insert on public.students;
create trigger create_student_attendance_qr_after_insert
after insert on public.students
for each row execute function public.create_student_attendance_qr_on_insert();

do $block$
declare r record;
begin
  for r in select s.id from public.students s
    where s.student_status='active'
      and not exists (
        select 1 from public.student_attendance_qr_tokens q
        where q.school_id=s.school_id and q.student_id=s.id
          and q.revoked_at is null
      )
  loop
    insert into public.student_attendance_qr_tokens(school_id,student_id,created_by)
    select s.school_id,s.id,auth.uid() from public.students s where s.id=r.id
    on conflict on constraint student_attendance_qr_tokens_school_id_student_id_key
    do update set revoked_at=null
    where public.student_attendance_qr_tokens.revoked_at is not null;
  end loop;
end;
$block$;
