-- تحديث عجلة السحب: شغّله بعد الملف الأساسي. كل دورة = فائز واحد يُختار في الخادم ثم تُظهره العجلة.
alter table settings add column if not exists publish_winners bool default false;

create table if not exists draw_winners(id serial primary key, participant_id bigint unique references participants,
  rank int not null, by_admin uuid, at timestamptz default now());
alter table draw_winners enable row level security;
create policy "staff read" on draw_winners for select using(my_role() is not null);
create trigger a6 after insert or delete on draw_winners for each row execute function audit();

create function draw_one() returns jsonb language plpgsql security definer set search_path=public as $$
declare s settings; n int; k int; pid bigint; pn text;
begin
 if coalesce(my_role(),'') not in('owner','admin') then raise exception 'forbidden'; end if;
 select * into s from settings; select count(*) into n from participants where status='accepted';
 if n<s.goal and now()<s.draw_deadline then raise exception 'السحب غير متاح حالياً، بانتظار اكتمال % مشاركة صحيحة', s.goal; end if;
 select count(*) into k from draw_winners;
 if k>=s.winners_count then raise exception 'اكتمل السحب'; end if;
 select p.id,p.name into pid,pn from participants p where p.status='accepted'
   and not exists(select 1 from draw_winners w where w.participant_id=p.id) order by gen_random_uuid() limit 1;
 if pid is null then raise exception 'لا يوجد مشاركون مؤهلون'; end if;
 insert into draw_winners(participant_id,rank,by_admin) values(pid,k+1,auth.uid());
 return jsonb_build_object('id',pid,'name',pn,'rank',k+1);
end $$;

create function reset_draw() returns void language plpgsql security definer set search_path=public as $$
begin if coalesce(my_role(),'')<>'owner' then raise exception 'يلزم صلاحية Owner'; end if; delete from draw_winners where true; end $$;

create or replace function public_stats() returns jsonb language sql stable security definer set search_path=public as $$
select jsonb_build_object(
 'settings',(select to_jsonb(s)-'texts' from settings s),
 'total',(select count(*) from participants where status='accepted'),
 'universities',(select coalesce(jsonb_agg(jsonb_build_object('id',u.id,'name',u.name,'count',(select count(*) from participants p where p.university_id=u.id and p.status='accepted'))),'[]') from universities u where u.visible),
 'cafeterias',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'logo',logo_url)),'[]') from cafeterias where active),
 'prizes',(select coalesce(jsonb_agg(to_jsonb(p) order by sort),'[]') from prizes p where visible),
 'winners',(select coalesce(jsonb_agg(p.name order by w.rank),'[]') from draw_winners w join participants p on p.id=w.participant_id where (select publish_winners from settings))) $$;
revoke execute on function draw_one(),reset_draw() from public,anon;
grant execute on function draw_one(),reset_draw() to authenticated;
