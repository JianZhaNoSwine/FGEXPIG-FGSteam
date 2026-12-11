-- 隐身状态：013 表记录新状态 invisible；他人视角统一显示为 offline，
-- 唯一例外：管理员 fgexpig007 视角下好友的 invisible 保留可见（亮紫色、排序介于在线与离开之间）。
-- 在 Supabase SQL Editor 执行一次即可；只替换 presence_heartbeat 与 friend_list。
-- 保留 30 秒超时兜底：强退/崩溃最多滞留 30 秒，关闭时客户端仍立即上报 offline。
--
-- 客户端配套：顶栏眼睛按钮写入 LocalSettings.stealth，心跳上报 invisible；
-- 自己好友卡显示「隐身」；仅管理员 fgexpig007 查看好友时隐身显示亮紫色，
-- 其余账号与非本人视角仍按离线灰处理。

create or replace function public.presence_heartbeat(p_token text, p_presence text)
returns jsonb
language sql
security definer
set search_path = public, extensions
as $$
  update "013_core_online"
     set last_seen = now(),
         presence = case
           when p_presence in ('online','away','offline','invisible') then p_presence
           else 'offline' end
   where token_hash = encode(digest(p_token, 'sha256'), 'hex') and expires_at > now();
  select jsonb_build_object('ok', true)
$$;
grant execute on function public.presence_heartbeat(text,text) to anon, authenticated;

-- 好友列表（只读，anon 可调用）：全部 active + disabled（封禁）账户的公开资料。
-- presence：disabled 恒为 banned；无会话/心跳超时 30 秒为 offline；
-- invisible 只对本人与管理员 fgexpig007 可见，其他账户一律读成 offline。
-- 排序口径：online > invisible > away > offline > banned。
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
        case v.presence when 'online' then 0 when 'invisible' then 1 when 'away' then 2 else 3 end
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
       and s.last_seen > now() - interval '30 seconds'
     order by case s.presence when 'online' then 0 when 'invisible' then 1 when 'away' then 2 else 3 end, s.last_seen desc
     limit 1
  ) p on true
  cross join lateral (
    select case
      when a.status = 'disabled' then 'banned'
      when p.presence is null then 'offline'
      when now() - p.last_seen > interval '30 seconds' then 'offline'
      -- 隐身只对本人可见；管理员 fgexpig007 查看好友时也可见；其余一律离线。
      when p.presence = 'invisible' and (a.user_id = p_me or p_me = 'fgexpig007') then 'invisible'
      when p.presence = 'invisible' then 'offline'
      else p.presence end as presence
  ) v
  where a.status in ('active', 'disabled')
$$;
revoke all on function public.friend_list(text) from public;
grant execute on function public.friend_list(text) to anon, authenticated;
