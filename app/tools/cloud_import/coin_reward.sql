-- 猪币奖励系统：签到记录 + 猪币奖励日志 + 特殊活动，全部令牌 RPC 鉴权。
-- 猪币即 "511_others_balance".coin；普通/青铜/白银/黄金每日签到分别 5/10/12/15 猪币，
-- 签到自动写入日志与签到表，其它任务（评论/首发/评测/特殊活动）由运营手工插入日志发放。
-- 在 Supabase SQL Editor 执行；多行压成单行，plpgsql 局部变量一律 v_ 前缀。

-- 1. 签到记录：每账号每天一条。
create table if not exists "332_commu_checkin" (
  id bigserial primary key,
  username text not null references "011_core_accounts"(user_id) on delete cascade,
  signin_date date not null,
  amount int not null,
  created_at timestamptz not null default now(),
  unique (username, signin_date)
);
alter table "332_commu_checkin" enable row level security;

-- 2. 猪币奖励日志：签到由 coin_signin 自动插入，其它任务手工插入。
-- reference 唯一，保证重复点击/重复发放幂等。
create table if not exists "331_commu_zhubi" (
  id bigserial primary key,
  username text not null references "011_core_accounts"(user_id) on delete cascade,
  task_type text not null,
  amount int not null,
  reference text unique,
  note text,
  created_at timestamptz not null default now()
);
alter table "331_commu_zhubi" enable row level security;

-- 3. 特殊活动：由运营手工维护，display=1 展示。
create table if not exists "333_commu_special" (
  id bigserial primary key,
  title text not null,
  description text not null default '',
  status text not null default 'ongoing',
  start_date date,
  end_date date,
  sort_order int not null default 0,
  display int not null default 1,
  created_at timestamptz not null default now()
);
alter table "333_commu_special" enable row level security;

-- 4. 签到：服务端按会员等级定价，写签到表 + 奖励日志 + 加猪币，按日期幂等。
-- 同时把 "351_commu_vip".checkin_days 加 1；checkin_month 为上海时区月份，
-- 跨月时先归零再计 1，不依赖人工计数。
alter table public."351_commu_vip" add column if not exists checkin_month text not null default '';
update public."351_commu_vip" set checkin_month = to_char(now() at time zone 'Asia/Shanghai','YYYY-MM')
  where checkin_month = '';
create or replace function public.coin_signin(p_token text)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  v_user text; v_today date; v_month text; v_cmonth text;
  v_level text; v_amount int;
  v_existing bigint; v_ref text; v_balance bigint;
begin
  select s.user_id into v_user from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  v_today := (now() at time zone 'Asia/Shanghai')::date;
  v_month := to_char(v_today, 'YYYY-MM');
  v_ref := 'signin-' || v_user || '-' || v_today::text;
  select id into v_existing from "331_commu_zhubi" where reference = v_ref;
  if v_existing is not null then
    select coalesce(coin, 0) into v_balance from "511_others_balance" where user_id = v_user;
    return jsonb_build_object('ok', true, 'already', true, 'amount', 0,
      'balance', coalesce(v_balance, 0), 'date', v_today);
  end if;
  select member_level into v_level from "351_commu_vip" where user_id = v_user;
  v_amount := case coalesce(v_level, 'normal')
    when 'bronze' then 10 when 'silver' then 12 when 'gold' then 15 else 5 end;
  insert into "332_commu_checkin" (username, signin_date, amount)
  values (v_user, v_today, v_amount)
  on conflict (username, signin_date) do nothing;
  insert into "331_commu_zhubi" (username, task_type, amount, reference, note)
  values (v_user, 'signin', v_amount, v_ref, '每日签到');
  insert into "511_others_balance" (user_id, coin) values (v_user, v_amount)
  on conflict (user_id) do update
     set coin = "511_others_balance".coin + excluded.coin, updated_at = now()
  returning coin into v_balance;
  insert into "351_commu_vip"(user_id) values (v_user) on conflict do nothing;
  select checkin_month into v_cmonth from "351_commu_vip" where user_id = v_user;
  update "351_commu_vip"
     set checkin_days = case when coalesce(v_cmonth,'') = v_month
                             then coalesce(checkin_days,0)+1 else 1 end,
         checkin_month = v_month, updated_at = now()
   where user_id = v_user;
  -- 只升不降：统计达标可升级，已购买/发放的更高等级不会被签到重算降级。
  perform recompute_member(v_user);
  return jsonb_build_object('ok', true, 'amount', v_amount,
    'balance', v_balance, 'date', v_today);
end $$;
grant execute on function public.coin_signin(text) to anon, authenticated;

-- 5. 我的猪币数据：余额 + 最近签到日期 + 最近奖励日志。
create or replace function public.my_coin_rewards(p_token text)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  v_user text; v_balance bigint; v_signins jsonb; v_logs jsonb;
begin
  select s.user_id into v_user from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  select coalesce(coin, 0) into v_balance from "511_others_balance" where user_id = v_user;
  select coalesce(jsonb_agg(jsonb_build_object('date', signin_date, 'amount', amount)
      order by signin_date desc), '[]'::jsonb)
    into v_signins
    from (select signin_date, amount from "332_commu_checkin"
           where username = v_user order by signin_date desc limit 30) t;
  select coalesce(jsonb_agg(jsonb_build_object('type', task_type, 'amount', amount,
      'at', created_at, 'note', note, 'reference', reference)
      order by created_at desc), '[]'::jsonb)
    into v_logs
    from (select task_type, amount, created_at, note, reference from "331_commu_zhubi"
           where username = v_user order by created_at desc limit 20) t2;
  return jsonb_build_object('ok', true,
    'balance', coalesce(v_balance, 0), 'signins', v_signins, 'logs', v_logs);
end $$;
grant execute on function public.my_coin_rewards(text) to anon, authenticated;

-- 6. 特殊活动列表：运营手工维护，客户端只读展示。
create or replace function public.special_events_list()
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare v_events jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', id, 'title', title, 'description', description, 'status', status,
      'start_date', start_date, 'end_date', end_date
    ) order by sort_order asc, id asc), '[]'::jsonb)
    into v_events
    from "333_commu_special" where display = 1;
  return jsonb_build_object('ok', true, 'events', v_events);
end $$;
grant execute on function public.special_events_list() to anon, authenticated;

notify pgrst, 'reload schema';
