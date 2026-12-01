-- بيانات البداية: عدّل الأسماء بما يناسب الحملة (أو احذف السطور وأضفها من لوحة الإدارة).
insert into universities(name,city) values
 ('الكلية الجامعية للعلوم التطبيقية','غزة'),('الجامعة الإسلامية','غزة'),('جامعة الأزهر','غزة'),('جامعة فلسطين','غزة')
on conflict (name) do nothing;
insert into cafeterias(name,university_id)
 select 'كافتيريا '||name, id from universities;
insert into prizes(name,description,sort) values
 ('كاسة زجاجية','تحمل شعار NextStep AI',1),('أقلام بهوية المنصة','طقم أنيق للدراسة',2),('مستلزمات للطلاب','هدايا دراسية متنوعة',3);
-- بعد إنشاء حساب الإدارة من Authentication > Users، انسخ UUID وشغّل:
-- insert into admins(user_id,role) values('ضع-الـUUID-هنا','owner');
