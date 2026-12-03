# -*- coding: utf-8 -*-
"""Generate cache-manifest.json for FGSteam from the live site resources.

Run after any change in the eight media folders or plugins/index.json:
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
    "logo",
    "music",
    "profile",
    "resources",
    "ui",
    "wallpaper",
)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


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
            files.append(
                {
                    "path": relative,
                    "url": url,
                    "size": path.stat().st_size,
                    "sha256": sha256_file(path),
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
