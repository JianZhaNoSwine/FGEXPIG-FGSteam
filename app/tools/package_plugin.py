#!/usr/bin/env python3
"""Package a plugin source directory into an installable zip and keep the
local index.json in sync so clients can auto-update.

Usage: python tools/package_plugin.py plugins/draw [output.zip]

The manifest (plugin.json) is written at the zip root. After packaging, the
matching entry in every known index.json is updated with the new version,
download URL cache-buster and sha256. This guarantees the zipped artifact and
the unpacked development folder never drift, and that version bumps trigger
the client's silent updater.
"""

from __future__ import annotations

import hashlib
import json
import os
import sys
import zipfile
from datetime import date
from pathlib import Path

INDEX_PATHS = [
    # Runtime index consumed by the client.
    Path(os.environ.get("APPDATA", "")) / "FGSteam" / "plugins" / "index.json",
]


def sha256_of(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def package(source: Path, output: Path | None = None) -> Path:
    source = source.resolve()
    manifest_path = source / "plugin.json"
    if not manifest_path.is_file():
        raise SystemExit(f"missing {manifest_path}")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    plugin_id = str(manifest.get("id", "")).strip()
    if not plugin_id:
        raise SystemExit("plugin.json has no id")
    output = output or source.parent / f"{plugin_id}.zip"
    output.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for file in sorted(source.rglob("*")):
            if not file.is_file():
                continue
            if file.resolve() == output.resolve():
                continue
            # User-created data stays in the plugin folder on the client and
            # must never be shipped inside an update package.
            if file.name.startswith("user_data."):
                continue
            archive.write(file, file.relative_to(source).as_posix())

    version = str(manifest.get("version", "")).strip()
    digest = sha256_of(output)
    updated = str(manifest.get("updated", date.today().isoformat()))
    sync_indexes(plugin_id, version, digest, updated, manifest)
    return output


def sync_indexes(
    plugin_id: str,
    version: str,
    digest: str,
    updated: str,
    manifest: dict,
) -> None:
    if not version:
        return
    for path in INDEX_PATHS:
        if not path.is_file():
            continue
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        rows = data.get("plugins")
        if not isinstance(rows, list):
            continue
        changed = False
        for row in rows:
            if not isinstance(row, dict) or row.get("id") != plugin_id:
                continue
            base = f"https://fgexpig.cc/plugins/{plugin_id}"
            row["version"] = version
            row["updated"] = updated
            row["download"] = f"{base}.zip?v={version}"
            # Preview URLs use the plugin id, not the manifest's local file
            # name (which is usually just "preview.webp").
            row["preview"] = (
                f"https://fgexpig.cc/plugins/previews/{plugin_id}.webp?v={version}"
            )
            row["sha256"] = digest
            changed = True
            break
        if changed:
            path.write_text(
                json.dumps(data, ensure_ascii=False, indent=2) + "\n",
                encoding="utf-8",
            )


def main() -> None:
    if len(sys.argv) not in (2, 3):
        raise SystemExit("usage: package_plugin.py <plugin-dir> [output.zip]")
    source = Path(sys.argv[1])
    output = Path(sys.argv[2]) if len(sys.argv) == 3 else None
    print(package(source, output))


if __name__ == "__main__":
    main()
