#!/usr/bin/env python3
import json
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LANGS = ["en", "zh-Hans", "zh-Hant", "es", "pt-BR", "fr", "de", "it", "ru", "ar", "fa"]
TRANSLATED_LANGS = [lang for lang in LANGS if lang != "en"]
NATIVE_NAMES = ["English", "简体中文", "繁體中文", "Español", "Português (Brasil)", "Français", "Deutsch", "Italiano", "Русский", "العربية", "فارسی"]
PLACEHOLDER = re.compile(r"%(?:\d+\$)?[a-zA-Z@]+")


def normalize_placeholders(value: str) -> list[str]:
    return sorted(re.sub(r"%\d+\$", "%", match) for match in PLACEHOLDER.findall(value))


def main() -> int:
    failures: list[str] = []

    catalog = json.loads((ROOT / "Localizable.xcstrings").read_text())
    keys = catalog["strings"]
    print(f"Localizable.xcstrings keys: {len(keys)}")

    for lang in TRANSLATED_LANGS:
        missing = [key for key, entry in keys.items() if not entry.get("localizations", {}).get(lang, {}).get("stringUnit", {}).get("value")]
        if missing:
            failures.append(f"{lang}: {len(missing)} missing values, first: {missing[0]!r}")
        else:
            print(f"  {lang}: {len(keys)} / {len(keys)}")
        for key, entry in keys.items():
            value = entry.get("localizations", {}).get(lang, {}).get("stringUnit", {}).get("value", "")
            if not value:
                continue
            if normalize_placeholders(key) != normalize_placeholders(value):
                failures.append(f"{lang}: placeholder mismatch: {key!r} -> {value!r}")
            if any(0xE000 <= ord(ch) <= 0xF8FF or ch == "\u200b" for ch in value):
                failures.append(f"{lang}: private-use or zero-width character: {key!r} -> {value!r}")

    plist_paths = [
        "SFI/Info.plist",
        "ActionExtension/Info.plist",
        "SFM.System/Info.plist",
        "SFM/Info.plist",
        "SFT/Info.plist",
        "ShareExtension.System/Info.plist",
        "ShareExtension/Info-iOS.plist",
        "ShareExtension/Info.plist",
    ]
    for name in plist_paths:
        data = plistlib.loads((ROOT / name).read_bytes())
        localizations = data.get("CFBundleLocalizations", [])
        if localizations != LANGS:
            failures.append(f"{name}: CFBundleLocalizations is {localizations!r}, expected {LANGS!r}")
        else:
            print(f"  {name}: {', '.join(localizations)}")

    app_view = (ROOT / "ApplicationLibrary/Views/Setting/MacAppView.swift").read_text()
    for name in NATIVE_NAMES:
        if name not in app_view:
            failures.append(f"MacAppView.swift: missing native language name {name!r}")
    for code in LANGS:
        if f'"{code}"' not in app_view:
            failures.append(f"MacAppView.swift: missing language code {code!r}")
    if "AppleLanguages" not in (ROOT / "Library/Shared/ApplicationLocale.swift").read_text():
        failures.append("ApplicationLocale.swift: AppleLanguages is missing")
    if "setSelectedIdentifier" not in app_view:
        failures.append("MacAppView.swift: language picker does not persist the selection")

    home_view = (ROOT / "ApplicationLibrary/Views/M4/M4HomeView.swift").read_text()
    if "chevron.right" in home_view:
        failures.append("M4HomeView.swift: directional chevron.right is not RTL-safe")
    if "chevron.forward" not in home_view:
        failures.append("M4HomeView.swift: chevron.forward is missing")
    for path in sorted((ROOT / "ApplicationLibrary/Views/M4").glob("*.swift")):
        text = path.read_text()
        if re.search(r'"[^"]*[\u4e00-\u9fff][^"]*"', text):
            failures.append(f"{path.name}: contains a hard-coded Chinese user-facing string")
    if re.search(r'"[^"]*[\u4e00-\u9fff][^"]*"', (ROOT / "ApplicationLibrary/Views/NavigationPage.swift").read_text()):
        failures.append("NavigationPage.swift: contains a hard-coded Chinese user-facing string")

    if failures:
        print("\nFAILURES:")
        for failure in failures[:50]:
            print(f"  - {failure}")
        if len(failures) > 50:
            print(f"  ... and {len(failures) - 50} more")
        return 1
    print("\nlocalization verification passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
