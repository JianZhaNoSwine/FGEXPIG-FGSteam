"""Rename long map names to their short forms across Supabase tables.

Usage:
    python rename_map_names.py --scan
    python rename_map_names.py --apply

The mapping is the user-provided list: "full name，short name".
An empty short name means "already short, leave it alone".
"""

import argparse
import json
import os
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))

# 原名，简称（简称留空 = 已经很短，不改）
RAW = """2026糖豆人拜年纪，拜年纪
2026糖豆人拜年纪 Rehonor，拜年纪-重置
煎炸镇步行街元宵特别版，步行街
煎炸镇步行街 行动重置，步行街-重置
服务器压力测试，压测
布鲁克森庄园事件-上集，庄园-上集
布鲁克森庄园事件-下集，庄园-下集
布鲁克森庄园事件重解版-第一步，庄园-重置-第一步
布鲁克森庄园事件重解版-第二步，庄园-重置-第二步
布鲁克森庄园事件重解版-第三步，庄园-重置-第三步
奥林PIG运动会-第一天，奥运会-第一天
奥林PIG运动会-第二天，奥运会-第二天
奥林PIG运动会-第三天，奥运会-第三天
奥林PIG运动会-第四天，奥运会-第四天
奥林PIG运动会-第五天，奥运会-第五天
奥林PIG运动会-第六天，奥运会-第六天
猪需要背背，猪要背
高手姿态-训练场，高手-训练场
高手姿态-煎炸基，高手-煎炸基
高手姿态-煎炸基绝命危机，高手-煎炸基绝命危机
七七海滩度假计划，海滩
369 Parkour Lv1 Remake，
Colorblind Party，
Happy Everyday，
E33 Mini Games，
Mascot Party，
EASY^ ^，
PEAK GUYS - SHORE，
Let's go，
hi! summer，
飞行棋大作战 但猫猫头，
表情塔，
表情塔-为了奶茶，
表情塔-为了奶茶国际版，
第二代服务器压力测试，压测二
糖豆节-第一赛季网关，糖豆节-网关一
糖豆节-第一赛季网关简单版，糖豆节-网关一简单版
糖豆节-第二赛季网关，糖豆节-网关二
糖豆节-第二赛季网关简单版，糖豆节-网关二简单版
糖豆节-第三赛季网关，糖豆节-网关三
糖豆节-第三赛季网关简单版，糖豆节-网关三简单版
糖豆节-第四赛季网关，糖豆节-网关四
糖豆节-第四赛季网关简单版，糖豆节-网关四简单版
糖豆节-第五赛季网关，糖豆节-网关五
糖豆节-第五赛季网关简单版，糖豆节-网关五简单版
糖豆节-第六赛季网关，糖豆节-网关六
糖豆节-第六赛季网关简单版，糖豆节-网关六简单版
糖豆节-第七赛季网关，糖豆节-网关七
糖豆节-第七赛季网关简单版，糖豆节-网关七简单版
糖豆节-第八赛季网关，糖豆节-网关八
糖豆节-第八赛季网关简单版，糖豆节-网关八简单版
糖豆节-第九赛季网关，糖豆节-网关九
糖豆节-第九赛季网关简单版，糖豆节-网关九简单版
糖豆节-第九赛季网关国际版，糖豆节-网关九国际版
第三代服务器压力测试，压测三
煎炸镇美术馆，美术馆
第四代服务器压力测试，压测四
奥林PIG运动会第二季-开幕式，冬奥会-开幕式
奥林PIG运动会第二季-800m，冬奥会-800m
奥林PIG运动会第二季-蜂窝三项，冬奥会-蜂窝三项
奥林PIG运动会第二季-冰球，冬奥会-冰球
奥林PIG运动会第二季-滑雪，冬奥会-滑雪
奥林PIG运动会第二季-雪橇车，冬奥会-雪橇车
奥林PIG运动会第二季-动态高尔夫，冬奥会-动态高尔夫
奥林PIG运动会第二季-躲避球，冬奥会-躲避球
奥林PIG运动会第二季-低重力游泳，冬奥会-低重力游泳
奥林PIG运动会第二季-二维跨栏，冬奥会-二维跨栏
奥林PIG运动会第二季-风力跳远，冬奥会-风力跳远
奥林PIG运动会第二季-平衡搏击，冬奥会-平衡搏击
奥林PIG运动会第二季-闭幕式，冬奥会-闭幕式
残奥会-缺手，
残奥会-眼瞎，
残奥会-坏脚，
残奥会-色雾，
残奥会-缺手X，
残奥会-眼瞎X，
残奥会-坏脚X，
残奥会-色雾X，
马拉松，
奥林PIG运动会第二季-800m国际版，冬奥会-800m国际版
奥林PIG运动会第二季-DEMO，冬奥会-体验版
不给糖果就小丑导弹，导弹
生日快乐简单版，生日快乐-简单版
生日快乐，生日快乐
生日快乐绝命危机，生日快乐-绝命危机
不给糖果就小丑导弹国际版，导弹-国际版
生日快乐国际版，生日快乐-国际版
不给糖果就小丑导弹-DEMO，导弹-体验版
机械狂欢-雷区，狂欢-雷区
机械狂欢-枪械工厂，狂欢-枪械工厂
机械狂欢-猎鸭游戏，狂欢-猎鸭游戏
机械狂欢-立足之本，狂欢-立足之本
机械狂欢-餐桌礼仪，狂欢-餐桌礼仪
机械狂欢-隧道险境，狂欢-隧道险境
机械狂欢-残骸平台，狂欢-残骸平台
机械狂欢-碎骨者，狂欢-碎骨者
机械狂欢-致命反弹，狂欢-致命反弹
机械狂欢-叉车认证，狂欢-叉车认证
白日梦，"""


