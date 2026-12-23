-- 251_library_entries 增加入库时间列，并对可精确推理的历史行回填。
--
-- 口径（先执行 cleanup_361_test.sql 删除 12/7 之前的测试消费流水）：
--   1) 251 的写入有三条路径：cart_checkout（伴随 361_commu_zhushi reason='checkout'）、
--      pian_shop_redeem（伴随 371_commu_zhupian）、library_add（免费入库，无消费记录）。
--   2) 清理后若某用户在 361 中恰好有 1 笔 checkout 流水，其 251 条目可唯一关联到
--      该笔 created_at（cart_checkout 与 361 同事务，时间完全一致）。
--      例如 fgexpig013 只有一笔购买记录，其 251 条目可精确回填。
--   3) 多笔 checkout 或免费入库的条目无法精确区分，保持 NULL 表示未知。
--
-- 加列分两步：先加可空无默认列（历史行严格 NULL），再设 default now()（仅对今后 insert 生效）。

alter table public."251_library_entries"
  add column if not exists created_at timestamptz;

alter table public."251_library_entries"
  alter column created_at set default now();

-- 精确回填：有效区间内恰好 1 笔 checkout 的用户。
with single_checkout as (
  select user_id, min(created_at) as paid_at
    from "361_commu_zhushi"
   where reason = 'checkout'
   group by user_id
  having count(*) = 1
)
update public."251_library_entries" e
   set created_at = s.paid_at
  from single_checkout s
 where e.user_id = s.user_id
   and e.created_at is null;

-- fgexpig002 两条库存可按消费顺序精确推理：
--   361 id=30  amount=-119 2026-12-14 15:56:29.57646+00   → 251 id=234 JFES120 传承版
--   361 id=34  amount=-398 2026-12-21 13:13:38.301299+00  → 251 id=245 JFES200 标准版（白日梦）
update public."251_library_entries" e
   set created_at = timestamptz '2026-12-14 15:56:29.57646+00'
 where e.id = 234 and e.user_id = 'fgexpig002' and e.created_at is null;

update public."251_library_entries" e
   set created_at = timestamptz '2026-12-21 13:13:38.301299+00'
 where e.id = 245 and e.user_id = 'fgexpig002' and e.created_at is null;

-- fgexpig007（测试账号）全部 251 条目统一归为 12/7（北京时间 2026-12-07 00:00 = UTC 12-06 16:00）
update public."251_library_entries"
   set created_at = timestamptz '2026-12-06 16:00:00+00'
 where user_id = 'fgexpig007';

-- fgexpig001 / fgexpig011 按 251 自增 id 连续批次 + 361 checkout 时间顺序推理：
-- 时间轴（251 id → 361 checkout）：
--   200–220 fgexpig011(14条) ← 361 id=26 -2754 @ 2026-12-14 15:10:22.489274+00
--   222–229 fgexpig001(6条)  ← 361 id=28 -2749 @ 2026-12-14 15:13:09.697683+00
--   233     fgexpig004       ← 361 id=29 @ 15:19:08；234 fgexpig002 ← id=30 @ 15:56:29
--   235,237,239,240 fgexpig001(4条) ← 361 id=31 -1619 @ 2026-12-17 15:46:10.431184+00
--   243–244 fgexpig011(2条: JFES195+JFES200=596) ← 361 id=33 -596 @ 2026-12-19 10:54:27.814442+00
-- 注：fgexpig011 361 id=27 -701 @ 15:11:55 为历史已删除的重复无效购买，不对应现存 251 行。
update public."251_library_entries"
   set created_at = timestamptz '2026-12-14 15:10:22.489274+00'
 where user_id = 'fgexpig011' and id between 200 and 220 and created_at is null;

update public."251_library_entries"
   set created_at = timestamptz '2026-12-14 15:13:09.697683+00'
 where user_id = 'fgexpig001' and id between 222 and 229 and created_at is null;

update public."251_library_entries"
   set created_at = timestamptz '2026-12-17 15:46:10.431184+00'
 where user_id = 'fgexpig001' and id in (235, 237, 239, 240) and created_at is null;

update public."251_library_entries"
   set created_at = timestamptz '2026-12-19 10:54:27.814442+00'
 where user_id = 'fgexpig011' and id in (243, 244) and created_at is null;

notify pgrst, 'reload schema';
