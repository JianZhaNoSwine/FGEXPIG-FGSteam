-- 免费商品直接入库/出库：客户端用登录令牌调用 library_add / library_remove，
-- 服务端按 sessions 解析 user_id，不给 anon 直接写 "251_library_entries" 的权限。
-- plpgsql 局部变量一律 v_ 前缀。

create or replace function public.library_add(p_token text, p_activity_id text, p_version_name text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  insert into "251_library_entries" (user_id, activity_id, version_name)
  values (v_user, p_activity_id, p_version_name)
  on conflict (user_id, activity_id, version_name) do nothing;
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.library_add(text, text, text) to anon, authenticated;

create or replace function public.library_remove(p_token text, p_activity_id text, p_version_name text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  delete from "251_library_entries"
   where user_id = v_user and activity_id = p_activity_id and version_name = p_version_name;
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.library_remove(text, text, text) to anon, authenticated;
