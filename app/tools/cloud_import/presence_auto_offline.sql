-- 在线状态兜底：让数据库自己把超时会话归位为 offline。
--
-- 背景：Windows 客户端关闭时的 offline 上报可能因进程退出、代理或网络
-- 原因丢失。仅靠客户端上报无法保证 013 表的 presence 字段及时归位，
-- 因此增加 pg_cron 定时任务，每分钟把 last_seen 超过 30 秒、且仍标记为
-- online/away/invisible 的会话改写为 offline。
--
-- 与 friend_list 的 30 秒读取兜底口径一致：心跳每 10 秒一次，超过 30 秒
-- 没有心跳即视为已关闭。任务幂等，重复执行安全。

create extension if not exists pg_cron;

create or replace function public.presence_expire_sessions()
returns integer
language sql
security definer
set search_path = public, extensions
as $$
  with stale as (
    update "013_core_online"
       set presence = 'offline'
     where presence in ('online', 'away', 'invisible')
       and last_seen is not null
       and last_seen < now() - interval '30 seconds'
    returning 1
  )
  select count(*)::integer from stale;
$$;

grant execute on function public.presence_expire_sessions() to anon, authenticated;

-- 每 10 分钟扫描一次（2026-12-11 由每分钟下调，减少日志量与执行开销）；
-- cron 任务名固定，重复执行先解绑再重建，避免重复调度。
select cron.unschedule('presence-expire')
where exists (
  select 1 from cron.job where jobname = 'presence-expire'
);

select cron.schedule(
  'presence-expire',
  '*/10 * * * *',
  $$ select public.presence_expire_sessions() $$
);
