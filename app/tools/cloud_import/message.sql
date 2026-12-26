-- 个人邮箱：自编号、收件人、邮件标题、邮件内容、附赠猪石、附赠猪币、
-- 附赠猪片、附赠补签卡、是否已读（同时代表已归档）、时间戳。
-- 附赠项（猪石/猪币/猪片/补签卡）为 NULL 代表该邮件不赠送该项。
-- 客户端用登录令牌调用 message_list / message_archive；有无附件都是同一个
-- 「已读/领取」按钮，服务端按 is_read 幂等并在首次归档时发放附件。
-- 服务端按 sessions 解析收件人，不给 anon 直接读写表权限。
-- plpgsql 局部变量一律 v_ 前缀。

create table if not exists public."541_others_message" (
  id bigserial primary key,                                   -- 第一列：自编号
  recipient text not null,                                    -- 第二列：收件人
  title text not null,                                        -- 第三列：邮件标题
  content text not null default '',                           -- 第四列：邮件内容
  gift_stone bigint,                                          -- 第五列：附赠猪石（NULL=不送）
  gift_coin bigint,                                           -- 第六列：附赠猪币（NULL=不送）
  gift_makeup_card bigint,                                    -- 附赠补签卡（NULL=不送）
  gift_zhupian bigint,                                        -- 附赠猪片（NULL=不送）
  is_read boolean not null default false,                     -- 是否已读/已归档
  created_at timestamptz not null default now()               -- 时间戳（兼发放时刻）
);
-- 旧版双列状态已废弃：服务端与客户端统一只看 is_read。
alter table public."541_others_message" drop column if exists is_claimed;
-- 已上线的库补齐两列（可空、默认 NULL，不写 0）。
alter table public."541_others_message" add column if not exists gift_makeup_card bigint;
alter table public."541_others_message" add column if not exists gift_zhupian bigint;
alter table public."541_others_message" enable row level security;

-- 读取当前登录用户的邮件列表（按编号倒序，最新在前）。
create or replace function public.message_list(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_items jsonb;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', id, 'title', title, 'content', content,
    'gift_stone', gift_stone, 'gift_coin', gift_coin,
    'gift_zhupian', gift_zhupian, 'gift_makeup_card', gift_makeup_card,
    'is_read', is_read, 'created_at', created_at
  ) order by id desc), '[]'::jsonb)
    into v_items
    from public."541_others_message"
   where recipient = v_user and created_at <= now();
  return jsonb_build_object('ok', true, 'items', v_items);
end $$;
grant execute on function public.message_list(text) to anon, authenticated;

-- 旧版标已读/单独领取函数已被 message_archive 取代。
drop function if exists public.message_read(text, bigint);
drop function if exists public.message_claim(text, bigint);

-- 归档一封邮件：单事务标记已读并发放附件（仅本人、仅已发放邮件）。
-- 重复调用幂等，不会重复发奖。
create or replace function public.message_archive(p_token text, p_id bigint)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text;
  v_stone bigint;
  v_coin bigint;
  v_zhupian bigint;
  v_makeup_card bigint;
  v_read boolean;
begin
  select s.user_id into v_user
    from "013_core_online" s
   where s.token_hash = encode(digest(p_token, 'sha256'), 'hex')
     and s.expires_at > now();
  if v_user is null then
    return jsonb_build_object('ok', false, 'error', 'unauthorized');
  end if;
  select gift_stone, gift_coin, gift_zhupian, gift_makeup_card, is_read
    into v_stone, v_coin, v_zhupian, v_makeup_card, v_read
    from public."541_others_message"
   where id = p_id and recipient = v_user and created_at <= now() for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if v_read then
    return jsonb_build_object('ok', true, 'error', 'archived');
  end if;
  update public."541_others_message" set is_read = true where id = p_id;
  insert into "511_others_balance" (user_id)
    values (v_user) on conflict (user_id) do nothing;
  if v_stone is not null and v_stone > 0 then
    update "511_others_balance" set stone = stone + v_stone, updated_at = now()
      where user_id = v_user;
  end if;
  if v_coin is not null and v_coin > 0 then
    update "511_others_balance" set coin = coin + v_coin, updated_at = now()
      where user_id = v_user;
  end if;
  if v_zhupian is not null and v_zhupian > 0 then
    update "511_others_balance" set zhupian = zhupian + v_zhupian, updated_at = now()
      where user_id = v_user;
  end if;
  if v_makeup_card is not null and v_makeup_card > 0 then
    update "511_others_balance" set makeup_card = makeup_card + v_makeup_card, updated_at = now()
      where user_id = v_user;
  end if;
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.message_archive(text, bigint) to anon, authenticated;

