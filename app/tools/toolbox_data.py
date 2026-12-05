import calendar
import json
import re
from datetime import date
from pathlib import Path


def read_text(path):
    with open(path, "r", encoding="utf-8", newline=None) as handle:
        return handle.read()


def write_data_file(path, relative_path, fragment):
    payload = json.dumps(fragment, ensure_ascii=False, indent=2)
    payload = payload.replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")
    content = (
        "(window.FGEXPIG_DATA_FILES = window.FGEXPIG_DATA_FILES || {})["
        + json.dumps(relative_path)
        + "] = "
        + payload
        + ";\n"
    )
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8", newline="\n")


def strip_bom(text):
    return text[1:] if text.startswith("\ufeff") else text


def split_lines(text):
    return re.split(r"\r?\n", text)


def trim(value):
    return str(value).strip()


def core_text(value):
    if value is None:
        return ""
    return re.sub(r"\r?\n", " ", str(value)).strip()


def core_tags(value):
    if isinstance(value, list):
        return [core_text(item) for item in value if core_text(item)]
    return [part.strip() for part in re.split(r"[，,、]", str(value or "")) if part.strip()]


def core_display(value):
    if value is None or value == "":
        return 1
    if value is False:
        return 0
    if value is True:
        return 1
    normalized = str(value).strip().lower()
    if normalized == "11":
        return 11
    if normalized in {"0", "false", "否"}:
        return 0
    return 1


def normalize_core_row(row):
    row = row or {}
    row_id = core_text(row.get("id"))
    if not row_id:
        return None
    if "display" in row:
        display_value = row.get("display")
    elif row.get("defaultSelected") is True:
        display_value = 11
    else:
        display_value = row.get("held")
    display = core_display(display_value)
    return {
        "id": row_id,
        "name": core_text(row.get("name") or row.get("title")),
        "englishName": core_text(row.get("englishName") or row.get("nameEn") or row.get("enName")),
        "music": core_text(row.get("music")),
        "held": display != 0,
        "display": display,
        "defaultSelected": display == 11,
        "developer": core_text(row.get("developer")),
        "publisher": core_text(row.get("publisher")),
        "releaseDate": core_text(row.get("releaseDate")),
        "tags": core_tags(row.get("tags")),
    }


def normalize_core_rows(rows):
    if not isinstance(rows, list):
        rows = [rows] if rows else []
    return [row for row in (normalize_core_row(item) for item in rows) if row]


def core_row_from_legacy_line(line):
    parts = [part.strip() for part in re.split(r"[，,]", str(line))]
    if len(parts) < 3 or not parts[0]:
        return None
    display = 1
    music_parts = parts[2:]
    if parts[-1] in {"0", "1", "11"}:
        display = int(parts[-1])
        music_parts = parts[2:-1]
    return normalize_core_row({
        "id": parts[0],
        "name": parts[1],
        "music": "，".join(music_parts),
        "display": display,
    })


def core_row_from_block(block):
    lines = [line.strip() for line in split_lines(block) if line.strip()]
    if not lines:
        return None
    row_id = re.sub(r"^活动ID\s*[：:]\s*", "", lines[0]).strip()
    if not row_id:
        return None
    row = {
        "id": row_id,
        "name": "",
        "englishName": "",
        "music": "",
        "held": True,
        "display": 1,
        "developer": "",
        "publisher": "",
        "releaseDate": "",
        "tags": [],
    }
    for line in lines[1:]:
        match = re.match(
            r"^(中文名|英文名|音乐|显示|开发商|发行商|发行日期|标签)\s*[：:]\s*(.*)$",
            line,
        )
        if not match:
            continue
        key, value = match.group(1), match.group(2).strip()
        if key == "中文名":
            row["name"] = value
        elif key == "英文名":
            row["englishName"] = value
        elif key == "音乐":
            row["music"] = value
        elif key == "显示":
            row["display"] = core_display(value)
        elif key == "开发商":
            row["developer"] = value
        elif key == "发行商":
            row["publisher"] = value
        elif key == "发行日期":
            row["releaseDate"] = value
        elif key == "标签":
            row["tags"] = core_tags(value)
    return normalize_core_row(row)


