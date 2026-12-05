-- Plugin catalog shown on the community-style plugin card.
-- Columns: id (self-increment), category, code, name, author, version, updated_at.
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

-- Public read-only catalog: no token is required, anon cannot read the table directly.
create or replace function public.plugins_list()
returns jsonb language sql security definer
set search_path = public, extensions as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', id,
    'category', category,
    'code', code,
    'name', name,
    'author', author,
    'version', version,
    'updated_at', updated_at
  ) order by id asc), '[]'::jsonb)
  from public."411_plugins_list";
$$;
grant execute on function public.plugins_list() to anon, authenticated;

-- Seed catalog. 「小游戏」is the only game entry; all other entries are plugins.
insert into public."411_plugins_list" (category, code, name, author, version, updated_at) values
  ('插件', 'draw', '抽签', 'FGSteam团队', '1.5.0', '2026-12-01'),
  ('插件', 'gacha', '抽卡', 'FGSteam团队', '1.2.1', '2026-12-01'),
  ('小游戏', 'jfes110game', '打地鼠', '2026糖豆人拜年纪制作组', '1.2.2', '2026-12-01'),
  ('插件', 'livetip', '直播提示', 'FGSteam团队', '2.1.11', '2026-12-01'),
  ('插件', 'zhubiao', '猪标', '苏沐沐_Official、杰某official', '1.6.0', '2026-12-01')
on conflict (code) do update set
  category = excluded.category,
  name = excluded.name,
  author = excluded.author,
  version = excluded.version,
  updated_at = excluded.updated_at;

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
