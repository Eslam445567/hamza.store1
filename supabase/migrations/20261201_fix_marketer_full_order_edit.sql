-- إصلاح تعديل الأوردر الكامل للمسوق المصرح له.
--
-- النسخة السابقة من update_order_with_items كانت تستدعي update_order من الداخل.
-- بعض نسخ update_order القديمة كانت تعتبر هذا الاستدعاء تعديل حالة فقط،
-- فتمنع تغيير المنتج أو السعر برسالة marketer_cannot_change_product_or_price.
-- هنا يتم تحديث سطور المجموعة مباشرة بعد التحقق من صلاحية المسوق.

create or replace function public.update_order_with_items(
  p_order_id uuid,
  p_client_name text,
  p_client_phone text,
  p_client_address text,
  p_items jsonb,
  p_notes text default '',
  p_status text default 'new',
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
  caller_permissions jsonb;
  root_marketer_id uuid;
  root_group_id uuid;
  group_id uuid;
  existing_ids uuid[];
  item jsonb;
  created_order_json jsonb;
  item_product_id uuid;
  item_quantity integer;
  item_sale_price numeric;
  created_order_id uuid;
  item_count integer;
  existing_count integer;
  idx integer;
  effective_status public.order_status;
  effective_marketer_id uuid;
begin
  select role, is_active, permissions
    into caller_role, caller_active, caller_permissions
  from public.profiles
  where id = auth.uid();

  if caller_role is null or caller_active is not true then
    raise exception 'Active profile required';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'At least one order item is required';
  end if;

  effective_status := coalesce(nullif(trim(p_status), ''), 'new')::public.order_status;

  select o.marketer_id, o.order_group_id
    into root_marketer_id, root_group_id
  from public.orders o
  where o.id = p_order_id;
  if not found then
    raise exception 'Order not found';
  end if;

  if caller_role <> 'admin' and not (
    coalesce((caller_permissions->>'edit_orders')::boolean, false)
    and (
      root_marketer_id = auth.uid()
      or coalesce((caller_permissions->>'view_all_orders')::boolean, false)
    )
  ) then
    raise exception 'You do not have permission to edit this order';
  end if;

  group_id := coalesce(root_group_id, p_order_id);
  existing_ids := array(
    select o.id
    from public.orders o
    where (root_group_id is not null and o.order_group_id = root_group_id)
       or (root_group_id is null and o.id = p_order_id)
    order by coalesce(o.order_item_no, 1), o.created_at, o.id
  );
  existing_count := coalesce(array_length(existing_ids, 1), 0);
  item_count := jsonb_array_length(p_items);

  if root_group_id is null and item_count > 1 then
    update public.orders
    set order_group_id = group_id,
        order_item_no = 1
    where id = p_order_id;
  end if;

  for idx in 1..least(existing_count, item_count) loop
    select value into item
    from jsonb_array_elements(p_items) with ordinality as items(value, ordinality)
    where items.ordinality = idx;

    item_product_id := nullif(item->>'productId', '')::uuid;
    item_quantity := greatest(1, coalesce(nullif(item->>'quantity', '')::integer, 1));
    item_sale_price := nullif(item->>'salePrice', '')::numeric;

    if item_product_id is null or item_sale_price is null then
      raise exception 'Every item needs a product and sale price';
    end if;
    if not exists (select 1 from public.products p where p.id = item_product_id) then
      raise exception 'Product not found';
    end if;

    update public.orders
    set client_name = coalesce(nullif(trim(p_client_name), ''), client_name),
        client_phone = coalesce(nullif(trim(p_client_phone), ''), client_phone),
        client_address = coalesce(nullif(trim(p_client_address), ''), client_address),
        notes = coalesce(p_notes, notes),
        status = effective_status,
        product_id = item_product_id,
        quantity = item_quantity,
        sale_price = item_sale_price,
        updated_at = now(),
        order_group_id = group_id,
        order_item_no = idx
    where id = existing_ids[idx];
  end loop;

  if existing_count > item_count then
    for idx in (item_count + 1)..existing_count loop
      delete from public.orders
      where id = existing_ids[idx];
    end loop;
  elsif item_count > existing_count then
    effective_marketer_id := case
      when caller_role = 'admin' then coalesce(p_marketer_id, root_marketer_id)
      else root_marketer_id
    end;

    for idx in (existing_count + 1)..item_count loop
      select value into item
      from jsonb_array_elements(p_items) with ordinality as items(value, ordinality)
      where items.ordinality = idx;

      item_product_id := nullif(item->>'productId', '')::uuid;
      item_quantity := greatest(1, coalesce(nullif(item->>'quantity', '')::integer, 1));
      item_sale_price := nullif(item->>'salePrice', '')::numeric;

      if item_product_id is null or item_sale_price is null then
        raise exception 'Every item needs a product and sale price';
      end if;
      if not exists (select 1 from public.products p where p.id = item_product_id) then
        raise exception 'Product not found';
      end if;

      select to_jsonb(created_order_row)
        into created_order_json
      from public.create_order(
        trim(coalesce(p_client_name, '')),
        trim(coalesce(p_client_phone, '')),
        trim(coalesce(p_client_address, '')),
        item_product_id,
        item_quantity,
        coalesce(p_notes, ''),
        effective_marketer_id,
        item_sale_price
      ) as created_order_row;

      created_order_id := coalesce(
        nullif(created_order_json->>'id', '')::uuid,
        nullif(created_order_json->'create_order'->>'id', '')::uuid
      );
      if created_order_id is null then
        raise exception 'Could not create order item';
      end if;

      update public.orders
      set client_name = trim(coalesce(p_client_name, client_name)),
          client_phone = trim(coalesce(p_client_phone, client_phone)),
          client_address = trim(coalesce(p_client_address, client_address)),
          notes = coalesce(p_notes, notes),
          status = effective_status,
          marketer_id = effective_marketer_id,
          order_group_id = group_id,
          order_item_no = idx,
          updated_at = now()
      where id = created_order_id;
    end loop;
  end if;

  if caller_role = 'admin' then
    update public.orders
    set marketer_id = p_marketer_id
    where order_group_id = group_id
       or (order_group_id is null and id = p_order_id);
  end if;

  return group_id;
end;
$$;

grant execute on function public.update_order_with_items(uuid, text, text, text, jsonb, text, text, uuid) to authenticated;