def core_rows_from_txt(text):
    content = strip_bom(text).strip()
    if not content:
        return []
    blocks = re.split(r"\n\s*\n", content)
    block_format = any(
        any(
            re.match(r"^(中文名|英文名|音乐|显示|开发商|发行商|发行日期|标签)\s*[：:]", line.strip())
            for line in split_lines(block)
        )
        for block in blocks
    )
    if block_format:
        return normalize_core_rows([row for row in (core_row_from_block(block) for block in blocks) if row])
    rows = []
    for line in split_lines(content):
        line = line.strip()
        if not line:
            continue
        row = core_row_from_legacy_line(line)
        if row:
            rows.append(row)
    return normalize_core_rows(rows)


def shop_text(value):
    if value is None:
        return ""
    return re.sub(r"\r?\n", " ", str(value)).strip()


def shop_content_list(value):
    if isinstance(value, list):
        return [shop_text(item) for item in value if shop_text(item)]
    return [part.strip() for part in re.split(r"[，,]", str(value or "")) if part.strip()]


def normalize_shop_items(items):
    if not isinstance(items, list):
        return []
    result = []
    for item in items:
        item = item or {}
        normalized = {
            "name": shop_text(item.get("name")),
            "price": re.sub(r"^￥\s*", "", shop_text(item.get("price"))),
            "contents": shop_content_list(item.get("contents")),
        }
        if normalized["name"]:
            result.append(normalized)
    return result


def normalize_shop_codes(codes):
    if not isinstance(codes, dict):
        return {}
    result = {}
    for key, value in codes.items():
        normalized = shop_text(key)
        if normalized:
            result[normalized] = shop_text(value)
    return result


def normalize_shop_record(row):
    row = row or {}
    return {
        "versions": normalize_shop_items(row.get("versions")),
        "dlcs": normalize_shop_items(row.get("dlcs") or row.get("dlc")),
        "codes": normalize_shop_codes(row.get("codes")),
    }


def shop_rows_from_txt(text):
    content = strip_bom(text).strip()
    if not content:
        return []
    rows = []
    for block in re.split(r"\n\s*\n", content):
        lines = [line.strip() for line in split_lines(block) if line.strip()]
        if not lines:
            continue
        row_id = lines.pop(0)
        if not row_id:
            continue
        versions, dlcs, codes = [], [], {}
        for line in lines:
            purchase = re.match(r"^(.+?)\s*￥\s*([^：:]*)\s*[：:]\s*(.*)$", line)
            if purchase:
                item = {
                    "name": purchase.group(1).strip(),
                    "price": purchase.group(2).strip().lstrip("￥").strip(),
                    "contents": shop_content_list(purchase.group(3)),
                }
                (versions if item["name"].endswith("版") else dlcs).append(item)
                continue
            sep = re.search(r"[：:]", line)
            if not sep:
                continue
            name = line[:sep.start()].strip()
            if name:
                codes[name] = line[sep.end():].strip()
        rows.append({"id": row_id, "versions": versions, "dlcs": dlcs, "codes": codes})
    return rows


def library_text(value):
    if value is None:
        return ""
    return re.sub(r"\r?\n", " ", str(value)).strip()


def library_key(name):
    return library_text(name).lower()


def normalize_library_record(row):
    row = row or {}
    source = row if isinstance(row, list) else (row.get("entries") or [])
    entries = []
    for entry in source:
        entry = entry or {}
        normalized = {
            "id": library_text(entry.get("id")),
            "version": library_text(entry.get("version")),
        }
        if normalized["id"] and normalized["version"]:
            entries.append(normalized)
    return {"name": library_text(row.get("name") if isinstance(row, dict) else ""), "entries": entries}


