-- تفاصيل العرض وأوصاف الاستخدام الخاصة بكل عرض.

alter table public.retail_store_offers
  add column if not exists long_description text not null default '',
  add column if not exists benefits jsonb not null default '[]'::jsonb;

create or replace function public.admin_manage_hamza_offer(
  p_action text,
  p_offer_id uuid default null,
  p_payload jsonb default '{}'::jsonb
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
  from public.profiles where id = auth.uid();
  if caller_role <> 'admin' or caller_active is not true then raise exception 'Admin access required'; end if;

  if p_action = 'create' then
    insert into public.retail_store_offers(name, description, long_description, benefits, old_price, price, stock, featured, is_active, sort_order, images, items, starts_at, ends_at)
    values (
      btrim(coalesce(p_payload->>'name', 'عرض قطاعي')),
      btrim(coalesce(p_payload->>'description', '')),
      btrim(coalesce(p_payload->>'longDescription', p_payload->>'description', '')),
      coalesce(p_payload->'benefits', '[]'::jsonb),
      greatest(0, coalesce((p_payload->>'oldPrice')::numeric, 0)),
      greatest(0, coalesce((p_payload->>'price')::numeric, 0)),
      nullif(p_payload->>'stock', '')::integer,
      coalesce((p_payload->>'featured')::boolean, false),
      coalesce((p_payload->>'active')::boolean, true),
      coalesce((p_payload->>'sortOrder')::integer, 0),
      coalesce(p_payload->'images', '[]'::jsonb),
      coalesce(p_payload->'items', '[]'::jsonb),
      nullif(p_payload->>'startsAt', '')::timestamptz,
      nullif(p_payload->>'endsAt', '')::timestamptz
    ) returning to_jsonb(retail_store_offers.*) into result;
  elsif p_action = 'update' then
    if p_offer_id is null then raise exception 'Offer id is required'; end if;
    update public.retail_store_offers
    set name = coalesce(nullif(btrim(p_payload->>'name'), ''), name),
        description = coalesce(p_payload->>'description', description),
        long_description = coalesce(p_payload->>'longDescription', long_description),
        benefits = coalesce(p_payload->'benefits', benefits),
        old_price = coalesce((p_payload->>'oldPrice')::numeric, old_price),
        price = coalesce((p_payload->>'price')::numeric, price),
        stock = case when p_payload ? 'stock' then nullif(p_payload->>'stock', '')::integer else stock end,
        featured = coalesce((p_payload->>'featured')::boolean, featured),
        is_active = coalesce((p_payload->>'active')::boolean, is_active),
        sort_order = coalesce((p_payload->>'sortOrder')::integer, sort_order),
        images = coalesce(p_payload->'images', images),
        items = coalesce(p_payload->'items', items),
        starts_at = case when p_payload ? 'startsAt' then nullif(p_payload->>'startsAt', '')::timestamptz else starts_at end,
        ends_at = case when p_payload ? 'endsAt' then nullif(p_payload->>'endsAt', '')::timestamptz else ends_at end,
        updated_at = now()
    where id = p_offer_id returning to_jsonb(retail_store_offers.*) into result;
  elsif p_action = 'toggle_featured' then
    update public.retail_store_offers set featured = not featured, updated_at = now() where id = p_offer_id returning to_jsonb(retail_store_offers.*) into result;
  elsif p_action = 'toggle_active' then
    update public.retail_store_offers set is_active = not is_active, updated_at = now() where id = p_offer_id returning to_jsonb(retail_store_offers.*) into result;
  elsif p_action = 'delete' then
    update public.retail_store_offers set is_active = false, updated_at = now() where id = p_offer_id returning to_jsonb(retail_store_offers.*) into result;
  else
    raise exception 'Unknown HAMZA STORE offer action';
  end if;
  if result is null then raise exception 'Offer not found'; end if;
  return result;
end;
$$;

revoke all on function public.admin_manage_hamza_offer(text, uuid, jsonb) from public;
grant execute on function public.admin_manage_hamza_offer(text, uuid, jsonb) to authenticated;
