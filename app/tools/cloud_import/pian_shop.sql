-- 猪片商店 + 猪片自动获取（购买返利 / 连签奖励）。
-- 全部令牌 RPC 鉴权；在 Supabase SQL Editor 执行，多行压成单行，plpgsql 局部变量一律 v_ 前缀。

-- 1. 332 签到表加「最大连签天数」列（含昨日今日的当前有效连签）。
alter table public."332_commu_checkin" add column if not exists streak_days int;

-- 2. 连签天数计算：以 p_ref 为基准，取 <= p_ref 的最近一次签到；
--    若最近签到早于「昨日」则连签已断（返回 0）；否则从该日向后逐日累加。
--    这样「昨天签了今天暂未签」仍保留（锚点=昨日），今天过去后自动归 0。
create or replace function public.pian_streak_of(p_user text, p_ref date)
returns int language plpgsql stable security definer
set search_path = public, extensions as $$
declare
  v_last date; v_d date; v_n int := 0;
begin
  select max(signin_date) into v_last
    from "332_commu_checkin" where username = p_user and signin_date <= p_ref;
  if v_last is null then return 0; end if;
  if v_last < p_ref - 1 then return 0; end if;
  v_d := v_last;
  loop
    exit when not exists (
      select 1 from "332_commu_checkin"
       where username = p_user and signin_date = v_d
    );
    v_n := v_n + 1;
    v_d := v_d - 1;
  end loop;
  return v_n;
end $$;

-- 3. 猪片入账助手：按 reference 幂等，写 511 + 371 流水。
create or replace function public.pian_credit_zhupian(
  p_user text, p_amount bigint, p_ref text
)
returns bigint language plpgsql security definer
set search_path = public, extensions as $$
declare v_bal bigint; v_existing bigint;
begin
  select id into v_existing from "371_commu_zhupian" where reference = p_ref;
  if v_existing is not null then
    select coalesce(zhupian, 0) into v_bal
      from "511_others_balance" where user_id = p_user;
    return coalesce(v_bal, 0);
  end if;
  insert into "511_others_balance" (user_id) values (p_user)
  on conflict (user_id) do nothing;
  update "511_others_balance"
     set zhupian = coalesce(zhupian, 0) + p_amount, updated_at = now()
   where user_id = p_user
  returning zhupian into v_bal;
  insert into "371_commu_zhupian" (username, kind, amount, reference, balance_after)
  values (p_user, 'gain', p_amount, p_ref, v_bal);
  return coalesce(v_bal, 0);
end $$;

-- 4. 签到触发器：任何签到/补签写入 332 后，重算该用户所有行的连签天数；
--    连签满 30 天后每次签到附赠 1000 猪片（按签到日期幂等）。
create or replace function public.pian_recompute_streak()
returns trigger language plpgsql security definer
set search_path = public, extensions as $$
declare v_user text := new.username; v_streak int; r record;
begin
  for r in select id, signin_date from "332_commu_checkin" where username = v_user loop
    update "332_commu_checkin"
       set streak_days = public.pian_streak_of(v_user, r.signin_date)
     where id = r.id;
  end loop;
  v_streak := public.pian_streak_of(v_user, new.signin_date);
  if v_streak >= 30 then
    perform public.pian_credit_zhupian(
      v_user, 1000, 'streak-' || v_user || '-' || new.signin_date::text
    );
  end if;
  return new;
end $$;
drop trigger if exists trg_pian_streak on public."332_commu_checkin";
create trigger trg_pian_streak after insert on public."332_commu_checkin"
for each row execute function public.pian_recompute_streak();

-- 5. 当前连签天数（按业务日实时计算，含昨日今日宽限）。
create or replace function public.my_streak(p_token text)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare v_user text; v_today date; v_streak int;
begin
  select s.user_id into v_user from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  v_today := (now() at time zone 'Asia/Shanghai')::date;
  v_streak := public.pian_streak_of(v_user, v_today);
  return jsonb_build_object('ok', true, 'streak', v_streak);
end $$;
grant execute on function public.my_streak(text) to anon, authenticated;

-- 6. 猪片商品表：category 区分 coin/stone/makeup_card/game。
create table if not exists public."372_commu_shop" (
  id bigserial primary key,
  category text not null,
  name text not null,
  amount int not null default 1,
  cost_pian bigint not null,
  activity_id text,
  version_name text,
  valid_until date,
  sort_order int not null default 0,
  enabled boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public."372_commu_shop" enable row level security;
drop policy if exists "372 public read" on public."372_commu_shop";
create policy "372 public read" on public."372_commu_shop"
  for select using (enabled);

-- 7. 371 流水表扩展兑换明细列：373 的功能并入 371（原 373_commu_pianlog 已删除）。
--    amount 列沿用为「消耗的猪片数」，新增列记录兑换商品与发放数量。
alter table public."371_commu_zhupian" add column if not exists item_id bigint;
alter table public."371_commu_zhupian" add column if not exists item_name text;
alter table public."371_commu_zhupian" add column if not exists category text;
alter table public."371_commu_zhupian" add column if not exists reward_amount int;

-- 8. 商品列表：anon 可读启用中的商品。
create or replace function public.pian_shop_list()
returns jsonb language sql stable security definer
set search_path = public, extensions as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', id, 'category', category, 'name', name, 'amount', amount,
    'cost_pian', cost_pian, 'activity_id', activity_id,
    'version_name', version_name, 'valid_until', valid_until,
    'sort_order', sort_order
  ) order by sort_order, id), '[]'::jsonb)
  from "372_commu_shop" where enabled;
