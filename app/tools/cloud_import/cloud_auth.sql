-- FGSteam 云端登录（在 Supabase SQL Editor 执行一次）
create extension if not exists pgcrypto;

-- 1) 用 bcrypt 覆盖导入时的 PBKDF2 哈希（文件含密码哈希，请勿公开）
update "011_core_accounts" a set password_hash = v.hash
from (values
  ('fgexpig001', '$2b$12$MExyHNVYMWaTGmqeoZXOf.40SnGEgJ47I4Lh2BenHG/7MSpMt6Xgm'),
  ('fgexpig002', '$2b$12$SuXRLcd5vNo8npgj7MDE1en1ZzGNZhxO9gcTFbQto9/iGxZxiKZXK'),
  ('fgexpig003', '$2b$12$pQVJMI7UIWhmjU9sRI9K0eFUEMoRLKzMaKraZgruTbBvJjzWUfQYS'),
  ('fgexpig004', '$2b$12$ddc3TNwoIuhb86ThSBQKxOsvRE7lGeTb3RY.9C.bLjnwwhlTk6mEC'),
  ('fgexpig005', '$2b$12$mR6sclb0MBg95jMSFCgH2eZMmL5ipkyIzT6r9d8apGdrnXFAVgvr6'),
  ('fgexpig006', '$2b$12$0/QNaHD1JaEkddEQS3qOXuJGi.6.e.I3j8Uly9SPe772rV/XnCivG'),
  ('fgexpig007', '$2b$12$0mwNCrUbDElF94Ws/s1Vp.UtkeI1D.gpW3N5460L9gZfMVC.5g42m'),
  ('fgexpig008', '$2b$12$inPPSq1hoaz3J0EFib1GCu9Sn/OSogMxjxxIGuIVzaEDKWOGuiQ1m'),
  ('fgexpig009', '$2b$12$V0r.AvWj41MTQakRDYv2wegKKM5QHGeTJpGc44cXd6f42MSGpvbc.'),
  ('fgexpig010', '$2b$12$xCDGsL6gPY9cGqz0phKW1OVakIx5S0vS7qKhKdufbWz/EPbsBBRpK'),
  ('fgexpig011', '$2b$12$yhsZzTcFt175Fp3FDLi.W.lIWO5mviGFntK4DaB6Fz1BdUnRsHWC6'),
  ('fgexpig012', '$2b$12$ingCU4eYyYaKdkrWm1Su1ei1RvEiSsKD8yRS5/p6pElPqorqvy9Fe'),
  ('fgexpig013', '$2b$12$KTm3p4X.yK8LZgWGzdU1oOZD8TTINE1WwW1txemdg2C6AdmaA2T22'),
  ('fgexpig014', '$2b$12$WTP2r/ugKX9loKnAdcMyzuiRgDy3mZNCpS3WwDLXYnsai3GH5QFla'),
  ('fgexpig015', '$2b$12$7ktAuvYu33mFtk1feWJe3uaM.BNPij8Kten6OjApAGX8WyqD5mwTC'),
  ('fgexpig016', '$2b$12$XbIIcgCNZuJE4syCqZHkjuyC1xSxx8z/tr9H49eg1DURfsf2P/uUS'),
  ('fgexpig017', '$2b$12$gKQVWC8dFr.ilqTuJgTHE.LItmDsa1oDi69dhDLL/FNlp1QeJMuZO'),
  ('fgexpig018', '$2b$12$NRdG628t96oZh8DuvrSRP.f6bxy7KY6aXvZ8.qC2LLPcikrERwRWC')
) as v(uid, hash)
where a.user_id = v.uid;

-- 2) 公开资料视图 public_profiles 已移除：新 app 不读该视图，
-- 好友列表由 friend_list() 从 011_core_accounts 自行组装公开字段。

-- 3) 登录：校验 bcrypt，签发 30 天会话令牌
create or replace function public.login(p_user text, p_password text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id text;
  v_hash text;
  v_token text;
begin
  select user_id, password_hash into v_user_id, v_hash
  from "011_core_accounts"
  where user_id = trim(p_user) and status = 'active';
  if v_user_id is null then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  if v_hash not like '$2%' or crypt(p_password, v_hash) <> v_hash then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  v_token := encode(gen_random_bytes(32), 'hex');
  -- 防止会话堆积：同一用户每次密码登录只保留最新一条会话。
  -- 本地 accounts.json 每个 userId 只保存最新 token，旧会话删掉不影响快速切回。
  delete from "013_core_online" where user_id = v_user_id;
  insert into "013_core_online"(token_hash, user_id, expires_at)
  values (encode(digest(v_token, 'sha256'), 'hex'), v_user_id, now() + interval '30 days');
  delete from "013_core_online" where expires_at < now();
  return jsonb_build_object('ok', true, 'token', v_token);
end;
$$;
revoke all on function public.login(text, text) from public;
grant execute on function public.login(text, text) to anon, authenticated;

-- 3.1) 称号解析：equipped_user_title_id 为 NULL 表示自动佩戴，取该用户
-- 等级最高、获得时间最新（同时间取 title_index/id 最大）的称号；
-- 非 NULL 则是背包系统手动选中的称号（仅限本人持有的）。
-- 返回 NULL 表示该用户暂无任何称号。
create or replace function public.effective_user_title(p_user text)
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select case
    when a.equipped_user_title_id is not null then (
      select jsonb_build_object('id', t.id, 'title_index', t.title_index, 'level', t.level, 'title_text', t.title_text)
      from "012_core_titles" t
      where t.id = a.equipped_user_title_id and t.user_id = p_user
    )
    else (
      select jsonb_build_object('id', t.id, 'title_index', t.title_index, 'level', t.level, 'title_text', t.title_text)
      from "012_core_titles" t
      where t.user_id = p_user
      order by t.level desc, t.acquired_at desc, t.title_index desc, t.id desc
      limit 1
    )
  end
  from "011_core_accounts" a where a.user_id = p_user
