"""把 fgexpig 的静态数据导入 Supabase（只读站点，不修改 fgexpig）。

用法：
  python tools/cloud_import/import_data.py --dry-run
  # 凭证放在 tools/cloud_import/.env.local（不要提交、不要发到聊天）：
  #   SUPABASE_URL=https://xxxx.supabase.co
  #   SUPABASE_SERVICE_ROLE_KEY=...
  python tools/cloud_import/import_data.py

注意：建表需先在 Supabase SQL Editor 执行 schema.sql；service_role 只能写数据，不能建表。
"""

import argparse
import base64
import hashlib
import json
import os
import re
import sys
from pathlib import Path

import requests

HERE = Path(__file__).resolve().parent
DEFAULT_SITE = Path(r"C:\Users\Hachi\Documents\fgexpig")
DEFAULT_ENV = HERE / ".env.local"
PBKDF2_ITERATIONS = 210_000
WINDOWS_DOWNLOAD_URL = (
    "https://github.com/JianZhaNoSwine/FGEXPIG-FGSteam/"
    "releases/latest/download/latest.exe"
)


def load_env(path: Path) -> None:
    if not path.is_file():
        return
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        os.environ.setdefault(key.strip(), value.strip())


def normalize_release_date(value) -> str:
    """把旧站点的中文发行日期统一成 ISO（YYYY-MM-DD），无法解析的原样保留。"""
    text = str(value or "").strip()
    if not text:
        return ""
    match = re.match(r"^(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日?$", text)
    if not match:
        match = re.match(r"^(\d{4})[-/](\d{1,2})[-/](\d{1,2})$", text)
    if not match:
        return text
    return f"{int(match.group(1)):04d}-{int(match.group(2)):02d}-{int(match.group(3)):02d}"


def load_js(path: Path):
    text = path.read_text(encoding="utf-8")
    index = text.find("= {")
    body = text[index + 2 :] if index >= 0 else text[text.find("{") :]
    return json.loads(body.strip().rstrip(";"))


def hash_password(password: str) -> str:
    salt = os.urandom(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, PBKDF2_ITERATIONS)
    return "pbkdf2_sha256${}${}${}".format(
        PBKDF2_ITERATIONS,
        base64.b64encode(salt).decode(),
        base64.b64encode(digest).decode(),
    )


def chunks(rows, size=200):
    for start in range(0, len(rows), size):
        yield rows[start : start + size]


class Supabase:
    def __init__(self, url: str, key: str):
        self.base = re.sub(r"/rest/v1/?$", "", url.rstrip("/"))
        self.session = requests.Session()
        # 本机环境可能设置了不可用的 HTTP(S) 代理，Supabase 直连。
        self.session.trust_env = False
        self.headers = {
            "apikey": key,
            "Authorization": f"Bearer {key}",
            "Content-Type": "application/json",
        }

    def upsert(self, table, rows, conflict=None, ignore_duplicates=False, return_rows=False):
        if not rows:
            return []
        params = {}
        if conflict:
            params["on_conflict"] = conflict
        mode = "ignore-duplicates" if ignore_duplicates else "merge-duplicates"
        prefer = f"resolution={mode}"
        if return_rows:
            prefer += ",return=representation"
        headers = dict(self.headers)
        headers["Prefer"] = prefer
        out = []
        for batch in chunks(rows):
            response = self.session.post(
                f"{self.base}/rest/v1/{table}",
                params=params,
                headers=headers,
                json=batch,
                timeout=120,
            )
            if response.status_code >= 300:
                raise RuntimeError(f"{table}: HTTP {response.status_code} {response.text[:400]}")
            if return_rows:
                out.extend(response.json())
        return out


