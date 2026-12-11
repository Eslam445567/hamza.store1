-- إصلاح مستقل وآمن لتعديل نوع الصنف.
-- يمكن تشغيله بعد أي ترحيلات سابقة؛ لا يحذف منتجات أو أوردرات.

create table if not exists public.product_families (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.products
  add column if not exists product_family_id uuid references public.product_families(id);

insert into public.product_families(name)
values
  ('فوطة ميكروفايبر'),
  ('فوطة وسط'),
  ('فوطة فرو شعبي'),
  ('فوطة ماركات مصري'),
  ('فوطة رصاصي')
on conflict (name) do nothing;

update public.products p
set product_family_id = f.id
from public.product_families f
where p.product_family_id is null
  and btrim(p.name) = f.name;

create or replace function public.admin_manage_product_family(
  p_action text,
  p_family_id uuid default null,
  p_name text default null,
  p_is_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  caller_role text;
  caller_active boolean;
  result jsonb;
begin
  select role, is_active into caller_role, caller_active
  from public.profiles
  where id = auth.uid();

  if caller_role <> 'admin' or caller_active is not true then
    raise exception 'Admin access required';
  end if;

  if p_action = 'create' then
    insert into public.product_families(name, is_active)
    values (btrim(coalesce(p_name, '')), true)
    returning to_jsonb(product_families.*) into result;
  elsif p_action = 'update' then
    update public.product_families
    set name = btrim(coalesce(nullif(p_name, ''), name)),
        is_active = coalesce(p_is_active, is_active),
        updated_at = now()
    where id = p_family_id
    returning to_jsonb(product_families.*) into result;
  elsif p_action = 'deactivate' then
    update public.product_families
    set is_active = false, updated_at = now()
    where id = p_family_id
    returning to_jsonb(product_families.*) into result;
  else
    raise exception 'Unknown product family action';
  end if;

  if result is null then raise exception 'Product family not found'; end if;
  return result;
end;
$$;

revoke all on function public.admin_manage_product_family(text, uuid, text, boolean) from public;
grant execute on function public.admin_manage_product_family(text, uuid, text, boolean) to authenticated;
