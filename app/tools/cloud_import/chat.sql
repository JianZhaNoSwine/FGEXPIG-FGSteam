-- 聊天表：自编号 id + 发送人 + 被发送人 + 内容 + 是否已读。
-- sender / receiver 为 accounts.user_id；created_at 仅用于会话内按时间排序。
create table if not exists public."531_others_chat" (
  id bigserial primary key,
  sender text not null references "011_core_accounts"(user_id) on delete cascade,
  receiver text not null references "011_core_accounts"(user_id) on delete cascade,
  content text not null,
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);
alter table public."531_others_chat" enable row level security;

-- 会话查询索引：按收发双方的无序配对 + 时间。
create index if not exists idx_chat_pair
  on public."531_others_chat" (least(sender, receiver), greatest(sender, receiver), created_at);

-- 只读 RPC（anon 可调用）：取我与指定好友的完整会话，按时间从旧到新。
-- 与 friend_list 一致用 security definer，RLS 下仅暴露这两个字段的会话内容。
create or replace function public.chat_messages_get(p_me text, p_other text)
returns jsonb
language sql
security definer
set search_path = public, extensions
as $$
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', id,
      'sender', sender,
      'receiver', receiver,
      'content', content,
      'is_read', is_read,
      'created_at', created_at
    ) order by created_at asc, id asc
  ), '[]'::jsonb)
  from public."531_others_chat"
  where (sender = p_me and receiver = p_other)
     or (sender = p_other and receiver = p_me)
$$;
grant execute on function public.chat_messages_get(text, text) to anon, authenticated;

-- ============ 聊天审核 / 禁言 ============
-- 账号级状态：连续违规次数、累计禁言阶段、禁言截止时间。
create table if not exists public."532_others_mute" (
  user_id text primary key references "011_core_accounts"(user_id) on delete cascade,
  consecutive_blocks integer not null default 0 check (consecutive_blocks >= 0),
  ban_stage integer not null default 0 check (ban_stage >= 0),
  banned_until timestamptz,
  updated_at timestamptz not null default now()
);
alter table public."532_others_mute" enable row level security;
revoke all on public."532_others_mute" from anon, authenticated;
grant select, insert, update, delete on public."532_others_mute" to service_role;

-- 读取当前账号禁言状态（令牌解析身份，anon 可调用）。
create or replace function public.chat_moderation_state(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_row public."532_others_mute"%rowtype;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'banned', false, 'remaining_seconds', 0);
  end if;
  select * into v_row from public."532_others_mute" where user_id = v_user;
  if not found then
    return jsonb_build_object('ok', true, 'banned', false, 'remaining_seconds', 0,
                              'ban_stage', 0, 'consecutive_blocks', 0);
  end if;
  return jsonb_build_object(
    'ok', true,
    'banned', coalesce(v_row.banned_until > now(), false),
    'banned_until', v_row.banned_until,
    'remaining_seconds', case when v_row.banned_until > now()
      then ceil(extract(epoch from (v_row.banned_until - now())))::integer else 0 end,
    'ban_stage', v_row.ban_stage,
    'consecutive_blocks', v_row.consecutive_blocks
  );
end $$;
grant execute on function public.chat_moderation_state(text) to anon, authenticated;

-- 客户端检测到屏蔽词后上报：连续 3 次触发禁言。
-- 第一次 1 天，之后每累计 3 次 7 天；触发后连续计数归零。
create or replace function public.chat_moderation_report(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_row public."532_others_mute"%rowtype;
  v_stage integer;
  v_until timestamptz;
  v_blocks integer;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'banned', false, 'remaining_seconds', 0);
  end if;
  insert into public."532_others_mute" (user_id) values (v_user)
    on conflict (user_id) do nothing;
  update public."532_others_mute"
     set consecutive_blocks = consecutive_blocks + 1, updated_at = now()
   where user_id = v_user
  returning * into v_row;
  v_blocks := v_row.consecutive_blocks;
  if v_blocks >= 3 then
    v_stage := v_row.ban_stage + 1;
    v_until := now() + case when v_stage = 1 then interval '1 day'
                            else interval '7 days' end;
    update public."532_others_mute"
       set consecutive_blocks = 0, ban_stage = v_stage,
           banned_until = v_until, updated_at = now()
     where user_id = v_user;
    v_blocks := 0;
  else
    v_stage := v_row.ban_stage;
    v_until := v_row.banned_until;
  end if;
  return jsonb_build_object(
    'ok', true,
    'banned', coalesce(v_until > now(), false),
    'banned_until', v_until,
    'remaining_seconds', case when v_until > now()
      then ceil(extract(epoch from (v_until - now())))::integer else 0 end,
    'ban_stage', v_stage,
    'consecutive_blocks', v_blocks
  );
end $$;
grant execute on function public.chat_moderation_report(text) to anon, authenticated;

-- 写入 RPC：必须带令牌，服务端校验身份与禁言状态；成功发送即清零连续违规计数。
-- plpgsql 局部变量一律 v_ 前缀（避免 42702）。
drop function if exists public.chat_send(text, text, text);
create or replace function public.chat_send(p_token text, p_sender text, p_receiver text, p_content text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_banned_until timestamptz;
  v_id bigint;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null or v_user <> p_sender then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  select banned_until into v_banned_until
    from public."532_others_mute" where user_id = v_user;
  if coalesce(v_banned_until > now(), false) then
    return jsonb_build_object(
      'ok', false, 'error', 'muted', 'banned_until', v_banned_until,
      'remaining_seconds', ceil(extract(epoch from (v_banned_until - now())))::integer
    );
  end if;
  if p_receiver is null or btrim(p_receiver) = ''
     or p_content is null or btrim(p_content) = '' then
    return jsonb_build_object('ok', false, 'error', 'empty');
  end if;
  insert into public."531_others_chat" (sender, receiver, content, is_read)
  values (p_sender, p_receiver, p_content, false)
  returning id into v_id;
  update public."532_others_mute"
     set consecutive_blocks = 0, updated_at = now()
   where user_id = v_user;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;
grant execute on function public.chat_send(text, text, text, text) to anon, authenticated;

-- 标记已读 RPC（anon 可调用）：接收方打开与 p_other 的会话时，
-- 把对方发给我方（sender=p_other, receiver=p_me）的所有未读消息标为已读，
-- 返回本次新标记的条数（marked）。plpgsql 局部变量 v_ 前缀。
create or replace function public.chat_mark_read(p_me text, p_other text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_count integer;
begin
  update public."531_others_chat"
     set is_read = true
   where sender = p_other and receiver = p_me and is_read = false;
  get diagnostics v_count = row_count;
  return jsonb_build_object('marked', v_count);
end $$;
grant execute on function public.chat_mark_read(text, text) to anon, authenticated;
