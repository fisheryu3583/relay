#!/bin/bash
# Collects M4 archive / IPA inspection evidence without touching a device.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARCHIVE="${ARCHIVE:-$ROOT/build/m4/Cairnet.xcarchive}"
DEV_IPA="${DEV_IPA:-$ROOT/build/m4/export/development/Cairnet-development.ipa}"
STORE_IPA="${STORE_IPA:-$ROOT/build/m4/export/appstore/Cairnet.ipa}"
OUT="$ROOT/evidence/m4"
APP="$ARCHIVE/Products/Applications/sing-box.app"
DEBUG_LOG="${DEBUG_LOG:-/tmp/m4-debug-final.log}"
ARCHIVE_LOG="${ARCHIVE_LOG:-/tmp/m4-archive.log}"
DEV_LOG="${DEV_LOG:-/tmp/m4-export-development.log}"
STORE_LOG="${STORE_LOG:-/tmp/m4-export-appstore.log}"

mkdir -p "$OUT"

plist_value() {
    /usr/libexec/PlistBuddy -c "Print :$1" "$2" 2>/dev/null || true
}

{
    echo "# M4 archive inspection"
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
    echo "# Compiled app icons in archive"
    find "$APP" -maxdepth 1 -name "AppIcon*.png" -print | sort
} > "$OUT/icon-check.txt"

inspect_ipa() {
    local ipa="$1"
    local label="$2"
    [ -f "$ipa" ] || return 0
    local temp
    temp="$(mktemp -d "${TMPDIR:-/tmp}/m4-ipa.XXXXXX")"
    unzip -q "$ipa" -d "$temp"
    local app="$temp/Payload/sing-box.app"
    {
        echo "# $label IPA inspection"
        echo "date: $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
        echo "ipa: $ipa"
        echo "sha256: $(shasum -a 256 "$ipa" | cut -d' ' -f1)"
        echo
        for key in CFBundleDisplayName CFBundleShortVersionString CFBundleVersion CFBundleIdentifier; do
            echo "$key = $(plist_value "$key" "$app/Info.plist")"
        done
        echo
        echo "## Signature"
        codesign -dvv "$app" 2>&1 | grep -E "Identifier=|Authority=|TeamIdentifier=|Signed Time=" || true
        echo
        echo "## Entitlements"
        codesign -d --entitlements :- "$app" 2>/dev/null | plutil -p - 2>/dev/null || true
    } > "$OUT/$label-info.txt"
    rm -rf "$temp"
}

inspect_ipa "$DEV_IPA" "development"
inspect_ipa "$STORE_IPA" "appstore"
{
    for ipa in "$DEV_IPA" "$STORE_IPA"; do
        [ -f "$ipa" ] && shasum -a 256 "$ipa"
    done
} > "$OUT/ipa-sha256.txt"

[ -f "$DEBUG_LOG" ] && cp "$DEBUG_LOG" "$OUT/debug-build.log"
[ -f "$ARCHIVE_LOG" ] && cp "$ARCHIVE_LOG" "$OUT/release-archive.log"
[ -f "$DEV_LOG" ] && cp "$DEV_LOG" "$OUT/export-development.log"
[ -f "$STORE_LOG" ] && cp "$STORE_LOG" "$OUT/export-appstore.log"
cp "$ROOT/build/m4/ExportOptions-Development.plist" "$OUT/" 2>/dev/null || true
cp "$ROOT/build/m4/ExportOptions-AppStore.plist" "$OUT/" 2>/dev/null || true

find "$OUT" -type f \( -name "*.txt" -o -name "*.log" -o -name "*.plist" \) -print0 \
    | xargs -0 perl -pi -e 's/\r\n/\n/g; s/[ \t]+$//'

echo "M4 evidence written to $OUT"