-- 全员邮件：统一发放时刻 2026-12-07 17:00 (UTC+8) = 09:00 UTC。
-- created_at 即发放时刻，未到点的邮件不进入列表、不可归档。
-- 用标题+收件人判重，重复执行不会重复发放。
insert into public."541_others_message"
  (recipient, title, content, gift_stone, gift_coin, created_at)
select a.user_id, '新用户见面礼',
       '欢迎来到FGSteam V4！这是为您准备的见面礼，内含：300猪币，300猪石。您可以点击下方按钮来领取你的奖励。',
       300, 300, timestamptz '2026-12-07 17:00:00+08'
  from "011_core_accounts" a
 where not exists (
   select 1 from public."541_others_message" m
    where m.recipient = a.user_id and m.title = '新用户见面礼'
 );

insert into public."541_others_message"
  (recipient, title, content, gift_stone, gift_coin, created_at)
select a.user_id, '传承奖励发放通知',
       '欢迎来到FGSteam V4！系统已根据您的历史出勤记录并按照首发折扣计算为等价猪石自动发放，您可以在主页面右上角查看当前持有猪石数量。',
       null, null, timestamptz '2026-12-07 17:00:00+08'
  from "011_core_accounts" a
 where not exists (
   select 1 from public."541_others_message" m
    where m.recipient = a.user_id and m.title = '传承奖励发放通知'
 );

insert into public."541_others_message"
  (recipient, title, content, gift_stone, gift_coin, created_at)
select a.user_id, '一百日大促开启通知',
       '为庆祝FGSteam V4的前身奥林PIG运动会官网推出100天，FGSteam V4宣布举行一百日大促，当前超过10个项目正在促销中，促销截止时间12月16日4:00，促销期间使用优惠码fgsteamv4可额外叠加20%优惠。',
       null, null, timestamptz '2026-12-07 17:00:00+08'
  from "011_core_accounts" a
 where not exists (
   select 1 from public."541_others_message" m
    where m.recipient = a.user_id and m.title = '一百日大促开启通知'
 );

insert into public."541_others_message"
  (recipient, title, content, gift_stone, gift_coin, created_at)
select a.user_id, '2026金猪鼻奖投票奖励',
       '感谢参与2026金猪鼻奖投票，原定的奖励为5猪币价值0.5猪元，现已换算为等价值0.5猪元的500猪币，您可以点击下方按钮来领取你的奖励。',
       null, 500, timestamptz '2026-12-07 17:00:00+08'
  from "011_core_accounts" a
 where a.nickname in ('炸鸡','咖啡豆','火锅','躺豆人','miss','彼得','掉线','猪')
   and not exists (
   select 1 from public."541_others_message" m
    where m.recipient = a.user_id and m.title = '2026金猪鼻奖投票奖励'
 );

-- 猪石充值奖励：按付款账户对应到账号，正文保留付款信息的分行；12/7 17:00（UTC+8）发放。
insert into public."541_others_message"
  (recipient, title, content, gift_stone, gift_coin, created_at)
select v.uid, '猪石充值奖励',
       '感谢您对FGSteam V4开发做出的贡献，系统已为您发放充值金额对应的猪石充值奖励，您可以点击下方按钮来领取你的奖励。'
       || chr(10) || v.detail,
       v.stone, null, timestamptz '2026-12-07 17:00:00+08'
  from (values
    ('fgexpig006', 26534,
     '付款账户：FGEXPIG006' || chr(10) || '付款项目：26534猪石' || chr(10) || '付款金额：200.00元' || chr(10) || '付款时间：2026-09-20'),
    ('fgexpig011', 2444,
     '付款账户：FGEXPIG011' || chr(10) || '付款项目：2444猪石' || chr(10) || '付款金额：23.14元' || chr(10) || '付款时间：2026-09-20'),
    ('fgexpig008', 2144,
     '付款账户：FGEXPIG008' || chr(10) || '付款项目：2144猪石' || chr(10) || '付款金额：20.00元' || chr(10) || '付款时间：2026-09-25')
  ) as v(uid, stone, detail)
 where not exists (
   select 1 from public."541_others_message" m
    where m.recipient = v.uid and m.title = '猪石充值奖励' and m.gift_stone = v.stone
 );

