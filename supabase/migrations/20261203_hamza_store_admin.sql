-- صلاحيات لوحة إدارة HAMZA STORE: الأدمن فقط.

insert into storage.buckets(id, name, public)
values ('retail-store-media', 'retail-store-media', true)
on conflict (id) do update set public = true;

drop policy if exists retail_store_media_public_read on storage.objects;
create policy retail_store_media_public_read on storage.objects
for select to public using (bucket_id = 'retail-store-media');

drop policy if exists retail_store_media_admin_insert on storage.objects;
create policy retail_store_media_admin_insert on storage.objects
for insert to authenticated
with check (bucket_id = 'retail-store-media' and exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin' and p.is_active is true));

drop policy if exists retail_store_media_admin_update on storage.objects;
create policy retail_store_media_admin_update on storage.objects
for update to authenticated
using (bucket_id = 'retail-store-media' and exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin' and p.is_active is true))
with check (bucket_id = 'retail-store-media' and exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin' and p.is_active is true));

drop policy if exists retail_store_media_admin_delete on storage.objects;
create policy retail_store_media_admin_delete on storage.objects
for delete to authenticated
using (bucket_id = 'retail-store-media' and exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin' and p.is_active is true));

create or replace function public.get_hamza_store_admin()
returns jsonb
language plpgsql
security definer
stable
set search_path = public
as $$
declare
  caller_role text;
  caller_active boolean;
begin
  select role, is_active into caller_role, caller_active
  from public.profiles where id = auth.uid();
  if caller_role <> 'admin' or caller_active is not true then
    raise exception 'Admin access required';
  end if;
  return jsonb_build_object(
    'settings', coalesce((select to_jsonb(s) - 'id' from public.retail_store_settings s where s.id = true), '{}'::jsonb),
    'offers', coalesce((select jsonb_agg(to_jsonb(o) order by o.sort_order, o.created_at desc) from public.retail_store_offers o), '[]'::jsonb)
  );
end;
$$;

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
  if caller_role <> 'admin' or caller_active is not true then
    raise exception 'Admin access required';
  end if;

  if p_action = 'create' then
    insert into public.retail_store_offers(name, description, old_price, price, stock, featured, is_active, sort_order, images, items, starts_at, ends_at)
    values (
      btrim(coalesce(p_payload->>'name', 'عرض قطاعي')),
      btrim(coalesce(p_payload->>'description', '')),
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
  elsif p_action in ('update', 'toggle_featured', 'toggle_active', 'delete') then
    if p_offer_id is null then raise exception 'Offer id is required'; end if;
    if p_action = 'toggle_featured' then
      update public.retail_store_offers set featured = not featured, updated_at = now() where id = p_offer_id returning to_jsonb(retail_store_offers.*) into result;
    elsif p_action = 'toggle_active' then
      update public.retail_store_offers set is_active = not is_active, updated_at = now() where id = p_offer_id returning to_jsonb(retail_store_offers.*) into result;
    elsif p_action = 'delete' then
      update public.retail_store_offers set is_active = false, updated_at = now() where id = p_offer_id returning to_jsonb(retail_store_offers.*) into result;
    else
      update public.retail_store_offers
      set name = coalesce(nullif(btrim(p_payload->>'name'), ''), name),
          description = coalesce(p_payload->>'description', description),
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
    end if;
  else
    raise exception 'Unknown HAMZA STORE offer action';
  end if;
  if result is null then raise exception 'Offer not found'; end if;
  return result;
end;
$$;

create or replace function public.admin_update_hamza_store_settings(p_payload jsonb)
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
  if caller_role <> 'admin' or caller_active is not true then
    raise exception 'Admin access required';
  end if;
  insert into public.retail_store_settings(id, store_name, banner_title, banner_text, banner_image_url, logo_url, updated_at)
  values (true, coalesce(nullif(btrim(p_payload->>'logoText'), ''), 'HAMZA STORE'), coalesce(nullif(btrim(p_payload->>'bannerTitle'), ''), 'عروض فوط ميكروفايبر بجودة تستاهلها'), coalesce(nullif(btrim(p_payload->>'bannerText'), ''), ''), coalesce(p_payload->>'bannerImageUrl', ''), coalesce(p_payload->>'logoUrl', ''), now())
  on conflict (id) do update set
    store_name = excluded.store_name,
    banner_title = excluded.banner_title,
    banner_text = excluded.banner_text,
    banner_image_url = excluded.banner_image_url,
    logo_url = excluded.logo_url,
    updated_at = now()
  returning to_jsonb(retail_store_settings.*) - 'id' into result;
  return result;
end;
$$;

revoke all on function public.get_hamza_store_admin() from public;
grant execute on function public.get_hamza_store_admin() to authenticated;
revoke all on function public.admin_manage_hamza_offer(text, uuid, jsonb) from public;
grant execute on function public.admin_manage_hamza_offer(text, uuid, jsonb) to authenticated;
revoke all on function public.admin_update_hamza_store_settings(jsonb) from public;
grant execute on function public.admin_update_hamza_store_settings(jsonb) to authenticated;
