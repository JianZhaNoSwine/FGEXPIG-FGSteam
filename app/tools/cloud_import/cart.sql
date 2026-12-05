-- 购物车：谁把哪个商品（shop_items 版本/DLC）加入购物车。
-- 客户端用登录令牌调用 cart_add / cart_remove / cart_list，服务端按会话解析 user_id，
-- 不给 anon 直接读写表的权限（RLS 开启且不建公开策略）。
create table if not exists "171_shop_cart" (
  id bigserial primary key,
  user_id text not null references "011_core_accounts"(user_id) on delete cascade,
  shop_item_id bigint not null references "112_shop_price"(id) on delete cascade,
  added_at timestamptz not null default now(),
  unique (user_id, shop_item_id)
);
create index if not exists idx_cart_items_user on "171_shop_cart" (user_id, added_at desc);
alter table "171_shop_cart" enable row level security;

-- 加入购物车（重复加入幂等）。plpgsql 局部变量一律 v_ 前缀。
create or replace function public.cart_add(p_token text, p_shop_item_id bigint)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_exists boolean;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  select exists(select 1 from "112_shop_price" where id = p_shop_item_id) into v_exists;
  if not v_exists then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  insert into "171_shop_cart" (user_id, shop_item_id) values (v_user, p_shop_item_id)
    on conflict (user_id, shop_item_id) do nothing;
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.cart_add(text, bigint) to anon, authenticated;

-- 从购物车移除（幂等）。
create or replace function public.cart_remove(p_token text, p_shop_item_id bigint)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  delete from "171_shop_cart" where user_id = v_user and shop_item_id = p_shop_item_id;
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.cart_remove(text, bigint) to anon, authenticated;

-- 拉取当前账号购物车：返回 items 数组（shop_item_id + 商品字段），供后续购物车页读取。
create or replace function public.cart_list(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_items jsonb;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
      'shop_item_id', c.shop_item_id,
      'activity_id', i.activity_id,
      'kind', i.kind,
      'name', i.name,
      'price', i.price,
      'discount', i.discount,
      'sort_order', i.sort_order,
      'added_at', c.added_at
    ) order by c.added_at desc, c.id desc), '[]'::jsonb)
    into v_items
    from "171_shop_cart" c
    join "112_shop_price" i on i.id = c.shop_item_id
   where c.user_id = v_user;
  return jsonb_build_object('ok', true, 'items', v_items);
end $$;
grant execute on function public.cart_list(text) to anon, authenticated;