def library_rows_from_txt(text):
    rows = []
    for line in split_lines(strip_bom(text)):
        line = line.strip()
        if not line:
            continue
        parts = [part.strip() for part in re.split(r"[，,]", line)]
        name = parts.pop(0) if parts else ""
        if not name:
            continue
        entries = []
        for part in parts:
            match = re.match(r"^([A-Za-z]+\d+)(.+)$", part)
            if match:
                entries.append({"id": match.group(1), "version": match.group(2)})
        rows.append({"name": name, "entries": entries})
    return rows


def account_text(value):
    return "" if value is None else str(value).strip()


def normalize_account_row(row):
    row = row or {}
    user = account_text(row.get("user"))
    if not user:
        return None
    return {
        "nick": account_text(row.get("nick")),
        "user": user,
        "pass": account_text(row.get("pass")),
    }


def normalize_account_rows(rows):
    if not isinstance(rows, list):
        rows = [rows] if rows else []
    return [row for row in (normalize_account_row(item) for item in rows) if row]


def account_rows_from_txt(text):
    rows = []
    for line in split_lines(text):
        line = line.strip()
        if not line:
            continue
        parts = [part.strip() for part in re.split(r"[，,]", line)]
        if len(parts) >= 3 and parts[1]:
            rows.append({
                "nick": parts[0],
                "user": parts[1],
                "pass": parts[2],
            })
    return normalize_account_rows(rows)


def normalize_title_level(value):
    raw = str(value).strip().upper()
    if raw in {"P1", "P2"}:
        return raw
    try:
        level = int(raw)
    except ValueError:
        return 1
    return max(1, min(7, level))


def title_map_from_txt(text):
    result = {}
    for line in split_lines(text):
        line = line.strip()
        if not line:
            continue
        parts = [part.strip() for part in re.split(r"[，,]", line)]
        nick = parts[0] if parts else ""
        if not nick:
            continue
        titles = []
        for segment in parts[1:]:
            if not segment:
                continue
            match = re.match(r"^\[([Pp][12]|\d+)\]\s*(.*)$", segment)
            if not match:
                continue
            level = normalize_title_level(match.group(1))
            title_text = match.group(2).strip()
            titles.append({
                "lv": level,
                "text": title_text,
                "raw": "[" + str(level) + "]" + title_text,
            })
        result[nick] = titles
    return result


def update_entries_from_txt(text):
    entries = []
    current = None
    for raw in text.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
        line = re.sub(r"\s+$", "", raw)
        if not line.strip():
            current = None
            continue
        if current is None:
            current = {"version": line.strip(), "content": []}
            entries.append(current)
        else:
            current["content"].append(line)
    return entries


def decode_review_escapes(value):
    text = "" if value is None else str(value)
    if "\\" not in text:
        return text
    result = []
    index = 0
    while index < len(text):
        char = text[index]
        if char != "\\":
            result.append(char)
            index += 1
            continue
        nxt = text[index + 1] if index + 1 < len(text) else ""
        if nxt == "n":
            result.append("\n")
            index += 2
        elif nxt == "t":
            result.append("\t")
            index += 2
        elif nxt == "\\":
            result.append("\\")
            index += 2
        else:
            result.append(char)
            index += 1
    return "".join(result)


def parse_review_rows(lines):
    rows = []
    for line in lines or []:
        line = str(line).strip()
        if not line:
            continue
        sep = re.search(r"[：:,，]", line)
        if not sep:
            continue
        org = line[:sep.start()].strip()
        rest = line[sep.end():].strip()
        sep2 = re.search(r"[：:,，]", rest)
        if sep2:
            score = rest[:sep2.start()].strip()
            review_text = decode_review_escapes(rest[sep2.end():]).strip()
        else:
            score = rest
            review_text = ""
        if org:
            rows.append({"org": org, "score": score, "text": review_text})
    return rows


