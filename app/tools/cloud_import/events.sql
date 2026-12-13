-- 活动中心：当前活动窗口（活动之间不重叠）。
-- 时间统一北京时间 04:00（= UTC 20:00 业务日切换）；未指定时刻一律 04:00。
-- 活动数据与背景图分别位于 fgexpig/events/<活动名>.js 与 <活动名>.webp；
-- template 仅作类型标记（link/task/checkin/email），页面已全部原生绘制。
create table if not exists public."543_others_events" (
  id bigserial primary key,
  name text not null unique,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  template text not null default 'link',
  read_by jsonb not null default '[]'::jsonb,  -- 已读账户 id 数组
  created_at timestamptz not null default now(),
  constraint events_window_order check (ends_at > starts_at)
);

alter table public."543_others_events" enable row level security;
drop policy if exists "public read events" on public."543_others_events";
create policy "public read events" on public."543_others_events" for select using (true);
grant select on public."543_others_events" to anon, authenticated;
notify pgrst, 'reload schema';

-- 活动1 金猪鼻奖投票任务：业务日 11/15~12/7，即 11/15 04:00 ~ 12/8 04:00。
-- 时间由用户在线上调整为 12/7 结束，此处仅作本地源同步，不再重复核验。
-- 奖励 1 个称号 + 500 猪币，模板 link。
insert into public."543_others_events" (name, starts_at, ends_at, template)
values (
  '金猪鼻奖投票任务',
  timestamptz '2026-11-15 04:00:00+08',
  timestamptz '2026-12-08 04:00:00+08',
  'link'
)
on conflict (name) do update set
  starts_at = excluded.starts_at,
  ends_at = excluded.ends_at,
  template = excluded.template;

-- 活动2 FGSteam V4先锋任务：业务日 12/8~12/15，即 12/8 04:00 ~ 12/16 04:00。
-- 4 个任务槽位，粉色主题，模板 task。
insert into public."543_others_events" (name, starts_at, ends_at, template)
values (
  'FGSteam V4先锋任务',
  timestamptz '2026-12-08 04:00:00+08',
  timestamptz '2026-12-16 04:00:00+08',
  'task'
)
on conflict (name) do update set
  starts_at = excluded.starts_at,
  ends_at = excluded.ends_at,
  template = excluded.template;

-- 活动3 冬至补给站：业务日 12/16~12/23，即 12/16 04:00 ~ 12/24 04:00。
-- 展示型：无任务，右半区 1 列奖励卡，仅展示；奖励统一由管理员手动发放。
insert into public."543_others_events" (name, starts_at, ends_at, template)
values (
  '冬至补给站',
  timestamptz '2026-12-16 04:00:00+08',
  timestamptz '2026-12-24 04:00:00+08',
  'checkin'
)
on conflict (name) do update set
  starts_at = excluded.starts_at,
  ends_at = excluded.ends_at,
  template = excluded.template;

-- 活动4 圣诞礼物：业务日 12/24~12/31，即 12/24 04:00 ~ 2027/01/01 04:00。
-- email 邮件型：只有奖励，右半区 1 列 2 张卡（24 猪石 / 250 猪币），粉色主题；
-- 奖励统一由管理员手动发放。
insert into public."543_others_events" (name, starts_at, ends_at, template)
values (
  '圣诞礼物',
  timestamptz '2026-12-24 04:00:00+08',
  timestamptz '2027-01-01 04:00:00+08',
  'email'
)
on conflict (name) do update set
  starts_at = excluded.starts_at,
  ends_at = excluded.ends_at,
  template = excluded.template;

-- 标记活动已读：令牌鉴权，数组存账户 id；重复调用幂等。
create or replace function public.event_mark_read(p_token text, p_id bigint)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  update public."543_others_events"
     set read_by = case
       when read_by ? v_user then read_by
       else read_by || to_jsonb(v_user)
     end
   where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  return jsonb_build_object('ok', true, 'id', p_id);
end $$;

revoke all on function public.event_mark_read(text, bigint) from public;
grant execute on function public.event_mark_read(text, bigint) to anon, authenticated;
