-- إصلاح وصول إشعارات الطلبات عند تشغيل Realtime بعد الترحيل الأصلي.
-- polling في الواجهة هو المسار الاحتياطي، وهذا الترحيل يحسن البث المباشر أيضًا.

do $$
begin
  alter publication supabase_realtime add table public.orders;
exception
  when duplicate_object then null;
  when undefined_object then null;
end $$;

do $$
begin
  alter publication supabase_realtime add table public.catalog_order_requests;
exception
  when duplicate_object then null;
  when undefined_table then null;
  when undefined_object then null;
end $$;

alter table if exists public.orders replica identity full;
alter table if exists public.catalog_order_requests replica identity full;
