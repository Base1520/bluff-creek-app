-- A deacon keeps the contact details for his own families.
--
-- The board only ever showed a name and a phone, so when a number was wrong or a family had
-- come in with no name at all ("New family"), the man holding the relationship had no way to
-- fix it -- he had to tell the office and hope. He is the one standing on their porch; he
-- should be the one who writes it down.
--
-- The token stays the whole credential. Both functions resolve the deacon from it and refuse
-- any task that is not his, exactly as record_deacon_contact already does.

-- 1. The board now carries everything the edit form needs to show and send back.
create or replace function public.deacon_board(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_id uuid; v_name text;
begin
  select id, full_name into v_id, v_name from private.app_deacons where access_token = p_token;
  if v_id is null then raise exception 'UNKNOWN_DEACON' using errcode = '42501'; end if;
  return jsonb_build_object(
    'deacon', jsonb_build_object('name', v_name),
    'families', coalesce((
      select jsonb_agg(jsonb_build_object(
               'task_id', t.id,
               'name', coalesce(nullif(btrim(coalesce(c.first_name,'') || ' ' || coalesce(c.last_name,'')), ''),
                                'New family'),
               'first_name', c.first_name,
               'last_name',  c.last_name,
               'phone', c.phone,
               'email', c.email,
               'address_line1', c.address_line1,
               'city', c.city,
               'state_region', c.state_region,
               'postal_code', c.postal_code,
               'preferred_contact', c.preferred_contact,
               -- a task with no registration row behind it has nothing to edit
               'can_edit', (c.id is not null),
               'assigned_on', t.created_at::date,
               'status', t.status,
               'visits', coalesce((
                  select jsonb_agg(jsonb_build_object('on', v.visited_on, 'kind', v.kind, 'note', v.note)
                         order by v.visited_on desc, v.created_at desc)
                  from private.app_deacon_contacts v where v.task_id = t.id), '[]'::jsonb))
             order by t.created_at)
      from public.app_submission_tasks t
      left join public.app_connections c on c.id = t.registration_id
      where t.deacon_id = v_id and t.status <> 'completed'
        and t.guest_removed_at is null), '[]'::jsonb));
end $$;

-- 2. Saving the details. Only his own family, and only the contact fields -- nothing here can
--    touch review state, assignment, or whether the family is still open.
create or replace function public.deacon_save_contact(
  p_token text, p_task_id uuid,
  p_first text, p_last text, p_phone text, p_email text,
  p_address text, p_city text, p_state text, p_postal text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid; v_reg uuid;
  v_first  text := nullif(btrim(coalesce(p_first, '')), '');
  v_last   text := nullif(btrim(coalesce(p_last, '')), '');
  v_phone  text := nullif(btrim(coalesce(p_phone, '')), '');
  v_email  text := lower(nullif(btrim(coalesce(p_email, '')), ''));
  v_addr   text := nullif(btrim(coalesce(p_address, '')), '');
  v_city   text := nullif(btrim(coalesce(p_city, '')), '');
  v_state  text := nullif(btrim(coalesce(p_state, '')), '');
  v_post   text := nullif(btrim(coalesce(p_postal, '')), '');
begin
  select id into v_id from private.app_deacons where access_token = p_token;
  if v_id is null then raise exception 'UNKNOWN_DEACON' using errcode = '42501'; end if;

  select t.registration_id into v_reg
  from public.app_submission_tasks t
  where t.id = p_task_id and t.deacon_id = v_id
    and t.status <> 'completed' and t.guest_removed_at is null;
  if not found then raise exception 'NOT_YOUR_FAMILY' using errcode = '42501'; end if;
  if v_reg is null then raise exception 'NO_RECORD' using errcode = 'P0002'; end if;

  if v_first is null then
    raise exception 'NAME_REQUIRED' using errcode = '22023';
  end if;
  if char_length(v_first) > 100 or char_length(coalesce(v_last,'')) > 100
     or char_length(coalesce(v_phone,'')) > 32 or char_length(coalesce(v_email,'')) > 200
     or char_length(coalesce(v_addr,'')) > 200 or char_length(coalesce(v_city,'')) > 100
     or char_length(coalesce(v_state,'')) > 60 or char_length(coalesce(v_post,'')) > 20 then
    raise exception 'TOO_LONG' using errcode = '22023';
  end if;
  -- deliberately light: a deacon copying an address off a porch should not fight a validator
  if v_email is not null and v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    raise exception 'BAD_EMAIL' using errcode = '22023';
  end if;

  update public.app_connections
     set first_name    = v_first,
         last_name     = coalesce(v_last, ''),
         phone         = v_phone,
         email         = coalesce(v_email, email),   -- never blank out the sign-in address
         address_line1 = v_addr,
         city          = v_city,
         state_region  = v_state,
         postal_code   = v_post,
         updated_at    = now(),
         -- the office uses version for optimistic locking, so a change here must move it:
         -- a staff member mid-review should be told to reload rather than overwrite this
         version       = version + 1
   where id = v_reg;

  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.deacon_save_contact(text, uuid, text, text, text, text, text, text, text, text) from public;
grant execute on function public.deacon_save_contact(text, uuid, text, text, text, text, text, text, text, text) to anon, authenticated;
revoke all on function public.deacon_board(text) from public;
grant execute on function public.deacon_board(text) to anon, authenticated;