$$;
revoke all on function public.effective_user_title(text) from public;
grant execute on function public.effective_user_title(text) to anon, authenticated;

-- 4) 当前用户数据（个人资料、称号、库存、VIP；模块开关表已移除，settings 恒为空对象）
create or replace function public.my_data(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
begin
  select user_id into v_user
  from "013_core_online"
  where token_hash = encode(digest(p_token, 'sha256'), 'hex')
    and expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false);
  end if;
  return jsonb_build_object(
    'ok', true,
    'profile', (
      select to_jsonb(p) from (
        select user_id, nickname, avatar_url, token_balance, equipped_user_title_id
        from "011_core_accounts" where user_id = v_user
      ) p
    ),
    'equipped_title', public.effective_user_title(v_user),
    'settings', '{}'::jsonb,
    'titles', coalesce((
      select jsonb_agg(jsonb_build_object('id', t.id, 'title_index', t.title_index, 'level', t.level, 'title_text', t.title_text) order by t.title_index desc, t.id desc)
      from "012_core_titles" t where t.user_id = v_user
    ), '[]'::jsonb),
    'library', coalesce((
      select jsonb_agg(jsonb_build_object('activity_id', l.activity_id, 'version_name', l.version_name) order by l.activity_id)
      from "251_library_entries" l where l.user_id = v_user
    ), '[]'::jsonb),
    -- 游玩局数直接取 351_commu_vip.play_count。
    'vip', coalesce((
      select jsonb_build_object('play_count', coalesce(v.play_count,0), 'checkin_days', coalesce(v.checkin_days,0))
      from "351_commu_vip" v where v.user_id = v_user
    ), '{"play_count":0,"checkin_days":0}'::jsonb)
  );
end;
$$;
revoke all on function public.my_data(text) from public;
grant execute on function public.my_data(text) to anon, authenticated;

-- 4.0.1) 设置当前账号佩戴的称号：p_title_id 为 NULL 表示自动佩戴，
-- 非 NULL 必须是本人持有的 user_titles.id。返回解析后的称号供客户端核对。
create or replace function public.set_equipped_title(p_token text, p_title_id bigint)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_owned boolean;
begin
  select s.user_id into v_user
  from "013_core_online" s
  where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
    and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  if p_title_id is not null then
    select exists(
      select 1 from "012_core_titles" t
      where t.id = p_title_id and t.user_id = v_user
    ) into v_owned;
    if not v_owned then
      return jsonb_build_object('ok', false, 'error', 'invalid_title');
    end if;
  end if;
  update "011_core_accounts" set equipped_user_title_id = p_title_id where user_id = v_user;
  return jsonb_build_object(
    'ok', true,
    'equipped_user_title_id', p_title_id,
    'equipped_title', public.effective_user_title(v_user)
  );
end $$;
revoke all on function public.set_equipped_title(text, bigint) from public;
grant execute on function public.set_equipped_title(text, bigint) to anon, authenticated;

-- 4.0) 在线状态：会话活跃时间 + 明确状态（前台 online / 后台 away / 关闭 offline）。
-- 心跳超时 30 秒兜底强退/崩溃：即使没上报 offline，也不会长时间显示在线。
-- 多设备取最在线的会话（online > away > offline），再按 last_seen 降序。
alter table public."013_core_online" add column if not exists last_seen timestamptz not null default now();
alter table public."013_core_online" add column if not exists presence text not null default 'offline';

create or replace function public.presence_heartbeat(p_token text, p_presence text)
returns jsonb
language sql
security definer
set search_path = public, extensions
as $$
  update "013_core_online"
     set last_seen = now(),
         presence = case when p_presence in ('online','away','offline','invisible') then p_presence else 'offline' end
   where token_hash = encode(digest(p_token, 'sha256'), 'hex') and expires_at > now();
  select jsonb_build_object('ok', true)
$$;
grant execute on function public.presence_heartbeat(text,text) to anon, authenticated;

