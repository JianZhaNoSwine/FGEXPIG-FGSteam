-- 每日运势：每个登录名每天一条，多端共用同一签。
-- 三列：用户名（accounts.user_id）、等级（-4~6 共 11 种运气）、抽取时间戳。
-- 客户端用登录令牌调用 daily_fortune_get / daily_fortune_draw；
-- 服务端按 sessions 解析用户，不给 anon 直接读写表的权限。
-- plpgsql 局部变量一律 v_ 前缀。
create table if not exists "014_core_fortune" (
  username text primary key references "011_core_accounts"(user_id) on delete cascade,
  level int not null check (level between -4 and 6),
  drawn_at timestamptz not null default now()
);
alter table "014_core_fortune" enable row level security;

-- 读取今日签：不存在或不是今天（Asia/Shanghai）时 exists=false，客户端自行抽签。
create or replace function public.daily_fortune_get(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_level int;
  v_drawn_at timestamptz;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  select level, drawn_at into v_level, v_drawn_at
    from "014_core_fortune" where username = v_user;
  if not found then
    return jsonb_build_object('ok', true, 'exists', false);
  end if;
  if (v_drawn_at at time zone 'Asia/Shanghai')::date
     <> (now() at time zone 'Asia/Shanghai')::date then
    return jsonb_build_object('ok', true, 'exists', false);
  end if;
  return jsonb_build_object(
    'ok', true, 'exists', true,
    'level', v_level,
    'drawn_at', v_drawn_at
  );
end $$;
grant execute on function public.daily_fortune_get(text) to anon, authenticated;

-- 写入今日签：多端并发抽签时只有先落库的值生效，其余返回同一签，保证多端一致。
create or replace function public.daily_fortune_draw(p_token text, p_level int)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_level int;
  v_drawn_at timestamptz;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  if p_level is null or p_level < -4 or p_level > 6 then
    return jsonb_build_object('ok', false, 'error', 'invalid_level');
  end if;
  select level, drawn_at into v_level, v_drawn_at
    from "014_core_fortune" where username = v_user for update;
  if found and (v_drawn_at at time zone 'Asia/Shanghai')::date
       = (now() at time zone 'Asia/Shanghai')::date then
    return jsonb_build_object(
      'ok', true, 'level', v_level, 'drawn_at', v_drawn_at, 'created', false
    );
  end if;
  insert into "014_core_fortune" (username, level, drawn_at) values (v_user, p_level, now())
    on conflict (username) do update set level = excluded.level, drawn_at = excluded.drawn_at
    returning level, drawn_at into v_level, v_drawn_at;
  return jsonb_build_object(
    'ok', true, 'level', v_level, 'drawn_at', v_drawn_at, 'created', true
  );
end $$;
grant execute on function public.daily_fortune_draw(text, int) to anon, authenticated;
