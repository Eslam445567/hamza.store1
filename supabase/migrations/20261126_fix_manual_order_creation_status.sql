-- إصلاح إضافة الأوردر اليدوي عندما تكون دالة create_order القديمة
-- ما زالت تستخدم الحالة المحذوفة pending.
-- هذه الدالة تحفظ الأوردر مباشرة بالحالة الجديدة new دون حذف بيانات قديمة.

do $$
begin
  if exists (
    select 1 from pg_enum e
    join pg_type t on t.oid = e.enumtypid
    where t.typname = 'order_status' and e.enumlabel = 'pending'
  ) and not exists (
    select 1 from pg_enum e
    join pg_type t on t.oid = e.enumtypid
    where t.typname = 'order_status' and e.enumlabel = 'new'
  ) then
    alter type public.order_status rename value 'pending' to 'new';
  end if;

  if not exists (
    select 1 from pg_enum e
    join pg_type t on t.oid = e.enumtypid
    where t.typname = 'order_status' and e.enumlabel = 'new'
  ) then
    alter type public.order_status add value 'new';
  end if;
end
$$;

alter table public.orders
  alter column marketer_id drop not null,
  alter column status set default 'new'::public.order_status;

create or replace function public.create_order_with_items(
  p_client_name text,
  p_client_phone text,
  p_client_address text,
  p_items jsonb,
  p_notes text default '',
  p_marketer_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  caller_role text;
  caller_active boolean;
  order_group uuid := gen_random_uuid();
  item jsonb;
  item_no integer;
  item_product_id uuid;
  item_quantity integer;
  item_sale_price numeric;
  product_row record;
  owner_id uuid;
begin
  select role, is_active
    into caller_role, caller_active
  from public.profiles
  where id = auth.uid();

  if caller_role not in ('admin', 'marketer') or caller_active is not true then
    raise exception 'Active profile required';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'At least one order item is required';
  end if;
  if caller_role = 'marketer' and p_marketer_id is not null then
    raise exception 'Marketers cannot assign another marketer';
  end if;

  owner_id := case when caller_role = 'admin' then p_marketer_id else auth.uid() end;

  for item, item_no in
    select value, ordinality::integer
    from jsonb_array_elements(p_items) with ordinality
  loop
    item_product_id := nullif(item->>'productId', '')::uuid;
    item_quantity := greatest(1, coalesce(nullif(item->>'quantity', '')::integer, 1));
    if item_product_id is null then
      raise exception 'Every item needs a product';
    end if;

    select id, name, sale_price, cost_price
      into product_row
    from public.products
    where id = item_product_id and is_active is true;
    if product_row.id is null then
      raise exception 'Product is not available';
    end if;

    item_sale_price := coalesce(
      nullif(item->>'salePrice', '')::numeric,
      product_row.sale_price
    );

    insert into public.orders(
      client_name,
      client_phone,
      client_address,
      product_id,
      product_name_snapshot,
      quantity,
      sale_price,
      cost_price,
      status,
      marketer_id,
      notes,
      order_group_id,
      order_item_no,
      order_source
    ) values (
      btrim(coalesce(p_client_name, '')),
      btrim(coalesce(p_client_phone, '')),
      btrim(coalesce(p_client_address, '')),
      product_row.id,
      product_row.name,
      item_quantity,
      item_sale_price,
      product_row.cost_price,
      'new'::public.order_status,
      owner_id,
      btrim(coalesce(p_notes, '')),
      order_group,
      item_no,
      'dashboard'
    );
  end loop;

  return order_group;
end;
$$;

grant execute on function public.create_order_with_items(text, text, text, jsonb, text, uuid) to authenticated;
