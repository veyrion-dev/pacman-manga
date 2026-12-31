#!/usr/bin/env python3
"""Fetch the bundled extension APKs listed in
assets/bundled_extensions.json into assets/bundled/, verifying the
SHA-256 of every file. Run in CI before building (and locally before a
release build) so 330 extension binaries never enter git history.

Usage: python3 tools/fetch_bundled_extensions.py [--check]
  --check  verify already-fetched files only, download nothing.
Exit code is non-zero if any file is missing or hash-mismatched.
"""

import concurrent.futures
import hashlib
import json
import os
import sys
import urllib.request
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MANIFEST = os.path.join(ROOT, "assets", "bundled_extensions.json")
OUT_DIR = os.path.join(ROOT, "assets", "bundled")
ICON_DIR = os.path.join(ROOT, "assets", "bundled-icons")


def sha256_of(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def fetch_one(entry, check_only):
    dest = os.path.join(OUT_DIR, entry["file"])
    if os.path.exists(dest) and sha256_of(dest) == entry["sha256"]:
        return entry["file"], "cached"
    if check_only:
        return entry["file"], "MISSING-OR-BAD-HASH"
    req = urllib.request.Request(
        entry["apkUrl"], headers={"User-Agent": "PacManManga/1.1"}
    )
    last_error = None
    for _ in range(3):
        try:
            with urllib.request.urlopen(req, timeout=60) as r, open(
                dest + ".part", "wb"
            ) as f:
                while True:
                    block = r.read(65536)
                    if not block:
                        break
                    f.write(block)
            if sha256_of(dest + ".part") != entry["sha256"]:
                raise ValueError("sha256 mismatch")
            os.rename(dest + ".part", dest)
            return entry["file"], "downloaded"
        except Exception as e:  # noqa: BLE001 - report and retry
            last_error = e
    return entry["file"], f"FAILED: {last_error}"


def main():
    check_only = "--check" in sys.argv
    with open(MANIFEST, encoding="utf-8") as f:
        manifest = json.load(f)
    entries = manifest["extensions"]
    os.makedirs(OUT_DIR, exist_ok=True)
    failures = []
    downloaded = cached = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=16) as pool:
        for name, status in pool.map(lambda e: fetch_one(e, check_only), entries):
            if status == "downloaded":
                downloaded += 1
            elif status == "cached":
                cached += 1
            else:
                failures.append((name, status))
    # Extract each extension's launcher icon (largest res/*.png =
    # xxxhdpi) so sources show their real logo offline like Mihon.
    os.makedirs(ICON_DIR, exist_ok=True)
    icons = 0
    for e in entries:
        apk = os.path.join(OUT_DIR, e["file"])
        if not os.path.exists(apk):
            continue
        try:
            with zipfile.ZipFile(apk) as z:
                pngs = [i for i in z.infolist()
                        if i.filename.startswith("res/") and i.filename.endswith(".png")]
                if not pngs:
                    continue
                best = max(pngs, key=lambda i: i.file_size)
                with open(os.path.join(ICON_DIR, e["pkg"] + ".png"), "wb") as f:
                    f.write(z.read(best.filename))
                icons += 1
        except Exception:  # noqa: BLE001 - icon is cosmetic, globe fallback
            pass
    print(f"bundled icons extracted: {icons}/{len(entries)}")
    total = sum(e["size"] for e in entries)
    print(
        f"bundled extensions: {len(entries)} entries, {total} bytes; "
        f"downloaded={downloaded} cached={cached} failures={len(failures)}"
    )
    for name, status in failures[:20]:
        print(f"  {name}: {status}", file=sys.stderr)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