-- 4.1) 好友列表（只读，anon 可调用）：全部 active + disabled（封禁）账户的公开资料。
-- 只暴露头像/昵称/佩戴称号/会员等级/在线状态/当前用户未读数，不含密码/余额/令牌等私密字段。
-- 50 级经验值系统已移除，本 RPC 不再读取 user_exp / exp_levels。
-- presence：disabled 账号恒为 banned；无会话/心跳超时 30 秒为 offline；
-- invisible 只对本人可见，其他账户一律读成 offline。
-- unread_count："531_others_chat" 中 sender=该好友、receiver=p_me、is_read=false 的条数。
-- 排序：① 在线>离开>离线（封禁恒最后）② 黄金>白银>青铜>普通 ③ user_id。
drop function if exists public.friend_list();
drop function if exists public.friend_list(text);
create or replace function public.friend_list(p_me text)
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'user_id', a.user_id,
      'nickname', a.nickname,
      'avatar_url', a.avatar_url,
      'title', public.effective_user_title(a.user_id) ->> 'title_text',
      'member_level', coalesce(m.member_level, 'normal'),
      'member_expires_at', m.member_expires_at,
      'presence', v.presence,
      'unread_count', coalesce(u.unread_count, 0)
    )
    order by
      case when v.presence = 'banned' then 1 else 0 end,
      case when v.presence in ('online','away','offline','invisible') then
        case v.presence when 'online' then 0 when 'away' then 1 else 2 end
      else 0 end,
      case when v.presence in ('online','away','offline','invisible') then
        case coalesce(m.member_level, 'normal')
          when 'gold' then 0 when 'silver' then 1 when 'bronze' then 2 else 3 end
      else 0 end,
      a.user_id
  ), '[]'::jsonb)
  from "011_core_accounts" a
  left join "351_commu_vip" m on m.user_id = a.user_id
  left join lateral (
    select count(*)::int as unread_count
      from "531_others_chat" c
     where c.sender = a.user_id
       and c.receiver = coalesce(p_me, '')
       and c.is_read = false
  ) u on true
  left join lateral (
    select s.presence, s.last_seen
      from "013_core_online" s
     where s.user_id = a.user_id and s.expires_at > now()
       -- 先剔除心跳超时（>30s）的陈旧会话，否则一条遗留的 online 会压过
       -- 当前新鲜的 away，再被外层超时判断误判为 offline。
       and s.last_seen > now() - interval '30 seconds'
     order by case s.presence when 'online' then 0 when 'away' then 1 else 2 end, s.last_seen desc
     limit 1
  ) p on true
  cross join lateral (
    select case
      when a.status = 'disabled' then 'banned'
      when p.presence is null then 'offline'
      when now() - p.last_seen > interval '30 seconds' then 'offline'
      when p.presence = 'invisible' and a.user_id = p_me then 'invisible'
      when p.presence = 'invisible' then 'offline'
      else p.presence end as presence
  ) v
  where a.status in ('active', 'disabled')
$$;
revoke all on function public.friend_list(text) from public;
grant execute on function public.friend_list(text) to anon, authenticated;

-- 4.2) 奖杯统计（只读，anon 可调用）：按活动统计 4 种奖杯成就数量。
-- 返回 {'彩杯': n, '银杯': n, '铜杯': n, '金杯': n}（无数据的类别计 0）。
create or replace function public.activity_trophy_counts(p_activity_id text)
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select jsonb_build_object(
    '彩杯', count(*) filter (where rarity = '彩杯'),
    '银杯', count(*) filter (where rarity = '银杯'),
    '铜杯', count(*) filter (where rarity = '铜杯'),
    '金杯', count(*) filter (where rarity = '金杯')
  )
  from "211_library_achievements"
  where activity_id = p_activity_id
$$;
revoke all on function public.activity_trophy_counts(text) from public;
grant execute on function public.activity_trophy_counts(text) to anon, authenticated;

-- 4.3) 成就明细（只读，anon 可调用）：按活动返回全部成就，按 sort_order 排序。
-- 供成就卡展开态展示组名/成就名/说明/稀有度/获得条件。
create or replace function public.activity_achievements(p_activity_id text)
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'group_name', group_name,
        'name', name,
        'description', description,
        'rarity', rarity,
        'earned', earned,
        'sort_order', sort_order
      ) order by sort_order
    ),
    '[]'::jsonb
  )
  from "211_library_achievements"
  where activity_id = p_activity_id
$$;
revoke all on function public.activity_achievements(text) from public;
grant execute on function public.activity_achievements(text) to anon, authenticated;

-- 5) 退出登录
create or replace function public.logout(p_token text)
returns void
language sql
security definer
set search_path = public, extensions
as $$
  delete from "013_core_online" where token_hash = encode(digest(p_token, 'sha256'), 'hex');
$$;
revoke all on function public.logout(text) from public;
grant execute on function public.logout(text) to anon, authenticated;

notify pgrst, 'reload schema';
