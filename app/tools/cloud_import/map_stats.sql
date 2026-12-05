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

-- 每轮至少 6 小时（每码 12 小时锁，理论一轮至少半天），避免边界抖动与频繁全表扫描。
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

-- 自动清理：删除 2 天前的终态块、超时未结束的 active 块、以及 2 天未心跳的匿名会话，
-- 防止 "323_commu_task" / "521_others_heartbeat" 逐日堆积。active 块先由 map_claim 置 expired，
-- 这里兜底清掉再也没人来领的僵尸 active 块。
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