-- 2026-12-11 全员通知：会员升级任务调整（无附件，打开详情即自动已读）。
-- 按标题 + 收件人判重，重复执行不会重复发放；created_at = 实际发放时刻。
insert into public."541_others_message"
  (recipient, title, content, gift_stone, gift_coin, created_at)
select a.user_id,
       '关于2026年12月的会员升级任务调整通知',
       '为了确保所有用户的升级体验，现决定将会员升级任务中的签到天数与探索局数进行下调，即为所有用户赠送（限本月）4天+30局，此情况下理论只需最快4天（每日上限5局）即可完成局数任务。',
       null, null, now()
  from "011_core_accounts" a
 where not exists (
   select 1 from public."541_others_message" m
    where m.recipient = a.user_id
      and m.title = '关于2026年12月的会员升级任务调整通知'
 );

-- 2026-12-11 全员通知：会员权益补充说明（无附件，打开详情即自动已读）。
insert into public."541_others_message"
  (recipient, title, content, gift_stone, gift_coin, created_at)
select a.user_id,
       '关于会员权益的补充说明',
       '会员权益的月度专属红包奖励现在统一于半年终与半年终奖一起叠加结算。会员权益的黑胶会员X天奖励与之前保持一致，即通过微信或FGSteam聊天室私聊获取。会员权益的悬赏增益奖励与之前保持一致，即随活动悬赏一并叠加结算。',
       null, null, now()
  from "011_core_accounts" a
 where not exists (
   select 1 from public."541_others_message" m
    where m.recipient = a.user_id
      and m.title = '关于会员权益的补充说明'
 );

-- 2026-12-13 全员通知：一百日大促截止提醒（北京时间 04:00 发放 = 12-12 20:00 UTC）。
-- created_at 为未来时刻，未到点的邮件不进入列表、不可归档；按标题 + 收件人判重。
insert into public."541_others_message"
  (recipient, title, content, gift_stone, gift_coin, created_at)
select a.user_id,
       '一百日大促截止提醒',
       '一百日大促将于3天后结束，届时所有正在促销的项目折扣以及本次大促的优惠码将全部失效，如果你有购物计划未实施，请抓住最后的机会。',
       null, null, timestamptz '2026-12-13 04:00:00+08'
  from "011_core_accounts" a
 where not exists (
   select 1 from public."541_others_message" m
    where m.recipient = a.user_id
      and m.title = '一百日大促截止提醒'
 );

-- 2026-12-13 指定收件人通知：2026年金猪鼻奖称号发放通知（立即发放）。
-- 收件人为参与全程投票的 8 位玩家；按标题 + 收件人判重，无附件（打开详情即自动已读）。
insert into public."541_others_message"
  (recipient, title, content, gift_stone, gift_coin, created_at)
select v.uid,
       '2026年金猪鼻奖称号发放通知',
       '为所有参与FGSteam金猪鼻奖全程投票的玩家补发白银级称号“2026年FGSteam大奖提名委员会”，您可以前往称号选择界面查看你所获得过的称号。',
       null, null, now()
  from (values
    ('fgexpig001'), ('fgexpig004'), ('fgexpig010'), ('fgexpig002'),
    ('fgexpig011'), ('fgexpig003'), ('fgexpig013'), ('fgexpig007')
  ) as v(uid)
 where not exists (
   select 1 from public."541_others_message" m
    where m.recipient = v.uid
      and m.title = '2026年金猪鼻奖称号发放通知'
 );

-- 2026-12-16 全员邮件：后勤补给版本更新奖励（立即发放，带附件）。
-- 附件：100 猪币 / 100 猪石 / 3 补签卡（猪片不送，留 NULL）；正文分行用 chr(10)。
-- 按标题 + 收件人判重，重复执行不会重复发放。
insert into public."541_others_message"
  (recipient, title, content, gift_stone, gift_coin, gift_makeup_card, created_at)
