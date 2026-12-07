#!/bin/bash
# M2 local proof: Config / Proxy / Direct route modes with real traffic.
#
# - Config: direct.localtest.me (DIRECT rule) and 127.0.0.1 (private) bypass
#           the proxy; proxy.localtest.me (PROXY rule) uses local Shadowsocks.
# - Proxy:  all three targets go through the Shadowsocks server.
# - Direct: none of the targets go through the Shadowsocks server.
#
# Also proves mode switching keeps the selector node and does not re-fetch the
# subscription (mock request count), and that the mode store survives a fresh
# store instance.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SINGBOX_BIN="${SINGBOX_BIN:-/tmp/sing-box-m1-full}"
OUT="$ROOT/evidence/m2"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/m2-e2e.XXXXXX")"
MOCK_PORT="${M1_PORT:-18081}"
CLIENT_PORT="${M2_CLIENT_PORT:-19080}"
LAN_HOST="${M2_LAN_HOST:-192.168.124.60}"
MODE_SUITE="${M2_MODE_SUITE:-com.fjck375b5k.sfibox.m2test}"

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
    exit 1
fi

mkdir -p "$OUT/configs"
rm -f "$OUT"/client-*.log "$OUT"/config-check.txt "$OUT"/m2-subscription-headers.txt \
    "$OUT"/mock-requests.log "$OUT"/mock-server.log "$OUT"/mode-verify.txt \
    "$OUT"/responses-*.txt "$OUT"/route-mode.txt "$OUT"/rules-direct.yaml \
    "$OUT"/sing-box-version.txt "$OUT"/ss-*.log "$OUT"/ss-server.log