$$;
grant execute on function public.pian_shop_list() to anon, authenticated;

-- 9. 兑换：扣猪片 → 记 371（含兑换明细）→ 按类别发放奖励（游戏写 251 库存）。
create or replace function public.pian_shop_redeem(
  p_token text, p_item_id bigint, p_reference text
)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  v_user text; v_ref text; v_existing bigint; v_item record;
  v_bal bigint; v_after bigint;
begin
  select s.user_id into v_user from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  v_ref := coalesce(
    nullif(btrim(coalesce(p_reference, '')), ''),
    'pian-' || v_user || '-' || p_item_id::text || '-' ||
      floor(extract(epoch from clock_timestamp()) * 1000000)::text
  );
  select id into v_existing from "371_commu_zhupian" where reference = v_ref;
  if v_existing is not null then
    return jsonb_build_object('ok', true, 'already', true, 'reference', v_ref);
  end if;

  select * into v_item from "372_commu_shop"
   where id = p_item_id and enabled;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'item_not_found');
  end if;
  if v_item.valid_until is not null and v_item.valid_until < (now() at time zone 'Asia/Shanghai')::date then
    return jsonb_build_object('ok', false, 'error', 'expired');
  end if;

  insert into "511_others_balance" (user_id) values (v_user)
  on conflict (user_id) do nothing;
  select zhupian into v_bal from "511_others_balance"
   where user_id = v_user for update;
  if coalesce(v_bal, 0) < v_item.cost_pian then
    return jsonb_build_object(
      'ok', false, 'error', 'insufficient',
      'balance', coalesce(v_bal, 0), 'cost', v_item.cost_pian
    );
  end if;

  update "511_others_balance"
     set zhupian = zhupian - v_item.cost_pian, updated_at = now()
   where user_id = v_user
  returning zhupian into v_after;
  insert into "371_commu_zhupian"
    (username, kind, amount, reference, balance_after,
     item_id, item_name, category, reward_amount)
  values
    (v_user, 'cost', v_item.cost_pian, v_ref, v_after,
     v_item.id, v_item.name, v_item.category, v_item.amount);

  if v_item.category = 'coin' then
    update "511_others_balance" set coin = coalesce(coin, 0) + v_item.amount, updated_at = now()
     where user_id = v_user;
  elsif v_item.category = 'stone' then
    update "511_others_balance" set stone = coalesce(stone, 0) + v_item.amount, updated_at = now()
     where user_id = v_user;
  elsif v_item.category = 'makeup_card' then
    update "511_others_balance" set makeup_card = coalesce(makeup_card, 0) + v_item.amount, updated_at = now()
     where user_id = v_user;
  elsif v_item.category = 'game' then
    insert into "251_library_entries" (user_id, activity_id, version_name)
    values (v_user, v_item.activity_id, v_item.version_name)
    on conflict (user_id, activity_id, version_name) do nothing;
  end if;

  return jsonb_build_object(
    'ok', true, 'reference', v_ref, 'name', v_item.name,
    'cost', v_item.cost_pian, 'balance', v_after
  );
end $$;
grant execute on function public.pian_shop_redeem(text, bigint, text) to anon, authenticated;

-- 10. 上架商品：前 6 项永久有效；两款游戏截止 2027-03-01。
insert into public."372_commu_shop"
  (category, name, amount, cost_pian, activity_id, version_name, valid_until, sort_order)
values
  ('coin', '1猪币', 1, 1000, null, null, null, 1),
  ('coin', '10猪币', 10, 8000, null, null, null, 2),
  ('stone', '1猪石', 1, 2000, null, null, null, 3),
  ('stone', '10猪石', 10, 16000, null, null, null, 4),
  ('makeup_card', '1补签卡', 1, 9000, null, null, null, 5),
  ('makeup_card', '5补签卡', 5, 36000, null, null, null, 6),
  ('game', '白日梦标准版', 1, 500000, 'JFES200', '标准版', date '2027-03-01', 7),
  ('game', '布鲁克森庄园标准版', 1, 400000, 'JFES120', '标准版', date '2027-03-01', 8)
on conflict do nothing;

-- 11. 购买游戏返利：结算写猪石日志（reason='checkout' 且为扣减）时，
--     自动按实付猪石 × 100 返利猪片，按结算 reference 幂等。
create or replace function public.pian_checkout_rebate()
returns trigger language plpgsql security definer
set search_path = public, extensions as $$
begin
  if new.reason = 'checkout' and new.amount < 0 then
    perform public.pian_credit_zhupian(
      new.user_id, (-new.amount) * 100, 'rebate-' || new.reference
    );
  end if;
  return new;
end $$;
drop trigger if exists trg_pian_checkout_rebate on public."361_commu_zhushi";
create trigger trg_pian_checkout_rebate after insert on public."361_commu_zhushi"
for each row execute function public.pian_checkout_rebate();

-- 12. 迁移原 373 兑换明细到 371（按 reference 对齐，371 已有对应流水行），随后删表。
update public."371_commu_zhupian" z
   set item_id = l.item_id,
       item_name = l.name,
       category = l.category,
       reward_amount = l.amount
  from public."373_commu_pianlog" l
 where z.reference = l.reference
   and z.item_id is null;

drop table if exists public."373_commu_pianlog";

notify pgrst, 'reload schema';
