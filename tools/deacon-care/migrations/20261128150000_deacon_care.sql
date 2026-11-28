-- Deacon care: a named roster, round-robin assignment of new guests, and a visit record.
--
-- Supersedes the fixed five slots in tools/deacon-rotation (PR #8). Cole 2026-11-28: five men in
-- rotation now, a sixth shadowing with no assignments, and NO LOGINS -- so a deacon is a roster row
-- identified by a private link token, not an auth.users account.
--
-- PREPARED, NOT APPLIED. Activation is a separate approval.
begin;

create table private.app_deacons (
  id            uuid primary key default gen_random_uuid(),
  full_name     text not null check (full_name = btrim(full_name)
                   and char_length(full_name) between 2 and 100
                   and full_name !~ '[[:cntrl:]<>]'),
  email         text check (email is null or (email = btrim(lower(email))
                   and char_length(email) between 5 and 160 and email like '%_@_%.__%')),
  in_rotation   boolean not null default true,
  sort_order    integer not null check (sort_order between 1 and 999),
  access_token  text not null unique
                  check (char_length(access_token) between 32 and 128 and access_token ~ '^[A-Za-z0-9_-]+$'),
  token_issued_at timestamptz not null default now(),
  last_assigned_at timestamptz not null default now(),
  created_at    timestamptz not null default now(),
  version       integer not null default 1 check (version >= 1)
);
create unique index app_deacons_sort_idx on private.app_deacons (sort_order);

-- A contact is a call, a text or a visit. Cole 2026-11-28: the deacons want to tick off whichever
-- one they actually did, in one tap.
create table private.app_deacon_contacts (
  id          uuid primary key default gen_random_uuid(),
  task_id     uuid not null references public.app_submission_tasks(id) on delete cascade,
  deacon_id   uuid not null references private.app_deacons(id) on delete restrict,
  kind        text not null check (kind in ('call','text','visit')),
  visited_on  date not null check (visited_on >= date '2026-01-01'),
  note        text check (note is null or (char_length(btrim(note)) between 1 and 4000
                 and note !~ '[\x00-\x08\x0b\x0c\x0e-\x1f]')),
  created_at  timestamptz not null default now()
);
create index app_deacon_contacts_task_idx  on private.app_deacon_contacts (task_id, visited_on desc);
create index app_deacon_contacts_deacon_idx on private.app_deacon_contacts (deacon_id, visited_on desc);

alter table private.app_deacons       enable row level security;
alter table private.app_deacon_contacts enable row level security;
revoke all on private.app_deacons, private.app_deacon_contacts
  from public, anon, authenticated, service_role;

alter table public.app_submission_tasks
  add column deacon_id uuid references private.app_deacons(id) on delete restrict
  check (deacon_id is null or kind = 'guest_followup');
create index app_submission_tasks_deacon_open_idx
  on public.app_submission_tasks (deacon_id, id) where status <> 'completed';

-- Next man up: of the men in rotation, whoever has gone longest without a turn; ties by sort order.
-- Turn state lives on the roster row, so there is no single pointer row that can go missing and
-- silently collapse the rotation onto one man. A deacon added later enters at the back of the line
-- because last_assigned_at defaults to now(). Returns null when nobody is in rotation, and the
-- caller routes to the Office rather than dropping the guest.
create or replace function private.next_deacon()
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_next uuid;
begin
  select id into v_next from private.app_deacons
    where in_rotation
    order by last_assigned_at, sort_order
    limit 1
    for update skip locked;   -- a simultaneous signup takes the NEXT man, not a place in line
                              -- behind the same one; plain FOR UPDATE re-reads the locked row
                              -- and skews the spread under a burst.
  if v_next is not null then
    update private.app_deacons set last_assigned_at = clock_timestamp() where id = v_next;
  end if;
  return v_next;
end $$;

-- A deacon's own board, reached by his private link. His assignments and his visits only.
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
               'phone', c.phone,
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

-- Recording a contact. The token proves who is writing; a deacon can only log against his own
-- family. Returns the contact id so the page can attach a note afterwards without a second tap.
create or replace function public.record_deacon_contact(p_token text, p_task_id uuid,
                                                         p_kind text, p_visited_on date, p_note text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_new uuid;
begin
  select id into v_id from private.app_deacons where access_token = p_token;
  if v_id is null then raise exception 'UNKNOWN_DEACON' using errcode = '42501'; end if;
  if not exists (select 1 from public.app_submission_tasks
                 where id = p_task_id and deacon_id = v_id) then
    raise exception 'NOT_YOUR_FAMILY' using errcode = '42501';
  end if;
  if p_visited_on > ((now() at time zone 'America/Chicago')::date) then
    raise exception 'VISIT_IN_FUTURE' using errcode = '22023';
  end if;
  if p_kind not in ('call','text','visit') then
    raise exception 'UNKNOWN_CONTACT_KIND' using errcode = '22023';
  end if;
  insert into private.app_deacon_contacts(task_id, deacon_id, kind, visited_on, note)
    values (p_task_id, v_id, p_kind, p_visited_on, nullif(btrim(p_note), ''))
    returning id into v_new;
  return jsonb_build_object('ok', true, 'id', v_new);
end $$;

-- Adding the note a moment after the tap, so recording a contact is never blocked on typing.
create or replace function public.note_deacon_contact(p_token text, p_contact_id uuid, p_note text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  select id into v_id from private.app_deacons where access_token = p_token;
  if v_id is null then raise exception 'UNKNOWN_DEACON' using errcode = '42501'; end if;
  update private.app_deacon_contacts set note = nullif(btrim(p_note), '')
    where id = p_contact_id and deacon_id = v_id;
  if not found then raise exception 'NOT_YOUR_CONTACT' using errcode = '42501'; end if;
  return jsonb_build_object('ok', true);
end $$;

-- The board Cole and Allen see: every deacon, who he has, and when each family was last seen.
create or replace function public.deacon_overview()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not coalesce(private.current_staff_role() in ('admin','editor'), false) then
    raise exception 'STAFF_REQUIRED' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'name', d.full_name, 'in_rotation', d.in_rotation, 'sort_order', d.sort_order,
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

-- PostgREST exposes `public` only. The tables stay in `private`; these four functions are the
-- entire callable surface, and each one authorises itself before it touches anything.
--   * the three token calls are reachable by anon on purpose -- that IS the no-login design.
--     The token is the credential, so it must stay long, random and revocable.
--   * deacon_overview authorises on staff role, not on a token.
revoke all on function public.deacon_board(text) from public;
revoke all on function public.record_deacon_contact(text, uuid, text, date, text) from public;
revoke all on function public.note_deacon_contact(text, uuid, text) from public;
revoke all on function public.deacon_overview() from public;
grant execute on function public.deacon_board(text) to anon, authenticated;
grant execute on function public.record_deacon_contact(text, uuid, text, date, text) to anon, authenticated;
grant execute on function public.note_deacon_contact(text, uuid, text) to anon, authenticated;
grant execute on function public.deacon_overview() to authenticated;

commit;
