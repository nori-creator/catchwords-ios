#!/usr/bin/env python3
"""Draws sample pictures with the app's picture AI (the same Google call as `server/src/lib/word-pictures.functions.ts`),
to show the owner a way of showing words before it is built. Reads requests.json ([{id, aspect, prompt}]) and writes
<out>/<id>.png. Each picture is one paid call (about 0.034 USD with gemini-nano-banana-2.1), so the list stays short and
nothing is retried.

Usage: GEMINI_API_KEY=… python3 make.py requests.json OUT_DIR [model]
"""
import base64
import json
import os
import sys
import urllib.error
import urllib.request

DEFAULT_MODEL = "gemini-nano-banana-2.1"  # DEFAULT_WORD_PICTURE_MODEL


def draw(key: str, model: str, prompt: str, aspect: str) -> tuple[bytes, str]:
    body = {
        "contents": [{"parts": [{"text": prompt}]}],
        "generationConfig": {"responseModalities": ["IMAGE"], "imageConfig": {"aspectRatio": aspect, "imageSize": "1K"}},
    }
    req = urllib.request.Request(
        f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent",
        data=json.dumps(body).encode(),
        headers={"x-goog-api-key": key, "Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=120) as res:
        data = json.load(res)
    for cand in data.get("candidates", []):
        for part in cand.get("content", {}).get("parts", []):
            inline = part.get("inlineData")
            if inline and inline.get("data"):
                return base64.b64decode(inline["data"]), inline.get("mimeType", "image/png")
    raise RuntimeError(f"no image: {json.dumps(data)[:300]}")


def main() -> int:
    requests_path, out = sys.argv[1], sys.argv[2]
    model = sys.argv[3] if len(sys.argv) > 3 else DEFAULT_MODEL
    key = os.environ.get("GEMINI_API_KEY", "")
    if not key:
        print("::error::GEMINI_API_KEY is not set")
        return 1
    os.makedirs(out, exist_ok=True)
    failed = 0
    for item in json.load(open(requests_path, encoding="utf-8")):
        try:
            data, mime = draw(key, model, item["prompt"], item.get("aspect", "1:1"))
        except (urllib.error.HTTPError, urllib.error.URLError, RuntimeError, TimeoutError) as e:
            detail = e.read().decode()[:300] if isinstance(e, urllib.error.HTTPError) else str(e)
            print(f"::warning::{item['id']}: {detail}")
            failed += 1
            continue
        ext = "jpg" if "jpeg" in mime else "png"
        with open(os.path.join(out, f"{item['id']}.{ext}"), "wb") as f:
            f.write(data)
        print(f"{item['id']}: {len(data)} bytes ({mime})")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
