-- 016_core_installers: 只保留 id / platform / version / download_url。
-- 在 Supabase SQL Editor 执行；version 为 AppVersion.code（14 位内部版号）。

alter table "016_core_installers" drop column if exists sha256;
alter table "016_core_installers" drop column if exists size_bytes;
alter table "016_core_installers" drop column if exists published_at;

insert into "016_core_installers" (platform, version, download_url)
values (
  'windows',
  '20261205121541',
  'https://github.com/JianZhaNoSwine/FGEXPIG-FGSteam/releases/latest/download/latest.exe'
)
on conflict (platform, version) do update
set download_url = excluded.download_url;

-- 验证：
-- select id, platform, version, download_url from "016_core_installers" order by version desc;
