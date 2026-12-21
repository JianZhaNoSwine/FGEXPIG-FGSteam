-- 购物车结算：猪石余额、猪石记录、优惠码与令牌结算 RPC。
-- 应用方式：Supabase SQL Editor 手动执行（本项目不在构建期自动改库）；
-- 多行 SQL 在控制台里压成单行再执行。
-- 价格口径：shop_items.price 是「元」（如 2.48），1 元 = 100 猪石，
-- 单行按四舍五入取整；商品折扣与优惠码折扣都按百分比连乘。

-- 1. 货币宽表加猪石列。
alter table "511_others_balance" add column if not exists stone bigint not null default 0 check (stone >= 0);
update "511_others_balance" set stone = 0 where stone is null;

-- 2. 猪石变动记录：一笔结算一条，reference 保证重复点击不会重复扣款。
create table if not exists "361_commu_zhushi" (
  id bigserial primary key,
  user_id text not null references "011_core_accounts"(user_id) on delete cascade,
  amount bigint not null,
  balance_after bigint not null,
  reason text not null,
  reference text not null,
  created_at timestamptz not null default now(),
  unique (user_id, reference)
);
create index if not exists stone_ledger_lookup_idx
  on "361_commu_zhushi" (user_id, created_at desc);
alter table "361_commu_zhushi" enable row level security;
revoke all on "361_commu_zhushi" from anon, authenticated;
grant select, insert, update, delete on "361_commu_zhushi" to service_role;
grant usage, select on sequence stone_ledger_id_seq to service_role;

-- 3. 优惠码：截止日期留空代表永久；anon 不能直接读表，只能经 RPC 校验。
create table if not exists "172_shop_codes" (
  code text primary key,
  discount_percent integer not null check (discount_percent between 1 and 99),
  valid_from timestamptz not null default now(),
  valid_until timestamptz,
  max_uses integer,
  used_count integer not null default 0,
  note text not null default '',
  created_at timestamptz not null default now(),
  constraint coupon_codes_uses_check check (
    max_uses is null or (max_uses >= 0 and used_count <= max_uses)
  )
);
alter table "172_shop_codes" enable row level security;
revoke all on "172_shop_codes" from anon, authenticated;
grant select, insert, update, delete on "172_shop_codes" to service_role;

-- 4. my_currency 增加 stone 字段（客户端按 Currency.code 取值）。
create or replace function public.my_currency(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_name text;
  v_coin bigint;
  v_yuan bigint;
  v_stone bigint;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false);
  end if;
  select a.nickname,
         coalesce(c.coin, 0),
         coalesce(c.yuan, 0),
         coalesce(c.stone, 0)
    into v_name, v_coin, v_yuan, v_stone
    from "011_core_accounts" a
    left join "511_others_balance" c on c.user_id = a.user_id
   where a.user_id = v_user;
  return jsonb_build_object(
    'ok', true,
    'user_id', v_user,
    'nickname', v_name,
    'coin', v_coin,
    'yuan', v_yuan,
    'stone', v_stone
  );
end $$;
grant execute on function public.my_currency(text) to anon, authenticated;

-- 4.1 富豪资产榜（猪元）：只读 RPC，anon 可读，按猪元降序返回公开资料。
create or replace function public.yuan_leaderboard()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_result jsonb;
begin
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'user_id', a.user_id,
      'nickname', a.nickname,
      'avatar_url', coalesce(a.avatar_url, ''),
      'yuan', coalesce(c.yuan, 0)
    ) order by coalesce(c.yuan, 0) desc, a.nickname asc
  ), '[]'::jsonb)
  into v_result
  from "011_core_accounts" a
  left join "511_others_balance" c on c.user_id = a.user_id
  where a.status in ('active', 'disabled') and coalesce(c.yuan, 0) > 0;
  return v_result;
end $$;
grant execute on function public.yuan_leaderboard() to anon, authenticated;

-- 4.2 富豪资产榜：按库存实际价值、称号身价、猪币、猪石四项积分降序。
-- fgexpig007 是开发者账号，不参与本榜。
-- 只返回公开资料与真实数量；积分 = round(库存猪元*100) + 称号等级总和*100 + coin*0.5 + stone，
-- 猪片（zhupian）只随行返回供显示、不计积分；积分仅用于内部排序。
-- 1 猪币 = 0.5 分（用户设定 2026-12-15），score 为 numeric，可为 .5。
create or replace function public.wealth_leaderboard()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_result jsonb;
begin
  with base as (
    select a.user_id,
           a.nickname,
           coalesce(a.avatar_url, '') as avatar_url,
           coalesce(l.stock_yuan, 0) as stock_yuan,
           coalesce(t.title_level, 0) as title_level,
           coalesce(b.coin, 0) as coin,
           coalesce(b.zhupian, 0) as zhupian,
           coalesce(b.stone, 0) as stone
      from "011_core_accounts" a
      left join lateral (
        select coalesce(sum(case when p.price ~ '^[0-9]+(\.[0-9]+)?$'
                                  then p.price::numeric else 0 end), 0) as stock_yuan
          from "251_library_entries" e
          join "112_shop_price" p
            on p.activity_id = e.activity_id and p.name = e.version_name
         where e.user_id = a.user_id
      ) l on true
      left join lateral (
        select coalesce(sum(t.level), 0) as title_level
          from "012_core_titles" t
         where t.user_id = a.user_id
      ) t on true
      left join "511_others_balance" b on b.user_id = a.user_id
     where a.status in ('active', 'disabled')
       and a.user_id <> 'fgexpig007'
  ), scored as (
    select base.*,
           (round(base.stock_yuan * 100)::bigint
            + base.title_level * 100
            + base.coin * 0.5
            + base.zhupian::numeric / 2000
            + base.stone) as score
      from base
  )
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'user_id', s.user_id,
      'nickname', s.nickname,
      'avatar_url', s.avatar_url,
      'stock_yuan', s.stock_yuan,
      'title_level', s.title_level,
      'coin', s.coin,
      'zhupian', s.zhupian,
      'stone', s.stone,
      'score', s.score
    ) order by s.score desc, s.nickname asc
  ), '[]'::jsonb)
    into v_result
    from scored s
   where s.score > 0;
  return v_result;
