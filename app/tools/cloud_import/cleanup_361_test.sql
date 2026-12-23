-- 删除 361_commu_zhushi 中 12/7 之前的测试消费流水。
-- 北京时间 2026-12-07 00:00 = UTC 2026-12-06 16:00。
-- 用户确认 12/7 之前的均为测试数据、作废。

delete from public."361_commu_zhushi"
 where created_at < timestamptz '2026-12-06 16:00:00+00'
returning id, user_id, amount, reason, reference, created_at;
