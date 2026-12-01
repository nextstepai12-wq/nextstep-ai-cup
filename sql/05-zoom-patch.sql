-- رابط زووم للسحب المباشر + عنوان/موعد البث (يُعدَّل من manage.html ويظهر للمشاركين)
alter table settings add column if not exists zoom_url text;
alter table settings add column if not exists zoom_title text default 'السحب المباشر على زووم';
