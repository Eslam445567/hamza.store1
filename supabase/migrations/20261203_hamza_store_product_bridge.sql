-- جسر داخلي غير ظاهر ي满足 قيد product_id في برنامج الأوردرات الحالي.
-- المنتجات المنشأة هنا is_active = false، لذلك لا تظهر في كتالوج الجملة.

create table if not exists public.retail_store_offer_oms_products (
  offer_id uuid primary key,
  product_id uuid not null references public.products(id),
  created_at timestamptz not null default now()
);

create or replace function public.sync_hamza_store_order(p_request_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  retail_order public.retail_store_orders;
  group_id uuid;
  item_row record;
  item_no integer := 0;
  item_label text;
  oms_product_id uuid;
  oms_order record;
begin
  select * into retail_order
  from public.retail_store_orders
  where request_id = btrim(coalesce(p_request_id, ''));
  if not found then raise exception 'Retail order not found'; end if;

  if retail_order.current_order_group_id is not null then
    select coalesce(o.legacy_id, 'ORD-' || lpad(o.order_no::text, 4, '0')) as order_number
      into oms_order
    from public.orders o
    where o.order_group_id = retail_order.current_order_group_id
    order by o.order_item_no, o.created_at, o.id
    limit 1;
    return jsonb_build_object('ok', true, 'duplicate', true,
      'retailOrderNumber', retail_order.order_number,
      'orderNumber', oms_order.order_number,
      'orderGroupId', retail_order.current_order_group_id);
  end if;

  group_id := gen_random_uuid();
  for item_row in
    select * from public.retail_store_order_items
    where order_id = retail_order.id
    order by id
  loop
    item_no := item_no + 1;
    item_label := item_row.offer_name;
    if jsonb_typeof(item_row.item_breakdown) = 'array' and jsonb_array_length(item_row.item_breakdown) > 0 then
      item_label := item_label || ' — ' || coalesce((
        select string_agg(coalesce(value->>'name', 'صنف') || ' × ' || coalesce(value->>'quantity', '1'), '، ')
        from jsonb_array_elements(item_row.item_breakdown)
      ), '');
    end if;

    oms_product_id := null;
    if item_row.offer_id is not null then
      select product_id into oms_product_id
      from public.retail_store_offer_oms_products
      where offer_id = item_row.offer_id;

      if oms_product_id is null then
        insert into public.products(name, sale_price, cost_price, is_active)
        values ('[HAMZA STORE] ' || item_row.offer_name, item_row.unit_price, 0, false)
        returning id into oms_product_id;

        insert into public.retail_store_offer_oms_products(offer_id, product_id)
        values (item_row.offer_id, oms_product_id)
        on conflict (offer_id) do update set product_id = excluded.product_id;
      end if;
    else
      insert into public.products(name, sale_price, cost_price, is_active)
      values ('[HAMZA STORE] ' || item_row.offer_name, item_row.unit_price, 0, false)
      returning id into oms_product_id;
    end if;

    insert into public.orders(
      client_name, client_phone, client_address, client_governorate, client_city,
      product_id, product_name_snapshot, quantity, sale_price, cost_price,
      status, marketer_id, notes, order_group_id, order_item_no,
      catalog_request_id, order_source
    ) values (
      retail_order.customer_name, retail_order.phone, retail_order.address,
      retail_order.governorate, retail_order.city, oms_product_id, item_label,
      item_row.quantity, item_row.unit_price, 0, 'new'::public.order_status,
      null, btrim(coalesce(retail_order.notes, '')), group_id, item_no,
      retail_order.request_id, 'HAMZA STORE'
    );
  end loop;

  update public.retail_store_orders
  set current_order_group_id = group_id, synced_at = now()
  where id = retail_order.id;

  update public.retail_store_order_outbox
  set status = 'sent', attempts = attempts + 1, sent_at = now(), last_error = ''
  where order_id = retail_order.id;

  select coalesce(o.legacy_id, 'ORD-' || lpad(o.order_no::text, 4, '0')) as order_number
    into oms_order
  from public.orders o
  where o.order_group_id = group_id
  order by o.order_item_no, o.created_at, o.id
  limit 1;

  return jsonb_build_object('ok', true, 'duplicate', false,
    'retailOrderNumber', retail_order.order_number,
    'orderNumber', oms_order.order_number, 'orderGroupId', group_id);
end;
$$;

revoke all on function public.sync_hamza_store_order(text) from public;
grant execute on function public.sync_hamza_store_order(text) to anon, authenticated;
