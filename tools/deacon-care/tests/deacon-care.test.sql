\set ON_ERROR_STOP off
\pset tuples_only on
\pset format unaligned

create temp table r(name text, got text, want text);

truncate public.app_connections, public.app_submission_tasks, private.app_deacon_contacts, private.app_deacons cascade;
insert into private.app_deacons(full_name,sort_order,in_rotation,access_token) values
 ('Allen McNabb',1,true ,'tok-allen-aaaaaaaaaaaaaaaaaaaaaaaaaa'),
 ('Rob Gayle',2,true ,'tok-rob-bbbbbbbbbbbbbbbbbbbbbbbbbbbb'),
 ('Randy McKnight',3,true ,'tok-randy-cccccccccccccccccccccccc'),
 ('Mack Herrod',4,true ,'tok-mack-dddddddddddddddddddddddddd'),
 ('Dwight Johnson',5,true ,'tok-dwight-eeeeeeeeeeeeeeeeeeeeee'),
 ('Joey Stevens',6,false,'tok-joey-ffffffffffffffffffffffffff');

-- seven signups, one statement each, the way real signups arrive
-- next_deacon() must be captured first: inside a WHERE it is re-evaluated per row.
do $$
declare v text := ''; i int; v_id uuid; v_name text;
begin
  for i in 1..7 loop
    v_id := private.next_deacon();
    select full_name into v_name from private.app_deacons where id = v_id;
    v := v || v_name || case when i < 7 then ' -> ' else '' end;
  end loop;
  insert into r values ('seven signups cycle the five and wrap', v,
    'Allen McNabb -> Rob Gayle -> Randy McKnight -> Mack Herrod -> Dwight Johnson -> Allen McNabb -> Rob Gayle');
  insert into r values ('the shadow deacon never appears',
    (select case when v like '%Joey%' then 'appeared' else 'never' end), 'never');
end $$;

-- he joins later and enters at the back, not the front
update private.app_deacons set in_rotation = true, last_assigned_at = now()
  where full_name = 'Joey Stevens';
do $$
declare v_name text; i int; v_id uuid;
begin
  for i in 1..5 loop perform private.next_deacon(); end loop;   -- clear the five ahead of him
  v_id := private.next_deacon();
  select full_name into v_name from private.app_deacons where id = v_id;
  insert into r values ('the new man enters at the back of the line', v_name, 'Joey Stevens');
end $$;
update private.app_deacons set in_rotation = false where full_name = 'Joey Stevens';

-- a signup is assigned, seen, and recorded
insert into public.app_connections(id,first_name,last_name,phone) values
  ('22222222-2222-2222-2222-222222222222','Hollis','Family','225-555-0131');
insert into public.app_submission_tasks(id,kind,registration_id) values
  ('11111111-1111-1111-1111-111111111111','guest_followup','22222222-2222-2222-2222-222222222222');
update public.app_submission_tasks set deacon_id = private.next_deacon()
  where id = '11111111-1111-1111-1111-111111111111';
insert into r select 'the signup lands on a man in rotation',
  (select case when d.in_rotation then 'yes' else 'no' end from public.app_submission_tasks t
     join private.app_deacons d on d.id = t.deacon_id), 'yes';
insert into r select 'he sees it on his own board',
  (select jsonb_array_length(public.deacon_board(d.access_token)->'families')::text
     from public.app_submission_tasks t join private.app_deacons d on d.id = t.deacon_id), '1';
insert into r select 'the board names the family',
  (select public.deacon_board(d.access_token)->'families'->0->>'name'
     from public.app_submission_tasks t join private.app_deacons d on d.id=t.deacon_id),
  'Hollis Family';
insert into r select 'nobody else sees it',
  (select coalesce(sum(jsonb_array_length(public.deacon_board(d.access_token)->'families')),0)::text
     from private.app_deacons d
    where d.id <> (select deacon_id from public.app_submission_tasks limit 1)), '0';
do $$
declare v_tok text;
begin
  select d.access_token into v_tok from public.app_submission_tasks t
    join private.app_deacons d on d.id = t.deacon_id;
  perform public.record_deacon_contact(v_tok,'11111111-1111-1111-1111-111111111111',
          'visit',current_date,'Stopped by, prayed with them.');
  insert into r values ('the visit shows up with its note',
    (select public.deacon_board(v_tok)->'families'->0->'visits'->0->>'note'),
    'Stopped by, prayed with them.');
end $$;

-- a call and a text are recorded the same way, and the kind is kept
do $$
declare v_tok text;
begin
  select d.access_token into v_tok from public.app_submission_tasks t
    join private.app_deacons d on d.id = t.deacon_id;
  perform public.record_deacon_contact(v_tok,'11111111-1111-1111-1111-111111111111',
          'call',current_date,null);
  insert into r values ('a call is recorded with no note at all',
    (select public.deacon_board(v_tok)->'families'->0->'visits'->0->>'kind'), 'call');
end $$;
do $$
declare v_tok text; v_err text;
begin
  select d.access_token into v_tok from public.app_submission_tasks t
    join private.app_deacons d on d.id = t.deacon_id;
  begin perform public.record_deacon_contact(v_tok,'11111111-1111-1111-1111-111111111111',
        'carrier pigeon',current_date,null); v_err := 'allowed';
  exception when others then v_err := sqlerrm; end;
  insert into r values ('only call, text or visit are accepted', v_err, 'UNKNOWN_CONTACT_KIND');
end $$;

-- the refusals
do $$
declare v text;
begin
  begin perform public.deacon_board('tok-nope-xxxxxxxxxxxxxxxxxxxxxxxxxx'); v := 'allowed';
  exception when others then v := sqlerrm; end;
  insert into r values ('a made-up link is refused', v, 'UNKNOWN_DEACON');
end $$;
do $$
declare v text; v_other text;
begin
  select d.access_token into v_other from private.app_deacons d
   where d.id <> (select deacon_id from public.app_submission_tasks limit 1) limit 1;
  begin perform public.record_deacon_contact(v_other,'11111111-1111-1111-1111-111111111111',
        'call',current_date,'x'); v := 'allowed';
  exception when others then v := sqlerrm; end;
  insert into r values ('one deacon cannot write on another''s family', v, 'NOT_YOUR_FAMILY');
end $$;
do $$
declare v text; v_tok text;
begin
  select d.access_token into v_tok from public.app_submission_tasks t
    join private.app_deacons d on d.id = t.deacon_id;
  begin perform public.record_deacon_contact(v_tok,'11111111-1111-1111-1111-111111111111',
        'visit',current_date + 5,'x'); v := 'allowed';
  exception when others then v := sqlerrm; end;
  insert into r values ('a visit cannot be dated in the future', v, 'VISIT_IN_FUTURE');
end $$;
do $$
declare v text;
begin
  begin perform public.deacon_overview(); v := 'allowed';
  exception when others then v := sqlerrm; end;
  insert into r values ('the office board refuses a non-staff caller', v, 'STAFF_REQUIRED');
end $$;
set creek.role = 'admin';
insert into r select 'staff see all six men on the office board',
  jsonb_array_length(public.deacon_overview())::text, '6';

select case when got is not distinct from want then '  ok   ' else '  FAIL ' end || name ||
       case when got is not distinct from want then ''
            else E'\n         want: ' || coalesce(want,'<null>') || E'\n         got : ' || coalesce(got,'<null>') end
from r;
select E'\n' || count(*) filter (where got is not distinct from want) || ' passed, '
       || count(*) filter (where got is distinct from want) || ' failed' from r;