select a.user_id,
       '后勤补给版本更新奖励',
       '更新版本：' || chr(10)
       || 'FGSteam V4 Iron（需升级至Ver.2026-1215-2351及以上）' || chr(10)
       || '更新内容：' || chr(10)
       || '1.自动监管并退回重复且浪费的无效购物：当同时购买同一个游戏的多个版本且含有完全被包含关系的重复版本时，将自动退回无效版本并以最优惠价退回猪石。' || chr(10)
       || '2.提供补签卡支持补签功能：使用1张补签卡可以补签，使用2张补签卡可以完成评论，使用3张补签卡可以完成测评，使用4张补签卡可以完成DLC游玩，使用5张补签卡可以完成本体游玩。' || chr(10)
       || '3.重新设计的社区：对社区首页进行了重新设计，在底部快速切换游戏与资源分类，放大后左右滑动快速切图。对排行榜进行了优化设计，柱形图拼接以渐变显示。对任务与奖励进行了优化设计，展开卡片以查看所有历史的任务，消耗补签卡可以补签或完成对应任务。' || chr(10)
       || '4.修复了部分已知问题：移除了文本大小无障碍功能，优化了部分页面性能。',
       100, 100, 3, now()
  from "011_core_accounts" a
 where not exists (
   select 1 from public."541_others_message" m
    where m.recipient = a.user_id
      and m.title = '后勤补给版本更新奖励'
 );

-- 2026-12-20 全员邮件：后勤补给版本第二部分更新奖励（立即发放，带附件）。
-- 附件：10000 猪片（gift_zhupian=10000，其余 NULL）；正文分行用 chr(10)。
-- 按标题 + 收件人判重，重复执行不会重复发放。
insert into public."541_others_message"
  (recipient, title, content, gift_zhupian, created_at)
select a.user_id,
       '后勤补给版本第二部分更新奖励',
       '更新版本：' || chr(10)
       || 'FGSteam V4 Iron（需升级至Ver.2026-1220-0147及以上）' || chr(10)
       || '更新内容：' || chr(10)
       || '1.货币上限与自动丢弃：猪币/猪片/猪石全部999,990上限，补签卡999上限，超出部分直接丢弃，请合理规划货币管理。' || chr(10)
       || '2.猪片商店开启：使用猪片兑换其他货币，或者近期推出的新游戏的标准版，非标准版与DLC不在兑换商店范围内。' || chr(10)
       || '3.猪片返利：猪片有2个固定获取方式，一是购买游戏获取花费猪石数量的100倍的猪片，二是连续签到达到30天之后每天签到额外获取1000猪片。' || chr(10)
       || '4.预购奖励调整：从2027年1月1日起发售的游戏的预购奖励不再赠送猪石，而是猪片。因猪片商店只存在标准版兑换，所以非标准版与DLC无任何赠送。' || chr(10)
       || '5.会员权益调整：白银会员权益调整为包含1/2/3/4/5补签卡以及黑胶会员X天的福袋，黄金会员权益调整为包含1/3/5猪元与1/1/1滚木的大福袋，福袋使用微信私信的骰子抽取。' || chr(10)
       || '5.修复了部分已知问题：调整了缓存大小上限，优化了部分页面性能。',
       10000, now()
  from "011_core_accounts" a
 where not exists (
   select 1 from public."541_others_message" m
    where m.recipient = a.user_id
      and m.title = '后勤补给版本第二部分更新奖励'
 );

-- 2026-12-21 定向邮件：白日梦预购奖励（10 人，立即发放，带附件）。
-- 附件：398 猪石（gift_stone=398，其余 NULL）；按 nickname 列表选收件人。
-- 按标题 + 收件人判重，重复执行不会重复发放。
insert into public."541_others_message"
  (recipient, title, content, gift_stone, created_at)
select a.user_id,
       '白日梦预购奖励',
       '感谢预购白日梦，您的预购奖励现已发放。',
       398, now()
  from "011_core_accounts" a
 where a.nickname in ('掉线','脆','火锅','咖啡豆','yin','白玉汤','miss','炸鸡','躺豆人','猪')
   and not exists (
     select 1 from public."541_others_message" m
      where m.recipient = a.user_id
        and m.title = '白日梦预购奖励'
   );

-- 2026-12-23 全员邮件：折扣历史版本更新奖励（立即发放，带附件）。
-- 附件：10000 猪片（gift_zhupian=10000，其余 NULL）；正文分行用 chr(10)。
-- 按标题 + 收件人判重，重复执行不会重复发放。
insert into public."541_others_message"
  (recipient, title, content, gift_zhupian, created_at)
