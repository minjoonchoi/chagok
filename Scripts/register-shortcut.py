"""Add an already device-tested, app-specific iCloud shortcut to the next build."""
import argparse
import os
import plistlib
import re
from pathlib import Path


def register(root, source, url):
    catalog = (root / "Core/ShortcutSetup.swift").read_text()
    names = re.findall(r'^    case (?!other |sms )\w+ = "([^"]+)"$', catalog, re.M)
    if source not in names:
        raise ValueError("차곡에서 선택할 수 있는 금융 앱 이름을 입력하세요.")
    if not re.fullmatch(r"https://www\.icloud\.com/shortcuts/[0-9a-fA-F]{32}", url):
        raise ValueError("iCloud 단축어 공유 링크 형식을 확인하세요.")
    path = root / "Info.plist"
    info = plistlib.loads(path.read_bytes())
    templates = info.setdefault("ChagokShortcutLinks", {})
    if any(name != source and link == url for name, link in templates.items()):
        raise ValueError("다른 금융 앱에 이미 등록된 링크예요. 출처를 확인하세요.")
    templates[source] = url
    temp = path.with_suffix(".plist.tmp")
    temp.write_bytes(plistlib.dumps(info, sort_keys=False))
    os.replace(temp, path)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source")
    parser.add_argument("url")
    args = parser.parse_args()
    try:
        register(Path(__file__).resolve().parents[1] / "Chagok", args.source, args.url)
    except ValueError as error:
        parser.error(str(error))
