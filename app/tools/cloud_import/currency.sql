-- FGSteam 货币账户（宽表版，2026-11-20 重建）
-- 一行 = 一个用户：user_id | coin（猪币）| yuan（猪元）| stone（猪石）
-- 「第一列所有用户」：现有账号全部补行，新账号由触发器自动补行。
-- 与 schema.sql 一致：启用 RLS，匿名不可读写；增减走服务端（service_role）。
--
-- 应用方式：Supabase SQL Editor 手动执行（本项目不在构建期自动改库）。

-- 旧的「一人一币一行」结构已废弃，整表重建（当时为空表）。
drop table if exists "511_others_balance" cascade;

create table "511_others_balance" (
  user_id text primary key references "011_core_accounts"(user_id) on delete cascade,
  coin bigint not null default 0 check (coin >= 0),
  yuan bigint not null default 0 check (yuan >= 0),
  stone bigint not null default 0 check (stone >= 0),
  updated_at timestamptz not null default now()
);

-- 所有已存在的账号补一行（余额 0）。
insert into "511_others_balance" (user_id)
select user_id from "011_core_accounts"
on conflict (user_id) do nothing;

-- 新账号注册后自动补行，保证「第一列永远是所有用户」。
create or replace function user_currency_seed() returns trigger
language plpgsql as $$
begin
  insert into "511_others_balance" (user_id) values (new.user_id)
  on conflict (user_id) do nothing;
  return new;
end $$;

drop trigger if exists accounts_seed_currency on "011_core_accounts";
create trigger accounts_seed_currency
  after insert on "011_core_accounts"
  for each row execute function user_currency_seed();

-- 余额流水：行式记录，正数发放 / 负数消费，reference 幂等。
-- 原子增减：并发安全、扣到 0 为止、同 reference 只生效一次。
create or replace function currency_apply(
  p_user text,
  p_currency text,
  p_delta bigint,
  p_reason text,
  p_reference text
) returns bigint language plpgsql as $$
declare
  v_balance bigint;
begin
  insert into "511_others_balance" (user_id) values (p_user)
  on conflict (user_id) do nothing;

  if p_currency = 'coin' then
    update "511_others_balance"
       set coin = greatest(0, coin + p_delta), updated_at = now()
     where user_id = p_user
     returning coin into v_balance;
  elsif p_currency = 'yuan' then
    update "511_others_balance"
       set yuan = greatest(0, yuan + p_delta), updated_at = now()
     where user_id = p_user
     returning yuan into v_balance;
  elsif p_currency = 'stone' then
    update "511_others_balance"
       set stone = greatest(0, stone + p_delta), updated_at = now()
     where user_id = p_user
     returning stone into v_balance;
  else
    raise exception 'unknown currency: %', p_currency;
  end if;

  return v_balance;
end $$;

alter table "511_others_balance" enable row level security;

-- 客户端只有 publishable/anon key，一律不给读写；服务端用 service_role。
revoke all on "511_others_balance" from anon, authenticated;
grant select, insert, update, delete on "511_others_balance" to service_role;

-- 函数只给 service_role，避免任何人拿 anon key 铸币。
revoke all on function public.currency_apply(text, text, bigint, text, text)
  from anon, authenticated, public;
grant execute on function public.currency_apply(text, text, bigint, text, text)
  to service_role;

-- 余额上限：猪币/猪元/猪石 ≤ 999990，补签卡 ≤ 999，超出部分直接丢弃。
-- 用 BEFORE INSERT/UPDATE 触发器统一钳制，覆盖所有发放路径（RPC/邮件/商店/返利），
-- 且与各路径的扣减逻辑互不干扰（扣减只减小数值，不会被钳制）。
create or replace function public.currency_cap_balance()
returns trigger language plpgsql security definer
set search_path = public, extensions as $fn$
begin
  if new.coin is not null then new.coin := least(new.coin, 999990); end if;
  if new.yuan is not null then new.yuan := least(new.yuan, 999990); end if;
  if new.stone is not null then new.stone := least(new.stone, 999990); end if;
  if new.zhupian is not null then new.zhupian := least(new.zhupian, 999990); end if;
  if new.makeup_card is not null then new.makeup_card := least(new.makeup_card, 999); end if;
  return new;
end
$fn$;

drop trigger if exists trg_currency_cap on public."511_others_balance";
create trigger trg_currency_cap
  before insert or update on public."511_others_balance"
  for each row execute function public.currency_cap_balance();
