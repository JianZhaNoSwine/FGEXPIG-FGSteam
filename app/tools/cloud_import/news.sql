-- 542_others_news：Fandom「Latest News」新闻池。
--
-- 数据来源：https://fallguysultimateknockout.fandom.com
--   api.php?action=parse&page=Template:Gamedescription&prop=wikitext
--   解析 ==Latest News:== 下的 ===标题=== 段落，图片经 imageinfo 取直链。
-- 采集：客户端每 12 小时抓一次，经 news_translate Edge Function 翻译中文后，
--       通过 news_upsert RPC 连原文一起写入；所有账号只读。
-- 译文：title_zh / body_zh 只存简体中文；简中/繁中显示中文，其余显示英文原文。
-- 更新：2026-12-11 建立，2026-12-11 增译文两列。

create table if not exists public."542_others_news" (
  id text primary key,
  title text not null,
  body text not null,
  image_url text,
  source_url text,
  rank int not null default 0,
  fetched_at timestamptz not null default now(),
  title_zh text,
  body_zh text,
  read_by jsonb not null default '[]'::jsonb  -- 已读账户 id 数组；只有最新一则维护
);

alter table public."542_others_news" enable row level security;

drop policy if exists "news_public_read" on public."542_others_news";
create policy "news_public_read"
  on public."542_others_news" for select
  to anon, authenticated
  using (true);

-- 客户端不直接写表，统一走 security definer 的 upsert。
revoke all on public."542_others_news" from anon, authenticated;
grant select on public."542_others_news" to anon, authenticated;

create or replace function public.news_upsert(p_items jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    return jsonb_build_object('ok', false, 'count', 0);
  end if;

  insert into public."542_others_news"
    (id, title, body, image_url, source_url, rank, fetched_at, title_zh, body_zh)
  select
    coalesce(nullif(item ->> 'id', ''),
             encode(convert_to(coalesce(item ->> 'title', ''), 'UTF8'), 'hex')),
    coalesce(item ->> 'title', ''),
    coalesce(item ->> 'body', ''),
    nullif(item ->> 'image_url', ''),
    nullif(item ->> 'source_url', ''),
    coalesce((item ->> 'rank')::int, 0),
    coalesce((item ->> 'fetched_at')::timestamptz, now()),
    nullif(item ->> 'title_zh', ''),
    nullif(item ->> 'body_zh', '')
  from jsonb_array_elements(p_items) as item
  on conflict (id) do update set
    title = excluded.title,
    body = excluded.body,
    image_url = excluded.image_url,
    source_url = excluded.source_url,
    rank = excluded.rank,
    fetched_at = excluded.fetched_at,
    -- 译文翻译失败时 excluded 为 null，保留库中已有译文，不覆盖。
    title_zh = coalesce(excluded.title_zh, public."542_others_news".title_zh),
    body_zh = coalesce(excluded.body_zh, public."542_others_news".body_zh);

  return jsonb_build_object('ok', true, 'count', jsonb_array_length(p_items));
end;
$$;

revoke all on function public.news_upsert(jsonb) from public;
grant execute on function public.news_upsert(jsonb) to anon, authenticated;

-- 标记最新一则新闻已读：只写 rank 最小的那一行，旧新闻不维护已读。
-- 令牌鉴权，数组存账户 id；重复调用幂等。
create or replace function public.news_mark_read(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_id text;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  select id into v_id
    from public."542_others_news"
   order by rank asc, id asc
   limit 1;
  if v_id is null then
    return jsonb_build_object('ok', true, 'id', null);
  end if;
  update public."542_others_news"
     set read_by = case
       when read_by ? v_user then read_by
       else read_by || to_jsonb(v_user)
     end
   where id = v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

revoke all on function public.news_mark_read(text) from public;
grant execute on function public.news_mark_read(text) to anon, authenticated;
