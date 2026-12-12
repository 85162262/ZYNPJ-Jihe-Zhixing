#!/usr/bin/env python3
"""从 GitHub Release 生成 AltStore / SideStore / TrollApps 兼容的软件源 JSON。

用法：
  python scripts/build_altstore_source.py            # 生成到仓库根 altstore-source.json
  python scripts/build_altstore_source.py --check    # 只打印，不写文件

依赖 gh CLI（已登录，或 CI 里带 GH_TOKEN）。
只收录带 .ipa 资产的正式 Release；描述取 Release 正文前 600 字。
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

REPO = "85162262/ZYNPJ-Jihe-Zhixing"
BRANCH = "main"
RAW = f"https://raw.githubusercontent.com/{REPO}/{BRANCH}"
OUT = Path(__file__).resolve().parent.parent / "altstore-source.json"

BUNDLE_ID = "local.zynpj.jihe"
TINT = "#0A84FF"

# 2.1.35 / 2.1.36 的 Widget 扩展 Info.plist 缺 CFBundleExecutable 与
# CFBundlePackageType，TrollStore 走 ldid -s 递归签名会在 .appex 上失败（报 175），
# 这两个包不要再出现在源里。2.1.37 起已修好。
MIN_VERSION = (2, 1, 37)


def gh(*args: str) -> str:
    return subprocess.run(["gh", *args], capture_output=True, text=True, check=True).stdout


def semver_key(tag: str):
    nums = [int(n) for n in re.findall(r"\d+", tag)[:4]]
    while len(nums) < 4:
        nums.append(0)
    return tuple(nums)


def summarize(body: str, limit: int = 200) -> str:
    """把 Release 正文压成一段适合在源里展示的短文案。"""
    picked = []
    for raw in body.splitlines():
        line = raw.strip()
        if not line or line.startswith(("#", "|", "```", "---", ">", "!")):
            continue
        line = re.sub(r"[*`]", "", line)
        if line:
            picked.append(line)
        if sum(len(x) for x in picked) > limit:
            break
    text = " ".join(picked)
    return text[:limit] + ("…" if len(text) > limit else "")


def collect() -> list[dict]:
    releases = json.loads(
        gh("release", "list", "--repo", REPO, "--limit", "60",
           "--json", "tagName,publishedAt,isPrerelease,isDraft")
    )
    out = []
    for rel in releases:
        if rel["isDraft"] or rel["isPrerelease"]:
            continue
        tag = rel["tagName"]
        if not tag.startswith("v"):
            continue
        detail = json.loads(gh("release", "view", tag, "--repo", REPO,
                               "--json", "assets,body,publishedAt"))
        ipa = next((a for a in detail["assets"] if a["name"].endswith(".ipa")), None)
        if not ipa:
            continue
        body = (detail.get("body") or "").strip()
        out.append({
            "version": tag.lstrip("v"),
            "date": detail.get("publishedAt") or rel["publishedAt"],
            "localizedDescription": summarize(body) or f"ZYNPJ 极核智行 {tag.lstrip('v')}",
            "downloadURL": ipa["url"],
            "size": ipa["size"],
            "minOSVersion": "16.0",
        })
    out.sort(key=lambda v: semver_key(v["version"]), reverse=True)
    out = [v for v in out if semver_key(v["version"]) >= MIN_VERSION]
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args()

    versions = collect()
    if not versions:
        print("没有找到带 .ipa 的 Release")
        return 1

    source = {
        "name": "ZYNPJ 极核智行",
        "subtitle": "极核 AE5i Pro · CarPlay 投屏与仪表推流",
        "description": (
            "ZYNPJ 极核智行是给极核 AE5i Pro 做的 CarPlay 接收端与仪表推流工具：\n\n"
            "· 手机当 CarPlay 车机，画面经 Wi-Fi 推到极核仪表（1024×600）\n"
            "· 手机端实时预览车机画面，点按画面等于触摸车机\n"
            "· 应用市场 / 红果短剧 / 小游戏 / 天气 / WorkBuddy 投到仪表\n"
            "· 把件（旋钮）映射、车况与 BMS 数据、融合仪表副屏\n\n"
            "未签名 IPA，需 TrollStore、AltStore Classic 或 SideStore 安装。"
        ),
        "iconURL": f"{RAW}/source/icon.png",
        "headerURL": f"{RAW}/source/header.png",
        "website": f"https://github.com/{REPO}",
        "tintColor": TINT,
        "featuredApps": [BUNDLE_ID],
        "apps": [
            {
                "name": "ZYNPJ 极核智行",
                "bundleIdentifier": BUNDLE_ID,
                "developerName": "ZYNPJ",
                "subtitle": "CarPlay 投屏 · 仪表推流",
                "localizedDescription": (
                    "把 iPhone 变成极核 AE5i Pro 的 CarPlay 车机：MFi 认证、CarPlay 会话、"
                    "H.264 推流到仪表 1024×600 屏，手机端自带预览与触控回传。\n\n"
                    "另有应用市场（红果短剧 / 小游戏 / 天气 / WorkBuddy 网页）、"
                    "把件按键映射、极核车况与 BMS 电池数据、融合仪表副屏。"
                ),
                "iconURL": f"{RAW}/source/icon.png",
                "tintColor": TINT,
                "category": "utilities",
                "screenshots": [],
                "versions": versions,
                "appPermissions": {
                    "entitlements": [],
                    "privacy": {
                        "NSCameraUsageDescription": "扫描 Wi-Fi 二维码、红果登录二维码",
                        "NSLocationWhenInUseUsageDescription": "显示位置与天气",
                        "NSBluetoothAlwaysUsageDescription": "连接 OBD / BMS 蓝牙模块",
                        "NSLocalNetworkUsageDescription": "连接极核仪表与局域网设备",
                    },
                },
            }
        ],
        "news": [],
    }

    text = json.dumps(source, ensure_ascii=False, indent=2)
    if args.check:
        print(text)
        return 0
    OUT.write_text(text + "\n", encoding="utf-8")
    print(f"已写入 {OUT}（{len(versions)} 个版本，最新 {versions[0]['version']}）")
    print(f"源地址: {RAW}/altstore-source.json")
    return 0


if __name__ == "__main__":
    sys.exit(main())
