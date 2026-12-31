#!/usr/bin/env python3
"""Sync src/lua/*.lua into assets/lua_bundle.js and mirror src/ & assets/ into web/.

Usage:
  python3 scripts/sync_mobile_assets.py          # update bundle and web/ mirrors
  python3 scripts/sync_mobile_assets.py --check  # verify everything is in sync (exit 1 on drift)
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC_DIR = ROOT / "src"
ASSETS_DIR = ROOT / "assets"
WEB_SRC_DIR = ROOT / "web" / "src"
WEB_ASSETS_DIR = ROOT / "web" / "assets"
BUNDLE_PATH = ASSETS_DIR / "lua_bundle.js"
LUA_MAP = {
    "atb/love.lua": SRC_DIR / "lua" / "love.lua",
    "atb/patches.lua": SRC_DIR / "lua" / "patches.lua",
    "atb/verify.lua": SRC_DIR / "lua" / "verify.lua",
}

BUNDLE_RE = re.compile(r"^(window\.ATB_LUA\s*=\s*)(\{.*\})(\s*;?\s*)$", re.S)


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def load_bundle() -> tuple[str, dict, str]:
    raw = BUNDLE_PATH.read_text(encoding="utf-8")
    m = BUNDLE_RE.match(raw)
    if not m:
        raise ValueError(f"无法解析 {BUNDLE_PATH} 的 window.ATB_LUA 格式")
    prefix, body, suffix = m.group(1), m.group(2), m.group(3)
    return prefix, json.loads(body), suffix


def normalize_eol(text: str) -> str:
    return text.replace("\r\n", "\n")


def sync_bundle(check_only: bool) -> list[str]:
    prefix, data, suffix = load_bundle()
    files = data.get("files")
    if not isinstance(files, dict):
        raise ValueError(f"{BUNDLE_PATH} 缺少 files 字段")

    issues: list[str] = []
    changed = False
    for bundle_key, disk_path in LUA_MAP.items():
        if not disk_path.is_file():
            issues.append(f"缺少源文件: {disk_path}")
            continue
        disk_text = disk_path.read_text(encoding="utf-8")
        cur_text = files.get(bundle_key, "")
        if normalize_eol(cur_text) != normalize_eol(disk_text):
            if check_only:
                issues.append(f"lua_bundle.js 不同步: {bundle_key} != {disk_path.relative_to(ROOT)}")
            else:
                files[bundle_key] = normalize_eol(disk_text)
                changed = True

    if changed and not check_only:
        serialized = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
        BUNDLE_PATH.write_text(f"{prefix}{serialized}{suffix}", encoding="utf-8")
        print(f"已更新 {BUNDLE_PATH.relative_to(ROOT)}")
    return issues


def collect_files(base: Path) -> dict[str, Path]:
    if not base.exists():
        return {}
    out: dict[str, Path] = {}
    for p in sorted(base.rglob("*")):
        if p.is_file():
            out[p.relative_to(base).as_posix()] = p
    return out


def sync_mirror(src: Path, dst: Path, check_only: bool) -> list[str]:
    issues: list[str] = []
    src_files = collect_files(src)
    dst_files = collect_files(dst)

    rel_src = src.relative_to(ROOT)
    rel_dst = dst.relative_to(ROOT)

    for rel, sp in src_files.items():
        dp = dst / rel
        if rel not in dst_files:
            if check_only:
                issues.append(f"缺少镜像文件: {rel_dst}/{rel}")
            else:
                dp.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(sp, dp)
                print(f"已复制 {rel_src}/{rel} -> {rel_dst}/{rel}")
        elif sha256(sp) != sha256(dp):
            if check_only:
                issues.append(f"镜像文件内容不一致: {rel_dst}/{rel}")
            else:
                shutil.copy2(sp, dp)
                print(f"已更新 {rel_src}/{rel} -> {rel_dst}/{rel}")

    for rel, dp in dst_files.items():
        if rel not in src_files:
            if check_only:
                issues.append(f"存在多余镜像文件: {rel_dst}/{rel}")
            else:
                dp.unlink()
                print(f"已删除多余文件 {rel_dst}/{rel}")

    if not check_only and dst.exists():
        # Clean up empty directories left after removals.
        for d in sorted(dst.rglob("*"), reverse=True):
            if d.is_dir() and not any(d.iterdir()):
                d.rmdir()

    return issues


def main() -> int:
    parser = argparse.ArgumentParser(description="同步 Lua bundle 与 web/ 镜像目录")
    parser.add_argument("--check", action="store_true", help="仅检查是否同步，不写入文件")
    args = parser.parse_args()

    issues: list[str] = []
    issues.extend(sync_bundle(args.check))
    issues.extend(sync_mirror(SRC_DIR, WEB_SRC_DIR, args.check))
    issues.extend(sync_mirror(ASSETS_DIR, WEB_ASSETS_DIR, args.check))

    if args.check:
        if issues:
            for item in issues:
                print(f"[不同步] {item}", file=sys.stderr)
            return 1
        print("检查通过：lua_bundle.js、web/src、web/assets 全部同步。")
        return 0

    if issues:
        for item in issues:
            print(f"[错误] {item}", file=sys.stderr)
        return 1
    print("同步完成。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
