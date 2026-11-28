-- Hand each new guest registration to the next deacon in line.
--
-- This replaces private.create_intake_task with the SAME body plus three things: it asks
-- private.next_deacon() whose turn it is, stores that on the task, and leaves everything else --
-- the prayer_care path, the staff routing, the due date, the notices -- exactly as it was.
--
-- Staff routing and deacon assignment are independent on purpose. `assigned_staff_user_id` and
-- `routing` still decide who in the Office owns the follow-up; `deacon_id` is who is going to call,
-- text or go see them. Changing one must not move the other.
--
-- If nobody is in rotation, next_deacon() returns null, the task is still created, and it sits in
-- the Office unassigned. A guest is never dropped because the roster is empty.
--
-- Depends on 20261128150000_deacon_care.sql. PREPARED, NOT APPLIED.
begin;

create or replace function private.create_intake_task(p_kind text,p_source_id uuid,p_account_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare v_assigned uuid;v_task uuid;v_deacon uuid;
begin
 if p_kind='guest_followup' then
  if not exists(select 1 from public.app_connections where id=p_source_id and auth_user_id=p_account_id) then raise exception 'INVALID_TASK_SOURCE' using errcode='22023';end if;
  v_deacon := private.next_deacon();
 elsif p_kind='prayer_care' then
  if not exists(select 1 from public.office_prayer_requests where id=p_source_id and submitted_auth_user_id=p_account_id and source='app') then raise exception 'INVALID_TASK_SOURCE' using errcode='22023';end if;
 else raise exception 'INVALID_TASK_KIND' using errcode='22023';end if;
 select r.assigned_staff_user_id into v_assigned from private.app_intake_routes r
 join private.eligible_intake_staff() s on s.id=r.assigned_staff_user_id where r.kind=p_kind;
 insert into public.app_submission_tasks(kind,registration_id,prayer_request_id,submitted_auth_user_id,due_on,assigned_staff_user_id,routing,deacon_id)
 values(p_kind,case when p_kind='guest_followup' then p_source_id end,case when p_kind='prayer_care' then p_source_id end,p_account_id,
 (now() at time zone 'America/Chicago')::date+case when p_kind='guest_followup' then 2 else 0 end,v_assigned,case when v_assigned is null then 'office' else 'staff' end,v_deacon)
 returning id into v_task;
 perform private.enqueue_intake_notices(v_task);
end $$;

commit;