select a.user_id,
       '折扣历史版本更新奖励',
       '更新版本：' || chr(10)
       || 'FGSteam V4 Lead（需升级至Ver.2026-1223-1659及以上）' || chr(10)
       || '更新内容：' || chr(10)
       || '1.历史折扣史低查询：在游戏详情页点击愿望单图标左边的折扣历史图标，即可进入折扣历史视图。在此视图下，每个购买选项将追加显示阶梯图来呈现打折历史，阶梯图中也存在购买日期的标点可查看购买日期。' || chr(10)
       || '2.价格标签更新：仅游戏详情页的每个购买选项的价格标签享有此更新，在折扣百分比左边现在会显示新史低、平史低、非史低字样来突出显示本次折扣力度，即无需进入折扣历史视图即可快速了解本次折扣力度。' || chr(10)
       || '3.会员权益补充说明：白银会员每月1日自动抽取福袋，1~5点分别对应1/2/3/4/5张补签卡，6点对应黑胶会员X天或8张补签卡，3天内未私信者自动选择8张补签卡。黄金会员每3/9月1日自动抽取全部大福袋，1/3/5点分别对应1/3/5猪元，2/4/6点都是滚木。以上所有均在微信群内公开用骰子抽取。' || chr(10)
       || '4.修复了部分已知问题。',
       10000, now()
  from "011_core_accounts" a
 where not exists (
   select 1 from public."541_others_message" m
    where m.recipient = a.user_id
      and m.title = '折扣历史版本更新奖励'
 );

-- 2026-12-23 全员邮件：[限定]圣诞礼物邮件奖励（定时 2026-12-24 04:00 北京时间发放，带附件）。
-- 附件：12 猪石 / 240 猪币 / 2500 猪片（gift_makeup_card 为 NULL）；正文分行用 chr(10)。
-- created_at 兼发放时刻，未到点邮件不进入列表、不可归档；按标题 + 收件人判重。
insert into public."541_others_message"
  (recipient, title, content, gift_stone, gift_coin, gift_zhupian, created_at)
select a.user_id,
       '[限定]圣诞礼物邮件奖励',
       '圣诞节快乐！' || chr(10)
       || '已发放奖励12猪石/240猪币/2500猪片，您可以点击下方按钮来领取你的奖励。' || chr(10)
       || '限定：本邮件将于2026年12月31日自动销毁。',
       12, 240, 2500, timestamptz '2026-12-24 04:00:00+08'
  from "011_core_accounts" a
 where not exists (
   select 1 from public."541_others_message" m
    where m.recipient = a.user_id
      and m.title = '[限定]圣诞礼物邮件奖励'
 );

-- 2026-12-24 全员邮件：歌词适配版本更新奖励（立即发放，带附件）。
-- 附件：10000 猪片（gift_zhupian=10000，其余 NULL）；正文分行用 chr(10)。
-- 按标题 + 收件人判重，重复执行不会重复发放。
insert into public."541_others_message"
  (recipient, title, content, gift_zhupian, created_at)
select a.user_id,
       '歌词适配版本更新奖励',
       '更新版本：' || chr(10)
       || 'FGSteam V4 Polonium（需升级至Ver.2026-1224-1926及以上）' || chr(10)
       || '更新内容：' || chr(10)
       || '1.歌词显示：打开“FGSteam>个性设置>启用顶栏歌词显示”的开关，即可在app顶部看见双语歌词显示。' || chr(10)
       || '2.音乐进度控制：当鼠标停在歌词中间时，音乐进度条会代替歌词显示，此时使用鼠标滚轮即可控制音乐的快进与快退。' || chr(10)
       || '3.重大项目架构改动：由于对项目大部分文件夹进行了合并重组，所以本次缓存更新将下载大量的文件。请于绿条更新APP完成后，等待粉条下载缓存完成后，一切尘埃落定之后再重启一遍，之后可登录并正常使用，防止出现登录不断丢失、资源显示异常等情况。' || chr(10)
       || '4.修复了部分已知问题。',
       10000, now()
  from "011_core_accounts" a
 where not exists (
   select 1 from public."541_others_message" m
    where m.recipient = a.user_id
      and m.title = '歌词适配版本更新奖励'
 );
