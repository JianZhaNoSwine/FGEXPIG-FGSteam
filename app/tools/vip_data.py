"""会员（vip.js）数据：记录最近 3 个月的每日游玩局数。

vip.js 用和站点其它数据文件一样的 FGEXPIG_DATA_FILES 包装，内容形如：
    {"months": [{"month": "2026-09", "days": 30, "members": {"人名": [每日局数, ...]}}, ...]}
数组从旧到新，最后一个是当前进行中的月份；会员等级使用上一个月（最新完整月）。
"""

import calendar
import json
import re
from datetime import date

VIP_RELATIVE = "resources/vip.js"


def month_days(month_key):
    """"YYYY-MM" → 该月天数；解析失败返回 0。"""
    try:
        year, month = (int(part) for part in str(month_key).split("-")[:2])
        return calendar.monthrange(year, month)[1]
    except (ValueError, TypeError):
        return 0


def _shift_month(offset):
    today = date.today()
    total = today.year * 12 + (today.month - 1) + offset
    return f"{total // 12:04d}-{total % 12 + 1:02d}"


def current_month():
    """当前月份（YYYY-MM）与该月天数。"""
    key = _shift_month(0)
    return key, month_days(key)


def recent_months(count=3):
    """最近 count 个月（从旧到新），例如 ["2026-09", "2026-10", "2026-11"]。"""
    return [_shift_month(offset) for offset in range(1 - count, 1)]


def default_month(months):
    """默认选中当前月（months 按旧到新排列，最后一个是进行中的当前月）。"""
    current = current_month()[0]
    keys = [month["month"] for month in months]
    return current if current in keys else (months[-1]["month"] if months else "")


def parse_vip_js(text):
    """从 vip.js 文本里取出 JSON 对象。"""
    marker = text.find("= {")
    if marker < 0:
        return None
    try:
        return json.loads(text[marker + 2:].strip().rstrip(";"))
    except Exception:
        return None


def normalize_months(data):
    """整理成最近 3 个月：保留已有数据，缺的月份补空表；兼容旧的单月格式。"""
    entries = {}
    if isinstance(data, dict):
        raw_months = data.get("months")
        if isinstance(raw_months, list):
            for item in raw_months:
                if not isinstance(item, dict):
                    continue
                key = str(item.get("month") or "").strip()
                days = month_days(key)
                if not key or days <= 0:
                    continue
                members = item.get("members")
                entries[key] = {
                    "month": key,
                    "days": days,
                    "members": members if isinstance(members, dict) else {},
                }
        elif data.get("month"):
            key = str(data.get("month")).strip()
            days = month_days(key)
            if key and days > 0:
                members = data.get("members")
                entries[key] = {
                    "month": key,
                    "days": days,
                    "members": members if isinstance(members, dict) else {},
                }
    months = []
    for key in recent_months():
        days = month_days(key)
        existing = entries.get(key)
        months.append(
            {
                "month": key,
                "days": days,
                "members": existing["members"] if existing else {},
            }
        )
    return months


def month_table(months, month_key, names):
    """某个名字列表在指定月份的表格行：[(人名, [每日局数...]), ...]。"""
    current = next((m for m in months if m["month"] == month_key), None)
    days = current["days"] if current else (month_days(month_key) or 30)
    members = current["members"] if current else {}
    rows = []
    for name in names:
        counts = members.get(name) or []
        cells = [max(0, int(value or 0)) for value in counts][:days]
        cells += [0] * (days - len(cells))
        rows.append((name, cells))
    return days, rows


def table_header(days):
    return ["人名"] + [str(index + 1) for index in range(days)]


def build_vip_fragment(months):
    """整理后的 3 个月列表 → vip.js 数据。"""
    payload = []
    for month in months:
        payload.append(
            {
                "month": month["month"],
                "days": month["days"],
                "members": month["members"],
            }
        )
    return {"months": payload}
