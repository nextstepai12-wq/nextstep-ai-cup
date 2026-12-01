-- أكواد الكاسات: 6 خانات (حروف + أرقام)، فريدة، عشوائية آمنة. شغّله بعد الملفين السابقين.
-- الأبجدية 31 رمزاً بدون المتشابه (0 O 1 I L): ≈ 887 مليون احتمال. كل كود يحتوي حرفاً ورقماً على الأقل.
-- يُرفض التخمين بعد 10 محاولات خاطئة كل 10 دقائق لكل IP (داخل register_participation).

drop function if exists generate_codes(int,int);
create function generate_codes(n int, p_cafeteria int) returns text[]
language plpgsql security definer set search_path=public,extensions as $$
declare made text[]:='{}'; c text; alpha constant text:='ABCDEFGHJKMNPQRSTUVWXYZ23456789';
begin
 if coalesce(my_role(),'') not in('owner','admin') then raise exception 'forbidden'; end if;
 if n<1 or n>2000 then raise exception 'العدد بين 1 و 2000'; end if;
 while coalesce(array_length(made,1),0)<n loop
  -- رفض البايتات ≥248 لإزالة الانحياز (248 = 31×8)
  select string_agg(ch,'') into c from (
    select substr(alpha,1+(get_byte(r,i)%31),1) ch
    from (select gen_random_bytes(40) r) x, generate_series(0,39) i
    where get_byte(r,i)<248 order by i limit 6) t;
  if length(c)=6 and c ~ '[A-Z]' and c ~ '[2-9]' then
    insert into codes(code,cafeteria_id) values(c,p_cafeteria) on conflict do nothing;
    if found then made:=made||c; end if;
  end if;
 end loop;
 return made;
end $$;
revoke execute on function generate_codes(int,int) from public,anon;
grant execute on function generate_codes(int,int) to authenticated;

-- (اختياري) حذف أكواد التجربة القديمة غير المستخدمة بصيغة مختلفة:
-- delete from codes where status='unused' and length(code)<>6;
