#!/bin/bash
# M4 DNS/sniff live regression. Runs a local Shadowsocks server, a generated
# mixed-inbound client, a local HTTPS target, and checks the DNS/sniff config.
#
# Required: SS_HOST, the Mac's LAN IP reachable by the local Shadowsocks server.
# Optional: SS_PORT, MIXED_PORT, HTTP_PORT, HTTPS_PORT, OUT, ARTIFACTS,
#           SINGBOX, SNIFF_HOST, DOMAIN_HOST.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-$ROOT/evidence/m4/dns-sniff}"
ARTIFACTS="${ARTIFACTS:-/tmp/m4-dns-sniff}"
SS_HOST="${SS_HOST:-}"
SS_PORT="${SS_PORT:-18388}"
MIXED_PORT="${MIXED_PORT:-18080}"
HTTP_PORT="${HTTP_PORT:-19090}"
HTTPS_PORT="${HTTPS_PORT:-19443}"
SINGBOX="${SINGBOX:-/tmp/sing-box-check}"
SNIFF_HOST="${SNIFF_HOST:-www.google.com}"
DOMAIN_HOST="${DOMAIN_HOST:-www.localtest.me}"

if [ -z "$SS_HOST" ]; then
    echo "SS_HOST is required (the Mac's LAN IP, e.g. 192.168.124.60)" >&2
    exit 2
fi

mkdir -p "$OUT" "$ARTIFACTS"

echo "== build host sing-box =="
if [ ! -x "$SINGBOX" ]; then
    (cd "$ROOT/.build/sing-box" && go build -o "$SINGBOX" ./cmd/sing-box)
fi
"$SINGBOX" version | tee "$OUT/sing-box-version.txt"

echo "== build config generator =="
swiftc -O -o /tmp/m4-dns-sniff-gen \
    "$ROOT/Library/Subscription/SubscriptionModels.swift" \
    "$ROOT/Library/Subscription/MiniYAML.swift" \
    "$ROOT/Library/Subscription/SubscriptionParser.swift" \
    "$ROOT/Library/Subscription/SubscriptionConfigBuilder.swift" \
    "$ROOT/Library/Subscription/SubscriptionStorage.swift" \
    "$ROOT/Library/Subscription/RuleSetProvider.swift" \
    "$ROOT/Library/Subscription/RouteMode.swift" \
    "$ROOT/M4/verify_dns_sniff.swift"
/tmp/m4-dns-sniff-gen "$SS_HOST" "$SS_PORT" "$MIXED_PORT" "$ARTIFACTS" | tee "$OUT/config-generator.txt"

wait_port() {
    local host="$1" port="$2" name="$3" pid="$4"
    for _ in $(seq 1 100); do
        if nc -z "$host" "$port" >/dev/null 2>&1; then
            return 0
        fi
        if ! kill -0 "$pid" 2>/dev/null; then
            echo "$name exited before listening on $host:$port" >&2
            return 1
        fi
        sleep 0.1
    done
    echo "timed out waiting for $name on $host:$port" >&2
    return 1
}

cat > "$ARTIFACTS/ss-server.json" <<EOF
{
  "log": {"level": "info"},
  "inbounds": [
    {
      "type": "shadowsocks",
      "tag": "ss-in",
      "listen": "0.0.0.0",
      "listen_port": $SS_PORT,
      "method": "aes-128-gcm",
      "password": "test-password"
    }
  ],
  "outbounds": [{"type": "direct", "tag": "direct"}],
  "route": {
    "rules": [
      {
        "domain": ["$SNIFF_HOST"],
        "action": "route-options",
        "override_address": "127.0.0.1",
        "override_port": $HTTPS_PORT
      }
    ]
  }
}
EOF

mkdir -p "$ARTIFACTS/http"
printf 'local-ok\n' > "$ARTIFACTS/http/hello.txt"
openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$ARTIFACTS/key.pem" -out "$ARTIFACTS/cert.pem" -days 1 \
    -subj "/CN=$SNIFF_HOST" \
    -addext "subjectAltName=DNS:$SNIFF_HOST,DNS:$DOMAIN_HOST,DNS:localtest.me" \
    > "$OUT/openssl.log" 2>&1

