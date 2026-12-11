-- تفعيل بث تغييرات الأوردرات لمركز الإشعارات داخل التطبيق.
-- إذا كانت المنصة مفعّلة مسبقًا، يتجاهل بلوك الإضافة التكرار بأمان.
do $$
begin
  alter publication supabase_realtime add table public.orders;
exception
  when duplicate_object then null;
  when undefined_object then null;
end $$;
