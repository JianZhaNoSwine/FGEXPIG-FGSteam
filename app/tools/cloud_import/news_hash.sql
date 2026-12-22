-- JFES200 白日梦 news.txt 哈希同步到资源库表。
-- 口径：源码原始字节（非 LF 归一化），与用户单独维护的 231 表哈希口径一致
-- （JFES120 此前亦由用户单独指定 sha256/byte_size，不等于 manifest 值）。
-- 源码：resources/JFES200/news.txt，1984 字节，
-- sha256 = f8b18e527f5775951e87376af855e564655c3d8fdb2c7dfec9c1f373af320807

insert into public."231_library_posts"
  (activity_id, file_name, sha256, byte_size, version)
values
  ('JFES200', 'news.txt',
   'f8b18e527f5775951e87376af855e564655c3d8fdb2c7dfec9c1f373af320807',
   1984, 1)
on conflict (activity_id) do update
  set sha256 = excluded.sha256,
      byte_size = excluded.byte_size,
      updated_at = now()
returning activity_id, file_name, sha256, byte_size, version;
