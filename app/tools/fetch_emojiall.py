"""Fetch emoji names from emojiall.com for all languages supported by the old client."""
import html
import json
import re
import sys
import time
import urllib.request

LANGS = [
    "zh-hans", "zh-hant", "en", "de", "es", "fr",
    "it", "ja", "ko", "pl", "pt", "ru",
]

CARD_RE = re.compile(
    r"<div class=['\"]emoji_card['\"]\s*>\s*"
    r"<a href=['\"][^'\"]*['\"]\s+class=['\"]emoji_font['\"]\s*>(.*?)</a>\s*"
    r"<a href=['\"][^'\"]*['\"]\s+class=['\"]emoji_name truncate['\"]\s*>(.*?)</a>",
    re.S,
)


def fetch(lang):
    url = "https://www.emojiall.com/%s/all-emojis" % lang
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=60) as resp:
        return resp.read().decode("utf-8", "replace")


def parse(page):
    result = {}
    for m in CARD_RE.finditer(page):
        emoji = html.unescape(m.group(1)).strip()
        name = html.unescape(m.group(2)).strip()
        name = re.sub(r"<[^>]+>", "", name).strip()
        if emoji and name and emoji not in result:
            result[emoji] = name
    return result


def main():
    only = sys.argv[1:] or LANGS
    out_path = "tools/emojiall_names.json"
    try:
        data = json.load(open(out_path, encoding="utf-8"))
    except Exception:
        data = {}
    for lang in only:
        try:
            page = fetch(lang)
            names = parse(page)
            print("%s: %d cards, %d unique" % (lang, len(CARD_RE.findall(page)), len(names)))
            if len(names) < 500:
                print("  WARN: suspiciously few names, skipping")
                continue
            data[lang] = names
            json.dump(data, open(out_path, "w", encoding="utf-8"), ensure_ascii=False)
            print("  saved", out_path)
        except Exception as e:
            print("%s: ERROR %s" % (lang, e))
        time.sleep(0.5)


if __name__ == "__main__":
    main()
