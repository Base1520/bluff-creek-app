-- Deacon care, roster edits: add a man, fix his name, give him a fresh link, put him next, remove him.
--
-- Cole, 2026-12-10: "give him the ability to fully edit everything that he wants". Everything else
-- in the Office an admin can already edit; the deacon ROSTER was the one thing that still needed a
-- database session. These five close that.
--
-- Decisions worth keeping:
--
--   * Removing a man NEVER deletes his visit history. app_deacon_contacts.deacon_id is ON DELETE
--     RESTRICT, so a hard delete of anyone who has ever logged a contact would simply fail in the
--     chair's face. Instead removal retires: his families move to whoever is named, he leaves the
--     rotation, his link is killed, and he drops off the board -- but every call, text and visit he
--     recorded stays attached to him. A man who never served and never logged anything is deleted
--     outright, because there is nothing to keep.
--
--   * There is no "re-send his existing link" -- only "issue a new one". A link IS the credential,
--     so the safe move when a phone is lost or a link gets forwarded is a fresh token that kills
--     the old one. Handing the same bearer token round again is the thing we do not want.
--     The new link is returned exactly once, to the staff member who asked for it.
--
--   * "Give him the next one" sets his turn, it does not reorder the roster. sort_order is only a
--     tie-breaker in next_deacon(); last_assigned_at is what actually decides. A move-up/move-down
--     control would look like it changed the order and usually change nothing.
begin;

-- A retired man keeps his history and his row, and disappears from the board.
alter table private.app_deacons add column if not exists retired_at timestamptz;

-- base64url, 32 chars, inside the table's own ^[A-Za-z0-9_-]+$ check. pgcrypto lives in
-- extensions, and these functions run with an empty search_path, so it must be qualified.
create or replace function private.new_deacon_token()
returns text language sql volatile security definer set search_path = '' as $$
  select translate(encode(extensions.gen_random_bytes(24), 'base64'), '+/=', '-_');
$$;

-- Same body as 20261210143000, plus email, when the link was issued, and skipping retired men.
create or replace function public.deacon_overview()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_next uuid;
begin
  if not coalesce(private.current_staff_role() in ('admin','editor'), false) then
    raise exception 'STAFF_REQUIRED' using errcode = '42501';
  end if;
  select id into v_next from private.app_deacons
    where in_rotation and retired_at is null order by last_assigned_at, sort_order limit 1;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', d.id,
      'name', d.full_name, 'in_rotation', d.in_rotation, 'sort_order', d.sort_order,
      'email', d.email, 'link_issued', d.token_issued_at::date,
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
    from private.app_deacons d where d.retired_at is null), '[]'::jsonb);
end $$;