end $$;
grant execute on function public.wealth_leaderboard() to anon, authenticated;

-- 5. 结算前校验优惠码，只返回折扣百分比，不暴露整张表。
create or replace function public.coupon_lookup(p_token text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_code text;
  v_percent integer;
  v_max_uses integer;
  v_used integer;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  if p_code is null or btrim(p_code) = '' then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  select code, discount_percent, max_uses, used_count
    into v_code, v_percent, v_max_uses, v_used
    from "172_shop_codes"
   where upper(code) = upper(btrim(p_code))
     and valid_from <= now()
     and (valid_until is null or valid_until >= now());
  if not found then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  if v_max_uses is not null and v_used >= v_max_uses then
    return jsonb_build_object('ok', false, 'error', 'used_up');
  end if;
  return jsonb_build_object('ok', true, 'code', v_code, 'discount_percent', v_percent);
end $$;
grant execute on function public.coupon_lookup(text, text) to anon, authenticated;

-- 6. 结算：算价 → 校验优惠码 → 校验余额 → 扣猪石 → 写记录 → 入库 → 清购物车。
create or replace function public.cart_checkout(
  p_token text,
  p_coupon text default null,
  p_reference text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_ref text;
  v_price text;
  v_raw numeric;
  v_item_discount numeric;
  v_subtotal bigint := 0;
  v_total bigint;
  v_coupon_discount integer := 0;
  v_code text;
  v_max_uses integer;
  v_used integer;
  v_stone bigint;
  v_existing bigint;
  v_item record;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;

  v_ref := coalesce(
    nullif(btrim(coalesce(p_reference, '')), ''),
    'checkout-' || v_user || '-' || floor(extract(epoch from clock_timestamp()) * 1000000)::text
  );
  select id into v_existing
    from "361_commu_zhushi"
   where user_id = v_user and reference = v_ref;
  if v_existing is not null then
    return jsonb_build_object('ok', true, 'already', true, 'reference', v_ref);
  end if;

  for v_item in
    select i.price, i.discount
      from "171_shop_cart" c
      join "112_shop_price" i on i.id = c.shop_item_id
     where c.user_id = v_user
  loop
    v_raw := nullif(
      regexp_replace(coalesce(v_item.price, ''), '[^0-9.]', '', 'g'),
      ''
    )::numeric;
    if v_raw is null then
      continue;
    end if;
    v_item_discount := nullif(
      regexp_replace(coalesce(v_item.discount, ''), '[^0-9]', '', 'g'),
      ''
    )::numeric;
    if v_item_discount is null then
      v_item_discount := 0;
    end if;
    v_item_discount := least(greatest(v_item_discount, 0), 99);
    v_subtotal := v_subtotal + round(
      v_raw * 100 * (100 - v_item_discount) / 100
    )::bigint;
  end loop;

  if v_subtotal <= 0 then
    return jsonb_build_object('ok', false, 'error', 'empty');
  end if;

  if p_coupon is not null and btrim(p_coupon) <> '' then
    select code, discount_percent, max_uses, used_count
      into v_code, v_coupon_discount, v_max_uses, v_used
      from "172_shop_codes"
     where upper(code) = upper(btrim(p_coupon))
       and valid_from <= now()
       and (valid_until is null or valid_until >= now())
       for update;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'coupon_invalid');
    end if;
    if v_max_uses is not null and v_used >= v_max_uses then
      return jsonb_build_object('ok', false, 'error', 'coupon_used_up');
    end if;
  end if;

  v_total := round(v_subtotal * (100 - v_coupon_discount)::numeric / 100)::bigint;

  insert into "511_others_balance" (user_id) values (v_user)
  on conflict (user_id) do nothing;
  select stone into v_stone
    from "511_others_balance"
   where user_id = v_user
   for update;
  if v_stone is null then
    v_stone := 0;
  end if;
  if v_stone < v_total then
    return jsonb_build_object(
      'ok', false,
      'error', 'insufficient',
      'balance', v_stone,
      'total', v_total
    );
  end if;

  update "511_others_balance"
     set stone = stone - v_total, updated_at = now()
   where user_id = v_user;
  insert into "361_commu_zhushi" (
    user_id, amount, balance_after, reason, reference
  ) values (
    v_user, -v_total, v_stone - v_total, 'checkout', v_ref
  );

  if v_coupon_discount > 0 then
    update "172_shop_codes" set used_count = used_count + 1 where code = v_code;
  end if;

  for v_item in
    select i.activity_id, i.name
      from "171_shop_cart" c
      join "112_shop_price" i on i.id = c.shop_item_id
     where c.user_id = v_user
  loop
    insert into "251_library_entries" (user_id, activity_id, version_name)
    values (v_user, v_item.activity_id, v_item.name)
    on conflict (user_id, activity_id, version_name) do nothing;
  end loop;

  delete from "171_shop_cart" where user_id = v_user;

  return jsonb_build_object(
    'ok', true,
    'reference', v_ref,
    'subtotal', v_subtotal,
    'coupon_discount', v_coupon_discount,
    'total', v_total,
    'balance', v_stone - v_total
  );
end $$;
grant execute on function public.cart_checkout(text, text, text) to anon, authenticated;

notify pgrst, 'reload schema';
