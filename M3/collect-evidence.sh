#!/bin/bash
# Collects the M3 release archive / IPA inspection evidence.
#
# Usage:
#   M3/collect-evidence.sh
#   ARCHIVE=build/m3/Relay.xcarchive IPA=build/m3/export/Relay.ipa M3/collect-evidence.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARCHIVE="${ARCHIVE:-$ROOT/build/m3/Relay.xcarchive}"
IPA="${IPA:-$ROOT/build/m3/export/Relay.ipa}"
OUT="$ROOT/evidence/m3"
APP="$ARCHIVE/Products/Applications/sing-box.app"
DEBUG_LOG="${DEBUG_LOG:-/tmp/m3-debug-final.log}"
ARCHIVE_LOG="${ARCHIVE_LOG:-/tmp/m3-archive-final.log}"
EXPORT_LOG="${EXPORT_LOG:-/tmp/m3-export-final.log}"

mkdir -p "$OUT"

plist_value() {
    /usr/libexec/PlistBuddy -c "Print :$1" "$2" 2>/dev/null || true
}

{
    echo "# M3 archive inspection"
    echo "date: $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    echo "archive: $ARCHIVE"
    echo "app: $APP"
    echo
    echo "## Main app"
    for key in CFBundleDisplayName CFBundleShortVersionString CFBundleVersion CFBundleIdentifier; do
        echo "$key = $(plist_value "$key" "$APP/Info.plist")"
    done
    echo "ITSAppUsesNonExemptEncryption = $(plist_value ITSAppUsesNonExemptEncryption "$APP/Info.plist")"
    echo
    echo "## Embedded extensions"
    find "$APP/PlugIns" "$APP/Extensions" -maxdepth 1 -name "*.appex" -print 2>/dev/null | sort | while read -r plugin; do
        echo "-- $(basename "$plugin")"
        for key in CFBundleDisplayName CFBundleShortVersionString CFBundleVersion CFBundleIdentifier; do
            echo "$key = $(plist_value "$key" "$plugin/Info.plist")"
        done
    done
    echo
    echo "## Main app signature"
    codesign -dvv "$APP" 2>&1 | grep -E "Identifier=|Authority=|TeamIdentifier=|Signed Time=" || true
    echo
    echo "## Main app entitlements"
    codesign -d --entitlements :- "$APP" 2>/dev/null | plutil -p - 2>/dev/null || true
} > "$OUT/app-info.txt"

{
    echo "# Icon assets"
    for icon in "$ROOT"/SFI/Assets.xcassets/AppIcon.appiconset/1024*.png; do
        echo "-- $(basename "$icon")"
        sips -g pixelWidth -g pixelHeight -g hasAlpha "$icon" | tail -3
    done
    echo
    echo "# Compiled app icon files in archive"
    find "$APP" -maxdepth 1 -name "AppIcon*.png" -print | sort
} > "$OUT/icon-check.txt"

[ -f "$DEBUG_LOG" ] && cp "$DEBUG_LOG" "$OUT/debug-build.log"
[ -f "$ARCHIVE_LOG" ] && cp "$ARCHIVE_LOG" "$OUT/release-archive.log"
[ -f "$EXPORT_LOG" ] && cp "$EXPORT_LOG" "$OUT/export.log"

if [ -f "$IPA" ]; then
    shasum -a 256 "$IPA" > "$OUT/ipa-sha256.txt"
    rm -rf "${TMPDIR:-/tmp}/m3-ipa-inspect"
    mkdir -p "${TMPDIR:-/tmp}/m3-ipa-inspect"
    unzip -q "$IPA" -d "${TMPDIR:-/tmp}/m3-ipa-inspect"
    IPA_APP="${TMPDIR:-/tmp}/m3-ipa-inspect/Payload/sing-box.app"
    {
        echo "# M3 IPA inspection"
        echo "date: $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
        echo "ipa: $IPA"
        echo "sha256: $(cut -d' ' -f1 "$OUT/ipa-sha256.txt")"
        echo
        for key in CFBundleDisplayName CFBundleShortVersionString CFBundleVersion CFBundleIdentifier; do
            echo "$key = $(plist_value "$key" "$IPA_APP/Info.plist")"
        done
        echo "ITSAppUsesNonExemptEncryption = $(plist_value ITSAppUsesNonExemptEncryption "$IPA_APP/Info.plist")"
        echo
        echo "## Signature"
        codesign -dvv "$IPA_APP" 2>&1 | grep -E "Identifier=|Authority=|TeamIdentifier=|Signed Time=" || true
        echo
        echo "## Entitlements"
        codesign -d --entitlements :- "$IPA_APP" 2>/dev/null | plutil -p - 2>/dev/null || true
    } > "$OUT/ipa-info.txt"
fi

echo "evidence written to $OUT"
