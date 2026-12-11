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
  body_zh text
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
