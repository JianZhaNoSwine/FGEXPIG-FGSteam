-- JFES200 白日梦 news.txt 哈希同步到资源库表。
-- 口径：源码原始字节（非 LF 归一化），与用户单独维护的 231 表哈希口径一致
-- （JFES120 此前亦由用户单独指定 sha256/byte_size，不等于 manifest 值）。
-- 源码：resources/JFES200/news.txt，1983 字节，
-- sha256 = e7dbea1ef642af2a0a6a3ddf5be0c4e354c595f44ac191dffc025dfffbc53c79

insert into public."231_library_posts"
  (activity_id, file_name, sha256, byte_size, version)
values
  ('JFES200', 'news.txt',
   'e7dbea1ef642af2a0a6a3ddf5be0c4e354c595f44ac191dffc025dfffbc53c79',
   1983, 1)
on conflict (activity_id) do update
  set sha256 = excluded.sha256,
      byte_size = excluded.byte_size,
      updated_at = now()
returning activity_id, file_name, sha256, byte_size, version;