def parse_review_txt(text):
    lines = split_lines(strip_bom(text))
    if not any(re.match(r"^\\?---\s*$", line.strip()) for line in lines):
        return parse_review_rows(lines)
    groups = []
    block = []

    def append_group():
        nonlocal block
        current = list(block)
        block = []
        while current and not str(current[0]).strip():
            current.pop(0)
        if not current:
            return
        category = str(current.pop(0)).strip()
        rows = parse_review_rows(current)
        if category and rows:
            groups.append({"name": category, "reviews": rows})

    for line in lines:
        if re.match(r"^\\?---\s*$", line.strip()):
            append_group()
        else:
            block.append(line)
    append_group()
    return groups if groups else parse_review_rows(lines)


ACHV_RANK_ALIASES = {
    # 2026-11-22 成就稀有度改名：幻彩→彩杯、青铜→铜杯、白银→银杯、其余→金杯。
    "彩": "彩杯", "彩虹": "彩杯", "幻彩": "彩杯", "彩杯": "彩杯", "白金": "彩杯",
    "黑": "金杯", "黑金": "金杯", "紫金": "金杯", "铂": "金杯", "铂金": "金杯",
    "金": "金杯", "黄金": "金杯", "金杯": "金杯",
    "银": "银杯", "白银": "银杯", "银杯": "银杯",
    "铜": "铜杯", "青铜": "铜杯", "铜杯": "铜杯",
}


def normalize_achv_rarity(value):
    key = str(value or "").strip()
    return ACHV_RANK_ALIASES.get(key) or key or "铜杯"


def parse_achv_txt(text):
    rows = []
    current_group = ""
    for line in split_lines(text):
        line = line.strip()
        if not line:
            continue
        group_match = re.match(r"^《([^》]+)》\s*(.*)$", line)
        if group_match:
            current_group = group_match.group(1).strip()
            line = group_match.group(2).strip()
            if not line:
                continue
        rarity, name = "", line
        rarity_match = re.match(r"^\[([^\]]+)\]\s*(.*)$", line)
        if rarity_match:
            rarity = rarity_match.group(1).strip()
            name = rarity_match.group(2)
        sep = re.search(r"[：:]", name)
        desc = ""
        if sep:
            desc = name[sep.end():].strip()
            name = name[:sep.start()].strip()
        if name:
            rows.append({
                "rarity": normalize_achv_rarity(rarity),
                "name": name,
                "desc": desc,
                "group": current_group,
                "earned": True,
            })
    return rows


def schedule_text(value):
    return "" if value is None else str(value).strip()


def resource_date_object(value):
    match = re.match(r"^(\d{4})\s*(?:年|[/-])\s*(\d{1,2})\s*(?:月|[/-])\s*(\d{1,2})\s*日?", str(value or ""))
    if not match:
        return None
    year, month, day = (int(match.group(1)), int(match.group(2)), int(match.group(3)))
    try:
        return date(year, month, day)
    except ValueError:
        return None


def resource_date_key(value):
    return f"{value.year:04d}-{value.month:02d}-{value.day:02d}"


def normalize_schedule_rows(rows):
    result = []
    for row in rows or []:
        row = row or {}
        parsed = resource_date_object(row.get("date") or row.get("key"))
        if not parsed:
            continue
        result.append({
            "date": resource_date_key(parsed),
            "text": schedule_text(row.get("text") if row.get("text") is not None else row.get("schedule")),
        })
    return sorted(result, key=lambda item: item["date"])


def parse_resource_date_txt(text):
    rows = []
    for line in split_lines(text):
        raw = line.strip()
        if not raw:
            continue
        match = re.match(
            r"^\[?\s*(\d{4})\s*[/-]\s*(\d{1,2})\s*[/-]\s*(\d{1,2})\s*\]?\s*(.*)$",
            raw,
        )
        if not match:
            continue
        year, month, day = int(match.group(1)), int(match.group(2)), int(match.group(3))
        try:
            parsed = date(year, month, day)
        except ValueError:
            continue
        value = re.sub(r"^\s*[：:，,、-]\s*", "", match.group(4))
        rows.append({"date": resource_date_key(parsed), "text": schedule_text(value)})
    return normalize_schedule_rows(rows)


