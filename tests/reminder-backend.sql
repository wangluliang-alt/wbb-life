begin;
insert into auth.users(id) values('11111111-1111-4111-8111-111111111110'),('11111111-1111-4111-8111-111111111111');
set local role service_role;
do $$
declare u uuid:='11111111-1111-4111-8111-111111111110'; d uuid:='22222222-2222-4222-8222-222222222220'; d2 uuid:='22222222-2222-4222-8222-222222222221'; j jsonb:='{"id":"backend-test","title":"Test","date":"2099-12-20","time":"12:00","status":"active","repeat":"daily","alertMinutes":1,"alertCount":3,"days":[]}'; b jsonb;r jsonb; v bigint; job jsonb; token uuid:=gen_random_uuid();
begin
b:=jsonb_build_object('uid',u,'device',d,'zone','Asia/Singapore','imports',jsonb_build_array(j),'changes','[]'::jsonb);
r:=public.life_reminder_api('cloud',b);if jsonb_array_length(r->'rows')<>1 then raise exception 'import failed';end if;
r:=public.life_reminder_api('cloud',b);if jsonb_array_length(r->'rows')<>1 then raise exception 'duplicate import';end if;
perform public.life_reminder_api('register',jsonb_build_object('uid',u,'device',d,'zone','UTC','sub',jsonb_build_object('endpoint','https://example.invalid/test1')));
perform public.life_reminder_api('register',jsonb_build_object('uid',u,'device',d2,'zone','UTC','sub',jsonb_build_object('endpoint','https://example.invalid/test2')));
if (select count(*) from life_push.cloud_jobs where owner_id=u)<>1 then raise exception 'duplicate schedule';end if;
update life_push.cloud_jobs set due=now()-interval '1 minute' where owner_id=u;
r:=public.life_reminder_api('claim');if (select count(*) from jsonb_array_elements(r) q where q->>'owner'=u::text)<>2 then raise exception 'device fanout';end if;
select q into job from jsonb_array_elements(r) q where q->>'owner'=u::text limit 1;
if public.life_reminder_api('current',job)<>'true'::jsonb then raise exception 'current job rejected';end if;
j:=j||'{"status":"paused"}'::jsonb;
b:=jsonb_set(b,'{imports}','[]');b:=jsonb_set(b,'{changes}',jsonb_build_array(jsonb_build_object('id','backend-test','item',j,'opId',token,'base',1)));
r:=public.life_reminder_api('cloud',b);
if exists(select from life_push.cloud_jobs where owner_id=u) then raise exception 'pause did not stop schedule';end if;
if public.life_reminder_api('current',job)<>'false'::jsonb then raise exception 'claimed job not invalidated';end if;
r:=public.life_reminder_api('cloud',b);if (r->'rows'->0->>'version')::int<>2 then raise exception 'replay not idempotent';end if;
b:=jsonb_set(b,'{changes}',jsonb_build_array(jsonb_build_object('id','backend-test','item',j||'{"status":"active"}'::jsonb,'opId',gen_random_uuid(),'base',1)));
r:=public.life_reminder_api('cloud',b);if jsonb_array_length(r->'conflicts')<>1 then raise exception 'stale update accepted';end if;
b:=jsonb_set(b,'{changes}',jsonb_build_array(jsonb_build_object('id','backend-test','item',j||'{"status":"active"}'::jsonb,'opId',gen_random_uuid(),'base',2)));
r:=public.life_reminder_api('cloud',b);if not exists(select from life_push.cloud_jobs where owner_id=u) then raise exception 'resume failed';end if;
for v in 3..4 loop
 j:=j||jsonb_build_object('status',case when v=3 then 'done' else 'cancelled' end);
 b:=jsonb_set(b,'{changes}',jsonb_build_array(jsonb_build_object('id','backend-test','item',j,'opId',gen_random_uuid(),'base',v)));
 r:=public.life_reminder_api('cloud',b);if exists(select from life_push.cloud_jobs where owner_id=u) then raise exception 'terminal schedule remained';end if;
end loop;
b:=jsonb_set(b,'{changes}',jsonb_build_array(jsonb_build_object('id','backend-test','item',j,'deleted',true,'opId',gen_random_uuid(),'base',5)));
r:=public.life_reminder_api('cloud',b);
b:=jsonb_set(b,'{changes}','[]');b:=jsonb_set(b,'{imports}',jsonb_build_array(j||'{"status":"active"}'::jsonb));
r:=public.life_reminder_api('cloud',b);if r->'rows'->0->>'deleted'<>'true' then raise exception 'tombstone resurrected';end if;
end $$;
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
do $$begin
if exists(select from public.life_reminders) then raise exception 'RLS leaked other account';end if;
if has_function_privilege('authenticated','public.life_reminder_api(text,jsonb)','execute') then raise exception 'API publicly executable';end if;
if has_table_privilege('authenticated','public.life_reminders','insert') then raise exception 'unexpected direct write';end if;
end $$;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111110',true);
do $$begin if (select count(*) from public.life_reminders)<>1 then raise exception 'owner cannot read';end if;end $$;
rollback;
