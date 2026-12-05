"""Generate SQL INSERT statements for 362_commu_payment from two local webp files.

Usage:
    python tools/cloud_import/payment_qr_seed.py <wx.webp> <zfb.webp>

The generated SQL is printed to stdout. Paste it into the Supabase SQL Editor
after 362_commu_payment.sql has been applied. Image bytes stay on the local machine
and are never written into this repository.
"""

from __future__ import annotations

import base64
import hashlib
import sys
from pathlib import Path


def statement(method: str, image_path: Path) -> str:
    data = image_path.read_bytes()
    encoded = base64.b64encode(data).decode("ascii")
    digest = hashlib.sha256(data).hexdigest()
    return (
        "insert into 362_commu_payment (method, image_base64, sha256) values "
        f"('{method}', '{encoded}', '{digest}') "
        "on conflict (method) do update set "
        "image_base64 = excluded.image_base64, "
        "sha256 = excluded.sha256, "
        "updated_at = now();"
    )


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit(
            "usage: python payment_qr_seed.py <wx.webp> <zfb.webp>"
        )
    wx = Path(sys.argv[1]).expanduser()
    zfb = Path(sys.argv[2]).expanduser()
    for path in (wx, zfb):
        if not path.is_file():
            raise SystemExit(f"image not found: {path}")
    print("-- Execute 362_commu_payment.sql first, then paste these INSERT statements:")
    print(statement("wx", wx))
    print(statement("zfb", zfb))


if __name__ == "__main__":
    main()
