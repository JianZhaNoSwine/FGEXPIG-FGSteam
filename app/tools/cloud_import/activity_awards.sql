-- FGSteam 活动宣传图（在 Supabase SQL Editor 执行；每条语句单行）
-- 四列：自编号 / 活动代号 / 宣传图名字 / 该活动内排序顺序。
-- 图片落盘路径：resources/<活动代号>/awards/<宣传图名字>。
create table if not exists "115_shop_awards" ( id bigserial primary key, activity_id text not null references "111_shop_activities"(id) on delete cascade, file text not null, sort_order integer not null default 0, unique(activity_id, sort_order) );
alter table "115_shop_awards" enable row level security;
drop policy if exists "public read activity_awards" on "115_shop_awards";
create policy "public read activity_awards" on "115_shop_awards" for select using (true);
grant select on "115_shop_awards" to anon, authenticated;
notify pgrst, 'reload schema';
