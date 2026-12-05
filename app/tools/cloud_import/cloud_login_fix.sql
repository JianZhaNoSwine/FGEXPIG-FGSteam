-- 云端登录修复（第二版）：bcrypt 使用 $2a$ 前缀（pgcrypto 兼容），支持登录名或昵称
create extension if not exists pgcrypto;

update "011_core_accounts" a set password_hash = v.hash
from (values
  ('fgexpig001', '$2a$10$UOdo17Zslf.XD.lJaTeB8uSZVQwyPXrMHjqkb9k955yRcuLG14rdG'),
  ('fgexpig002', '$2a$10$J5k2DtbtoPQp9QSyy8tji.WD6Zm1/5oqvVLktHaObtSv7VJeAs5Xi'),
  ('fgexpig003', '$2a$10$.ekEEA2PexBMO.Ac0jpuV.s9s2CBRTYPHo3apU8i3mxRUrL4hA6iK'),
  ('fgexpig004', '$2a$10$mJ8bq5f9X2JVtQQ.5rJDGOId887.973NjHWOLu/R7zbL/Mjcjutg.'),
  ('fgexpig005', '$2a$10$3uwbNuIn.BEfR.Kxoi5dA.7r0g6mb0eajpQi3h9RgKXlFow4.tDjy'),
  ('fgexpig006', '$2a$10$YpCl6/Xh91gRR3wJRWuLTOgCy62FpyuhjQxFq7oGZbPABnF4B94FW'),
  ('fgexpig007', '$2a$10$jnDtAez4CYCfztTbJWz96OtqdeVazyOXX4HndQQ44Fd.HVi9LWkVm'),
  ('fgexpig008', '$2a$10$pmyeXcpUa/9/am1428TnfubmbEQFzOTjBhXhdvrjywikNBTSpfGqq'),
  ('fgexpig009', '$2a$10$7ejWOohBBRcFLZzcNuqo9O/AOLBhbDs1GkZHrsxGUDCUL8AT1PR8a'),
  ('fgexpig010', '$2a$10$GSAzYCK/RX.rzKzczZQT0uyr7mUAA5DlR74kkMLpJMP7mT4xfK5ai'),
  ('fgexpig011', '$2a$10$GOyz5L052YX1o5YeFZrSSOlBvEixP.nDJU38rUDu38B8Lr2n3qqTG'),
  ('fgexpig012', '$2a$10$K.3HC.LbeOQjGw7lkzo3Cu/UsGMmnEdeE4U1vMjkmbJL0dRAgeJbG'),
  ('fgexpig013', '$2a$10$OEuOHf.n7eEkVOFtKx13weEaHh7LHgJH1QykfdhgEKyy4RjmeotUq'),
  ('fgexpig014', '$2a$10$vH/uFNP4EGY8D4HvEhC0N./nXRklQaP9YivMq6TQdc/P2kxwcyINy'),
  ('fgexpig015', '$2a$10$tlw1/0OhY34iwoXC4DQ5sO6W9wtfdazyTfMCcAu9uJivWnsSg.NlO'),
  ('fgexpig016', '$2a$10$xXgf35Q/iqdi4l9uE5hmAev0MJgavJGgpuJtCNkF5kexF4z8ulY2O'),
  ('fgexpig017', '$2a$10$5IypbfnK6W0ftDD80gP23uYkEkTn2pCCNlJKxzWnXntq4Ve0NmIuu'),
  ('fgexpig018', '$2a$10$.HdKwiRu7jMgAT1AYNofxuy23b029SlCzzT5GIfQ6FKcBwXo8BsHO')
) as v(uid, hash)
where a.user_id = v.uid;

create or replace function public.login(p_user text, p_password text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id text;
  v_hash text;
  v_token text;
begin
  select user_id, password_hash into v_user_id, v_hash
  from "011_core_accounts"
  where status = 'active'
    and (lower(user_id) = lower(trim(p_user)) or nickname = trim(p_user))
  order by case when lower(user_id) = lower(trim(p_user)) then 0 else 1 end
  limit 1;
  if v_user_id is null then
    return jsonb_build_object('ok', false, 'error', 'user');
  end if;
  if v_hash not like '$2%' then
    return jsonb_build_object('ok', false, 'error', 'hash');
  end if;
  if crypt(p_password, v_hash) <> v_hash then
    return jsonb_build_object('ok', false, 'error', 'password');
  end if;
  v_token := encode(gen_random_bytes(32), 'hex');
  insert into "013_core_online"(token_hash, user_id, expires_at)
  values (encode(digest(v_token, 'sha256'), 'hex'), v_user_id, now() + interval '30 days');
  delete from "013_core_online" where expires_at < now();
  return jsonb_build_object('ok', true, 'token', v_token);
end;
$$;
revoke all on function public.login(text, text) from public;
grant execute on function public.login(text, text) to anon, authenticated;

notify pgrst, 'reload schema';
