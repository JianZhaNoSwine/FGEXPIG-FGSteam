# -*- coding: utf-8 -*-
"""Generate cache-manifest.json for FGSteam from the live site resources.

Run after any change in the media folders (including events) or
plugins/index.json:
    python tools/gen_cache_manifest.py

The manifest lets the client download only files whose sha256 changed,
instead of re-downloading the whole media library.
"""
import hashlib
import json
from pathlib import Path
from urllib.parse import quote, urlparse

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "cache-manifest.json"
FOLDERS = (
    "ads",
    "emoji",
    "events",
    "logo",
    "music",
    "news",
    "profile",
    "resources",
    "ui",
    "wallpaper",
)


def normalize_for_site(path: Path, data: bytes) -> bytes:
    """Cloudflare serves text files with LF line endings.

    The source .txt files use CRLF; the site rewrites them to LF, so the
    manifest must hash the bytes the client actually receives or the
    checksum check would reject every text file.
    """
    if path.suffix.lower() == ".txt":
        return data.replace(b"\r\n", b"\n")
    return data


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def site_path(raw: str, fallback: str) -> str:
    if not raw:
        return fallback
    parsed = urlparse(raw)
    path = parsed.path or fallback
    return "/" + "/".join(quote(part, safe="") for part in path.split("/") if part)


def main() -> None:
    files = []
    for folder in FOLDERS:
        base = ROOT / folder
        if not base.exists():
            continue
        for path in sorted(base.rglob("*")):
            if not path.is_file() or path.name.startswith("."):
                continue
            relative = path.relative_to(ROOT).as_posix()
            url = "/" + "/".join(
                quote(part, safe="") for part in relative.split("/")
            )
            data = normalize_for_site(path, path.read_bytes())
            files.append(
                {
                    "path": relative,
                    "url": url,
                    "size": len(data),
                    "sha256": sha256_bytes(data),
                }
            )

    plugins = []
    index_path = ROOT / "plugins" / "index.json"
    if index_path.exists():
        try:
            decoded = json.loads(index_path.read_text(encoding="utf-8"))
            rows = decoded.get("plugins", [])
            for row in rows:
                code = str(row.get("id", ""))
                if not code:
                    continue
                plugins.append(
                    {
                        "id": code,
                        "name": str(row.get("name", code)),
                        "author": str(row.get("author", "")),
                        "version": str(row.get("version", "")),
                        "updated": str(row.get("updated", "")),
                        "download": site_path(
                            str(row.get("download", "")), f"/plugins/{code}.zip"
                        ),
                        "preview": site_path(
                            str(row.get("preview", "")),
                            f"/plugins/previews/{code}.webp",
                        ),
                        "sha256": str(row.get("sha256", "")),
                    }
                )
        except (ValueError, OSError):
            pass

    OUT.write_text(
        json.dumps(
            {"files": files, "plugins": plugins},
            ensure_ascii=False,
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )
    print(f"wrote {OUT.name}: {len(files)} files, {len(plugins)} plugins")


if __name__ == "__main__":
    main()