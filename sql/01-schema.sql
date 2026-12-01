-- كاسة NextStep — مخطط Supabase (PostgreSQL). شغّله مرة واحدة من SQL Editor.
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

-- ========== الجداول ==========
create table settings(id int primary key default 1 check(id=1),
  name text default 'كاسة NextStep', slogan text default 'كل كاسة.. خطوة نحو مجتمع أكبر.',
  status text default 'paused' check(status in('upcoming','active','paused','ended')),
  starts_at timestamptz default '2026-11-16 00:00+02', ends_at timestamptz default '2026-11-19 23:59+02',
  goal int default 250, winners_count int default 3,
  draw_deadline timestamptz default '2026-11-19 18:00+02', whatsapp_url text, texts jsonb default '{}');
insert into settings(whatsapp_url) values('https://chat.whatsapp.com/FUKJyg2x6ToGWJq1hQ6iTa?s=cl&p=a&iam=2');

create table universities(id serial primary key, name text unique not null, city text, visible bool default true);
create table cafeterias(id serial primary key, name text not null, university_id int references universities,
  location text, manager text, logo_url text, active bool default true);
create table prizes(id serial primary key, name text not null, description text, image_url text, sort int default 0, visible bool default true);

create table codes(code text primary key, cafeteria_id int references cafeterias,
  status text default 'unused' check(status in('unused','used','suspended','cancelled')),
  created_at timestamptz default now(), used_at timestamptz, participant_id bigint);

create table participants(id bigint generated always as identity primary key,
  name text not null, name_key text not null, university_id int not null references universities,
  cafeteria_id int not null references cafeterias, code text not null unique references codes,
  status text default 'accepted' check(status in('accepted','rejected','review')), reject_reason text,
  request_id uuid unique, created_at timestamptz default now());
-- طالب واحد = مشاركة مقبولة واحدة (الاسم + الجامعة)
create unique index one_per_student on participants(university_id,name_key) where status='accepted';
alter table codes add foreign key(participant_id) references participants;

create table admins(user_id uuid primary key references auth.users, role text not null check(role in('owner','admin','viewer')));
create table audit_logs(id bigserial primary key, at timestamptz default now(), actor uuid, action text, tbl text, row_id text, old jsonb, new jsonb);
create table draws(id serial primary key, at timestamptz default now(), by_admin uuid, eligible int, winners bigint[], active bool default true);
create table attempts(id bigserial primary key, ip text, at timestamptz default now());

-- ========== الصلاحيات ==========
create function my_role() returns text language sql stable security definer set search_path=public as
$$ select role from admins where user_id=auth.uid() $$;

do $$ declare t text; begin
 foreach t in array array['settings','universities','cafeterias','prizes','codes','participants','admins','audit_logs','draws','attempts'] loop
  execute format('alter table %I enable row level security',t);
  if t not in('admins','attempts','audit_logs') then
   execute format('create policy "staff read" on %I for select using(my_role() is not null)',t);
   execute format('create policy "staff write" on %I for all using(my_role() in(''owner'',''admin'')) with check(my_role() in(''owner'',''admin''))',t);
  end if;
 end loop; end $$;
create policy "staff read" on audit_logs for select using(my_role() is not null);
create policy "owner admins" on admins for all using(my_role()='owner') with check(my_role()='owner');
-- الزائر لا يقرأ أي جدول مباشرة؛ فقط عبر الدوال أدناه (security definer)

-- ========== سجل العمليات ==========
create function audit() returns trigger language plpgsql security definer set search_path=public as $$
begin insert into audit_logs(actor,action,tbl,row_id,old,new)
 values(auth.uid(),tg_op,tg_table_name,coalesce(to_jsonb(new)->>'id',to_jsonb(new)->>'code',to_jsonb(old)->>'id',to_jsonb(old)->>'code'),
 case when tg_op<>'INSERT' then to_jsonb(old) end, case when tg_op<>'DELETE' then to_jsonb(new) end);
 return coalesce(new,old); end $$;
create trigger a1 after insert or update or delete on settings for each row execute function audit();
create trigger a2 after update or delete on codes for each row execute function audit();
create trigger a3 after update or delete on participants for each row execute function audit();
create trigger a4 after insert or update or delete on cafeterias for each row execute function audit();
create trigger a5 after insert or update or delete on draws for each row execute function audit();

