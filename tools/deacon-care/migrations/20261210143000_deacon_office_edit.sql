-- Deacon care, office edits: reassign a family by hand, and switch a man in or out of rotation.
--
-- Cole, 2026-12-10: the board was read-only and unreachable from the Office. He wanted it as an
-- Office page, "and edit it and manually assign".
--
-- Three things here:
--   1. deacon_overview() now returns each man's id and whether he is next up. The board page
--      already rendered a "Next up" badge from m.next_up and offered no way to name a deacon --
--      neither field was ever emitted, so the badge could not appear and nothing could be
--      assigned. Same body otherwise.
--   2. deacon_assign()       -- move one family to another man, or hand it back to the Office.
--   3. deacon_set_rotation() -- switch a man in or out of the line.
--
-- Both writes authorise on staff role, exactly as deacon_overview does. The token functions are
-- untouched: a deacon's link still cannot reassign anybody, including his own families.
--
-- A manual assignment deliberately does NOT advance the rotation. Whose turn is next is a separate
-- question from who covers this family, and moving one name should not skip the next man's turn.
begin;

-- Same body as 20261128150000, plus 'id' and 'next_up'.
create or replace function public.deacon_overview()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_next uuid;
begin
  if not coalesce(private.current_staff_role() in ('admin','editor'), false) then
    raise exception 'STAFF_REQUIRED' using errcode = '42501';
  end if;
  -- whose turn is next, by the same order next_deacon() uses. Read-only: no lock, no advance.
  select id into v_next from private.app_deacons
    where in_rotation order by last_assigned_at, sort_order limit 1;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', d.id,
      'name', d.full_name, 'in_rotation', d.in_rotation, 'sort_order', d.sort_order,
      'next_up', (d.id = v_next),
      'open_count', (select count(*) from public.app_submission_tasks t
                     where t.deacon_id = d.id and t.status <> 'completed'),
      'last_visit', (select max(v.visited_on) from private.app_deacon_contacts v where v.deacon_id = d.id),
      'families', coalesce((
         select jsonb_agg(jsonb_build_object(
                  'task_id', t.id, 'name', coalesce(nullif(btrim(coalesce(c.first_name,'') || ' ' ||
                                             coalesce(c.last_name,'')), ''), 'New family'),
                  'assigned_on', t.created_at::date, 'status', t.status,
                  'last_visit', (select max(v.visited_on) from private.app_deacon_contacts v
                                 where v.task_id = t.id),
                  'visits', coalesce((select jsonb_agg(jsonb_build_object('on', v.visited_on,'kind', v.kind,'note', v.note)
                                      order by v.visited_on desc, v.created_at desc)
                                      from private.app_deacon_contacts v where v.task_id = t.id),'[]'::jsonb))
                order by t.created_at)
         from public.app_submission_tasks t
         left join public.app_connections c on c.id = t.registration_id
         where t.deacon_id = d.id), '[]'::jsonb))
    order by d.sort_order)
    from private.app_deacons d), '[]'::jsonb);
end $$;

-- Move one family to another man. p_deacon_id null hands the family back to the Office unassigned.
create or replace function public.deacon_assign(p_task_id uuid, p_deacon_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_old uuid; v_name text;
begin
  if not coalesce(private.current_staff_role() in ('admin','editor'), false) then
    raise exception 'STAFF_REQUIRED' using errcode = '42501';
  end if;
  if p_task_id is null then
    raise exception 'TASK_REQUIRED' using errcode = '22023';
  end if;

  -- Lock the task first, then confirm the destination exists, so two staff saving at once settle in
  -- a defined order rather than both reading the old value.
  select deacon_id into v_old from public.app_submission_tasks where id = p_task_id for update;
  if not found then
    raise exception 'TASK_NOT_FOUND' using errcode = '22023';
  end if;

  if p_deacon_id is not null then
    select full_name into v_name from private.app_deacons where id = p_deacon_id;
    if not found then
      raise exception 'DEACON_NOT_FOUND' using errcode = '22023';
    end if;
  end if;

  -- A man out of rotation can still be given a family by hand: that is what the override is for.
  -- last_assigned_at is deliberately left alone -- see the header.
  update public.app_submission_tasks set deacon_id = p_deacon_id where id = p_task_id;

  insert into public.audit_log (actor_id, action, entity_type, entity_id)
  values (auth.uid(),
          case when p_deacon_id is null then 'deacon.unassign' else 'deacon.assign' end,
          'app_submission_task', p_task_id::text);

  return jsonb_build_object('ok', true, 'task_id', p_task_id,
                            'deacon_id', p_deacon_id, 'deacon', v_name,
                            'changed', (v_old is distinct from p_deacon_id));
end $$;

-- Switch a man in or out of the line. Switching him ON puts him at the BACK, not the front, so
-- turning someone on does not hand him the next several signups in a row.
create or replace function public.deacon_set_rotation(p_deacon_id uuid, p_in_rotation boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_was boolean; v_name text;
begin
  if not coalesce(private.current_staff_role() in ('admin','editor'), false) then
    raise exception 'STAFF_REQUIRED' using errcode = '42501';
  end if;
  if p_deacon_id is null or p_in_rotation is null then
    raise exception 'DEACON_AND_STATE_REQUIRED' using errcode = '22023';
  end if;

  select in_rotation, full_name into v_was, v_name
    from private.app_deacons where id = p_deacon_id for update;
  if not found then
    raise exception 'DEACON_NOT_FOUND' using errcode = '22023';
  end if;

  update private.app_deacons
     set in_rotation = p_in_rotation,
         version = version + 1,
         last_assigned_at = case when p_in_rotation and not v_was
                                 then clock_timestamp() else last_assigned_at end
   where id = p_deacon_id;

  insert into public.audit_log (actor_id, action, entity_type, entity_id)
  values (auth.uid(),
          case when p_in_rotation then 'deacon.rotation_on' else 'deacon.rotation_off' end,
          'app_deacon', p_deacon_id::text);

  return jsonb_build_object('ok', true, 'deacon_id', p_deacon_id, 'deacon', v_name,
                            'in_rotation', p_in_rotation, 'changed', (v_was is distinct from p_in_rotation));
end $$;

-- Staff only. Not anon, not a link token: a deacon cannot move his own families.
revoke all on function public.deacon_assign(uuid, uuid) from public;
revoke all on function public.deacon_set_rotation(uuid, boolean) from public;
grant execute on function public.deacon_assign(uuid, uuid) to authenticated;
grant execute on function public.deacon_set_rotation(uuid, boolean) to authenticated;

commit;