-- Add a man. He enters at the BACK of the line: last_assigned_at defaults to now(), so he does not
-- immediately collect the next several signups. Returns his new link once.
create or replace function public.deacon_add(p_full_name text, p_email text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_token text; v_sort integer; v_name text; v_email text;
begin
  if not coalesce(private.current_staff_role() in ('admin','editor'), false) then
    raise exception 'STAFF_REQUIRED' using errcode = '42501';
  end if;
  v_name  := btrim(coalesce(p_full_name, ''));
  v_email := nullif(btrim(lower(coalesce(p_email, ''))), '');
  if char_length(v_name) < 2 then raise exception 'NAME_REQUIRED' using errcode = '22023'; end if;
  if exists (select 1 from private.app_deacons
             where retired_at is null and lower(full_name) = lower(v_name)) then
    raise exception 'NAME_TAKEN' using errcode = '22023';
  end if;
  select coalesce(max(sort_order), 0) + 1 into v_sort from private.app_deacons;
  if v_sort > 999 then raise exception 'ROSTER_FULL' using errcode = '22023'; end if;
  v_token := private.new_deacon_token();
  insert into private.app_deacons (full_name, email, in_rotation, sort_order, access_token)
    values (v_name, v_email, true, v_sort, v_token)
    returning id into v_id;
  insert into public.audit_log (actor_id, action, entity_type, entity_id)
    values (auth.uid(), 'deacon.add', 'deacon', v_id::text);
  return jsonb_build_object('id', v_id, 'name', v_name, 'token', v_token);
end $$;

-- Fix a name or an email. Does not touch his link, his families or his turn.
create or replace function public.deacon_rename(p_deacon_id uuid, p_full_name text, p_email text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_name text; v_email text;
begin
  if not coalesce(private.current_staff_role() in ('admin','editor'), false) then
    raise exception 'STAFF_REQUIRED' using errcode = '42501';
  end if;
  v_name  := btrim(coalesce(p_full_name, ''));
  v_email := nullif(btrim(lower(coalesce(p_email, ''))), '');
  if char_length(v_name) < 2 then raise exception 'NAME_REQUIRED' using errcode = '22023'; end if;
  if not exists (select 1 from private.app_deacons where id = p_deacon_id and retired_at is null) then
    raise exception 'DEACON_NOT_FOUND' using errcode = '22023';
  end if;
  if exists (select 1 from private.app_deacons
             where retired_at is null and id <> p_deacon_id and lower(full_name) = lower(v_name)) then
    raise exception 'NAME_TAKEN' using errcode = '22023';
  end if;
  update private.app_deacons
     set full_name = v_name, email = v_email, version = version + 1
   where id = p_deacon_id;
  insert into public.audit_log (actor_id, action, entity_type, entity_id)
    values (auth.uid(), 'deacon.rename', 'deacon', p_deacon_id::text);
  return jsonb_build_object('ok', true, 'name', v_name);
end $$;

-- A fresh link. The old one stops working the moment this returns.
create or replace function public.deacon_reissue_link(p_deacon_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_token text; v_name text;
begin
  if not coalesce(private.current_staff_role() in ('admin','editor'), false) then
    raise exception 'STAFF_REQUIRED' using errcode = '42501';
  end if;
  select full_name into v_name from private.app_deacons
    where id = p_deacon_id and retired_at is null for update;
  if v_name is null then raise exception 'DEACON_NOT_FOUND' using errcode = '22023'; end if;
  v_token := private.new_deacon_token();
  update private.app_deacons
     set access_token = v_token, token_issued_at = now(), version = version + 1
   where id = p_deacon_id;
  insert into public.audit_log (actor_id, action, entity_type, entity_id)
    values (auth.uid(), 'deacon.reissue_link', 'deacon', p_deacon_id::text);
  return jsonb_build_object('ok', true, 'name', v_name, 'token', v_token);
end $$;

-- Put him at the front of the line for the next new signup. Does not move anybody's families.
create or replace function public.deacon_make_next(p_deacon_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_name text; v_in boolean; v_earliest timestamptz;
begin
  if not coalesce(private.current_staff_role() in ('admin','editor'), false) then
    raise exception 'STAFF_REQUIRED' using errcode = '42501';
  end if;
  select full_name, in_rotation into v_name, v_in from private.app_deacons
    where id = p_deacon_id and retired_at is null for update;
  if v_name is null then raise exception 'DEACON_NOT_FOUND' using errcode = '22023'; end if;
  if not v_in then raise exception 'NOT_IN_ROTATION' using errcode = '22023'; end if;
  select min(last_assigned_at) into v_earliest from private.app_deacons where retired_at is null;
  update private.app_deacons
     set last_assigned_at = v_earliest - interval '1 second', version = version + 1
   where id = p_deacon_id;
  insert into public.audit_log (actor_id, action, entity_type, entity_id)
    values (auth.uid(), 'deacon.make_next', 'deacon', p_deacon_id::text);
  return jsonb_build_object('ok', true, 'name', v_name);
end $$;

-- Remove a man. His families go to p_reassign_to (null hands them back to the Office). His history
-- is never destroyed: if he has ever logged a contact he is retired, not deleted.
create or replace function public.deacon_remove(p_deacon_id uuid, p_reassign_to uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_name text; v_moved integer; v_has_history boolean;
begin
  if not coalesce(private.current_staff_role() in ('admin','editor'), false) then
    raise exception 'STAFF_REQUIRED' using errcode = '42501';
  end if;
  if p_reassign_to is not null and p_reassign_to = p_deacon_id then
    raise exception 'SAME_DEACON' using errcode = '22023';
  end if;
  select full_name into v_name from private.app_deacons
    where id = p_deacon_id and retired_at is null for update;
  if v_name is null then raise exception 'DEACON_NOT_FOUND' using errcode = '22023'; end if;
  if p_reassign_to is not null and not exists (
       select 1 from private.app_deacons where id = p_reassign_to and retired_at is null) then
    raise exception 'DEACON_NOT_FOUND' using errcode = '22023';
  end if;

  update public.app_submission_tasks set deacon_id = p_reassign_to where deacon_id = p_deacon_id;
  get diagnostics v_moved = row_count;

  select exists (select 1 from private.app_deacon_contacts where deacon_id = p_deacon_id)
    into v_has_history;

  if v_has_history then
    -- keep the row for the history that hangs off it; kill the link and take him off the board.
    update private.app_deacons
       set retired_at = now(), in_rotation = false,
           access_token = private.new_deacon_token(), token_issued_at = now(),
           version = version + 1
     where id = p_deacon_id;
  else
    delete from private.app_deacons where id = p_deacon_id;
  end if;

  insert into public.audit_log (actor_id, action, entity_type, entity_id)
    values (auth.uid(), case when v_has_history then 'deacon.retire' else 'deacon.delete' end,
            'deacon', p_deacon_id::text);
  return jsonb_build_object('ok', true, 'name', v_name, 'moved', v_moved, 'kept_history', v_has_history);
end $$;

revoke all on function public.deacon_add(text, text),
                      public.deacon_rename(uuid, text, text),
                      public.deacon_reissue_link(uuid),
                      public.deacon_make_next(uuid),
                      public.deacon_remove(uuid, uuid),
                      private.new_deacon_token()
  from public;
grant execute on function public.deacon_add(text, text),
                          public.deacon_rename(uuid, text, text),
                          public.deacon_reissue_link(uuid),
                          public.deacon_make_next(uuid),
                          public.deacon_remove(uuid, uuid)
  to authenticated;

-- Supabase's default privileges grant anon EXECUTE at creation time, and revoking from `public`
-- does NOT remove a grant held directly by anon. Found the hard way on 20261210143000.
revoke execute on function public.deacon_add(text, text),
                           public.deacon_rename(uuid, text, text),
                           public.deacon_reissue_link(uuid),
                           public.deacon_make_next(uuid),
                           public.deacon_remove(uuid, uuid),
                           private.new_deacon_token()
  from anon;

commit;
