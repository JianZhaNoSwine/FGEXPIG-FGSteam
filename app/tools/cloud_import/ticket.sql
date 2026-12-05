-- 工单表：自编号、用户名称、工单类型、工单标题、工单内容、时间戳。
-- 客户端用登录令牌调用 ticket_submit 提交工单；服务端按 sessions 解析用户，
-- 不给 anon 直接读写表的权限。plpgsql 局部变量一律 v_ 前缀。
create table if not exists "341_commu_support" (
  id bigserial primary key,                                  -- 第一列：自编号
  user_id text not null references "011_core_accounts"(user_id) on delete cascade, -- 第二列：用户名称
  ticket_type text not null,                                 -- 第三列：工单类型
  title text not null,                                       -- 第四列：工单标题
  content text not null,                                     -- 第五列：工单内容
  created_at timestamptz not null default now()              -- 第六列：时间戳
);
alter table "341_commu_support" enable row level security;

-- 提交工单：校验令牌与五个固定类型，标题/内容非空后落库，返回新编号。
create or replace function public.ticket_submit(
  p_token text,
  p_type text,
  p_title text,
  p_content text
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_type text;
  v_title text;
  v_content text;
  v_id bigint;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;

  v_type := btrim(coalesce(p_type, ''));
  if v_type not in ('游戏评测', 'BUG报告', '建议功能', '问题咨询', '其他') then
    return jsonb_build_object('ok', false, 'error', 'invalid_type');
  end if;

  v_title := btrim(coalesce(p_title, ''));
  v_content := btrim(coalesce(p_content, ''));
  if v_title = '' or v_content = '' then
    return jsonb_build_object('ok', false, 'error', 'empty');
  end if;

  insert into "341_commu_support" (user_id, ticket_type, title, content)
    values (v_user, v_type, v_title, v_content)
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id);
end $$;
grant execute on function public.ticket_submit(text, text, text, text) to anon, authenticated;
