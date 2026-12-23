-- 181_shop_pricehistory：商店打折历史日志（每个商品项一条日志，原名与 112_shop_price 一致）
-- 口径：
--   1) 红名折扣（12/7 ~ 12/15）：按截图合并写法展开为单个版本/DLC，每项一条；
--   2) 当前 112_shop_price 中仍生效的折扣（12/16 ~ 12/31，进行中）；
--   3) discount 为百分比数值（30 = 30%）；price_id 为指向 112_shop_price.id 的外键。

create table if not exists public."181_shop_pricehistory" (
  id bigserial primary key,
  price_id bigint references "112_shop_price"(id) on delete set null,
  activity_id text not null references "111_shop_activities"(id) on delete cascade,
  kind text not null check (kind in ('version', 'dlc')),
  name text not null,
  discount integer not null,
  start_date date not null,
  end_date date not null,
  created_at timestamptz not null default now()
);

create index if not exists idx_181_pricehistory_activity on public."181_shop_pricehistory"(activity_id);
create unique index if not exists uq_181_pricehistory_key
  on public."181_shop_pricehistory"(activity_id, kind, name, start_date, discount);

alter table public."181_shop_pricehistory" enable row level security;
drop policy if exists "public read shop_pricehistory" on public."181_shop_pricehistory";
create policy "public read shop_pricehistory" on public."181_shop_pricehistory" for select using (true);

-- 兼容旧结构：移除无意义的 sort_order，discount 统一为整数
alter table public."181_shop_pricehistory" drop column if exists sort_order;
alter table public."181_shop_pricehistory"
  alter column discount type integer using discount::integer;

delete from public."181_shop_pricehistory";

insert into public."181_shop_pricehistory"
  (activity_id, kind, name, discount, start_date, end_date)
values
  -- 12/7 ~ 12/15（截图红名，展开到每个商品项）
  ('JFES110', 'version', '标准版', 30, '2026-12-07', '2026-12-15'),
  ('JFES110', 'version', '传承版', 30, '2026-12-07', '2026-12-15'),
  ('JFES110', 'version', '终极版', 30, '2026-12-07', '2026-12-15'),
  ('JFES115', 'version', '标准版', 50, '2026-12-07', '2026-12-15'),
  ('JFES115', 'version', '传承版', 50, '2026-12-07', '2026-12-15'),
  ('JFES115', 'version', '终极版', 50, '2026-12-07', '2026-12-15'),
  ('JFES120', 'version', '传承版', 40, '2026-12-07', '2026-12-15'),
  ('JFES130', 'version', '标准版', 25, '2026-12-07', '2026-12-15'),
  ('JFES130', 'version', '豪华版', 25, '2026-12-07', '2026-12-15'),
  ('JFES140', 'version', '标准版', 30, '2026-12-07', '2026-12-15'),
  ('JFES150', 'version', '标准版', 25, '2026-12-07', '2026-12-15'),
  ('JFES160', 'version', '标准版', 35, '2026-12-07', '2026-12-15'),
  ('JFES160', 'dlc', '表情塔', 30, '2026-12-07', '2026-12-15'),
  ('JFES160', 'version', '黄金版', 30, '2026-12-07', '2026-12-15'),
  ('JFES170', 'version', '标准版', 15, '2026-12-07', '2026-12-15'),
  ('JFES175', 'version', '标准版', 10, '2026-12-07', '2026-12-15'),
  ('JFES180', 'version', '标准版', 20, '2026-12-07', '2026-12-15'),
  ('JFES180', 'version', '豪华版', 20, '2026-12-07', '2026-12-15'),
  ('JFES180', 'version', '黄金版', 20, '2026-12-07', '2026-12-15'),
  ('JFES180', 'version', '尊享版', 20, '2026-12-07', '2026-12-15'),
  ('JFES180', 'dlc', '残奥会', 15, '2026-12-07', '2026-12-15'),
  ('JFES180', 'dlc', '马拉松', 15, '2026-12-07', '2026-12-15'),
  ('JFES180', 'dlc', '支持者包', 15, '2026-12-07', '2026-12-15'),
  ('JFES190', 'version', '标准版', 10, '2026-12-07', '2026-12-15'),
  ('JFES190', 'version', '黄金版', 10, '2026-12-07', '2026-12-15'),
  ('JFES190', 'dlc', '生日快乐', 5, '2026-12-07', '2026-12-15'),
  -- 12/16 ~ 12/31（目前进行中）
  ('JFES130', 'dlc', '猪需要背背', 20, '2026-12-16', '2026-12-31'),
  ('JFES160', 'dlc', '支持者包', 25, '2026-12-16', '2026-12-31'),
  ('JFES160', 'version', '支持者版', 30, '2026-12-16', '2026-12-31'),
  ('JFES170', 'dlc', '支持者包', 10, '2026-12-16', '2026-12-31'),
  ('JFES170', 'version', '支持者版', 10, '2026-12-16', '2026-12-31')
on conflict (activity_id, kind, name, start_date, discount) do nothing;

-- 硬关联到 112_shop_price.id（原名精确匹配）
update public."181_shop_pricehistory" e
   set price_id = p.id
  from "112_shop_price" p
 where p.activity_id = e.activity_id
   and p.kind = e.kind
   and p.name = e.name;

notify pgrst, 'reload schema';
