-- 服务端定时抓取 Fandom「Latest News」，不依赖客户端在线。
-- 北京时间 01:00 / 13:00 = UTC 17:00 / 05:00。
-- 复用现有 vault 凭据 project_url 与 map_service_key（与 map-fallback 同构）。

create extension if not exists pg_cron;
create extension if not exists pg_net;

select cron.unschedule(jobid) from cron.job where jobname = 'news-fetch';

select cron.schedule(
  'news-fetch',
  '0 5,17 * * *',
  $$ select net.http_post(
      url := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url')
             || '/functions/v1/news_fetch',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'apikey', (select decrypted_secret from vault.decrypted_secrets where name = 'map_service_key'),
        'Authorization', 'Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'map_service_key')
      ),
      body := '{}'::jsonb,
      timeout_milliseconds := 180000
    ) as request_id $$
);
