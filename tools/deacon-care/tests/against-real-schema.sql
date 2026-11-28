\pset tuples_only on
\pset format unaligned
-- a real auth user, a real connection, a real task, the way the app makes them
insert into auth.users(id,email,email_confirmed_at) values
  ('99999999-9999-9999-9999-999999999999','hollis@example.com',now()) on conflict do nothing;
insert into public.app_connections(id,auth_user_id,first_name,last_name,email,phone,preferred_contact,contact_permission)
  values ('22222222-2222-2222-2222-222222222222','99999999-9999-9999-9999-999999999999',
          'Hollis','Family','hollis@example.com','225-555-0131','phone',true) on conflict do nothing;
insert into private.app_deacons(full_name,sort_order,access_token) values
  ('Allen McNabb',1,'tok-allen-aaaaaaaaaaaaaaaaaaaaaaaaaa'),
  ('Rob Gayle',2,'tok-rob-bbbbbbbbbbbbbbbbbbbbbbbbbbbb') on conflict do nothing;
insert into public.app_submission_tasks(id,kind,registration_id,submitted_auth_user_id,due_on,status,routing,notification_status)
  values ('11111111-1111-1111-1111-111111111111','guest_followup',
          '22222222-2222-2222-2222-222222222222','99999999-9999-9999-9999-999999999999',
          current_date,'new','office','queued') on conflict do nothing;
update public.app_submission_tasks set deacon_id = private.next_deacon()
  where id='11111111-1111-1111-1111-111111111111';

select 'assigned to          : ' || (select d.full_name from public.app_submission_tasks t
  join private.app_deacons d on d.id=t.deacon_id where t.id='11111111-1111-1111-1111-111111111111');
select 'his board shows      : ' ||
  (public.deacon_board('tok-allen-aaaaaaaaaaaaaaaaaaaaaaaaaa')->'families'->0->>'name');
select 'with phone           : ' ||
  (public.deacon_board('tok-allen-aaaaaaaaaaaaaaaaaaaaaaaaaa')->'families'->0->>'phone');
select 'record a call        : ' ||
  (public.record_deacon_contact('tok-allen-aaaaaaaaaaaaaaaaaaaaaaaaaa',
     '11111111-1111-1111-1111-111111111111','call',current_date,'Spoke a few minutes.')->>'ok');
select 'reads back as        : ' ||
  (public.deacon_board('tok-allen-aaaaaaaaaaaaaaaaaaaaaaaaaa')->'families'->0->'visits'->0->>'kind')
  || ' / ' ||
  (public.deacon_board('tok-allen-aaaaaaaaaaaaaaaaaaaaaaaaaa')->'families'->0->'visits'->0->>'note');
select 'the other man sees   : ' ||
  jsonb_array_length(public.deacon_board('tok-rob-bbbbbbbbbbbbbbbbbbbbbbbbbbbb')->'families')::text;
-- a guest the office removed must drop off his board
-- the schema requires a removed guest's task to be completed as well
update public.app_submission_tasks set guest_removed_at = now(), status = 'completed',
      completed_at = now(), completed_by = '99999999-9999-9999-9999-999999999999'
  where id='11111111-1111-1111-1111-111111111111';
select 'after guest removal  : ' ||
  jsonb_array_length(public.deacon_board('tok-allen-aaaaaaaaaaaaaaaaaaaaaaaaaa')->'families')::text;