def resource_picture_name(value):
    name = str(value or "").strip()
    if not name or name.startswith("#") or "/" in name or "\\" in name:
        return ""
    if not re.search(r"\.(?:png|jpe?g|gif|webp)$", name, re.I):
        name += ".png"
    return name


def normalize_resource_list_rows(rows):
    result = []
    for row in rows or []:
        row = row or {}
        file_name = resource_picture_name(
            row.get("file") if row.get("file") is not None else (row.get("name") or row.get("filename"))
        )
        if not file_name:
            continue
        result.append({
            "file": file_name,
            "title": "" if row.get("title") is None else str(row.get("title")).strip(),
            "category": "" if row.get("category") is None else str(row.get("category")).strip(),
        })
    return result


def parse_resource_list_rows(lines):
    rows = []
    for line in lines or []:
        raw = str(line or "").strip()
        if not raw or raw.startswith("#"):
            continue
        parts = re.split(r"[，,]", raw)
        if len(parts) < 2:
            continue
        file_name = resource_picture_name(parts.pop(0))
        if not file_name:
            continue
        rows.append({
            "file": file_name,
            "title": str(parts.pop(0) if parts else "").strip(),
            "category": "，".join(parts).strip(),
        })
    return rows


def parse_resource_list_txt(text):
    groups, current = [], []
    for line in split_lines(text or ""):
        raw = line.strip()
        if raw.startswith("#"):
            continue
        if not raw:
            if current:
                groups.append(current)
                current = []
            continue
        current.append(raw)
    if current:
        groups.append(current)
    featured_lines = [line for group in groups[1:] for line in group]
    return {
        "rows": parse_resource_list_rows(groups[0] if groups else []),
        "featured": parse_resource_list_rows(featured_lines),
    }


def normalize_hotspot_comment(row):
    if isinstance(row, str):
        text = row.strip()
        sep = re.search(r"[：:]", text)
        if sep and sep.start() > 0:
            return {"name": text[:sep.start()].strip(), "text": text[sep.end():].strip(), "replies": []}
        return {"name": "匿名", "text": text, "replies": []}
    row = row or {}
    return {
        "name": str(row.get("name") or row.get("author") or row.get("nick") or "匿名").strip(),
        "text": str(row.get("text") or row.get("content") or row.get("body") or ""),
        "replies": [normalize_hotspot_comment(item) for item in (row.get("replies") or []) if isinstance(item, (dict, str))],
    }


def normalize_hotspot_post(row, index):
    row = row or {}
    comments = [normalize_hotspot_comment(item) for item in (row.get("comments") or []) if isinstance(item, (dict, str))]
    count = row.get("commentCount")
    try:
        count = float(count)
    except (TypeError, ValueError):
        count = 0
    return {
        "id": str(row.get("id") or f"hotspot-{index}"),
        "title": str(row.get("title") or row.get("name") or f"热点 {index + 1}").strip(),
        "time": str(row.get("time") or row.get("date") or "").strip(),
        "content": str(row.get("content") or row.get("text") or row.get("body") or ""),
        "comments": comments,
        "commentCount": int(count) if count and count >= 0 else 0,
    }


def normalize_hotspot_posts(rows):
    if not isinstance(rows, list):
        rows = [rows] if rows else []
    result = []
    for index, row in enumerate(rows):
        post = normalize_hotspot_post(row, index)
        if post["title"] or post["content"] or post["comments"]:
            result.append(post)
    return result


