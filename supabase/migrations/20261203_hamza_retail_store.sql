-- HAMZA STORE: قاعدة بيانات مستقلة للقطاعي.
-- لا يغيّر هذا الترحيل جداول أو شروط كتالوج الجملة. يتم تسليم الطلبات
-- إلى برنامج الأوردرات من خلال outbox/API في طبقة تكامل منفصلة.

create extension if not exists pgcrypto;

create table if not exists public.retail_store_settings (
  id boolean primary key default true,
  store_name text not null default 'HAMZA STORE',
  banner_title text not null default 'عروض فوط ميكروفايبر بجودة تستاهلها',
  banner_text text not null default 'اختار عرضك، اطلب بسهولة، واستلم منتجات عملية لكل استخدام.',
  banner_image_url text not null default '',
  logo_url text not null default '',
  primary_color text not null default '#071b35',
  accent_color text not null default '#d9a441',
  updated_at timestamptz not null default now()
);

create table if not exists public.retail_store_offers (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  description text not null default '',
  old_price numeric(12,2) not null default 0 check (old_price >= 0),
  price numeric(12,2) not null default 0 check (price >= 0),
  stock integer check (stock is null or stock >= 0),
  featured boolean not null default false,
  is_active boolean not null default true,
  sort_order integer not null default 0,
  starts_at timestamptz,
  ends_at timestamptz,
  images jsonb not null default '[]'::jsonb,
  items jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.retail_store_orders (
  id uuid primary key default gen_random_uuid(),
  order_number text not null unique default ('HS-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10))),
  request_id text not null unique,
  customer_name text not null,
  phone text not null,
  alternate_phone text not null default '',
  governorate text not null,
  city text not null,
  address text not null,
  notes text not null default '',
  total numeric(12,2) not null default 0,
  status text not null default 'new' check (status in ('new','processing','shipped','completed','returned','cancelled')),
  source text not null default 'HAMZA STORE',
  created_at timestamptz not null default now()
);

create table if not exists public.retail_store_order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.retail_store_orders(id) on delete cascade,
  offer_id uuid,
  offer_name text not null,
  quantity integer not null check (quantity > 0),
  unit_price numeric(12,2) not null default 0,
  total numeric(12,2) not null default 0,
  item_breakdown jsonb not null default '[]'::jsonb
);

create table if not exists public.retail_store_order_outbox (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null unique references public.retail_store_orders(id) on delete cascade,
  target_system text not null default 'current-order-management',
  payload jsonb not null,
  status text not null default 'pending' check (status in ('pending','sent','failed')),
  attempts integer not null default 0,
  last_error text not null default '',
  created_at timestamptz not null default now(),
  sent_at timestamptz
);

insert into public.retail_store_settings(id) values (true) on conflict (id) do nothing;

alter table public.retail_store_settings enable row level security;
alter table public.retail_store_offers enable row level security;
alter table public.retail_store_orders enable row level security;
alter table public.retail_store_order_items enable row level security;
alter table public.retail_store_order_outbox enable row level security;

drop policy if exists retail_settings_admin on public.retail_store_settings;
create policy retail_settings_admin on public.retail_store_settings for all to authenticated
using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin' and p.is_active is true))
with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin' and p.is_active is true));

drop policy if exists retail_offers_admin on public.retail_store_offers;
create policy retail_offers_admin on public.retail_store_offers for all to authenticated
using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin' and p.is_active is true))
with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin' and p.is_active is true));

create or replace function public.get_hamza_store()
returns jsonb language sql security definer stable set search_path = public as $$
  select jsonb_build_object(
    'settings', coalesce((select to_jsonb(s) - 'id' from public.retail_store_settings s where s.id = true), '{}'::jsonb),
    'offers', coalesce((select jsonb_agg(to_jsonb(o) order by o.sort_order, o.created_at desc) from public.retail_store_offers o where o.is_active is true and (o.starts_at is null or o.starts_at <= now()) and (o.ends_at is null or o.ends_at >= now())), '[]'::jsonb)
  );
$$;

create or replace function public.create_hamza_store_order(
  p_request_id text,
  p_customer jsonb,
  p_items jsonb,
  p_total numeric
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  existing public.retail_store_orders;
  created public.retail_store_orders;
  item jsonb;
begin
  if nullif(btrim(coalesce(p_request_id, '')), '') is null then raise exception 'A request id is required'; end if;
  select * into existing from public.retail_store_orders where request_id = btrim(p_request_id);
  if found then return jsonb_build_object('ok', true, 'duplicate', true, 'orderNumber', existing.order_number); end if;
  if nullif(btrim(coalesce(p_customer->>'name', '')), '') is null or nullif(btrim(coalesce(p_customer->>'phone', '')), '') is null or nullif(btrim(coalesce(p_customer->>'governorate', '')), '') is null or nullif(btrim(coalesce(p_customer->>'city', '')), '') is null or nullif(btrim(coalesce(p_customer->>'address', '')), '') is null then raise exception 'Customer data is incomplete'; end if;
  insert into public.retail_store_orders(request_id, customer_name, phone, alternate_phone, governorate, city, address, notes, total)
  values (btrim(p_request_id), btrim(p_customer->>'name'), btrim(p_customer->>'phone'), btrim(coalesce(p_customer->>'altPhone','')), btrim(p_customer->>'governorate'), btrim(p_customer->>'city'), btrim(p_customer->>'address'), btrim(coalesce(p_customer->>'notes','')), greatest(0, coalesce(p_total,0))) returning * into created;
  for item in select value from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) loop
    insert into public.retail_store_order_items(order_id, offer_id, offer_name, quantity, unit_price, total, item_breakdown)
    values (created.id, nullif(item->>'offerId','')::uuid, coalesce(item->>'name','عرض قطاعي'), greatest(1, coalesce((item->>'quantity')::integer,1)), coalesce((item->>'price')::numeric,0), coalesce((item->>'total')::numeric,0), coalesce(item->'items','[]'::jsonb));
  end loop;
  insert into public.retail_store_order_outbox(order_id, payload)
  values (created.id, jsonb_build_object('source','HAMZA STORE','storeOrderNumber',created.order_number,'customer',p_customer,'items',p_items,'total',created.total,'createdAt',created.created_at));
  return jsonb_build_object('ok', true, 'duplicate', false, 'orderNumber', created.order_number);
end;
$$;

revoke all on function public.get_hamza_store() from public;
grant execute on function public.get_hamza_store() to anon, authenticated;
revoke all on function public.create_hamza_store_order(text, jsonb, jsonb, numeric) from public;
grant execute on function public.create_hamza_store_order(text, jsonb, jsonb, numeric) to anon, authenticated;
