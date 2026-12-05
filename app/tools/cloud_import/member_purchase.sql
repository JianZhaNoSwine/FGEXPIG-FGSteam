-- 会员信息读取与购买：令牌校验 + 服务端定价 + 扣猪石 + 发放会员时长。
-- 在 Supabase SQL Editor 手动执行；多行 SQL 在控制台里压成单行再执行。
-- 价格（猪石）：青铜 990/2490/8990，白银 1990/4990/17990，黄金 2990/6990/24990，
-- 分别对应 30 / 90 / 365 天；客户端只传档位与天数，价格一律由服务端计算。

-- 1. 读取当前账号会员等级、到期时间与会员升级统计（签到天数 / 当月局数）。
-- checkin_days 跨上海时区月份自动视为 0，直到本月首次签到写 checkin_month。
create or replace function public.my_member(p_token text)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  v_user text;
  v_level text;
  v_expires timestamptz;
  v_checkin int;
  v_play int;
  v_cmonth text;
  v_month text;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  v_month := to_char(now() at time zone 'Asia/Shanghai', 'YYYY-MM');
  select member_level, member_expires_at, checkin_days, play_count, checkin_month
    into v_level, v_expires, v_checkin, v_play, v_cmonth
    from "351_commu_vip" where user_id = v_user;
  if not found then
    return jsonb_build_object('ok', true, 'member_level', 'normal',
      'member_expires_at', null, 'checkin_days', 0, 'play_count', 0);
  end if;
  return jsonb_build_object(
    'ok', true,
    'member_level', coalesce(v_level, 'normal'),
    'member_expires_at', v_expires,
    'checkin_days', case when coalesce(v_cmonth, '') = v_month
                         then coalesce(v_checkin, 0) else 0 end,
    'play_count', coalesce(v_play, 0)
  );
end $$;
grant execute on function public.my_member(text) to anon, authenticated;

-- 2. 购买会员：单事务扣款、写流水、续期会员，reference 保证重复点击不重复扣款。
create or replace function public.member_purchase(
  p_token text,
  p_level text,
  p_days int,
  p_reference text default null
)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  v_user text;
  v_ref text;
  v_existing bigint;
  v_price bigint;
  v_stone bigint;
  v_expires timestamptz;
  v_level text;
  v_cur_rank int;
  v_target_rank int;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;

  if p_level not in ('bronze', 'silver', 'gold') or p_days not in (30, 90, 365) then
    return jsonb_build_object('ok', false, 'error', 'invalid_plan');
  end if;

  v_price := case
    when p_level = 'bronze' and p_days = 30  then 990
    when p_level = 'bronze' and p_days = 90  then 2490
    when p_level = 'bronze' and p_days = 365 then 8990
    when p_level = 'silver' and p_days = 30  then 1990
    when p_level = 'silver' and p_days = 90  then 4990
    when p_level = 'silver' and p_days = 365 then 17990
    when p_level = 'gold'   and p_days = 30  then 2990
    when p_level = 'gold'   and p_days = 90  then 6990
    when p_level = 'gold'   and p_days = 365 then 24990
  end;
  if v_price is null then
    return jsonb_build_object('ok', false, 'error', 'invalid_plan');
  end if;

  -- 档位次序：normal=0 / bronze=1 / silver=2 / gold=3。
  -- 已过期（到期时间不晚于现在）视为 normal，允许重新从低级买起。
  select member_level, member_expires_at into v_level, v_expires
    from "351_commu_vip" where user_id = v_user;
  v_cur_rank := case
    when v_expires is not null and v_expires > now() then
      case coalesce(v_level, 'normal')
        when 'bronze' then 1 when 'silver' then 2 when 'gold' then 3 else 0 end
    else 0 end;
  v_target_rank := case p_level
    when 'bronze' then 1 when 'silver' then 2 when 'gold' then 3 else 0 end;
  -- 高级会员禁止购买低级套餐（在扣款前拒绝）。
  if v_target_rank < v_cur_rank then
    return jsonb_build_object('ok', false, 'error', 'downgrade_not_allowed',
      'current_level', coalesce(v_level, 'normal'), 'requested_level', p_level);
  end if;

  v_ref := coalesce(
    nullif(btrim(coalesce(p_reference, '')), ''),
    'member-' || v_user || '-' || floor(extract(epoch from clock_timestamp()) * 1000000)::text
  );
  select id into v_existing
    from "361_commu_zhushi" where user_id = v_user and reference = v_ref;
  if v_existing is not null then
    return jsonb_build_object('ok', true, 'already', true, 'reference', v_ref);
  end if;

  insert into "511_others_balance" (user_id) values (v_user)
  on conflict (user_id) do nothing;
  select stone into v_stone from "511_others_balance" where user_id = v_user for update;
  if coalesce(v_stone, 0) < v_price then
    return jsonb_build_object(
      'ok', false, 'error', 'insufficient',
      'balance', coalesce(v_stone, 0), 'price', v_price
    );
  end if;

  update "511_others_balance"
     set stone = stone - v_price, updated_at = now()
   where user_id = v_user;
  insert into "361_commu_zhushi" (user_id, amount, balance_after, reason, reference)
  values (v_user, -v_price, v_stone - v_price, 'member_purchase', v_ref);

  insert into "351_commu_vip" (user_id) values (v_user)
  on conflict (user_id) do nothing;
  -- 升级（或当前已过期）：丢弃全部剩余时长，以新档位从现在重新起算；
  -- 同级续期：从现有到期时间顺延。
  update "351_commu_vip"
     set member_level = p_level,
         member_expires_at = case
           when v_target_rank > v_cur_rank
             then now() + make_interval(days => p_days)
           else greatest(coalesce(member_expires_at, now()), now())
                + make_interval(days => p_days)
         end,
         updated_at = now()
   where user_id = v_user;
  select member_expires_at into v_expires from "351_commu_vip" where user_id = v_user;

  return jsonb_build_object(
    'ok', true,
    'reference', v_ref,
    'level', p_level,
    'days', p_days,
    'price', v_price,
    'balance', v_stone - v_price,
    'expires_at', v_expires,
    'upgraded', v_target_rank > v_cur_rank
  );
end $$;
grant execute on function public.member_purchase(text, text, int, text) to anon, authenticated;

notify pgrst, 'reload schema';
