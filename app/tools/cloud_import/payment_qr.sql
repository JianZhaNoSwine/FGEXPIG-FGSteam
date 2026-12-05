-- 收款二维码：图片只存数据库，anon 无直读权限，只能经令牌 RPC 取。
-- 应用方式：Supabase SQL Editor 手动执行（本项目不在构建期自动改库）。
-- 图片数据不写进本文件；执行完本脚本后，用 payment_qr_seed.py 生成本地 INSERT 再单独贴入 SQL Editor。

create table if not exists "362_commu_payment" (
  method text primary key check (method in ('wx', 'zfb')),
  image_base64 text not null,
  sha256 text not null,
  updated_at timestamptz not null default now()
);
alter table "362_commu_payment" enable row level security;
revoke all on "362_commu_payment" from anon, authenticated;
grant select, insert, update, delete on "362_commu_payment" to service_role;

create or replace function public.payment_qr_get(p_token text, p_method text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_image text;
  v_hash text;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  if not exists (select 1 from "011_core_accounts" a where a.user_id = v_user) then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  if p_method is null or p_method not in ('wx', 'zfb') then
    return jsonb_build_object('ok', false, 'error', 'invalid_method');
  end if;
  select image_base64, sha256 into v_image, v_hash
    from "362_commu_payment"
   where method = p_method;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'missing');
  end if;
  return jsonb_build_object('ok', true, 'image', v_image, 'sha256', v_hash);
end $$;
grant execute on function public.payment_qr_get(text, text) to anon, authenticated;
