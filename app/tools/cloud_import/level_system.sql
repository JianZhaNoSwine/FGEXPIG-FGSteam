-- FGSteam 会员等级系统（2026-11-26）
-- 50 级经验值系统已移除：user_exp / exp_levels / exp_log / my_level / exp_apply 等不再存在。
-- 本文件只保留会员等级、签到天数、对局数与月度结算相关对象。
-- 签到流水 checkins / checkin_log / token_ledger / user_settings 均已移除：
-- 签到天数由 coin_signin 累加 351_commu_vip.checkin_days，流水在 332_commu_checkin，
-- 猪币流水在 331_commu_zhubi。
-- 在 Supabase SQL Editor 执行；多行 SQL 写成单行 + 分号。

create table if not exists "351_commu_vip" (
  user_id text primary key references "011_core_accounts"(user_id) on delete cascade,
  checkin_days int not null default 0 check (checkin_days >= 0),
  play_count int not null default 0 check (play_count >= 0),
  member_level text not null default 'normal'
    check (member_level in ('normal','bronze','silver','gold')),
  stat_month text not null default '',       -- play_count 所属月份 YYYY-MM
  checkin_month text not null default '',    -- checkin_days 所属月份（Asia/Shanghai）
  member_expires_at timestamptz,             -- 会员到期时间；到期后重置 normal
  updated_at timestamptz not null default now()
);

-- 新账号自动建会员统计行（不再写经验值表）。
create or replace function seed_member() returns trigger
language plpgsql as $$
begin
  insert into "351_commu_vip"(user_id) values (new.user_id) on conflict do nothing;
  return new;
end $$;
drop trigger if exists accounts_seed_member on "011_core_accounts";
create trigger accounts_seed_member after insert on "011_core_accounts"
  for each row execute function seed_member();

-- 会员等级判定：签到天数 + 当月对局数，两者同时达标。
create or replace function member_of(p_checkin int, p_play int) returns text
language sql immutable as $$
  select case
    when p_checkin >= 20 and p_play >= 50 then 'gold'
    when p_checkin >= 12 and p_play >= 30 then 'silver'
    when p_checkin >=  4 and p_play >= 10 then 'bronze'
    else 'normal'
  end;
$$;

-- 会员等级只升不降：统计达标可升级；已购买/发放的更高等级不被降级。
create or replace function recompute_member(p_user text) returns void
language plpgsql security definer set search_path=public, extensions as $$
declare
  d int; p int; v_cur text; v_new text; v_cur_rank int; v_new_rank int;
begin
  select checkin_days, play_count, coalesce(member_level,'normal')
    into d, p, v_cur from "351_commu_vip" where user_id = p_user;
  if d is null then return; end if;
  v_new := member_of(d, p);
  v_cur_rank := case v_cur when 'bronze' then 1 when 'silver' then 2 when 'gold' then 3 else 0 end;
  v_new_rank := case v_new when 'bronze' then 1 when 'silver' then 2 when 'gold' then 3 else 0 end;
  if v_new_rank > v_cur_rank then
    update "351_commu_vip" set member_level = v_new, updated_at = now()
      where user_id = p_user;
  end if;
end $$;

create or replace function member_play_count(p_user text, p_month text) returns int
language sql stable set search_path=public, extensions as $$
  select case when coalesce(stat_month,'') = p_month then coalesce(play_count,0) else 0 end
    from "351_commu_vip" where user_id = p_user;
$$;

create or replace function refresh_member_month(p_user text) returns void
language plpgsql security definer set search_path=public, extensions as $$
declare
  v_month text := to_char(now() at time zone 'Asia/Shanghai','YYYY-MM');
  v_stat text; v_cmonth text; v_changed boolean := false;
begin
  select stat_month, checkin_month into v_stat, v_cmonth
    from "351_commu_vip" where user_id = p_user;
  if v_stat is null then return; end if;
  if v_stat <> v_month then
    update "351_commu_vip" set play_count = member_play_count(p_user, v_month),
      stat_month = v_month, updated_at = now() where user_id = p_user;
    v_changed := true;
  end if;
  if coalesce(v_cmonth,'') <> v_month then
    update "351_commu_vip" set checkin_days = 0,
      checkin_month = v_month, updated_at = now() where user_id = p_user;
    v_changed := true;
  end if;
  if v_changed then perform recompute_member(p_user); end if;
end $$;

-- 对局数变动：直接累加 351_commu_vip.play_count 并重算会员等级；仅 service_role。
-- 幂等由调用方 reference 保证（同 reference 不重复调用）。
create or replace function play_add(
  p_user text, p_delta int, p_reference text, p_date date default current_date
) returns int language plpgsql security definer set search_path = public, extensions as $$
declare v_count int; v_month text := to_char(p_date,'YYYY-MM');
begin
  insert into "351_commu_vip"(user_id) values (p_user) on conflict do nothing;
  update "351_commu_vip"
     set play_count = case when coalesce(stat_month,'') = v_month then coalesce(play_count,0) + p_delta else p_delta end,
         stat_month = v_month,
         updated_at = now()
   where user_id = p_user
  returning play_count into v_count;
  perform recompute_member(p_user);
  return v_count;
end $$;
revoke all on function play_add(text,int,text,date) from public, anon, authenticated;
grant execute on function play_add(text,int,text,date) to service_role;
-- 兼容旧调用的三参数重载：默认按上海时区当前月份。
create or replace function play_add(p_user text, p_delta int, p_reference text)
returns int language plpgsql security definer set search_path = public, extensions as $$
declare v_count int; v_month text := to_char(now() at time zone 'Asia/Shanghai','YYYY-MM');
begin
  insert into "351_commu_vip"(user_id) values (p_user) on conflict do nothing;
  update "351_commu_vip"
     set play_count = case when coalesce(stat_month,'') = v_month then coalesce(play_count,0) + p_delta else p_delta end,
         stat_month = v_month, updated_at = now()
   where user_id = p_user
  returning play_count into v_count;
  perform recompute_member(p_user);
  return v_count;
end $$;
revoke all on function play_add(text,int,text) from public, anon, authenticated;
grant execute on function play_add(text,int,text) to service_role;

-- 签到函数 checkin(p_token) 已移除：新 app 统一用 coin_signin（见 coin_reward.sql），
-- 签到天数累加 351_commu_vip.checkin_days，幂等与猪币发放由 331_commu_zhubi.reference 保证。
drop function if exists public.checkin(text);

-- 存量账号补会员统计行（等级默认 normal，实际等级按会员结算手动发放）。
-- checkins 已移除，签到天数统一由 coin_signin 累加，不再从旧表补数。
insert into "351_commu_vip"(user_id, checkin_days, play_count, stat_month)
select a.user_id, 0, 0, to_char(current_date,'YYYY-MM')
from "011_core_accounts" a
on conflict (user_id) do nothing;

alter table "351_commu_vip"  enable row level security;
revoke all on "351_commu_vip" from anon, authenticated;
grant select on "351_commu_vip" to anon, authenticated;
grant select, insert, update, delete on "351_commu_vip" to service_role;

notify pgrst, 'reload schema';
