#!/bin/bash
# M1 local end-to-end proof.
#
# Starts the mock subscription/target server and a local sing-box Shadowsocks
# server, converts every fixture into a sing-box config, validates the configs
# with the pinned sing-box v1.14.8 binary, then sends real HTTP traffic through
# a sing-box client that uses the generated Shadowsocks outbound.
#
# Usage:
#   SINGBOX_BIN=/tmp/sing-box-m1-full M1/run-local-e2e.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SINGBOX_BIN="${SINGBOX_BIN:-/tmp/sing-box-m1-full}"
OUT="$ROOT/evidence/m1"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/m1-e2e.XXXXXX")"
MOCK_PORT="${M1_PORT:-18081}"
CLIENT_PORT="${M1_CLIENT_PORT:-19080}"

MOCK_PID=""
SS_PID=""
CLIENT_PID=""

cleanup() {
    set +e
    [ -n "$CLIENT_PID" ] && kill "$CLIENT_PID" 2>/dev/null
    [ -n "$SS_PID" ] && kill "$SS_PID" 2>/dev/null
    [ -n "$MOCK_PID" ] && kill "$MOCK_PID" 2>/dev/null
    wait 2>/dev/null
    rm -rf "$WORK"
}
trap cleanup EXIT

if [ ! -x "$SINGBOX_BIN" ]; then
    echo "sing-box binary not found: $SINGBOX_BIN" >&2
    echo "Build the pinned v1.14.8 binary first, e.g.:" >&2
    echo "  cd .build/sing-box && go build -tags 'with_quic,with_utls,with_gvisor' -o /tmp/sing-box-m1-full ./cmd/sing-box" >&2
    exit 1
fi

mkdir -p "$OUT"
rm -f "$OUT/client.log" "$OUT/config-check.txt" "$OUT/mock-requests.log" \
    "$OUT/mock-server.log" "$OUT/parser-builder.txt" "$OUT/sing-box-version.txt" \
    "$OUT/ss-server.log" "$OUT/subscription-headers.txt" "$OUT/traffic-proof.txt"
mkdir -p "$WORK/configs"

echo "==> sing-box binary"
"$SINGBOX_BIN" version >"$OUT/sing-box-version.txt" 2>&1

echo "==> start mock server on :$MOCK_PORT"
M1_PORT="$MOCK_PORT" M1_LOG="$OUT/mock-requests.log" \
    python3 "$ROOT/M1/mock_server.py" >"$OUT/mock-server.log" 2>&1 &
MOCK_PID=$!

echo "==> start Shadowsocks server on :18388"
"$SINGBOX_BIN" run -c "$ROOT/M1/ss-server.json" >"$OUT/ss-server.log" 2>&1 &
SS_PID=$!

sleep 2
curl -fsS --max-time 5 "http://127.0.0.1:$MOCK_PORT/plain" -o /dev/null
curl -fsS --max-time 5 -D "$OUT/subscription-headers.txt" \
    "http://127.0.0.1:$MOCK_PORT/clash" -o /dev/null

echo "==> parse fixtures and build configs"
swiftc -O -o "$WORK/verify" \
    "$ROOT/Library/Subscription/SubscriptionModels.swift" \
    "$ROOT/Library/Subscription/MiniYAML.swift" \
    "$ROOT/Library/Subscription/SubscriptionParser.swift" \
    "$ROOT/Library/Subscription/SubscriptionConfigBuilder.swift" \
    "$ROOT/Library/Subscription/SubscriptionStorage.swift" \
    "$ROOT/Library/Subscription/RouteMode.swift" \
    "$ROOT/M1/verify_configs.swift"
"$WORK/verify" "$ROOT/M1/fixtures" "$WORK/configs" | tee "$OUT/parser-builder.txt"

echo "==> validate generated configs"
: >"$OUT/config-check.txt"
for config in "$WORK"/configs/*.json; do
    name="$(basename "$config")"
    if "$SINGBOX_BIN" check -c "$config" >>"$OUT/config-check.txt" 2>&1; then
        echo "OK   $name" >>"$OUT/config-check.txt"
    else
        echo "FAIL $name" >>"$OUT/config-check.txt"
        cat "$OUT/config-check.txt"
        exit 1
    fi
done

echo "==> build local client from the generated Clash config"
python3 - "$WORK/configs/clash.yaml.json" "$WORK/client.json" "$CLIENT_PORT" <<'PY'
import json
import sys

source, target, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
with open(source, encoding="utf-8") as handle:
    config = json.load(handle)
config["inbounds"] = [{
    "type": "mixed",
    "tag": "mixed-in",
    "listen": "127.0.0.1",
    "listen_port": port,
}]
with open(target, "w", encoding="utf-8") as handle:
    json.dump(config, handle, indent=2)
PY

echo "==> start client and send traffic through the Shadowsocks node"
"$SINGBOX_BIN" run -c "$WORK/client.json" >"$OUT/client.log" 2>&1 &
CLIENT_PID=$!
sleep 2

{
    echo "# target through generated Shadowsocks outbound"
    curl -fsS --noproxy "" --max-time 15 -x "socks5h://127.0.0.1:$CLIENT_PORT" \
        "http://127.0.0.1:$MOCK_PORT/target"
    echo
    echo "# external target through generated Shadowsocks outbound"
    curl -fsS --noproxy "" --max-time 20 -x "socks5h://127.0.0.1:$CLIENT_PORT" \
        "https://example.com" -o "$WORK/example.html"
    head -c 80 "$WORK/example.html"
    echo
} >"$OUT/traffic-proof.txt" 2>&1

grep -q "m1-target-ok-20261206" "$OUT/traffic-proof.txt"
grep -q "outbound/shadowsocks\[M1-Local-SS\]" "$OUT/client.log"
grep -q "inbound/shadowsocks\[ss-in\]" "$OUT/ss-server.log"

echo "==> local end-to-end proof passed"
echo "evidence: $OUT"
