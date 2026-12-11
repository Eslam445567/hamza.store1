-- صفحة عامة وآمنة لتتبع الأوردر برقم الأوردر فقط.
-- لا تُرجع العنوان أو الهاتف؛ تُرجع بيانات الطلب اللازمة للمتابعة فقط.

create or replace function public.get_public_order_tracking(p_order_number text)
returns jsonb
language plpgsql
security definer
stable
set search_path = public
as $$
declare
  requested_number text := upper(btrim(coalesce(p_order_number, '')));
  requested_digits text := regexp_replace(upper(btrim(coalesce(p_order_number, ''))), '[^0-9]', '', 'g');
  order_row record;
  status_label text;
begin
  if requested_number is null or requested_number = '' or length(requested_number) > 80 then
    raise exception 'Order number is required';
  end if;

  select
    coalesce(nullif(btrim(o.legacy_id), ''), 'ORD-' || lpad(o.order_no::text, 4, '0')) as order_number,
    o.client_name,
    o.id,
    o.order_group_id,
    o.status::text as status,
    o.created_at,
    o.updated_at,
    coalesce((
      select sum(coalesce(item.sale_price, 0) * coalesce(item.quantity, 0))
      from public.orders item
      where item.id = o.id
         or (o.order_group_id is not null and item.order_group_id = o.order_group_id)
    ), 0) as total_amount,
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'name', coalesce(item.product_name_snapshot, 'منتج'),
        'quantity', coalesce(item.quantity, 0)
      ) order by item.order_item_no nulls first, item.created_at, item.id)
      from public.orders item
      where item.id = o.id
         or (o.order_group_id is not null and item.order_group_id = o.order_group_id)
    ), '[]'::jsonb) as items
  into order_row
  from public.orders o
  where upper(btrim(coalesce(nullif(btrim(o.legacy_id), ''), 'ORD-' || lpad(o.order_no::text, 4, '0')))) = requested_number
     or (requested_digits <> '' and lpad(regexp_replace(coalesce(o.legacy_id, ''), '[^0-9]', '', 'g'), 4, '0') = lpad(requested_digits, 4, '0'))
     or (requested_digits <> '' and lpad(o.order_no::text, 4, '0') = lpad(requested_digits, 4, '0'))
  order by o.order_item_no nulls first, o.created_at, o.id
  limit 1;

  if not found then
    raise exception 'Order not found';
  end if;

  status_label := case order_row.status
    when 'new' then 'تم استلام الطلب'
    when 'processing' then 'جارٍ التجهيز'
    when 'shipped' then 'تم الشحن'
    when 'completed' then 'تم التسليم'
    when 'returned' then 'مرتجع'
    when 'cancelled' then 'ملغي'
    else 'قيد المتابعة'
  end;

  return jsonb_build_object(
    'orderNumber', order_row.order_number,
    'customerName', btrim(coalesce(order_row.client_name, '')),
    'totalAmount', order_row.total_amount,
    'items', order_row.items,
    'status', order_row.status,
    'statusLabel', status_label,
    'createdAt', order_row.created_at,
    'updatedAt', coalesce(order_row.updated_at, order_row.created_at)
  );
end;
$$;

revoke all on function public.get_public_order_tracking(text) from public;
grant execute on function public.get_public_order_tracking(text) to anon, authenticated;