-- ========== التسجيل (كل التحقق في الخادم) ==========
create function register_participation(p_name text,p_university int,p_cafeteria int,p_code text,p_consent bool,p_request_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare s settings; c codes; pid bigint; k text; v_h json:=coalesce(nullif(current_setting('request.headers',true),''),'{}')::json; v_ip text:=coalesce(v_h->>'cf-connecting-ip',(regexp_match(coalesce(v_h->>'x-forwarded-for','?'),'([^,\s]+)\s*$'))[1],'?');
begin
 -- idempotency: نفس الطلب مرتين بسبب ضعف الإنترنت
 if exists(select 1 from participants where request_id=p_request_id) then return jsonb_build_object('ok',true,'dup_request',true); end if;
 select * into s from settings;
 if s.status<>'active' or now() not between s.starts_at and s.ends_at then return jsonb_build_object('ok',false,'error','ended'); end if;
 if (select count(*) from attempts where attempts.ip=v_ip and at>now()-interval '10 minutes')>=30 then return jsonb_build_object('ok',false,'error','rate'); end if;
 if not coalesce(p_consent,false) or length(trim(coalesce(p_name,'')))<3 or p_university is null or p_cafeteria is null then
   return jsonb_build_object('ok',false,'error','invalid'); end if;
 select * into c from codes where code=upper(regexp_replace(coalesce(p_code,''),'[^A-Za-z0-9]','','g')) for update;   -- قفل الصف يمنع التزامن المزدوج
 if not found or c.status in('suspended','cancelled') then insert into attempts(ip) values(v_ip); return jsonb_build_object('ok',false,'error','bad'); end if;
 if c.status='used' then insert into attempts(ip) values(v_ip); return jsonb_build_object('ok',false,'error','used'); end if;
 k:=lower(regexp_replace(trim(p_name),'\s+',' ','g'));
 if exists(select 1 from participants where university_id=p_university and name_key=k and status='accepted') then
   return jsonb_build_object('ok',false,'error','student_dup'); end if;
 insert into participants(name,name_key,university_id,cafeteria_id,code,request_id) values(trim(p_name),k,p_university,p_cafeteria,c.code,p_request_id) returning id into pid;
 update codes set status='used',used_at=now(),participant_id=pid where code=c.code;
 return jsonb_build_object('ok',true);
end $$;
grant execute on function register_participation to anon,authenticated;

-- ========== الإحصائيات العامة (بدون أي بيانات شخصية) ==========
create function public_stats() returns jsonb language sql stable security definer set search_path=public as $$
select jsonb_build_object(
 'settings',(select to_jsonb(s)-'texts' from settings s),
 'total',(select count(*) from participants where status='accepted'),
 'universities',(select coalesce(jsonb_agg(jsonb_build_object('id',u.id,'name',u.name,'count',(select count(*) from participants p where p.university_id=u.id and p.status='accepted'))),'[]') from universities u where u.visible),
 'cafeterias',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'logo',logo_url)),'[]') from cafeterias where active),
 'prizes',(select coalesce(jsonb_agg(to_jsonb(p) order by sort),'[]') from prizes p where visible)) $$;
grant execute on function public_stats to anon,authenticated;

-- ========== الأكواد والسحب (للإدارة فقط) ==========
create function generate_codes(n int,p_cafeteria int) returns int language plpgsql security definer set search_path=public,extensions as $$
declare made int:=0; begin
 if coalesce(my_role(),'') not in('owner','admin') then raise exception 'forbidden'; end if;
 while made<n loop
  insert into codes(code,cafeteria_id) values('NS'||(select string_agg(substr('ABCDEFGHJKMNPQRSTUVWXYZ23456789',1+get_byte(gen_random_bytes(1),0)%31,1),'') from generate_series(1,8)),p_cafeteria) on conflict do nothing;
  if found then made:=made+1; end if; end loop;
 return made; end $$;

create function run_draw() returns jsonb language plpgsql security definer set search_path=public as $$
declare s settings; n int; w bigint[]; role text:=my_role();
begin
 if coalesce(role,'') not in('owner','admin') then raise exception 'forbidden'; end if;
 select * into s from settings; select count(*) into n from participants where status='accepted';
 if n<s.goal and now()<s.draw_deadline then raise exception 'السحب غير متاح حالياً، بانتظار اكتمال % مشاركة صحيحة', s.goal; end if;
 if exists(select 1 from draws where active) then
   if role<>'owner' then raise exception 'يوجد سحب معتمد، يلزم صلاحية Owner'; end if;
   update draws set active=false where active; end if;
 select array_agg(id) into w from (select id from participants where status='accepted' order by gen_random_uuid() limit s.winners_count) x;
 insert into draws(by_admin,eligible,winners) values(auth.uid(),n,w);
 return jsonb_build_object('eligible',n,'winners',w); end $$;
-- أول حساب Owner: أنشئ مستخدماً من Authentication ثم:
-- insert into admins values('<USER_UUID>','owner');

-- الدوال الإدارية: لا يستدعيها الزائر (anon)
revoke execute on function generate_codes(int,int),run_draw() from public,anon;
grant execute on function generate_codes(int,int),run_draw() to authenticated;
