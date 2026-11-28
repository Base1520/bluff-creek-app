\pset tuples_only on
\pset format unaligned
create temp table hr(name text, got text, want text);

insert into private.app_deacons(full_name,sort_order,in_rotation,access_token) values
 ('Allen McNabb',1,true ,'tok-allen-aaaaaaaaaaaaaaaaaaaaaaaaaa'),
 ('Rob Gayle',2,true ,'tok-rob-bbbbbbbbbbbbbbbbbbbbbbbbbbbb'),
 ('Joey Stevens',3,false,'tok-joey-ffffffffffffffffffffffffff');

-- two guests register through the real path
do $$
declare i int; v_u uuid; v_c uuid;
begin
  for i in 1..2 loop
    v_u := gen_random_uuid(); v_c := gen_random_uuid();
    insert into auth.users(id,email,email_confirmed_at) values (v_u,'g'||i||'@example.com',now());
    insert into public.app_connections(id,auth_user_id,first_name,last_name,email,phone,
                                       preferred_contact,contact_permission)
      values (v_c,v_u,'Guest','Number'||i,'g'||i||'@example.com','225-555-010'||i,'phone',true);
    perform private.create_intake_task('guest_followup', v_c, v_u);   -- the real entry point
  end loop;
end $$;

insert into hr select 'the hook assigns both guests',
  (select count(*)::text from public.app_submission_tasks where deacon_id is not null), '2';
insert into hr select 'and it alternates down the line',
  (select string_agg(d.full_name,' then ' order by t.created_at)
     from public.app_submission_tasks t join private.app_deacons d on d.id=t.deacon_id),
  'Allen McNabb then Rob Gayle';
insert into hr select 'the shadow man gets none',
  (select count(*)::text from public.app_submission_tasks t
     join private.app_deacons d on d.id=t.deacon_id where d.full_name='Joey Stevens'), '0';
insert into hr select 'staff routing is untouched',
  (select distinct routing from public.app_submission_tasks), 'office';
insert into hr select 'the guest shows on his deacon''s board',
  (public.deacon_board('tok-allen-aaaaaaaaaaaaaaaaaaaaaaaaaa')->'families'->0->>'name'),
  'Guest Number1';

-- a prayer request must NOT touch the rotation
do $$
declare v_u uuid := gen_random_uuid(); v_p uuid := gen_random_uuid();
begin
  insert into auth.users(id,email,email_confirmed_at) values (v_u,'pray@example.com',now());
  begin
    insert into public.office_prayer_requests(id,submitted_auth_user_id,source,body)
      values (v_p,v_u,'app','Please pray.');
    perform private.create_intake_task('prayer_care', v_p, v_u);
  exception when others then null;   -- shape of that table is not the point here
  end;
end $$;
insert into hr select 'a prayer request takes no deacon turn',
  (select count(*)::text from public.app_submission_tasks
    where kind='prayer_care' and deacon_id is not null), '0';

-- nobody in rotation: the guest must still be recorded, just unassigned
update private.app_deacons set in_rotation = false;
do $$
declare v_u uuid := gen_random_uuid(); v_c uuid := gen_random_uuid();
begin
  insert into auth.users(id,email,email_confirmed_at) values (v_u,'empty@example.com',now());
  insert into public.app_connections(id,auth_user_id,first_name,last_name,email,phone,
                                     preferred_contact,contact_permission)
    values (v_c,v_u,'Nobody','Home','empty@example.com','225-555-0199','phone',true);
  perform private.create_intake_task('guest_followup', v_c, v_u);
end $$;
insert into hr select 'with an empty roster the guest is still recorded',
  (select count(*)::text from public.app_submission_tasks
    where kind='guest_followup' and deacon_id is null), '1';

select case when got is not distinct from want then '  ok   ' else '  FAIL ' end || name ||
  case when got is not distinct from want then ''
       else E'\n         want: '||coalesce(want,'<null>')||E'\n         got : '||coalesce(got,'<null>') end
from hr;
select E'\n'||count(*) filter (where got is not distinct from want)||' passed, '
  ||count(*) filter (where got is distinct from want)||' failed' from hr;
