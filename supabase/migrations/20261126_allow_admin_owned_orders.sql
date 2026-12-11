-- السماح بحفظ أوردرات المسؤول بدون مسوق.
-- الإصلاح آمن: لا يحذف أي بيانات، ويؤثر فقط على قيد يسمح بقيمة NULL.

alter table public.orders
  alter column marketer_id drop not null;
