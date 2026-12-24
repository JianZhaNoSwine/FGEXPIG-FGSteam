-- FGSteam 云端数据结构（Supabase / PostgreSQL）
-- 账号：自建 accounts，user_id = 登录名；密码只存 PBKDF2 哈希。
-- 文件/图片/音乐不进库，仍走 fgexpig + CDN + 旧版 web 缓存。

create table if not exists "011_core_accounts" (
  user_id text primary key,                       -- 登录名，如 fgexpigxxx
  password_hash text not null,                    -- pbkdf2_sha256$迭代$盐$哈希
  nickname text not null unique,                  -- 昵称（站内展示名）
  avatar_url text,                                -- 头像 URL
  token_balance integer not null default 0,       -- 代币余额
  equipped_user_title_id bigint,                  -- 当前佩戴称号（user_titles.id）；NULL=自动佩戴（取该用户最高等级、最新获得的称号）
  status text not null default 'active',          -- active / placeholder / disabled
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists "012_core_titles" (
  id bigserial primary key,
  user_id text not null references "011_core_accounts"(user_id) on delete cascade,
  title_index integer not null,                   -- title.js 中的条目序号
  level integer not null,                         -- 称号等级 1..7
  title_text text not null,                       -- 称号原文
  acquired_at timestamptz not null default now(),
  unique(user_id, title_index)
);

alter table "011_core_accounts" drop constraint if exists accounts_equipped_title_fk;
alter table "011_core_accounts" add constraint accounts_equipped_title_fk
  foreign key (equipped_user_title_id) references "012_core_titles"(id) on delete set null;

create table if not exists "013_core_online" (
  token_hash text primary key,                    -- 登录令牌的哈希
  user_id text not null references "011_core_accounts"(user_id) on delete cascade,
  expires_at timestamptz not null,
  created_at timestamptz not null default now()
);

-- user_settings / checkins / token_ledger 已移除：模块开关不再存云端，
-- 签到流水在 332_commu_checkin，猪币流水在 331_commu_zhubi。

create table if not exists "015_core_logs" (
  id bigserial primary key,
  user_id text references "011_core_accounts"(user_id) on delete set null,
  action text not null,                           -- 登录 / 改资料 / 签到 / 消费...
  detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table if not exists "111_shop_activities" (
  id text primary key,                            -- JFES195
  name text not null,
  english_name text,
  music text,
  mop text,                                       -- 人工无缝循环攻略：循环开始 mm:ss（NULL=从头）
  med text,                                       -- 人工无缝循环攻略：循环结束 mm:ss（NULL=到结尾）
  display integer not null default 1,             -- 1 显示 / 0 隐藏（11 旧默认语义已废弃）
  developer text,
  publisher text,
  release_date text,                             -- ISO 日期 YYYY-MM-DD（如 2026-12-25）
  sort_order integer not null default 0,          -- 活动新旧顺序；已公告预告中值大者更新
  tags jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now()
);

create table if not exists "251_library_entries" (
  id bigserial primary key,
  user_id text not null references "011_core_accounts"(user_id) on delete cascade,
  activity_id text not null references "111_shop_activities"(id) on delete cascade,
  version_name text not null,
  created_at timestamptz default now(),  -- 入库时间；历史迁移行留 NULL 表示未知
  unique(user_id, activity_id, version_name)
);

create table if not exists "311_commu_resources" (
  id bigserial primary key,
  activity_id text not null references "111_shop_activities"(id) on delete cascade,
  file text not null,
  title text,
  category text,
  sort_order integer not null default 0,
  unique(activity_id, sort_order)
);

create table if not exists "221_library_schedules" (
  id bigserial primary key,
  activity_id text not null references "111_shop_activities"(id) on delete cascade,
  date text not null,
  text text not null,
  sort_order integer not null default 0,
  unique(activity_id, sort_order)
);

-- 动态内容已本地化为 %APPDATA%\FGSteam\resources\<活动>\news.txt；
-- 本表只保留每活动一行的文件校验清单（供维护工具核对，客户端不联网读取）。
create table if not exists "231_library_posts" (
  activity_id text primary key references "111_shop_activities"(id) on delete cascade,
  file_name text not null default 'news.txt',
  sha256 text not null,
  byte_size bigint not null default 0,
  version integer not null default 1,
  updated_at timestamptz not null default now()
);

create table if not exists "211_library_achievements" (
  id bigserial primary key,
  activity_id text not null references "111_shop_activities"(id) on delete cascade,
  rarity text,
  name text not null,
  description text,
  group_name text,
  earned text,
  sort_order integer not null default 0,
  unique(activity_id, sort_order)
);

create table if not exists "116_shop_reviews" (
  id bigserial primary key,
  activity_id text not null references "111_shop_activities"(id) on delete cascade,
  source text not null default '本体',
  reviewer text not null,
  score integer not null default 0,
  text text not null default ''
);

create table if not exists "112_shop_price" (
  id bigserial primary key,
  activity_id text not null references "111_shop_activities"(id) on delete cascade,
  kind text not null check (kind in ('version','dlc')),
  name text not null,
  price text,
  discount text,
  sort_order integer not null default 0,
  unique(activity_id, kind, sort_order)
);

-- 商店打折历史日志：discount 为百分比数值（30 = 30%）；name 为版本名/DLC 名，多个以 '/' 连接。
create table if not exists "181_shop_pricehistory" (
  id bigserial primary key,
  price_id bigint references "112_shop_price"(id) on delete set null,
  activity_id text not null references "111_shop_activities"(id) on delete cascade,
  kind text not null check (kind in ('version', 'dlc')),
  name text not null,
  discount integer not null,
  start_date date not null,
  end_date date not null,
  created_at timestamptz not null default now()
);

create table if not exists "113_shop_content" (
  id bigserial primary key,
  shop_item_id bigint not null references "112_shop_price"(id) on delete cascade,
  content_name text not null,
  sort_order integer not null default 0,
  unique(shop_item_id, sort_order)
);

create table if not exists "241_library_codes" (
  id bigserial primary key,
  activity_id text not null references "111_shop_activities"(id) on delete cascade,
  label text not null,
  code text not null,
  unique(activity_id, label)
);

create table if not exists "017_core_versions" (
  version text primary key,                       -- 元素原子序数三位补零，如 002
  notes jsonb not null default '[]'::jsonb        -- 首项为标题，其余为功能概括
);

create table if not exists "016_core_installers" (
  id bigserial primary key,
  platform text not null,                         -- windows / android
  version text not null,                          -- 内部版号（14 位时间戳）
  download_url text not null,                     -- 与官网下载按钮同款链接
  unique(platform, version)
);

-- 安装器只保留四列；旧版统计字段已无用途，清理历史表结构。
alter table "016_core_installers" drop column if exists sha256;
alter table "016_core_installers" drop column if exists size_bytes;
alter table "016_core_installers" drop column if exists published_at;

-- vip_months 已移除：每月天数直接由日期计算，无需字典表。
create index if not exists idx_activity_resources on "311_commu_resources"(activity_id);
create index if not exists idx_activity_schedules on "221_library_schedules"(activity_id);
create index if not exists idx_activity_achievements on "211_library_achievements"(activity_id);
create index if not exists idx_shop_items on "112_shop_price"(activity_id);
create index if not exists idx_181_pricehistory_activity on "181_shop_pricehistory"(activity_id);
create unique index if not exists uq_181_pricehistory_key
  on "181_shop_pricehistory"(activity_id, kind, name, start_date, discount);
create index if not exists idx_shop_codes on "241_library_codes"(activity_id);
create index if not exists idx_library_user on "251_library_entries"(user_id);
create index if not exists idx_titles_user on "012_core_titles"(user_id);
create index if not exists idx_audit_user on "015_core_logs"(user_id, created_at);
create index if not exists idx_sessions_user on "013_core_online"(user_id);

-- RLS：公开目录/社区数据只读；账号、会话、审计默认拒绝（API 用 service_role 访问）。
alter table "011_core_accounts" enable row level security;
alter table "013_core_online" enable row level security;
alter table "015_core_logs" enable row level security;

alter table "111_shop_activities" enable row level security;
alter table "311_commu_resources" enable row level security;
alter table "221_library_schedules" enable row level security;
alter table "231_library_posts" enable row level security;
alter table "211_library_achievements" enable row level security;
alter table "116_shop_reviews" enable row level security;
alter table "112_shop_price" enable row level security;
alter table "181_shop_pricehistory" enable row level security;
alter table "113_shop_content" enable row level security;
alter table "241_library_codes" enable row level security;
alter table "017_core_versions" enable row level security;
alter table "016_core_installers" enable row level security;
alter table "012_core_titles" enable row level security;
alter table "251_library_entries" enable row level security;

drop policy if exists "public read activities" on "111_shop_activities";
create policy "public read activities" on "111_shop_activities" for select using (true);
drop policy if exists "public read activity_resources" on "311_commu_resources";
create policy "public read activity_resources" on "311_commu_resources" for select using (true);
drop policy if exists "public read activity_schedules" on "221_library_schedules";
create policy "public read activity_schedules" on "221_library_schedules" for select using (true);
drop policy if exists "public read activity_posts" on "231_library_posts";
create policy "public read activity_posts" on "231_library_posts" for select using (true);
drop policy if exists "public read activity_achievements" on "211_library_achievements";
create policy "public read activity_achievements" on "211_library_achievements" for select using (true);
drop policy if exists "public read activity_reviews" on "116_shop_reviews";
create policy "public read activity_reviews" on "116_shop_reviews" for select using (true);
drop policy if exists "public read shop_items" on "112_shop_price";
create policy "public read shop_items" on "112_shop_price" for select using (true);
drop policy if exists "public read shop_pricehistory" on "181_shop_pricehistory";
create policy "public read shop_pricehistory" on "181_shop_pricehistory" for select using (true);
drop policy if exists "public read shop_item_contents" on "113_shop_content";
create policy "public read shop_item_contents" on "113_shop_content" for select using (true);
drop policy if exists "public read shop_codes" on "241_library_codes";
create policy "public read shop_codes" on "241_library_codes" for select using (true);
drop policy if exists "public read core_versions" on "017_core_versions";
create policy "public read core_versions" on "017_core_versions" for select using (true);
drop policy if exists "public read app_installers" on "016_core_installers";
create policy "public read app_installers" on "016_core_installers" for select using (true);
drop policy if exists "public read user_titles" on "012_core_titles";
create policy "public read user_titles" on "012_core_titles" for select using (true);
drop policy if exists "public read library_entries" on "251_library_entries";
create policy "public read library_entries" on "251_library_entries" for select using (true);

-- 商店横幅广告：广告代码即 ads/<code> 素材文件夹名，投放日期按本地自然日比较。
-- 只展示图片，不放文本。
create table if not exists "114_shop_ads" (
  id bigserial primary key,
  code text not null,
  start_date date not null,
  end_date date not null
);
alter table "114_shop_ads" enable row level security;
drop policy if exists "public read ads" on "114_shop_ads";
create policy "public read ads" on "114_shop_ads" for select using (true);
insert into "114_shop_ads" (code, start_date, end_date)
select '2026GJSRE9', '2026-11-22', '2026-11-28'
where not exists (select 1 from "114_shop_ads" where code = '2026GJSRE9');

-- 地图统计（客户端分布式采集 + 服务端统一入库）：与 "321_commu_maps".sql 保持一致。
create table if not exists "321_commu_maps" (code text primary key, activity_id text, label text not null, plays bigint not null default 0, likes bigint not null default 0, dislikes bigint not null default 0, published timestamptz, like_rate double precision not null default 0, like_ratio double precision not null default 0, score double precision not null default 0, refreshed_day text, fetched_at timestamptz not null default now(), source text not null default 'client');
create table if not exists "322_commu_ban" (code text primary key, last_fetched_at timestamptz, next_allowed_at timestamptz not null default now(), skip_day text, updated_at timestamptz not null default now());
create table if not exists "323_commu_task" (id uuid primary key default gen_random_uuid(), codes text[] not null, owner_token text not null, status text not null default 'active', completed_codes text[] not null default '{}', claimed_at timestamptz not null default now(), expires_at timestamptz not null, created_at timestamptz not null default now());
create table if not exists "521_others_heartbeat" (token text primary key, ip_hash text not null, heartbeat_at timestamptz not null default now(), paused_until timestamptz not null default now(), active_block uuid, created_at timestamptz not null default now());
create table if not exists "324_commu_client" (id boolean primary key default true, last_run_at timestamptz, last_success_at timestamptz, status text, error text);

-- 真实一轮刷新完成时间：客户端不再用「最早抓取时间 + 12 小时」推断，
-- 由服务端在确认 "321_commu_maps" 中每张地图本轮都已刷新后写入实际完成时刻。
create table if not exists "325_commu_log" (id boolean primary key default true, round_started_at timestamptz not null default now(), last_completed_at timestamptz, updated_at timestamptz not null default now());
insert into "325_commu_log" (id, round_started_at, updated_at) values (true, coalesce((select min(fetched_at) from "321_commu_maps"), now()), now()) on conflict (id) do nothing;
create index if not exists idx_map_stats_fetched_at on "321_commu_maps" (fetched_at);
alter table "325_commu_log" enable row level security;
drop policy if exists "public read map_refresh_round" on "325_commu_log";
create policy "public read map_refresh_round" on "325_commu_log" for select using (true);

create or replace function public.map_check_refresh_round()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_since timestamptz;
  v_total bigint;
  v_fresh bigint;
  v_now timestamptz := now();
begin
  select round_started_at into v_since from "325_commu_log" where id = true for update;
  if not found then return null; end if;
  if v_now < v_since + interval '6 hours' then return null; end if;
  select count(*) into v_total from "321_commu_maps";
  if v_total = 0 then return null; end if;
  select count(*) into v_fresh from "321_commu_maps" where fetched_at > v_since;
  if v_fresh >= v_total then
    update "325_commu_log" set last_completed_at = v_now, round_started_at = v_now, updated_at = v_now where id = true;
  end if;
  return null;
end $$;
drop trigger if exists trg_map_stats_round on "321_commu_maps";
create trigger trg_map_stats_round after insert or update of fetched_at on "321_commu_maps" for each statement execute function public.map_check_refresh_round();

create index if not exists idx_map_stats_score on "321_commu_maps" (score desc);
create index if not exists idx_map_code_state_due on "322_commu_ban" (next_allowed_at, skip_day);
create index if not exists idx_map_task_blocks_status on "323_commu_task" (status, expires_at);
create index if not exists idx_client_sessions_heartbeat on "521_others_heartbeat" (heartbeat_at, paused_until);
alter table "321_commu_maps" enable row level security;
alter table "322_commu_ban" enable row level security;
alter table "323_commu_task" enable row level security;
alter table "521_others_heartbeat" enable row level security;
alter table "324_commu_client" enable row level security;
drop policy if exists "public read map_stats" on "321_commu_maps";
create policy "public read map_stats" on "321_commu_maps" for select using (true);
drop policy if exists "public read map_code_state" on "322_commu_ban";
create policy "public read map_code_state" on "322_commu_ban" for select using (true);
insert into "324_commu_client" (id, status) values (true, 'idle') on conflict (id) do nothing;
create extension if not exists pg_cron;
create extension if not exists pg_net;
create extension if not exists supabase_vault with schema vault;
select cron.unschedule('map-fallback') where exists (select 1 from cron.job where jobname = 'map-fallback');
select cron.schedule('map-fallback', '0 4 * * *', $$ select net.http_post(url := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url') || '/functions/v1/map_fallback', headers := jsonb_build_object('Content-Type', 'application/json', 'apikey', (select decrypted_secret from vault.decrypted_secrets where name = 'map_service_key')), body := '{}'::jsonb, timeout_milliseconds := 120000) as request_id $$);

-- 自动清理终态/僵尸块与失联会话，防止逐日堆积；与 "321_commu_maps".sql 保持一致。
create or replace function public.map_cleanup_stale_blocks()
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from "323_commu_task" where status <> 'active' and created_at < now() - interval '2 days';
  delete from "323_commu_task" where status = 'active' and expires_at < now() - interval '2 days';
  delete from "521_others_heartbeat" where heartbeat_at < now() - interval '2 days';
end $$;
select cron.unschedule('map-cleanup') where exists (select 1 from cron.job where jobname = 'map-cleanup');
select cron.schedule('map-cleanup', '30 4 * * *', $$ select public.map_cleanup_stale_blocks() $$);

-- 热销榜快照：每行代表一个活动（不是一张地图），同活动下所有地图的游玩数相加。
-- 每月 1/8/16/24 日各保存一期，非结算日不写行；只保留最近 3 期快照。
-- 排名按本期新增游玩数（本期总游玩数 - 上一期总游玩数）降序，
-- 相同则按总游玩数降序、活动 id 升序，只给前 9 名，掉出即 NULL。
-- prev_rank / streak_days 均以上一期快照为基准。
-- 禁止 drop：重跑本脚本会清空历史快照，线上热销榜会直接空掉。
create table if not exists "121_shop_hot" (activity_id text not null, snapshot_day date not null, label text not null default '', plays bigint not null default 0, rank int, prev_rank int, streak_days int not null default 0, updated_at timestamptz not null default now(), primary key (activity_id, snapshot_day));
create index if not exists idx_shop_hot_rank on "121_shop_hot" (snapshot_day, rank) where rank is not null;
alter table "121_shop_hot" enable row level security;
drop policy if exists "public read shop hot" on "121_shop_hot";
create policy "public read shop hot" on "121_shop_hot" for select using (true);
create or replace function public.map_refresh_hot_snapshot()
returns void language plpgsql security definer set search_path = public as $$
declare
  v_today date := (now() at time zone 'utc')::date;
begin
  if extract(day from v_today) not in (1, 8, 16, 24) then
    return;
  end if;

  with source as (
    select s.activity_id,
           coalesce(nullif(a.name, ''), max(s.label)) as label,
           sum(s.plays)::bigint as plays
    from "321_commu_maps" s
    left join "111_shop_activities" a on a.id::text = s.activity_id
    where s.activity_id is not null and s.activity_id <> ''
    group by s.activity_id, a.name
  ), prev as (
    select h.activity_id, h.plays, h.rank, h.streak_days
    from "121_shop_hot" h
    where h.snapshot_day = (select max(snapshot_day) from "121_shop_hot" where snapshot_day < v_today)
  ), ranked as (
    select src.activity_id, src.label, src.plays,
           row_number() over (
             order by greatest(src.plays - coalesce(prev.plays, 0), 0) desc,
                      src.plays desc, src.activity_id asc
           ) as new_rank,
           prev.rank as prev_rank,
           coalesce(prev.streak_days, 0) as prev_streak
    from source src
    left join prev on prev.activity_id = src.activity_id
  )
  insert into "121_shop_hot" (activity_id, snapshot_day, label, plays, rank, prev_rank, streak_days, updated_at)
  select activity_id, v_today, label, plays,
         case when new_rank <= 9 then new_rank::int else null end,
         prev_rank,
         case
           when new_rank > 9 then 0
           when prev_rank is not null then prev_streak + 1
           else 1 end,
         now()
  from ranked
  on conflict (activity_id, snapshot_day) do update set
    label = excluded.label, plays = excluded.plays, rank = excluded.rank,
    prev_rank = excluded.prev_rank, streak_days = excluded.streak_days,
    updated_at = now();

  -- 只保留最近 3 个快照日（每个快照日的所有活动行一起保留）。
  delete from "121_shop_hot"
  where snapshot_day not in (
    select distinct snapshot_day from "121_shop_hot" order by snapshot_day desc limit 3
  );
end $$;
select cron.unschedule('map-hot-snapshot') where exists (select 1 from cron.job where jobname = 'map-hot-snapshot');
-- 北京时间 08:05（UTC 00:05）生成快照；只在每月 1/8/16/24 日执行。
select cron.schedule('map-hot-snapshot', '5 0 1,8,16,24 * *', $$ select public.map_refresh_hot_snapshot() $$);

-- 每日运势：每个登录名每天一条，多端共用同一签。
create table if not exists "014_core_fortune" (
  username text primary key references "011_core_accounts"(user_id) on delete cascade,
  level int not null check (level between -4 and 6),
  drawn_at timestamptz not null default now()
);
alter table "014_core_fortune" enable row level security;

create or replace function public.daily_fortune_get(p_token text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_user text;
  v_level int;
  v_drawn_at timestamptz;
begin
  select s.user_id into v_user from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex') and s.expires_at > now();
  if v_user is null then return jsonb_build_object('ok', false, 'error', 'unauthorized'); end if;
  select level, drawn_at into v_level, v_drawn_at from "014_core_fortune" where username = v_user;
  if not found then return jsonb_build_object('ok', true, 'exists', false); end if;
  if (v_drawn_at at time zone 'Asia/Shanghai')::date <> (now() at time zone 'Asia/Shanghai')::date then
    return jsonb_build_object('ok', true, 'exists', false);
  end if;
  return jsonb_build_object('ok', true, 'exists', true, 'level', v_level, 'drawn_at', v_drawn_at);
end $$;
grant execute on function public.daily_fortune_get(text) to anon, authenticated;

create or replace function public.daily_fortune_draw(p_token text, p_level int)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_user text;
  v_level int;
  v_drawn_at timestamptz;
begin
  select s.user_id into v_user from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex') and s.expires_at > now();
  if v_user is null then return jsonb_build_object('ok', false, 'error', 'unauthorized'); end if;
  if p_level is null or p_level < -4 or p_level > 6 then
    return jsonb_build_object('ok', false, 'error', 'invalid_level');
  end if;
  select level, drawn_at into v_level, v_drawn_at from "014_core_fortune" where username = v_user for update;
  if found and (v_drawn_at at time zone 'Asia/Shanghai')::date = (now() at time zone 'Asia/Shanghai')::date then
    return jsonb_build_object('ok', true, 'level', v_level, 'drawn_at', v_drawn_at, 'created', false);
  end if;
  insert into "014_core_fortune" (username, level, drawn_at) values (v_user, p_level, now())
    on conflict (username) do update set level = excluded.level, drawn_at = excluded.drawn_at
    returning level, drawn_at into v_level, v_drawn_at;
  return jsonb_build_object('ok', true, 'level', v_level, 'drawn_at', v_drawn_at, 'created', true);
end $$;
grant execute on function public.daily_fortune_draw(text, int) to anon, authenticated;

-- 收款二维码：图片只在数据库里，anon 无直读权限，仅令牌 RPC 可取。
create table if not exists "362_commu_payment" (
  method text primary key check (method in ('wx', 'zfb')),
  image_base64 text not null,
  sha256 text not null,
  updated_at timestamptz not null default now()
);
alter table "362_commu_payment" enable row level security;
revoke all on "362_commu_payment" from anon, authenticated;
grant select, insert, update, delete on "362_commu_payment" to service_role;

create or replace function public.payment_qr_get(p_token text, p_method text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_user text;
  v_image text;
  v_hash text;
begin
  select s.user_id into v_user from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex') and s.expires_at > now();
  if v_user is null then return jsonb_build_object('ok', false, 'error', 'unauthorized'); end if;
  if not exists (select 1 from "011_core_accounts" a where a.user_id = v_user) then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  if p_method is null or p_method not in ('wx', 'zfb') then
    return jsonb_build_object('ok', false, 'error', 'invalid_method');
  end if;
  select image_base64, sha256 into v_image, v_hash from "362_commu_payment" where method = p_method;
  if not found then return jsonb_build_object('ok', false, 'error', 'missing'); end if;
  return jsonb_build_object('ok', true, 'image', v_image, 'sha256', v_hash);
end $$;
grant execute on function public.payment_qr_get(text, text) to anon, authenticated;

-- 会员：读取当前账号会员信息、令牌 RPC 购买（服务端定价，扣猪石并续期）。
create or replace function public.my_member(p_token text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_user text; v_level text; v_expires timestamptz; v_checkin int; v_play int; v_cmonth text; v_month text;
begin
  select s.user_id into v_user from "013_core_online" s
   where s.token_hash = encode(digest(p_token,'sha256'),'hex') and s.expires_at > now();
  if v_user is null then return jsonb_build_object('ok', false, 'error', 'unauthorized'); end if;
  v_month := to_char(now() at time zone 'Asia/Shanghai','YYYY-MM');
  select member_level, member_expires_at, checkin_days, play_count, checkin_month into v_level, v_expires, v_checkin, v_play, v_cmonth from "351_commu_vip" where user_id = v_user;
  if not found then return jsonb_build_object('ok', true, 'member_level', 'normal', 'member_expires_at', null, 'checkin_days', 0, 'play_count', 0); end if;
  return jsonb_build_object('ok', true, 'member_level', coalesce(v_level,'normal'), 'member_expires_at', v_expires, 'checkin_days', case when coalesce(v_cmonth,'') = v_month then coalesce(v_checkin,0) else 0 end, 'play_count', coalesce(v_play,0));
end $$;
grant execute on function public.my_member(text) to anon, authenticated;

create or replace function public.member_purchase(p_token text, p_level text, p_days int, p_reference text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_user text; v_ref text; v_existing bigint; v_price bigint; v_stone bigint; v_expires timestamptz; v_level text; v_cur_rank int; v_target_rank int;
begin
  select s.user_id into v_user from "013_core_online" s
   where s.token_hash = encode(digest(p_token,'sha256'),'hex') and s.expires_at > now();
  if v_user is null then return jsonb_build_object('ok', false, 'error', 'unauthorized'); end if;
  if p_level not in ('bronze','silver','gold') or p_days not in (30,90,365) then
    return jsonb_build_object('ok', false, 'error', 'invalid_plan');
  end if;
  v_price := case
    when p_level='bronze' and p_days=30 then 990 when p_level='bronze' and p_days=90 then 2490
    when p_level='bronze' and p_days=365 then 8990 when p_level='silver' and p_days=30 then 1990
    when p_level='silver' and p_days=90 then 4990 when p_level='silver' and p_days=365 then 17990
    when p_level='gold' and p_days=30 then 2990 when p_level='gold' and p_days=90 then 6990
    when p_level='gold' and p_days=365 then 24990 end;
  if v_price is null then return jsonb_build_object('ok', false, 'error', 'invalid_plan'); end if;
  select member_level, member_expires_at into v_level, v_expires from "351_commu_vip" where user_id = v_user;
  v_cur_rank := case when v_expires is not null and v_expires > now() then case coalesce(v_level,'normal') when 'bronze' then 1 when 'silver' then 2 when 'gold' then 3 else 0 end else 0 end;
  v_target_rank := case p_level when 'bronze' then 1 when 'silver' then 2 when 'gold' then 3 else 0 end;
  if v_target_rank < v_cur_rank then
    return jsonb_build_object('ok', false, 'error', 'downgrade_not_allowed', 'current_level', coalesce(v_level,'normal'), 'requested_level', p_level);
  end if;
  v_ref := coalesce(nullif(btrim(coalesce(p_reference,'')),''),
    'member-' || v_user || '-' || floor(extract(epoch from clock_timestamp()) * 1000000)::text);
  select id into v_existing from "361_commu_zhushi" where user_id = v_user and reference = v_ref;
  if v_existing is not null then return jsonb_build_object('ok', true, 'already', true, 'reference', v_ref); end if;
  insert into "511_others_balance" (user_id) values (v_user) on conflict (user_id) do nothing;
  select stone into v_stone from "511_others_balance" where user_id = v_user for update;
  if coalesce(v_stone,0) < v_price then
    return jsonb_build_object('ok', false, 'error', 'insufficient', 'balance', coalesce(v_stone,0), 'price', v_price);
  end if;
  update "511_others_balance" set stone = stone - v_price, updated_at = now() where user_id = v_user;
  insert into "361_commu_zhushi" (user_id, amount, balance_after, reason, reference)
    values (v_user, -v_price, v_stone - v_price, 'member_purchase', v_ref);
  insert into "351_commu_vip" (user_id) values (v_user) on conflict (user_id) do nothing;
  update "351_commu_vip" set member_level = p_level,
    member_expires_at = case when v_target_rank > v_cur_rank then now() + make_interval(days => p_days)
      else greatest(coalesce(member_expires_at, now()), now()) + make_interval(days => p_days) end,
    updated_at = now() where user_id = v_user;
  select member_expires_at into v_expires from "351_commu_vip" where user_id = v_user;
  return jsonb_build_object('ok', true, 'reference', v_ref, 'level', p_level, 'days', p_days,
    'price', v_price, 'balance', v_stone - v_price, 'expires_at', v_expires, 'upgraded', v_target_rank > v_cur_rank);
end $$;
grant execute on function public.member_purchase(text, text, int, text) to anon, authenticated;

-- 工单：自编号、用户名称、工单类型、工单标题、工单内容、时间戳。令牌 RPC 提交。
create table if not exists "341_commu_support" (
  id bigserial primary key,
  user_id text not null references "011_core_accounts"(user_id) on delete cascade,
  ticket_type text not null,
  title text not null,
  content text not null,
  created_at timestamptz not null default now()
);
alter table "341_commu_support" enable row level security;

create or replace function public.ticket_submit(p_token text, p_type text, p_title text, p_content text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_user text; v_type text; v_title text; v_content text; v_id bigint;
begin
  select s.user_id into v_user from "013_core_online" s
   where s.token_hash = encode(digest(p_token,'sha256'),'hex') and s.expires_at > now();
  if v_user is null then return jsonb_build_object('ok', false, 'error', 'unauthorized'); end if;
  v_type := btrim(coalesce(p_type, ''));
  if v_type not in ('游戏评测','BUG报告','建议功能','问题咨询','其他') then
    return jsonb_build_object('ok', false, 'error', 'invalid_type');
  end if;
  v_title := btrim(coalesce(p_title, ''));
  v_content := btrim(coalesce(p_content, ''));
  if v_title = '' or v_content = '' then
    return jsonb_build_object('ok', false, 'error', 'empty');
  end if;
  insert into "341_commu_support" (user_id, ticket_type, title, content)
    values (v_user, v_type, v_title, v_content) returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;
grant execute on function public.ticket_submit(text, text, text, text) to anon, authenticated;

-- 插件目录：自编号、分类、代号、名字、作者、版本、更新时间戳。
create table if not exists public."411_plugins_list" (
  id bigserial primary key,
  category text not null,
  code text not null unique,
  name text not null,
  author text not null,
  version text not null,
  updated_at timestamptz not null default now()
);
alter table public."411_plugins_list" enable row level security;

create or replace function public.plugins_list()
returns jsonb language sql security definer set search_path = public, extensions as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', id, 'category', category, 'code', code, 'name', name,
    'author', author, 'version', version, 'updated_at', updated_at
  ) order by id asc), '[]'::jsonb)
  from public."411_plugins_list";
$$;
grant execute on function public.plugins_list() to anon, authenticated;

insert into public."411_plugins_list" (category, code, name, author, version, updated_at) values
  ('插件', 'draw', '抽签', 'FGSteam团队', '1.5.0', '2026-12-01'),
  ('插件', 'gacha', '抽卡', 'FGSteam团队', '1.2.1', '2026-12-01'),
  ('小游戏', 'jfes110game', '打地鼠', '2026糖豆人拜年纪制作组', '1.2.2', '2026-12-01'),
  ('插件', 'livetip', '直播提示', 'FGSteam团队', '2.1.11', '2026-12-01'),
  ('插件', 'zhubiao', '猪标', '苏沐沐_Official、杰某official', '1.6.0', '2026-12-01')
on conflict (code) do update set
  category = excluded.category, name = excluded.name, author = excluded.author,
  version = excluded.version, updated_at = excluded.updated_at;

-- Catalog ids are the sort key: the app plugin page shows them in descending
-- order. Ids: draw=1, zhubiao=2, jfes110game=3, livetip=4, gacha=5.
update public."411_plugins_list" set id = -id
  where code in ('draw', 'zhubiao', 'jfes110game', 'livetip', 'gacha');
update public."411_plugins_list" set id = 1 where code = 'draw';
update public."411_plugins_list" set id = 2 where code = 'zhubiao';
update public."411_plugins_list" set id = 3 where code = 'jfes110game';
update public."411_plugins_list" set id = 4 where code = 'livetip';
update public."411_plugins_list" set id = 5 where code = 'gacha';
select setval(pg_get_serial_sequence('public."411_plugins_list"', 'id'), 5, true);

-- 固化表版本清单：客户端缓存层一次请求比对 revision，只下载变化的表。
-- 触发器覆盖所有写入方（导入脚本、SQL Editor、后台维护），避免漏改版本号。
create table if not exists public."018_core_revisions" (
  table_name text primary key,
  revision text not null,
  updated_at timestamptz not null default now()
);
alter table public."018_core_revisions" enable row level security;
drop policy if exists "public read core_revisions" on public."018_core_revisions";
create policy "public read core_revisions" on public."018_core_revisions" for select using (true);
grant select on public."018_core_revisions" to anon, authenticated;

create or replace function public.touch_core_revision()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public."018_core_revisions" (table_name, revision, updated_at)
  values (tg_table_name, to_char(clock_timestamp() at time zone 'UTC', 'YYYYMMDDHH24MISSUS'), now())
  on conflict (table_name) do update
    set revision = excluded.revision, updated_at = now();
  return null;
end $$;

create or replace function public.static_snapshot()
returns jsonb language sql stable set search_path = public as $$
  select jsonb_build_object(
    '111_shop_activities', coalesce((select jsonb_agg(to_jsonb(t) order by t.id) from "111_shop_activities" t), '[]'::jsonb),
    '112_shop_price', coalesce((select jsonb_agg(to_jsonb(t) order by t.id) from "112_shop_price" t), '[]'::jsonb),
    '113_shop_content', coalesce((select jsonb_agg(to_jsonb(t) order by t.id) from "113_shop_content" t), '[]'::jsonb),
    '114_shop_ads', coalesce((select jsonb_agg(to_jsonb(t) order by t.id) from "114_shop_ads" t), '[]'::jsonb),
    '115_shop_awards', coalesce((select jsonb_agg(to_jsonb(t) order by t.id) from "115_shop_awards" t), '[]'::jsonb),
    '116_shop_reviews', coalesce((select jsonb_agg(to_jsonb(t) order by t.id) from "116_shop_reviews" t), '[]'::jsonb),
    '017_core_versions', coalesce((select jsonb_agg(to_jsonb(t) order by t.version) from "017_core_versions" t), '[]'::jsonb),
    '211_library_achievements', coalesce((select jsonb_agg(to_jsonb(t) order by t.id) from "211_library_achievements" t), '[]'::jsonb),
    '221_library_schedules', coalesce((select jsonb_agg(to_jsonb(t) order by t.id) from "221_library_schedules" t), '[]'::jsonb),
    '241_library_codes', coalesce((select jsonb_agg(to_jsonb(t) order by t.id) from "241_library_codes" t), '[]'::jsonb),
    '311_commu_resources', coalesce((select jsonb_agg(to_jsonb(t) order by t.id) from "311_commu_resources" t), '[]'::jsonb)
  );
$$;
grant execute on function public.static_snapshot() to anon, authenticated;

drop trigger if exists trg_revision_111 on "111_shop_activities";
create trigger trg_revision_111 after insert or update or delete on "111_shop_activities" for each statement execute function public.touch_core_revision();
drop trigger if exists trg_revision_112 on "112_shop_price";
create trigger trg_revision_112 after insert or update or delete on "112_shop_price" for each statement execute function public.touch_core_revision();
drop trigger if exists trg_revision_113 on "113_shop_content";
create trigger trg_revision_113 after insert or update or delete on "113_shop_content" for each statement execute function public.touch_core_revision();
drop trigger if exists trg_revision_114 on "114_shop_ads";
create trigger trg_revision_114 after insert or update or delete on "114_shop_ads" for each statement execute function public.touch_core_revision();
drop trigger if exists trg_revision_115 on "115_shop_awards";
create trigger trg_revision_115 after insert or update or delete on "115_shop_awards" for each statement execute function public.touch_core_revision();
drop trigger if exists trg_revision_116 on "116_shop_reviews";
create trigger trg_revision_116 after insert or update or delete on "116_shop_reviews" for each statement execute function public.touch_core_revision();
drop trigger if exists trg_revision_017 on "017_core_versions";
create trigger trg_revision_017 after insert or update or delete on "017_core_versions" for each statement execute function public.touch_core_revision();
drop trigger if exists trg_revision_211 on "211_library_achievements";
create trigger trg_revision_211 after insert or update or delete on "211_library_achievements" for each statement execute function public.touch_core_revision();
drop trigger if exists trg_revision_221 on "221_library_schedules";
create trigger trg_revision_221 after insert or update or delete on "221_library_schedules" for each statement execute function public.touch_core_revision();
drop trigger if exists trg_revision_241 on "241_library_codes";
create trigger trg_revision_241 after insert or update or delete on "241_library_codes" for each statement execute function public.touch_core_revision();
drop trigger if exists trg_revision_311 on "311_commu_resources";
create trigger trg_revision_311 after insert or update or delete on "311_commu_resources" for each statement execute function public.touch_core_revision();

insert into public."018_core_revisions" (table_name, revision) values
  ('111_shop_activities', '0'),
  ('112_shop_price', '0'),
  ('113_shop_content', '0'),
  ('114_shop_ads', '0'),
  ('115_shop_awards', '0'),
  ('116_shop_reviews', '0'),
  ('017_core_versions', '0'),
  ('211_library_achievements', '0'),
  ('221_library_schedules', '0'),
  ('241_library_codes', '0'),
  ('311_commu_resources', '0')
on conflict (table_name) do nothing;
