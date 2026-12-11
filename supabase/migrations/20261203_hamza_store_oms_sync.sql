-- ربط طلبات HAMZA STORE ببرنامج الأوردرات الحالي داخل نفس قاعدة البيانات.
-- لا يغيّر شروط الجملة ولا يخلط عروض HAMZA STORE بجدول products.

alter table public.retail_store_orders
  add column if not exists current_order_group_id uuid,
  add column if not exists synced_at timestamptz;

create or replace function public.sync_hamza_store_order(p_request_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  retail_order public.retail_store_orders;
  outbox_row public.retail_store_order_outbox;
  group_id uuid;
  item_row record;
  item_no integer := 0;
  item_label text;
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
    return jsonb_build_object(
      'ok', true,
      'duplicate', true,
      'retailOrderNumber', retail_order.order_number,
      'orderNumber', oms_order.order_number,
      'orderGroupId', retail_order.current_order_group_id
    );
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

    insert into public.orders(
      client_name, client_phone, client_address, client_governorate, client_city,
      product_id, product_name_snapshot, quantity, sale_price, cost_price,
      status, marketer_id, notes, order_group_id, order_item_no,
      catalog_request_id, order_source
    ) values (
      retail_order.customer_name,
      retail_order.phone,
      retail_order.address,
      retail_order.governorate,
      retail_order.city,
      null,
      item_label,
      item_row.quantity,
      item_row.unit_price,
      0,
      'new'::public.order_status,
      null,
      btrim(coalesce(retail_order.notes, '')),
      group_id,
      item_no,
      retail_order.request_id,
      'HAMZA STORE'
    );
  end loop;

  update public.retail_store_orders
  set current_order_group_id = group_id, synced_at = now()
  where id = retail_order.id;

  update public.retail_store_order_outbox
  set status = 'sent', attempts = attempts + 1,
      sent_at = now(), last_error = ''
  where order_id = retail_order.id;

  select coalesce(o.legacy_id, 'ORD-' || lpad(o.order_no::text, 4, '0')) as order_number
    into oms_order
  from public.orders o
  where o.order_group_id = group_id
  order by o.order_item_no, o.created_at, o.id
  limit 1;

  return jsonb_build_object(
    'ok', true,
    'duplicate', false,
    'retailOrderNumber', retail_order.order_number,
    'orderNumber', oms_order.order_number,
    'orderGroupId', group_id
  );
exception when others then
  update public.retail_store_order_outbox
  set status = 'failed', attempts = attempts + 1, last_error = sqlerrm
  where order_id = retail_order.id;
  raise;
end;
$$;

revoke all on function public.sync_hamza_store_order(text) from public;
grant execute on function public.sync_hamza_store_order(text) to anon, authenticated;
