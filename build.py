#!/usr/bin/env python3
"""Gop tat ca cac file trong src/*.lua theo thu tu thanh dist/RUM_V11.lua."""
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SRC_DIR = ROOT / "src"
DIST_DIR = ROOT / "dist"
OUT_FILE = DIST_DIR / "RUM_V11.lua"


def main() -> None:
    files = sorted(SRC_DIR.glob("*.lua"))
    if not files:
        raise SystemExit("Khong tim thay file .lua nao trong thu muc src/")

    DIST_DIR.mkdir(parents=True, exist_ok=True)
    parts = [p.read_text(encoding="utf-8") for p in files]
    OUT_FILE.write_text("".join(parts), encoding="utf-8", newline="")
    print(f"Built {OUT_FILE} from {len(files)} modules ({OUT_FILE.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
