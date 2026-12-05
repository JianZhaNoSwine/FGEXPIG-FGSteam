-- 修改密码 RPC：校验会话 + 原密码，更新 bcrypt 哈希并注销其它会话
create or replace function public.change_password(p_token text, p_old text, p_new text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_hash text;
begin
  select user_id into v_user
  from "013_core_online"
  where token_hash = encode(digest(p_token, 'sha256'), 'hex')
    and expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'session');
  end if;
  if p_new is null or trim(p_new) = '' then
    return jsonb_build_object('ok', false, 'error', 'empty');
  end if;
  select password_hash into v_hash from "011_core_accounts" where user_id = v_user;
  if v_hash is null then
    return jsonb_build_object('ok', false, 'error', 'session');
  end if;
  if crypt(p_old, v_hash) <> v_hash then
    return jsonb_build_object('ok', false, 'error', 'old');
  end if;
  update "011_core_accounts"
  set password_hash = crypt(p_new, gen_salt('bf', 10)), updated_at = now()
  where user_id = v_user;
  delete from "013_core_online"
  where user_id = v_user
    and token_hash <> encode(digest(p_token, 'sha256'), 'hex');
  insert into "015_core_logs"(user_id, action, detail)
  values (v_user, 'change_password', '{}'::jsonb);
  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.change_password(text, text, text) from public;
grant execute on function public.change_password(text, text, text) to anon, authenticated;

notify pgrst, 'reload schema';
