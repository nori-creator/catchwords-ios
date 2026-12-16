#!/usr/bin/env python3
"""How big is the app, next to other language-learning apps? (Owner 2026-12-06: the AI ear goes into the test build,
「一般的な言語学習アプリとして重すぎたり、特別極端に重いわけじゃない。それを確認して」.)

  python3 scripts/app_sizes.py <CatchWords.app or .ipa>

Prints
  - ours: the app unpacked (about what the App Store calls its size on the phone, before Apple's thinning for each
    device), packed (about the download), and the biggest parts (the AI ear, frameworks, images…);
  - the others: the size Apple's own lookup service (itunes.apple.com/lookup, `fileSizeBytes`) gives for each app,
    the same number its App Store page shows;
  - where ours falls among them.
Never fails the job: a missing network only leaves the others out.
"""
from __future__ import annotations

import json
import os
import statistics
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

# App Store ids of common language-learning apps (Japan storefront first, then the US one).
PEERS = {
    "Duolingo": 570060128,
    "ELSA Speak": 1083804886,
    "Busuu": 379968583,
    "Babbel": 829587759,
    "HelloTalk": 557130558,
    "Pleco": 341922306,
    "HelloChinese": 1001507516,
    "SuperChinese": 1462500984,
    "Speak": 1286609883,
    "Memrise": 635966718,
    "Mondly": 987873536,
    "Rosetta Stone": 435588892,
    "Drops": 939540371,
}
MB = 1_000_000  # the App Store writes sizes in decimal megabytes


def tree_size(path: Path) -> int:
    if path.is_file():
        return path.stat().st_size
    return sum(f.stat().st_size for f in path.rglob("*") if f.is_file() and not f.is_symlink())


def ours(path: Path) -> dict:
    with tempfile.TemporaryDirectory() as tmp:
        if path.suffix == ".ipa":
            packed = path.stat().st_size
            with zipfile.ZipFile(path) as z:
                z.extractall(tmp)
            app = next(Path(tmp, "Payload").glob("*.app"))
        else:
            app = path
            ipa = Path(tmp, "probe.zip")
            with zipfile.ZipFile(ipa, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
                for f in app.rglob("*"):
                    if f.is_file() and not f.is_symlink():
                        z.write(f, Path("Payload", app.name, f.relative_to(app)))
            packed = ipa.stat().st_size
        unpacked = tree_size(app)
        parts = sorted(((tree_size(p), p.name) for p in app.iterdir()), reverse=True)[:8]
        ear = next((tree_size(p) for p in app.rglob("ChineseHuBERT10.mlmodelc")), 0)
    return dict(unpacked=unpacked, packed=packed, parts=parts, ear=ear)


def lookup(app_id: int) -> dict | None:
    for country in ("jp", "us"):
        url = f"https://itunes.apple.com/lookup?id={app_id}&country={country}"
        try:
            with urllib.request.urlopen(url, timeout=20) as r:
                found = json.load(r).get("results") or []
        except Exception as e:  # noqa: BLE001 — a missing network only leaves this app out
            print(f"  ({app_id} {country}: {e})", file=sys.stderr)
            continue
        if found and found[0].get("fileSizeBytes"):
            a = found[0]
            return dict(name=a.get("trackName", ""), version=a.get("version", ""), country=country,
                        size=int(a["fileSizeBytes"]))
    return None


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 0
    me = ours(Path(sys.argv[1]))
    print("== CatchWords")
    print(f"  unpacked (on the phone, before Apple's thinning): {me['unpacked'] / MB:.1f} MB")
    print(f"  packed (about the download):                      {me['packed'] / MB:.1f} MB")
    if me["ear"]:
        print(f"  of which the AI ear (ChineseHuBERT10):            {me['ear'] / MB:.1f} MB")
    for size, name in me["parts"]:
        print(f"    {size / MB:7.1f} MB  {name}")
    print("== Other language apps (Apple's lookup service, the size their App Store page shows)")
    sizes = []
    for label, app_id in PEERS.items():
        a = lookup(app_id)
        if a is None:
            print(f"  {label:14s} not found")
            continue
        sizes.append(a["size"])
        print(f"  {label:14s} {a['size'] / MB:7.1f} MB  v{a['version']} ({a['country']}) {a['name']}")
    if sizes:
        median = statistics.median(sizes)
        below = sum(s > me["unpacked"] for s in sizes)
        print(f"== CatchWords {me['unpacked'] / MB:.1f} MB; the others: median {median / MB:.1f} MB, "
              f"{min(sizes) / MB:.1f}–{max(sizes) / MB:.1f} MB; {below} of {len(sizes)} are bigger")
        summary = os.environ.get("GITHUB_STEP_SUMMARY")
        if summary:
            with open(summary, "a") as f:
                f.write(f"### アプリの大きさ\n\nCatchWords **{me['unpacked'] / MB:.1f} MB**（AI の耳 {me['ear'] / MB:.1f} MB を含む）。"
                        f"ほかの語学アプリ {len(sizes)} 本: 中央値 {median / MB:.1f} MB、{min(sizes) / MB:.1f}〜{max(sizes) / MB:.1f} MB、"
                        f"CatchWords より大きいのは {below} 本。\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