def load_mapping():
    mapping = {}
    for line in RAW.splitlines():
        line = line.strip()
        if not line:
            continue
        parts = line.split("，", 1)
        old = parts[0].strip()
        new = parts[1].strip() if len(parts) > 1 else ""
        if not old or not new or old == new:
            continue
        if old in mapping and mapping[old] != new:
            raise ValueError(f"conflicting mapping for {old!r}")
        mapping[old] = new
    return mapping


def load_env():
    env = {}
    with open(os.path.join(HERE, ".env.local"), encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if "=" in line and not line.startswith("#"):
                k, v = line.split("=", 1)
                env[k] = v
    return env


class Supabase:
    def __init__(self):
        env = load_env()
        self.base = env["SUPABASE_URL"].rstrip("/") + "/rest/v1/"
        key = env["SUPABASE_SERVICE_ROLE_KEY"]
        self.headers = {
            "apikey": key,
            "Authorization": "Bearer " + key,
            "Content-Type": "application/json",
        }

    def request(self, method, path, params=None, body=None, extra=None):
        url = self.base + path
        if params:
            url += "?" + urllib.parse.urlencode(params)
        data = json.dumps(body, ensure_ascii=False).encode("utf-8") if body is not None else None
        headers = dict(self.headers)
        if extra:
            headers.update(extra)
        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                raw = resp.read().decode("utf-8")
                return json.loads(raw) if raw else None
        except urllib.error.HTTPError as exc:
            raise RuntimeError(f"{method} {path}: HTTP {exc.code} {exc.read().decode('utf-8')}") from exc

    def tables(self):
        spec = self.request("GET", "")
        return sorted(p.lstrip("/") for p in spec["paths"] if p != "/" and not p.startswith("/rpc/"))

    def all_rows(self, table, page=1000):
        rows = []
        start = 0
        while True:
            batch = self.request("GET", table, {
                "select": "*",
                "limit": str(page),
                "offset": str(start),
            })
            rows.extend(batch)
            if len(batch) < page:
                return rows
            start += page

    def patch(self, table, filters, values):
        return self.request("PATCH", table, filters, values,
                            {"Prefer": "return=minimal"})


TABLES = [
    "011_core_accounts", "111_shop_activities", "211_library_achievements", "231_library_posts",
    "311_commu_resources", "116_shop_reviews", "221_library_schedules",
    "016_core_installers", "017_core_versions", "015_core_logs",
    "232_library_comments", "currency_ledger",
    "251_library_entries", "013_core_online", "241_library_codes",
    "113_shop_content", "112_shop_price",
    "511_others_balance", "351_commu_vip", "012_core_titles",
    "vip_daily_plays",
]


def text_values(value, path=""):
    """Yield (json-path, text) for every string leaf."""
    if isinstance(value, str):
        yield path, value
    elif isinstance(value, dict):
        for k, v in value.items():
            yield from text_values(v, f"{path}.{k}" if path else str(k))
    elif isinstance(value, list):
        for i, v in enumerate(value):
            yield from text_values(v, f"{path}[{i}]" if path else f"[{i}]")


def scan(api, mapping):
    hits = []
    for table in TABLES:
        rows = api.all_rows(table)
        for row in rows:
            for path, text in text_values(row):
                for old, new in mapping.items():
                    if old == text:
                        hits.append((table, path, old, new, row.get("id", "")))
                    elif old in text:
                        hits.append((table, path + " (partial)", old, new, row.get("id", "")))
    print(f"Found {len(hits)} matching value(s):\n")
    for table, path, old, new, rid in hits:
        print(f"  {table:24s} {path:28s} id={rid}")
        print(f"      {old!r} -> {new!r}")
    from collections import Counter
    print("\nBy table:", dict(Counter(h[0] for h in hits)))
    return hits


# Only the two tables the user approved. No other table is touched.
TARGETS = [
    ("241_library_codes", "label"),
    ("113_shop_content", "content_name"),
]


def apply(api, mapping):
    total = 0
    for table, field in TARGETS:
        rows = api.all_rows(table)
        groups = {}
        for row in rows:
            old = row.get(field) or ""
            if old in mapping:
                groups.setdefault(old, []).append(row["id"])
        changed = 0
        for old, new in mapping.items():
            ids = groups.get(old)
            if not ids:
                continue
            # Patch by exact old value; unique(activity_id,label) has no collisions.
            api.patch(table, {field: "eq." + old}, {field: new})
            changed += len(ids)
        print(f"  {table}.{field}: {changed} row(s) renamed")
        total += changed
    print(f"Total renamed: {total}")


def verify(api, mapping):
    ok = True
    for table, field in TARGETS:
        rows = api.all_rows(table)
        left = [r for r in rows if (r.get(field) or "") in mapping]
        print(f"  {table}.{field}: {len(left)} old-name row(s) remain")
        if left:
            ok = False
    print("VERIFY:", "OK" if ok else "FAILED")
    return ok


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--scan", action="store_true")
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--verify", action="store_true")
    args = parser.parse_args()
    mapping = load_mapping()
    print(f"Mapping entries: {len(mapping)}")
    api = Supabase()
    if args.scan:
        print("Tables on server:", len(api.tables()))
        scan(api, mapping)
    elif args.apply:
        apply(api, mapping)
        verify(api, mapping)
    elif args.verify:
        verify(api, mapping)
    else:
        print("Use --scan, --apply or --verify")


if __name__ == "__main__":
    main()