cat > "$ARTIFACTS/https.py" <<PY
import http.server, ssl, os
os.chdir("$ARTIFACTS/http")
httpd = http.server.HTTPServer(("127.0.0.1", $HTTPS_PORT), http.server.SimpleHTTPRequestHandler)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain("$ARTIFACTS/cert.pem", "$ARTIFACTS/key.pem")
httpd.socket = ctx.wrap_socket(httpd.socket, server_side=True)
httpd.serve_forever()
PY

SS_PID=""
CLIENT_PID=""
HTTP_PID=""
HTTPS_PID=""
cleanup() {
    for pid in "$CLIENT_PID" "$HTTP_PID" "$HTTPS_PID" "$SS_PID"; do
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
        fi
    done
}
trap cleanup EXIT

echo "== start local Shadowsocks server =="
"$SINGBOX" run -c "$ARTIFACTS/ss-server.json" > "$OUT/ss-server.log" 2>&1 &
SS_PID=$!
wait_port 127.0.0.1 "$SS_PORT" "ss-server" "$SS_PID"

echo "== start local HTTPS target =="
python3 "$ARTIFACTS/https.py" > "$OUT/local-https.log" 2>&1 &
HTTPS_PID=$!
wait_port 127.0.0.1 "$HTTPS_PORT" "local-https" "$HTTPS_PID"

echo "== start sniff client =="
"$SINGBOX" run -c "$ARTIFACTS/client.json" > "$OUT/client-sniff.log" 2>&1 &
CLIENT_PID=$!
wait_port 127.0.0.1 "$MIXED_PORT" "sniff-client" "$CLIENT_PID"

echo "== domain through SOCKS5h (expect 200/local-ok) =="
set +e
DOMAIN_CODE=$(curl -sS -k --max-time 15 -o "$ARTIFACTS/domain-body.txt" -w '%{http_code}' \
    --socks5-hostname "127.0.0.1:$MIXED_PORT" \
    "https://$DOMAIN_HOST:$HTTPS_PORT/hello.txt" 2> "$OUT/curl-domain.err")
DOMAIN_EXIT=$?
set -e
DOMAIN_BODY=$(cat "$ARTIFACTS/domain-body.txt" 2>/dev/null || true)
echo "domain curl exit=$DOMAIN_EXIT http=$DOMAIN_CODE body=$DOMAIN_BODY" | tee "$OUT/curl-domain.txt"

# The client config carries a live-test-only route-options rule matching the
# SNI domain. sing-box 1.14 still keeps the dialed IP after sniff (the legacy
# sniff_override_destination field was removed), so this rule is what proves
# the SNI was recovered; the app itself relies on DNS for the domain path.
echo "== poisoned IP + SNI through SOCKS5 (expect 200/local-ok) =="
set +e
SNIFF_CODE=$(curl -sS -k --max-time 10 -o "$ARTIFACTS/sniff-body.txt" -w '%{http_code}' \
    --socks5 "127.0.0.1:$MIXED_PORT" \
    --resolve "$SNIFF_HOST:443:203.0.113.1" \
    "https://$SNIFF_HOST/hello.txt" 2> "$OUT/curl-sniff.err")
SNIFF_EXIT=$?
set -e
SNIFF_BODY=$(cat "$ARTIFACTS/sniff-body.txt" 2>/dev/null || true)
echo "sniff curl exit=$SNIFF_EXIT http=$SNIFF_CODE body=$SNIFF_BODY" | tee "$OUT/curl-sniff.txt"

kill "$CLIENT_PID" 2>/dev/null || true
wait "$CLIENT_PID" 2>/dev/null || true
CLIENT_PID=""
sleep 0.5

echo "== no-sniff control (expect failure) =="
"$SINGBOX" run -c "$ARTIFACTS/client-no-sniff.json" > "$OUT/client-no-sniff.log" 2>&1 &
CLIENT_PID=$!
wait_port 127.0.0.1 "$MIXED_PORT" "no-sniff-client" "$CLIENT_PID"