def hotspot_comment_indent(line):
    tabs = spaces = 0
    for char in line:
        if char == "\t":
            tabs += 1
        elif char == " ":
            spaces += 1
        else:
            break
    return tabs + -(-spaces // 4)


def hotspot_comment_from_line(line):
    raw = re.sub(r"^[\t ]+", "", str(line or "")).strip()
    if not raw:
        return None
    sep = re.search(r"[：:]", raw)
    if sep and sep.start() > 0:
        comment = normalize_hotspot_comment({
            "name": raw[:sep.start()].strip(),
            "text": raw[sep.end():].strip(),
            "replies": [],
        })
    else:
        comment = normalize_hotspot_comment(raw)
    return {"level": hotspot_comment_indent(line), "comment": comment}


def build_hotspot_comment_tree(rows):
    roots, stack, base = [], [], None
    for entry in rows:
        level = max(0, int(entry.get("level") or 0))
        comment = entry.get("comment")
        if not comment:
            continue
        if base is None:
            base = level
        depth = max(0, level - base)
        if depth == 0:
            roots.append(comment)
            stack = [comment]
            continue
        while len(stack) > depth:
            stack.pop()
        if not stack:
            roots.append(comment)
            stack = [comment]
            continue
        stack[-1]["replies"].append(comment)
        stack.append(comment)
    return roots


def parse_news_txt(text):
    lines = strip_bom(text).replace("\r\n", "\n").replace("\r", "\n").split("\n")
    posts, current, mode = [], None, "idle"

    def finish():
        nonlocal current, mode
        if not current:
            return
        current["comments"] = build_hotspot_comment_tree(current.get("commentRows") or [])
        current["content"] = re.sub(r"\n+$", "", "\n".join(current.get("contentLines") or []))
        posts.append(normalize_hotspot_post(current, len(posts)))
        current, mode = None, "idle"

    for line in lines:
        if re.match(r"^\d{4}/\d{1,2}/\d{1,2}/\d{1,2}:\d{2}$", line.strip()):
            finish()
            current = {"time": line.strip(), "title": "", "contentLines": [], "commentRows": []}
            mode = "title"
            continue
        if current is None:
            continue
        value = line.strip()
        if mode == "title":
            if value:
                current["title"] = value
                mode = "content-marker"
        elif mode == "content-marker":
            if value == "---":
                mode = "content"
        elif mode == "content":
            if value == "---":
                mode = "comments"
            else:
                current["contentLines"].append(line)
        elif mode == "comments" and value:
            entry = hotspot_comment_from_line(line)
            if entry:
                current["commentRows"].append(entry)
    finish()
    return normalize_hotspot_posts(posts)


def normalize_hotspot_points(rows):
    seen, result = set(), []
    for row in rows or []:
        value = str(row or "").strip()
        if value and value not in seen:
            seen.add(value)
            result.append(value)
    return result


def parse_hotspot_points(text):
    return normalize_hotspot_points(re.split(r"[\r\n，,、;；]+", str(text or "")))


def activity_fragment(key, activity_id, rows, normalize=None):
    return {key: {activity_id: normalize(rows) if normalize else rows}}


def build_fragment(kind, activity_id, text):
    activity_id = str(activity_id or "").strip()
    if kind == "core":
        return "resources/core.js", {"core": normalize_core_rows(core_rows_from_txt(text))}
    if kind == "shop":
        shops = {}
        for row in shop_rows_from_txt(text):
            record = normalize_shop_record(row)
            if row.get("id"):
                shops[row["id"]] = record
        return "resources/shop.js", {"shops": shops}
    if kind == "library":
        libraries = {}
        for record in library_rows_from_txt(text):
            normalized = normalize_library_record(record)
            key = library_key(normalized["name"])
            if key:
                libraries[key] = normalized
        return "resources/library.js", {"libraries": libraries}
    if kind == "account":
        return "resources/account.js", {"accounts": normalize_account_rows(account_rows_from_txt(text))}
    if kind == "title":
        return "resources/title.js", {"titles": title_map_from_txt(text)}
    if kind == "update":
        return "resources/update.js", {"updates": update_entries_from_txt(text)}
    if kind == "review":
        return f"resources/{activity_id}/review.js", activity_fragment("reviews", activity_id, parse_review_txt(text))
    if kind == "achievements":
        return f"resources/{activity_id}/achievements.js", activity_fragment("achievements", activity_id, parse_achv_txt(text))
    if kind == "schedule":
        return f"resources/{activity_id}/date.js", activity_fragment("schedules", activity_id, parse_resource_date_txt(text))
    if kind == "list":
        parsed = parse_resource_list_txt(text)
        fragment = activity_fragment("lists", activity_id, parsed["rows"], normalize_resource_list_rows)
        fragment["featuredLists"] = {activity_id: normalize_resource_list_rows(parsed["featured"])}
        return f"resources/{activity_id}/list.js", fragment
    if kind == "news":
        return f"resources/{activity_id}/news.js", activity_fragment("hotspots", activity_id, parse_news_txt(text))
    if kind == "points":
        return f"resources/{activity_id}/points.js", activity_fragment("points", activity_id, parse_hotspot_points(text))
    raise ValueError("未知数据类型")


def has_data(kind, fragment):
    if kind == "core":
        return bool(isinstance(fragment.get("core"), list) and fragment["core"])
    if kind == "shop":
        return bool(fragment.get("shops"))
    if kind == "library":
        return bool(fragment.get("libraries"))
    if kind == "account":
        return bool(isinstance(fragment.get("accounts"), list) and fragment["accounts"])
    if kind == "update":
        return bool(isinstance(fragment.get("updates"), list) and fragment["updates"])
    if kind == "title":
        return bool(fragment.get("titles"))
    if kind == "list":
        return bool(next(iter(fragment.get("lists", {}).values()), [])) or bool(
            next(iter(fragment.get("featuredLists", {}).values()), [])
        )
    return bool(next(iter(fragment.get(next(iter(fragment)), {}).values()), []))


def read_data_json(path):
    text = path.read_text(encoding="utf-8")
    start = text.index("] = ") + 4
    return json.loads(text[start:].strip().rstrip(";"))


def emoji_file_names(site_root):
    folder = Path(site_root) / "emoji"
    names = set()
    try:
        for path in folder.iterdir():
            if path.is_file() and path.suffix.lower() in {".webp", ".png", ".jpg", ".jpeg", ".gif"}:
                names.add(path.stem)
    except Exception:
        pass
    return names


EMOJI_FORMAT_ESCAPES = {"n", "t", "c", "r", "b", "i", "bi", "m", "e"}
EMOJI_TOKEN_PATTERN = re.compile(r"\\([^\s\\，。！？；：、,.!?;:/]+)(?=\s|$)")


def _walk_comment_texts(value, result):
    if isinstance(value, str):
        if value:
            result.append(value)
        return
    if isinstance(value, list):
        for item in value:
            _walk_comment_texts(item, result)
        return
    if isinstance(value, dict):
        _walk_comment_texts(value.get("comments"), result)
        _walk_comment_texts(value.get("replies"), result)
        _walk_comment_texts(value.get("text"), result)


def _extract_emoji_tokens(text, result):
    for token in EMOJI_TOKEN_PATTERN.findall(text):
        if token.startswith("#"):
            continue
        if token.lower() in EMOJI_FORMAT_ESCAPES:
            continue
        result.add(token)


def check_hotspot_emoji(site_root):
    site_root = Path(site_root)
    available_lower = {name.lower() for name in emoji_file_names(site_root)}
    references = {}
    try:
        core = read_data_json(site_root / "resources" / "core.js").get("core", [])
    except Exception:
        core = []
    for row in core:
        activity_id = str(row.get("id", "")).strip()
        if not activity_id or row.get("display", 1) == 0:
            continue
        path = site_root / "resources" / activity_id / "news.js"
        if not path.is_file():
            continue
        try:
            posts = read_data_json(path).get("hotspots", {}).get(activity_id, [])
        except Exception:
            continue
        texts = []
        _walk_comment_texts(posts, texts)
        tokens = set()
        for text in texts:
            _extract_emoji_tokens(text, tokens)
        for name in tokens:
            if name.lower() in available_lower:
                continue
            references.setdefault(name, set()).add(activity_id)
    missing = [(name, sorted(activities)) for name, activities in references.items()]
    return sorted(missing)
