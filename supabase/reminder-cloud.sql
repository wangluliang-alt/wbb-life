-- R10: account records and one schedule per account/reminder. Run once.
create table public.life_reminders (
 user_id uuid not null references auth.users(id) on delete cascade,
 id text not null, item jsonb not null, version bigint not null default 1,
 deleted boolean not null default false, updated_at timestamptz not null default now(),
 primary key(user_id,id)
);
alter table public.life_reminders enable row level security;
revoke all on public.life_reminders from anon, authenticated;
grant select on public.life_reminders to authenticated;
grant all on public.life_reminders to service_role;
create policy reminder_owner_read on public.life_reminders for select to authenticated using ((select auth.uid())=user_id);
-- Writes are restricted to the authenticated Edge API, with optimistic versions.
create table life_push.cloud_accounts(owner_id uuid primary key references auth.users(id) on delete cascade);
create table life_push.cloud_receipts(owner_id uuid not null references auth.users(id) on delete cascade, op_id uuid not null, primary key(owner_id,op_id));
create table life_push.cloud_jobs(owner_id uuid not null, rid text not null, item jsonb not null, version bigint not null, due timestamptz not null, primary key(owner_id,rid), foreign key(owner_id,rid) references public.life_reminders(user_id,id) on delete cascade);
create table life_push.cloud_sent(owner_id uuid not null, rid text not null, version bigint not null, due timestamptz not null, primary key(owner_id,rid,version,due));
create index cloud_jobs_due on life_push.cloud_jobs(due);
create index devices_owner on life_push.devices(owner_id);
-- Retain the existing implementation exclusively for not-yet-upgraded accounts.
alter function public.life_reminder_api(text,jsonb) rename to life_reminder_legacy;
create or replace function public.life_reminder_api(op text,b jsonb default '{}') returns jsonb
language plpgsql security invoker set search_path='' as $$
declare u uuid:=(b->>'uid')::uuid; dev uuid:=(b->>'device')::uuid; j jsonb; m jsonb; old public.life_reminders; t timestamptz; x record; v bigint; outbox jsonb:='[]'; conflicts jsonb:='[]'; z text;
begin
if op in ('cloud','register') or (op='sync' and exists(select from life_push.cloud_accounts where owner_id=u)) then
 if u is null then raise exception 'unauthorized'; end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text,10));
 if op='register' then
   insert into life_push.devices(device,owner_id,sub,rev,zone) values(dev,u,b->'sub',1,coalesce(b->>'zone','UTC'))
   on conflict(device) do update set owner_id=u,sub=excluded.sub,rev=case when life_push.devices.owner_id is distinct from u or life_push.devices.sub is distinct from excluded.sub then life_push.devices.rev+1 else life_push.devices.rev end,zone=excluded.zone,fault=null;
   -- Subscription endpoints are unique even after reinstall or account changes.
   update life_push.devices set sub=null,rev=rev+1 where device<>dev and sub->>'endpoint'=b->'sub'->>'endpoint';
   delete from life_push.jobs where device=dev;
   return jsonb_build_object('registered',true);
 end if;
 -- An old R9 client cannot overwrite account data or restart completed tasks.
 if op='sync' then
   perform public.life_reminder_api('register',b);
   b:=jsonb_build_object('uid',u,'device',dev,'imports',coalesce(b->'items','[]'::jsonb),'changes','[]'::jsonb,'zone',b->>'zone');
 end if;
 z:=coalesce(b->>'zone','UTC');perform now() at time zone z;
 -- Preserve existing server-side tasks from every device; latest device revision wins only during initial adoption.
 if not exists(select from life_push.cloud_accounts where owner_id=u) then
   insert into public.life_reminders(user_id,id,item)
   select u,rid,item||jsonb_build_object('zone',zone,'_legacySeed',true) from (
     select distinct on (q.rid) q.rid,q.item,d.zone from life_push.jobs q join life_push.devices d using(device)
     where d.owner_id=u order by q.rid,d.rev desc
   ) s on conflict do nothing;
   insert into life_push.cloud_accounts values(u);
 end if;
 delete from life_push.jobs where device in (select device from life_push.devices where owner_id=u);
 -- Import only missing IDs. Existing terminal records and tombstones always win.
 for j in select value from jsonb_array_elements(coalesce(b->'imports','[]'::jsonb)) loop
   insert into public.life_reminders(user_id,id,item) values(u,j->>'id',j||jsonb_build_object('zone',coalesce(j->>'zone',z))) on conflict(user_id,id) do update set item=excluded.item,version=public.life_reminders.version+1,updated_at=clock_timestamp() where public.life_reminders.version=1 and (public.life_reminders.item->>'_legacySeed'='true' or (excluded.item->>'status' in ('done','cancelled','paused','due') and public.life_reminders.item->>'status'='active'));
 end loop;
 for m in select value from jsonb_array_elements(coalesce(b->'changes','[]'::jsonb)) loop
   if exists(select from life_push.cloud_receipts where owner_id=u and op_id=(m->>'opId')::uuid) then continue;end if;
   select * into old from public.life_reminders where user_id=u and id=m->>'id';
   if (found and old.version<>(m->>'base')::bigint) or (not found and (m->>'base')::bigint<>0) then
     conflicts:=conflicts||jsonb_build_array(m->>'id');continue;
   end if;
   if m ? 'dependsOn' and not exists(select from life_push.cloud_receipts where owner_id=u and op_id=(m->>'dependsOn')::uuid) then conflicts:=conflicts||jsonb_build_array(m->>'id');continue;end if;
   j:=m->'item';v:=coalesce(old.version,0)+1;
   insert into public.life_reminders(user_id,id,item,version,deleted) values(u,m->>'id',j||jsonb_build_object('zone',coalesce(j->>'zone',z)),v,coalesce((m->>'deleted')::boolean,false))
   on conflict(user_id,id) do update set item=excluded.item,version=excluded.version,deleted=excluded.deleted,updated_at=clock_timestamp();
   insert into life_push.cloud_receipts values(u,(m->>'opId')::uuid);
 end loop;
 -- Rebuild only changed schedules. Polling must never reset the next alert time.
 delete from life_push.cloud_jobs q where q.owner_id=u and not exists(select from public.life_reminders r where r.user_id=u and r.id=q.rid and not r.deleted and r.item->>'status'='active' and r.version=q.version and r.item=q.item);
 for x in select * from public.life_reminders r where user_id=u and not deleted and item->>'status'='active' and not exists(select from life_push.cloud_jobs q where q.owner_id=u and q.rid=r.id and q.version=r.version) loop
   j:=x.item;z:=coalesce(j->>'zone','UTC');t:=((j->>'date')::date+(j->>'time')::time) at time zone z;
   if t<now()-interval '5 minutes' or exists(select from life_push.cloud_sent where owner_id=u and rid=x.id and version=x.version and due=t) then t:=life_push.next_alert(j,t,z);end if;
   if t is not null then insert into life_push.cloud_jobs values(u,x.id,j,x.version,t) on conflict do nothing;end if;
 end loop;
 return jsonb_build_object('rows',coalesce((select jsonb_agg(jsonb_build_object('id',id,'item',item,'version',version,'deleted',deleted)) from public.life_reminders where user_id=u),'[]'::jsonb),'conflicts',conflicts);