set +e
CONTROL_CODE=$(curl -sS -k --max-time 8 -o /dev/null -w '%{http_code}' \
    --socks5 "127.0.0.1:$MIXED_PORT" \
    --resolve "$SNIFF_HOST:443:203.0.113.1" \
    "https://$SNIFF_HOST/hello.txt" 2> "$OUT/curl-no-sniff.err")
CONTROL_EXIT=$?
set -e
echo "no-sniff curl exit=$CONTROL_EXIT http=$CONTROL_CODE" | tee "$OUT/curl-no-sniff.txt"

kill "$CLIENT_PID" 2>/dev/null || true
wait "$CLIENT_PID" 2>/dev/null || true
CLIENT_PID=""
sleep 0.5

echo "== local direct-rule + HTTP Host sniff regression (expect 200/local-ok) =="
(cd "$ARTIFACTS/http" && python3 -m http.server "$HTTP_PORT" --bind 127.0.0.1 > "$OUT/local-http.log" 2>&1) &
HTTP_PID=$!
wait_port 127.0.0.1 "$HTTP_PORT" "local-http" "$HTTP_PID"

"$SINGBOX" run -c "$ARTIFACTS/client-direct.json" > "$OUT/client-direct.log" 2>&1 &
CLIENT_PID=$!
wait_port 127.0.0.1 "$MIXED_PORT" "direct-client" "$CLIENT_PID"

set +e
DIRECT_CODE=$(curl -sS --max-time 10 -o "$ARTIFACTS/direct-body.txt" -w '%{http_code}' \
    --socks5 "127.0.0.1:$MIXED_PORT" \
    --resolve "local.test:$HTTP_PORT:127.0.0.1" \
    "http://local.test:$HTTP_PORT/hello.txt" 2> "$OUT/curl-direct.err")
DIRECT_EXIT=$?
set -e
DIRECT_BODY=$(cat "$ARTIFACTS/direct-body.txt" 2>/dev/null || true)
echo "direct curl exit=$DIRECT_EXIT http=$DIRECT_CODE body=$DIRECT_BODY" | tee "$OUT/curl-direct.txt"

echo "== three-mode sing-box check =="
: > "$OUT/mode-check.txt"
CHECK_FAILED=0
for file in "$ARTIFACTS"/mode-*.json; do
    echo "-- $(basename "$file")" | tee -a "$OUT/mode-check.txt"
    if "$SINGBOX" check -c "$file" >> "$OUT/mode-check.txt" 2>&1; then
        echo "exit=0" | tee -a "$OUT/mode-check.txt"
    else
        echo "exit=$?" | tee -a "$OUT/mode-check.txt"
        CHECK_FAILED=1
    fi
done

# sing-box 1.14 sniff fills metadata.Domain for rule matching but keeps the
# dialed IP. The sniff client therefore carries a test-only route-options rule
# that turns the recovered SNI into the destination; the no-sniff control omits
# both that rule and the sniff action and must fail on the TEST-NET IP.
if [ "$DOMAIN_CODE" = "200" ] && [ "$DOMAIN_BODY" = "local-ok" ] && \
   [ "$SNIFF_CODE" = "200" ] && [ "$SNIFF_BODY" = "local-ok" ] && \
   [ "$CONTROL_CODE" != "200" ] && [ "$DIRECT_CODE" = "200" ] && \
   [ "$DIRECT_BODY" = "local-ok" ] && [ "$CHECK_FAILED" = "0" ]; then
    {
        echo "domain-path: 200/local-ok"
        echo "poisoned-ip-sni: 200/local-ok"
        echo "no-sniff control: http=$CONTROL_CODE"
        echo "direct-rule: 200/local-ok"
        echo "mode-check: all exit 0"
        echo "note: sing-box 1.14 sniff fills metadata.Domain but keeps the dialed IP;"
        echo "the test-only route-options rule turns that domain into the destination."
        echo "DNS/sniff verification passed"
    } | tee "$OUT/result.txt"
    exit 0
fi

echo "DNS/sniff verification FAILED: domain=$DOMAIN_CODE sniff=$SNIFF_CODE control=$CONTROL_CODE direct=$DIRECT_CODE check_failed=$CHECK_FAILED" | tee "$OUT/result.txt"
exit 1