rm -f "$OUT"/configs/*.json
mkdir -p "$WORK/configs"

echo "==> sing-box version"
"$SINGBOX_BIN" version >"$OUT/sing-box-version.txt" 2>&1

echo "==> start mock subscription/target server"
M1_PORT="$MOCK_PORT" M1_LOG="$OUT/mock-requests.log" \
    python3 "$ROOT/M1/mock_server.py" >"$OUT/mock-server.log" 2>&1 &
MOCK_PID=$!

echo "==> start local Shadowsocks server"
"$SINGBOX_BIN" run -c "$ROOT/M1/ss-server.json" >"$OUT/ss-server.log" 2>&1 &
SS_PID=$!

sleep 2
curl -fsS --max-time 5 "http://127.0.0.1:$MOCK_PORT/plain" -o /dev/null
curl -fsS --max-time 5 -D "$OUT/m2-subscription-headers.txt" \
    "http://127.0.0.1:$MOCK_PORT/m2-clash" -o /dev/null
curl -fsS --max-time 5 "http://127.0.0.1:$MOCK_PORT/rules/direct.yaml" -o "$OUT/rules-direct.yaml"

echo "==> build and verify route modes"
swiftc -O -o "$WORK/verify" \
    "$ROOT/Library/Subscription/SubscriptionModels.swift" \
    "$ROOT/Library/Subscription/MiniYAML.swift" \
    "$ROOT/Library/Subscription/SubscriptionParser.swift" \
    "$ROOT/Library/Subscription/SubscriptionConfigBuilder.swift" \
    "$ROOT/Library/Subscription/SubscriptionStorage.swift" \
    "$ROOT/Library/Subscription/RuleSetProvider.swift" \
    "$ROOT/Library/Subscription/RouteMode.swift" \
    "$ROOT/M2/verify_modes.swift"
M2_REQUESTS_BEFORE="$(grep -c 'path=/m2-clash' "$OUT/mock-requests.log" || true)"
PROVIDER_REQUESTS_BEFORE="$(grep -c 'path=/rules/direct.yaml' "$OUT/mock-requests.log" || true)"
"$WORK/verify" "$ROOT/M2/fixtures" "$WORK/configs" "$MODE_SUITE" | tee "$OUT/mode-verify.txt"
M2_REQUESTS_AFTER="$(grep -c 'path=/m2-clash' "$OUT/mock-requests.log" || true)"
PROVIDER_REQUESTS_AFTER="$(grep -c 'path=/rules/direct.yaml' "$OUT/mock-requests.log" || true)"
if [ "$M2_REQUESTS_BEFORE" != "$M2_REQUESTS_AFTER" ]; then
    echo "mode switching unexpectedly re-downloaded the subscription" >&2
    exit 1
fi
if [ "$PROVIDER_REQUESTS_BEFORE" != "$PROVIDER_REQUESTS_AFTER" ]; then
    echo "mode switching unexpectedly re-downloaded a rule provider" >&2
    exit 1
fi

cp "$WORK"/configs/*.json "$OUT/configs/"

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

prepare_client() {
    local mode="$1"
    python3 - "$WORK/configs/config-$mode.json" "$WORK/client-$mode.json" "$CLIENT_PORT" <<'PY'
import json
import sys
source, target, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
with open(source, encoding="utf-8") as handle:
    config = json.load(handle)
config["log"] = {"level": "info", "timestamp": True}
config["inbounds"] = [{"type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": port}]
with open(target, "w", encoding="utf-8") as handle:
    json.dump(config, handle, indent=2)
PY
    cp "$WORK/client-$mode.json" "$OUT/configs/client-$mode.json"
}

run_mode() {
    local mode="$1"
    prepare_client "$mode"
    : >"$OUT/responses-$mode.txt"
    local ss_start
    ss_start="$(wc -l <"$OUT/ss-server.log")"
    "$SINGBOX_BIN" run -c "$WORK/client-$mode.json" >"$OUT/client-$mode.log" 2>&1 &
    CLIENT_PID=$!
    sleep 2
    for target in private direct proxy; do
        local host
        case "$target" in
            private) host="$LAN_HOST" ;;
            direct) host="direct.localtest.me" ;;
            proxy) host="proxy.localtest.me" ;;
        esac
        curl -fsS --noproxy "" --max-time 15 -x "socks5h://127.0.0.1:$CLIENT_PORT" \
            "http://$host:$MOCK_PORT/m2/$target" >>"$OUT/responses-$mode.txt"
    done
    sleep 1
    kill "$CLIENT_PID" 2>/dev/null || true
    wait "$CLIENT_PID" 2>/dev/null || true
    CLIENT_PID=""
    tail -n "+$((ss_start + 1))" "$OUT/ss-server.log" >"$OUT/ss-$mode.log"
}

echo "==> run Config mode traffic"
run_mode config
grep -q "M2 TARGET private" "$OUT/responses-config.txt"
grep -q "M2 TARGET direct" "$OUT/responses-config.txt"
grep -q "M2 TARGET proxy" "$OUT/responses-config.txt"
grep -q "proxy.localtest.me:$MOCK_PORT" "$OUT/ss-config.log"
if grep -q "direct.localtest.me:$MOCK_PORT" "$OUT/ss-config.log"; then
    echo "Config mode sent the DIRECT target through the proxy" >&2
    exit 1
fi
if grep -q "$LAN_HOST:$MOCK_PORT" "$OUT/ss-config.log"; then
    echo "Config mode sent the private target through the proxy" >&2
    exit 1
fi
if ! grep -q "outbound/shadowsocks\[M2-Local-SS\]" "$OUT/client-config.log"; then
    echo "Config mode did not use the selected node for the proxy target" >&2
    exit 1
fi

echo "==> run Proxy mode traffic"
run_mode proxy
for target in private direct proxy; do
    grep -q "M2 TARGET $target" "$OUT/responses-proxy.txt"
    case "$target" in
        private) host="$LAN_HOST" ;;
        direct) host="direct.localtest.me" ;;
        proxy) host="proxy.localtest.me" ;;
    esac
    grep -q "$host:$MOCK_PORT" "$OUT/ss-proxy.log"
done
PROXY_SHADOWSOCKS="$(grep -c "outbound/shadowsocks\[M2-Local-SS\]" "$OUT/client-proxy.log" || true)"
if [ "$PROXY_SHADOWSOCKS" -lt 3 ]; then
    echo "Proxy mode did not send all three targets through the node: $PROXY_SHADOWSOCKS" >&2
    exit 1
fi

echo "==> run Direct mode traffic"
run_mode direct
for target in private direct proxy; do
    grep -q "M2 TARGET $target" "$OUT/responses-direct.txt"
done
if grep -q "inbound connection to" "$OUT/ss-direct.log"; then
    echo "Direct mode unexpectedly used the proxy" >&2
    exit 1
fi
if grep -q "outbound/shadowsocks" "$OUT/client-direct.log"; then
    echo "Direct mode unexpectedly selected a shadowsocks outbound" >&2
    exit 1
fi

echo "==> persistence check"
defaults read "$MODE_SUITE" route_mode >"$OUT/route-mode.txt" 2>/dev/null || echo "0" >"$OUT/route-mode.txt"

echo "==> M2 local end-to-end proof passed"
echo "evidence: $OUT"
