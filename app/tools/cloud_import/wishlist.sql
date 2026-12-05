-- 愿望单：自编号、用户名（accounts.user_id 登录名）、活动名、加入时间戳。
-- 客户端用登录令牌调用 wishlist_add / wishlist_remove / wishlist_list；
-- 服务端按 sessions 解析用户，不给 anon 直接读写表的权限。
-- plpgsql 局部变量一律 v_ 前缀。
create table if not exists "161_shop_wishlist" (
  id bigserial primary key,
  user_id text not null references "011_core_accounts"(user_id) on delete cascade,
  activity_name text not null,
  unique (user_id, activity_name)
);
-- 加入时间：排序卡「添加时间由近及远 / 由远及近」以此列为准。
alter table "161_shop_wishlist" add column if not exists created_at timestamptz not null default now();
alter table "161_shop_wishlist" enable row level security;

-- 加入愿望单（重复加入幂等）。
create or replace function public.wishlist_add(p_token text, p_activity_name text)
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
  select exists(select 1 from "111_shop_activities" where name = p_activity_name) into v_exists;
  if not v_exists then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  insert into "161_shop_wishlist" (user_id, activity_name) values (v_user, p_activity_name)
    on conflict (user_id, activity_name) do nothing;
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.wishlist_add(text, text) to anon, authenticated;

-- 移出愿望单（幂等）。
create or replace function public.wishlist_remove(p_token text, p_activity_name text)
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
  delete from "161_shop_wishlist" where user_id = v_user and activity_name = p_activity_name;
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.wishlist_remove(text, text) to anon, authenticated;

-- 拉取当前账号愿望单。活动元信息随行返回，客户端无需等商品列表加载即可渲染卡片；
-- 排序所需的「添加时间」直接用自增 id（越大越新）。
create or replace function public.wishlist_list(p_token text)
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
      'id', w.id,
      'created_at', w.created_at,
      'activity_name', w.activity_name,
      'activity_id', a.id,
      'name', a.name,
      'english_name', coalesce(a.english_name, ''),
      'release_date', coalesce(a.release_date, ''),
      'tags', coalesce(a.tags, '[]'::jsonb),
      'sort_order', coalesce(a.sort_order, 0),
      'price', coalesce((
        select i.price from "112_shop_price" i
         where i.activity_id = a.id and i.kind = 'version'
         order by i.sort_order asc, i.id asc limit 1
      ), '0'),
      'discount', coalesce((
        select i.discount from "112_shop_price" i
         where i.activity_id = a.id and i.kind = 'version'
         order by i.sort_order asc, i.id asc limit 1
      ), '')
    ) order by w.created_at desc, w.id desc), '[]'::jsonb)
    into v_items
    from "161_shop_wishlist" w
    left join "111_shop_activities" a on a.name = w.activity_name
   where w.user_id = v_user;
  return jsonb_build_object('ok', true, 'items', v_items);
end $$;
grant execute on function public.wishlist_list(text) to anon, authenticated;