def build_payloads(site: Path):
    counts = {}
    warnings = []

    core = load_js(site / "resources" / "core.js")["core"]
    shop_data = load_js(site / "resources" / "shop.js")["shops"]
    libraries = load_js(site / "resources" / "library.js")["libraries"]
    titles = load_js(site / "resources" / "title.js")["titles"]
    vip_path = site / "resources" / "vip.js"
    # 会员月度数据不是必备资源：缺失时跳过对局记录导入，其余数据照常导入。
    vip = load_js(vip_path)["months"] if vip_path.exists() else []
    # 更新日志由元素分配清单维护，不再从旧版 update.js 导入。
    version_rows = json.loads(
        (HERE / "element_versions.json").read_text(encoding="utf-8")
    )
    accounts = load_js(site / "resources" / "account.js")["accounts"]
    # 016 表只写内部版号与官网下载按钮同款链接，不再依赖站点 app-update.json。
    internal_version = (HERE / "VERSION").read_text(encoding="utf-8").strip()

    account_rows = []
    nickname_map = {}
    for row in accounts:
        user_id = str(row.get("user") or "").strip()
        nickname = str(row.get("nick") or user_id).strip()
        if not user_id:
            continue
        password = str(row.get("pass") or "")
        account_rows.append(
            {
                "user_id": user_id,
                "password_hash": hash_password(password) if password else "!disabled",
                "nickname": nickname,
                "avatar_url": f"profile/{nickname}.webp",
                "token_balance": 0,
                "status": "active" if password else "disabled",
            }
        )
        nickname_map[nickname.casefold()] = user_id
        nickname_map[user_id.casefold()] = user_id
    counts["accounts"] = len(account_rows)

    title_rows = []
    for nickname, entries in titles.items():
        user_id = nickname_map.get(str(nickname).casefold())
        if not user_id:
            warnings.append(f"称号找不到账号：{nickname}")
            continue
        for index, entry in enumerate(entries):
            text = str(entry.get("text") or "").strip()
            if not text:
                continue
            title_rows.append(
                {
                    "user_id": user_id,
                    "title_index": index,
                    "level": int(entry.get("lv") or 0),
                    "title_text": text,
                }
            )
    counts["user_titles"] = len(title_rows)

    library_rows = []
    for nickname, library in libraries.items():
        user_id = nickname_map.get(str(nickname).casefold())
        if not user_id:
            warnings.append(f"库存找不到账号：{nickname}")
            continue
        for entry in library.get("entries") or []:
            activity_id = str(entry.get("id") or "").strip()
            version_name = str(entry.get("version") or "").strip()
            if activity_id and version_name:
                library_rows.append(
                    {
                        "user_id": user_id,
                        "activity_id": activity_id,
                        "version_name": version_name,
                    }
                )
    counts["251_library_entries"] = len(library_rows)

    activity_rows = []
    for row in core:
        activity_id = str(row.get("id") or "").strip()
        if not activity_id:
            continue
        activity_rows.append(
            {
                "id": activity_id,
                "name": str(row.get("name") or ""),
                "english_name": str(row.get("englishName") or ""),
                "music": str(row.get("music") or ""),
                "display": int(row.get("display") or 0),
                "developer": str(row.get("developer") or ""),
                "publisher": str(row.get("publisher") or ""),
                "release_date": normalize_release_date(row.get("releaseDate")),
                "tags": row.get("tags") or [],
            }
        )
    counts["activities"] = len(activity_rows)

    resource_rows, schedule_rows, achievement_rows, news_rows = [], [], [], []
    activity_ids = [row["id"] for row in activity_rows]
    activity_dirs = [d for d in activity_ids if (site / "resources" / d).is_dir()]
    for activity_id in activity_dirs:
        folder = site / "resources" / activity_id

        list_path = folder / "list.js"
        if list_path.is_file():
            lists = load_js(list_path)
            # 数据库按顺序写入：普通列表逆序编号在前，星标列表逆序编号接后。
            # 旧客户端按逆序展示，故此处反转索引，使 sort_order 升序即展示顺序。
            ordered_rows = []
            for key in ("lists", "featuredLists"):
                rows = (lists.get(key) or {}).get(activity_id, [])
                for row in reversed(rows):
                    ordered_rows.append(row)
            for sort_order, row in enumerate(ordered_rows):
                resource_rows.append(
                    {
                        "activity_id": activity_id,
                        "file": str(row.get("file") or ""),
                        "title": str(row.get("title") or ""),
                        "category": str(row.get("category") or ""),
                        "sort_order": sort_order,
                    }
                )

        date_path = folder / "date.js"
        if date_path.is_file():
            rows = (load_js(date_path).get("schedules") or {}).get(activity_id, [])
            for index, row in enumerate(rows):
                schedule_rows.append(
                    {
                        "activity_id": activity_id,
                        "date": str(row.get("date") or ""),
                        "text": str(row.get("text") or ""),
                        "sort_order": index,
                    }
                )

        # 动态内容已本地化为 news.txt；数据库只记录文件校验清单。
        news_path = folder / "news.txt"
        if news_path.is_file():
            raw = news_path.read_bytes()
            news_rows.append(
                {
                    "activity_id": activity_id,
                    "file_name": "news.txt",
                    "sha256": hashlib.sha256(raw).hexdigest(),
                    "byte_size": len(raw),
                    "version": 1,
                }
            )

        ach_path = folder / "achievements.js"
        if ach_path.is_file():
            rows = (load_js(ach_path).get("achievements") or {}).get(activity_id, [])
            for index, row in enumerate(rows):
                achievement_rows.append(
                    {
                        "activity_id": activity_id,
                        "rarity": str(row.get("rarity") or ""),
                        "name": str(row.get("name") or ""),
                        "description": str(row.get("desc") or ""),
                        "group_name": str(row.get("group") or ""),
                        "earned": str(row.get("earned") or ""),
                        "sort_order": index,
                    }
                )

    counts["311_commu_resources"] = len(resource_rows)
    counts["221_library_schedules"] = len(schedule_rows)
    counts["231_library_posts"] = len(news_rows)
    counts["211_library_achievements"] = len(achievement_rows)

    item_rows, item_contents, code_rows = [], [], []
    for activity_id, shop in shop_data.items():
        for kind, key in (("version", "versions"), ("dlc", "dlcs")):
            for index, item in enumerate(shop.get(key) or []):
                item_rows.append(
                    {
                        "activity_id": activity_id,
                        "kind": kind,
                        "name": str(item.get("name") or ""),
                        "price": str(item.get("price") or ""),
                        "sort_order": index,
                    }
                )
                for content_index, content in enumerate(item.get("contents") or []):
                    item_contents.append(
                        {
                            "activity_id": activity_id,
                            "kind": kind,
                            "item_index": index,
                            "content_name": str(content),
                            "sort_order": content_index,
                        }
                    )
        for label, code in (shop.get("codes") or {}).items():
            code_rows.append(
                {
                    "activity_id": activity_id,
                    "label": str(label),
                    "code": str(code),
                }
            )
    counts["shop_items"] = len(item_rows)
    counts["shop_item_contents"] = len(item_contents)
    counts["241_library_codes"] = len(code_rows)

    installer_rows = []
    if internal_version:
        installer_rows.append(
            {
                "platform": "windows",
                "version": internal_version,
                "download_url": WINDOWS_DOWNLOAD_URL,
            }
        )
    counts["017_core_versions"] = len(version_rows)
    counts["app_installers"] = len(installer_rows)

    return {
        "counts": counts,
        "warnings": warnings,
        "accounts": account_rows,
        "activities": activity_rows,
        "user_titles": title_rows,
        "251_library_entries": library_rows,
        "311_commu_resources": resource_rows,
        "221_library_schedules": schedule_rows,
        "211_library_achievements": achievement_rows,
        "231_library_posts": news_rows,
        "shop_items": item_rows,
        "shop_item_contents": item_contents,
        "241_library_codes": code_rows,
        "017_core_versions": version_rows,
        "app_installers": installer_rows,
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--site", default=str(DEFAULT_SITE))
    parser.add_argument("--env", default=str(DEFAULT_ENV))
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    load_env(Path(args.env))
    site = Path(args.site)
    payload = build_payloads(site)
    print("待导入行数：")
    for table, count in payload["counts"].items():
        print(f"  {table}: {count}")
    if payload["warnings"]:
        print("警告：")
        for warning in payload["warnings"]:
            print(f"  {warning}")
    if args.dry_run:
        print("dry-run 完成，未连接 Supabase。")
        return

    url = os.environ.get("SUPABASE_URL", "").strip()
    key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", "").strip()
    if not url or not key:
        print("缺少 SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY（放到 tools/cloud_import/.env.local）。")
        sys.exit(2)

    api = Supabase(url, key)
    # 固化表的 018_core_revisions 由数据库触发器自动更新，导入脚本无需写版本号。
    nickname_map = {
        row["nickname"].casefold(): row["user_id"] for row in payload["accounts"]
    }
    nickname_map.update(
        {row["user_id"].casefold(): row["user_id"] for row in payload["accounts"]}
    )

    api.upsert("011_core_accounts", payload["accounts"], conflict="user_id", ignore_duplicates=True)
    api.upsert("111_shop_activities", payload["activities"], conflict="id")
    api.upsert("012_core_titles", payload["user_titles"], conflict="user_id,title_index")
    api.upsert(
        "251_library_entries",
        payload["251_library_entries"],
        conflict="user_id,activity_id,version_name",
    )
    api.upsert(
        "311_commu_resources",
        payload["311_commu_resources"],
        conflict="activity_id,sort_order",
    )
    api.upsert(
        "221_library_schedules",
        payload["221_library_schedules"],
        conflict="activity_id,sort_order",
    )
    api.upsert(
        "211_library_achievements",
        payload["211_library_achievements"],
        conflict="activity_id,sort_order",
    )

    api.upsert(
        "231_library_posts",
        payload["231_library_posts"],
        conflict="activity_id",
    )

    inserted_items = api.upsert(
        "112_shop_price",
        payload["shop_items"],
        conflict="activity_id,kind,sort_order",
        return_rows=True,
    )
    item_ids = {
        (row["activity_id"], row["kind"], row["sort_order"]): row["id"]
        for row in inserted_items
    }
    content_rows = []
    for row in payload["shop_item_contents"]:
        item_id = item_ids.get((row["activity_id"], row["kind"], row["item_index"]))
        if not item_id:
            continue
        content_rows.append(
            {
                "shop_item_id": item_id,
                "content_name": row["content_name"],
                "sort_order": row["sort_order"],
            }
        )
    api.upsert("113_shop_content", content_rows, conflict="shop_item_id,sort_order")
    api.upsert("241_library_codes", payload["241_library_codes"], conflict="activity_id,label")
    api.upsert("017_core_versions", payload["017_core_versions"], conflict="version")
    api.upsert("016_core_installers", payload["app_installers"], conflict="platform,version")
    print("导入完成。")


if __name__ == "__main__":
    main()