end if;
if op='claim' then
 outbox:=public.life_reminder_legacy('claim');
 for x in select q.* from life_push.cloud_jobs q where due<=now() order by due for update skip locked limit 100 loop
   insert into life_push.cloud_sent values(x.owner_id,x.rid,x.version,x.due) on conflict do nothing;
   if found then
     for j in select jsonb_build_object('device',d.device,'rev',d.rev,'owner',x.owner_id,'rid',x.rid,'version',x.version,'due',x.due,'sub',d.sub,'title',x.item->>'title') from life_push.devices d where d.owner_id=x.owner_id and d.sub is not null loop outbox:=outbox||j;end loop;
   end if;
   t:=life_push.next_alert(x.item,x.due,coalesce(x.item->>'zone','UTC'));
   if t is null then delete from life_push.cloud_jobs where owner_id=x.owner_id and rid=x.rid;else update life_push.cloud_jobs set due=t where owner_id=x.owner_id and rid=x.rid;end if;
 end loop;
 delete from life_push.cloud_sent where due<now()-interval '30 days';return outbox;
elsif op='current' and b ? 'owner' then
 return to_jsonb(exists(select from public.life_reminders r join life_push.devices d on d.owner_id=r.user_id where r.user_id=(b->>'owner')::uuid and r.id=b->>'rid' and r.version=(b->>'version')::bigint and not r.deleted and r.item->>'status'='active' and d.device=dev and d.rev=(b->>'rev')::bigint and d.sub is not null));
elsif op='result' and b ? 'owner' then
 update life_push.devices set fault=nullif(b->>'state','accepted'),sub=case when b->>'state' in ('404','410') then null else sub end where device=dev and rev=(b->>'rev')::bigint;return '{}';
end if;
return public.life_reminder_legacy(op,b);
end $$;
revoke all on function public.life_reminder_api(text,jsonb) from public,anon,authenticated;
grant execute on function public.life_reminder_api(text,jsonb) to service_role;
-- Legacy definer stays service-only; new API is an invoker.
revoke all on function public.life_reminder_legacy(text,jsonb) from public,anon,authenticated;
create or replace function life_push.dispatch() returns void language plpgsql security definer set search_path='' as $$begin
if exists(select from life_push.jobs where due<=now()) or exists(select from life_push.cloud_jobs where due<=now()) then
perform net.http_post(url:='https://dvfnbeuwnuvnynrgvugf.supabase.co/functions/v1/life-reminder',headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||secret),body:='{"op":"tick"}'::jsonb,timeout_milliseconds:=25000) from life_push.config;
end if;end $$;
grant usage on schema life_push to service_role;
grant all on all tables in schema life_push to service_role;
grant execute on all functions in schema life_push to service_role;
