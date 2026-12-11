-- فصل تغيير حالة الأوردر عن تعديل المنتج والسعر.
-- يمنع رفض المسوق عند تغيير الحالة فقط برسالة marketer_cannot_change_product_or_price.

create or replace function public.update_order_status(
  p_order_id uuid,
  p_status text
)
returns boolean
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
  next_status public.order_status;
begin
  select role, is_active, permissions
    into caller_role, caller_active, caller_permissions
  from public.profiles
  where id = auth.uid();

  if caller_role is null or caller_active is not true then
    raise exception 'Active profile required';
  end if;

  next_status := p_status::public.order_status;

  select marketer_id, order_group_id
    into root_marketer_id, root_group_id
  from public.orders
  where id = p_order_id;
  if not found then raise exception 'Order not found'; end if;

  if caller_role = 'marketer' and not (
    coalesce((caller_permissions->>'edit_orders')::boolean, true)
    and (
      root_marketer_id = auth.uid()
      or coalesce((caller_permissions->>'view_all_orders')::boolean, false)
    )
  ) then
    raise exception 'You do not have permission to edit this order';
  end if;

  update public.orders
  set status = next_status,
      updated_at = now()
  where (root_group_id is not null and order_group_id = root_group_id)
     or (root_group_id is null and id = p_order_id);

  return true;
end;
$$;

grant execute on function public.update_order_status(uuid, text) to authenticated;
