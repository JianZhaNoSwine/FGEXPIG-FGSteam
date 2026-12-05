"""把站点目录里清单内的新/变更文件自动镜像到 FGSteam 客户端的本地缓存。

缓存布局与客户端 sync.rs 一致（FGSteam 根目录只允许九个文件夹，
site 放在 resources 下）：
    %APPDATA%\\FGSteam\\resources\\site\\...  资源文件
    %APPDATA%\\FGSteam\\desktop-manifest.json 清单
    %APPDATA%\\FGSteam\\manifest-stamp.txt    当天标记（YYYYMMDD）
    %APPDATA%\\FGSteam\\sync-index.json       已校验文件的哈希与实际大小

用法：
    python tools/site_cache_sync.py [--site <站点根目录>] [--cache <缓存根目录>]
工具箱「重建清单」重建完清单后会自动调用。
"""

import argparse
import hashlib
import json
import os
import shutil
import sys
from pathlib import Path
from urllib.parse import unquote

TEXT_EXTENSIONS = (
    ".html", ".htm", ".css", ".js", ".mjs", ".json",
    ".txt", ".xml", ".csv", ".md", ".svg",
)


def _is_text(relative):
    lower = relative.lower()
    return any(lower.endswith(extension) for extension in TEXT_EXTENSIONS)


def _normalize_lf(data):
    if b"\r" not in data:
        return data
    out = bytearray()
    index = 0
    size = len(data)
    while index < size:
        value = data[index]
        if value == 0x0D and index + 1 < size and data[index + 1] == 0x0A:
            out.append(0x0A)
            index += 2
        else:
            out.append(value)
            index += 1
    return bytes(out)


def _file_hash(path, relative, salt):
    data = path.read_bytes()
    if _is_text(relative):
        base = hashlib.sha256(_normalize_lf(data)).hexdigest()
        return hashlib.sha256(f"{base}|{salt}".encode("ascii")).hexdigest()
    return hashlib.sha256(data).hexdigest()


def _local_path(root, relative):
    return root / relative.replace("/", os.sep)


def default_cache_root():
    appdata = os.environ.get("APPDATA")
    return Path(appdata) / "FGSteam" if appdata else None


def sync(site_root, cache_root=None, quiet=False):
    """返回 (统计字典, 文本摘要)；站点清单缺失时抛 FileNotFoundError。"""
    site_root = Path(site_root)
    cache_root = Path(cache_root) if cache_root else default_cache_root()
    if cache_root is None:
        raise RuntimeError("找不到 %APPDATA%，无法定位缓存目录")
    manifest_path = site_root / "desktop-manifest.json"
    if not manifest_path.is_file():
        raise FileNotFoundError(f"站点清单不存在：{manifest_path}")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    entries = manifest.get("files") or []
    salt = manifest.get("releaseSalt") or ""
    version = manifest.get("version") or ""

    cache_site = cache_root / "resources" / "site"
    index_path = cache_root / "sync-index.json"
    index = {"version": "", "files": {}, "sizes": {}}
    if index_path.is_file():
        try:
            loaded = json.loads(index_path.read_text(encoding="utf-8"))
            index["version"] = loaded.get("version") or ""
            index["files"] = loaded.get("files") or {}
            index["sizes"] = loaded.get("sizes") or {}
        except Exception:
            pass

    copied = 0
    adopted = 0
    missing = 0
    for entry in entries:
        relative = unquote(entry.get("path") or "")
        entry_hash = entry.get("hash") or ""
        if not relative:
            continue
        # Plugin packages and previews must never land in the site cache.
        # They belong in %APPDATA%\FGSteam\plugins\<id> only.
        if relative.replace("\\", "/").lower().startswith("plugins/"):
            continue
        source = _local_path(site_root, relative)
        if not source.is_file():
            missing += 1
            continue
        target = _local_path(cache_site, relative)
        source_size = source.stat().st_size
        if target.is_file() and target.stat().st_size == source_size:
            # 文本改动可能不改变文件大小：始终校验目标文件本身，
            # 不能拿源文件哈希或上次记录直接当作“缓存已是最新”。
            if _file_hash(target, relative, salt) == entry_hash:
                index["files"][relative] = entry_hash
                index["sizes"][relative] = target.stat().st_size
                adopted += 1
                continue
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)
        index["files"][relative] = entry_hash
        index["sizes"][relative] = target.stat().st_size
        copied += 1

    cache_root.mkdir(parents=True, exist_ok=True)
    # 根目录与 site/ 下各放一份：客户端和站点脚本都会读，清单一致才不会触发更新。
    shutil.copy2(manifest_path, cache_root / "desktop-manifest.json")
    cache_site.mkdir(parents=True, exist_ok=True)
    shutil.copy2(manifest_path, cache_site / "desktop-manifest.json")
    stamp = (cache_root / "manifest-stamp.txt")
    stamp.write_text(_today_key(), encoding="ascii")
    index["version"] = version
    index_path.write_text(json.dumps(index, ensure_ascii=False), encoding="utf-8")

    stats = {
        "total": len(entries),
        "copied": copied,
        "adopted": adopted,
        "missing": missing,
        "cache": str(cache_root),
        "version": version,
    }
    summary = (
        f"缓存同步：{stats['cache']}\n"
        f"  清单 {stats['total']} 个文件，复制 {copied} 个，已是最新 {adopted} 个"
        + (f"，源缺失 {missing} 个" if missing else "")
    )
    if not quiet:
        print(summary)
    return stats, summary


def _today_key():
    now = __import__("datetime").datetime.now()
    return f"{now.year:04d}{now.month:02d}{now.day:02d}"


def main(argv=None):
    parser = argparse.ArgumentParser(description="把站点清单内的新文件同步到 FGSteam 客户端缓存")
    parser.add_argument("--site", default=r"C:\Users\Hachi\Documents\fgexpig", help="站点项目根目录")
    parser.add_argument("--cache", default=None, help="缓存根目录（默认 %%APPDATA%%\\FGSteam）")
    args = parser.parse_args(argv)
    try:
        sync(args.site, args.cache)
    except Exception as error:
        print(f"[ERROR] {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
