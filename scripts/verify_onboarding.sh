#!/usr/bin/env bash
# Deterministic macOS verification gate for Claude Code CLI onboarding (v2).
# Checks 5 domains:
#   A. Cleanliness & zero legacy Claude/Desktop traces
#   B. macOS timezone & anti-location-drift settings
#   C. Main Clash Verge TUN baseline (IPv6 block, DNS Fake-IP, Tailscale non-interference)
#   D. Claude Code CLI installation, privacy settings.json, login stage verification
#   E. Dedicated Fail-Closed Local Bridge, Proxy Isolation, Anti-Double-Hop & TZ Injection
#
# Exit codes:
#   0 = All required checks PASSED (WARNs allowed)
#   1 = One or more required checks FAILED

set -u

STAGE="pre-login"
EXPECTED_IP=""
EXPECTED_COUNTRY=""
EXPECTED_TZ=""
INJECTED_TZ=""
BRIDGE_PORT="27895"
CLASH_CONFIG=""
JSON_OUT=0

usage() {
  cat <<EOF
Usage: bash scripts/verify_onboarding.sh [options]

Options:
  --stage <pre-login|post-login>   Verification stage (default: pre-login)
  --expected-ip <IPv4>             Require Claude egress IP to match this exact IPv4
  --expected-country <CC>          Require Claude egress country code (e.g. US, SG)
  --expected-tz <IANA_TZ>          Require exact macOS system timezone (optional)
  --injected-tz <IANA_TZ>          Require exact TZ injected into Claude CLI wrapper & settings.json
  --bridge-port <port|0>           Dedicated local bridge port (default: 27895; pass 0 for TUN-only mode)
  --clash-config <path>            Explicit path to active Clash/Mihomo config.yaml
  --json                           Emit machine-readable JSON report at the end
  -h, --help                       Show this help
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --stage) STAGE="${2:-}"; shift ;;
    --expected-ip) EXPECTED_IP="${2:-}"; shift ;;
    --expected-country) EXPECTED_COUNTRY="${2:-}"; shift ;;
    --expected-tz) EXPECTED_TZ="${2:-}"; shift ;;
    --injected-tz) INJECTED_TZ="${2:-}"; shift ;;
    --bridge-port) BRIDGE_PORT="${2:-}"; shift ;;
    --clash-config) CLASH_CONFIG="${2:-}"; shift ;;
    --json) JSON_OUT=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 1 ;;
  esac
  shift
done

if [ "$STAGE" != "pre-login" ] && [ "$STAGE" != "post-login" ]; then
  echo "Invalid --stage: $STAGE (must be pre-login or post-login)" >&2
  exit 1
fi

RED='\033[0;31m'
YELLOW='\033[0;33m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
NC='\033[0m'

PASS_COUNT=0
FAIL_COUNT=0
WARN_COUNT=0
RESULTS_TMP="$(mktemp /tmp/claude_verify_results.XXXXXX)"
trap 'rm -f "$RESULTS_TMP"' EXIT

record_result() {
  local id="$1"
  local status="$2"
  local title="$3"
  local detail="$4"
  printf '%s\t%s\t%s\t%s\n' "$id" "$status" "$title" "$detail" >> "$RESULTS_TMP"
  case "$status" in
    PASS)
      PASS_COUNT=$((PASS_COUNT + 1))
      printf "  ${GREEN}[PASS]${NC} %-4s %s — %s\n" "$id" "$title" "$detail"
      ;;
    FAIL)
      FAIL_COUNT=$((FAIL_COUNT + 1))
      printf "  ${RED}[FAIL]${NC} %-4s %s — %s\n" "$id" "$title" "$detail"
      ;;
    WARN)
      WARN_COUNT=$((WARN_COUNT + 1))
      printf "  ${YELLOW}[WARN]${NC} %-4s %s — %s\n" "$id" "$title" "$detail"
      ;;
  esac
}

echo "========================================================================"
echo "  Claude Code CLI — macOS Onboarding Verification Report (v2)"
echo "  Stage: $STAGE | Bridge Mode: $([ "$BRIDGE_PORT" != "0" ] && echo "Dedicated 127.0.0.1:$BRIDGE_PORT (Fail-Closed)" || echo "Main Clash TUN-only")"
echo "  Time : $(date '+%Y-%m-%d %H:%M:%S %z')"
[ -n "$EXPECTED_IP" ] && echo "  Expected Claude Egress IP : $EXPECTED_IP"
[ -n "$EXPECTED_COUNTRY" ] && echo "  Expected Egress Country   : $EXPECTED_COUNTRY"
[ -n "$EXPECTED_TZ" ] && echo "  Expected System TZ        : $EXPECTED_TZ"
[ -n "$INJECTED_TZ" ] && echo "  Expected Injected CLI TZ  : $INJECTED_TZ"
echo "========================================================================"

# ======================================================================
# Domain A: Legacy Claude Traces & Desktop Cleanup
# ======================================================================
printf "\n${CYAN}[Domain A] Legacy Claude & Desktop Trace Hygiene${NC}\n"

# A1. Running processes
A1_PROCS="$(ps -axo pid,args | grep -iE '(/Claude\.app|chrome-native-host)' | grep -v grep || true)"
if [ "$STAGE" = "pre-login" ]; then
  A1_CLI="$(ps -axo pid,args | grep -E '[ /]claude( |$)' | grep -v grep | grep -v 'verify_onboarding\.sh' || true)"
  A1_PROCS="$(printf "%s\n%s" "$A1_PROCS" "$A1_CLI" | sed '/^$/d')"
fi
if [ -z "$A1_PROCS" ]; then
  record_result "A1" "PASS" "No legacy Claude/Desktop processes" "0 conflicting processes"
else
  record_result "A1" "FAIL" "No legacy Claude/Desktop processes" "Active process detected: $(echo "$A1_PROCS" | head -n 1)"
fi

# A2. Claude Desktop App removed
if [ -e "/Applications/Claude.app" ] || [ -e "$HOME/Applications/Claude.app" ]; then
  record_result "A2" "FAIL" "Claude Desktop App removed" "Found Claude.app in Applications"
else
  record_result "A2" "PASS" "Claude Desktop App removed" "Not installed"
fi

# A3. ~/Library Desktop & device registry traces
A3_FOUND=""
for p in \
  "$HOME/Library/Application Support/Claude" \
  "$HOME/Library/Caches/Claude" \
  "$HOME/Library/Logs/Claude"; do
  [ -e "$p" ] && A3_FOUND="$A3_FOUND $p"
done
shopt -s nullglob
for p in \
  "$HOME"/Library/Application\ Support/com.anthropic.* \
  "$HOME"/Library/Caches/com.anthropic.* \
  "$HOME"/Library/Preferences/com.anthropic.* \
  "$HOME"/Library/HTTPStorages/com.anthropic.* \
  "$HOME"/Library/Saved\ Application\ State/com.anthropic.*; do
  A3_FOUND="$A3_FOUND $p"
done
shopt -u nullglob
if [ -z "$A3_FOUND" ]; then
  record_result "A3" "PASS" "~/Library Claude traces clean" "0 files/dirs found"
else
  record_result "A3" "FAIL" "~/Library Claude traces clean" "Residual paths:$A3_FOUND"
fi

# A4. macOS Keychain credentials
A4_SAFE="$(security dump-keychain 2>/dev/null | grep -i '"Claude Safe Storage"' || true)"
A4_CLI="$(security dump-keychain 2>/dev/null | grep -i '"Claude Code-credentials' || true)"
if [ -n "$A4_SAFE" ]; then
  record_result "A4" "FAIL" "Keychain Claude Safe Storage clean" "Claude Safe Storage still present in Keychain"
elif [ "$STAGE" = "pre-login" ] && [ -n "$A4_CLI" ]; then
  record_result "A4" "FAIL" "Keychain pre-login clean" "Legacy Claude Code-credentials still present in Keychain"
else
  record_result "A4" "PASS" "Keychain credentials state" "Clean for stage=$STAGE"
fi

# A5. Home dir legacy fingerprints & NativeMessagingHosts
A5_ISSUES=""
if [ "$STAGE" = "pre-login" ]; then
  if [ -f "$HOME/.claude.json" ]; then
    A5_ISSUES="$A5_ISSUES ~/.claude.json"
  fi
  for sub in .credentials.json projects history.jsonl statsig telemetry backups; do
    [ -e "$HOME/.claude/$sub" ] && A5_ISSUES="$A5_ISSUES ~/.claude/$sub"
  done
fi
shopt -s nullglob
for nmh in \
  "$HOME"/Library/Application\ Support/Google/Chrome/NativeMessagingHosts/com.anthropic.* \
  "$HOME"/Library/Application\ Support/Microsoft\ Edge/NativeMessagingHosts/com.anthropic.* \
  "$HOME"/Library/Application\ Support/BraveSoftware/Brave-Browser/NativeMessagingHosts/com.anthropic.* \
  "$HOME"/Library/Application\ Support/Arc/User\ Data/NativeMessagingHosts/com.anthropic.*; do
  A5_ISSUES="$A5_ISSUES $nmh"
done
shopt -u nullglob
if [ -z "$A5_ISSUES" ]; then
  record_result "A5" "PASS" "Home fingerprints & NativeMessagingHosts" "Clean for stage=$STAGE"
else
  record_result "A5" "FAIL" "Home fingerprints & NativeMessagingHosts" "Residual items:$A5_ISSUES"
fi

# A6. Chromium Cookies check
A6_OUT="$(python3 - <<'PY'
import glob, os, shutil, sqlite3, tempfile

home = os.path.expanduser("~")
roots = [
    ("Chrome", os.path.join(home, "Library/Application Support/Google/Chrome")),
    ("Edge", os.path.join(home, "Library/Application Support/Microsoft Edge")),
    ("Brave", os.path.join(home, "Library/Application Support/BraveSoftware/Brave-Browser")),
    ("Arc", os.path.join(home, "Library/Application Support/Arc/User Data")),
    ("Chromium", os.path.join(home, "Library/Application Support/Chromium")),
]
total = 0
details = []
for name, root in roots:
    if not os.path.isdir(root):
        continue
    dbs = glob.glob(os.path.join(root, "*", "Cookies")) + glob.glob(os.path.join(root, "*", "Network", "Cookies"))
    for db in sorted(set(dbs)):
        if not os.path.isfile(db):
            continue
        tmp = None
        try:
            fd, tmp = tempfile.mkstemp(prefix="claude_v_ck_", suffix=".db")
            os.close(fd)
            shutil.copy2(db, tmp)
            conn = sqlite3.connect(tmp)
            cnt = conn.execute(
                "SELECT COUNT(*) FROM cookies WHERE host_key LIKE '%claude.ai%' OR host_key LIKE '%anthropic.com%' OR host_key LIKE '%claudeusercontent.com%'"
            ).fetchone()[0]
            conn.close()
            if cnt > 0:
                total += cnt
                details.append(f"{name}:{cnt}")
        except Exception:
            pass
        finally:
            if tmp and os.path.exists(tmp):
                os.remove(tmp)
print(f"{total}|{' '.join(details)}")
PY
)"
A6_TOTAL="${A6_OUT%%|*}"
A6_DETAIL="${A6_OUT#*|}"
if [ "${A6_TOTAL:-0}" -eq 0 ]; then
  record_result "A6" "PASS" "Chromium browser Claude cookies" "0 cookies across Chrome/Edge/Brave/Arc (Safari: manual check if used)"
else
  record_result "A6" "FAIL" "Chromium browser Claude cookies" "Found $A6_TOTAL residual cookie(s): $A6_DETAIL"
fi

# A7. Shell RC & current env pollution
A7_BAD=""
for rc in "$HOME/.zshrc" "$HOME/.zprofile" "$HOME/.zshenv" "$HOME/.bashrc" "$HOME/.bash_profile"; do
  if [ -f "$rc" ]; then
    if grep -qE '^[[:space:]]*(export[[:space:]]+)?(ANTHROPIC_BASE_URL|ANTHROPIC_AUTH_TOKEN|ANTHROPIC_API_KEY|CLAUDE_CODE_USE_BEDROCK|CLAUDE_CODE_USE_VERTEX)=' "$rc" 2>/dev/null; then
      A7_BAD="$A7_BAD $rc"
    fi
  fi
done
if [ -n "${ANTHROPIC_BASE_URL:-}" ] || [ -n "${ANTHROPIC_AUTH_TOKEN:-}" ] || [ -n "${ANTHROPIC_API_KEY:-}" ]; then
  A7_BAD="$A7_BAD current-env"
fi
if [ -z "$A7_BAD" ]; then
  record_result "A7" "PASS" "Shell RC & env free of legacy gateway vars" "No ANTHROPIC_BASE_URL/AUTH_TOKEN/API_KEY found"
else
  record_result "A7" "FAIL" "Shell RC & env free of legacy gateway vars" "Found legacy gateway vars in:$A7_BAD"
fi

# A8. LaunchAgents (allow our own com.user.claude-dedicated-bridge.plist)
A8_LA=""
shopt -s nullglob
for f in "$HOME"/Library/LaunchAgents/*claude* "$HOME"/Library/LaunchAgents/*anthropic* /Library/LaunchAgents/*claude* /Library/LaunchAgents/*anthropic*; do
  base="$(basename "$f")"
  [ "$base" = "com.user.claude-dedicated-bridge.plist" ] && continue
  A8_LA="$A8_LA $f"
done
shopt -u nullglob
if [ -z "$A8_LA" ]; then
  record_result "A8" "PASS" "No conflicting Claude LaunchAgents" "0 conflicting entries"
else
  record_result "A8" "FAIL" "No conflicting Claude LaunchAgents" "Found:$A8_LA"
fi

# ======================================================================
# Domain B: macOS System Timezone & Anti-Drift
# ======================================================================
printf "\n${CYAN}[Domain B] macOS Timezone & Anti-Drift${NC}\n"

B1_TZ="$(readlink /etc/localtime 2>/dev/null | sed 's|.*/zoneinfo/||' || echo 'unknown')"
if echo "$B1_TZ" | grep -qE '^(Asia/Shanghai|Asia/Chongqing|Asia/Harbin|Asia/Urumqi|Asia/Hong_Kong|Asia/Macau|PRC)$'; then
  record_result "B1" "FAIL" "System timezone compliant" "Timezone is restricted region: $B1_TZ"
elif [ -n "$EXPECTED_TZ" ] && [ "$B1_TZ" != "$EXPECTED_TZ" ]; then
  record_result "B1" "FAIL" "System timezone matches expected" "Actual=$B1_TZ, Expected=$EXPECTED_TZ"
elif [ "$B1_TZ" = "unknown" ]; then
  record_result "B1" "FAIL" "System timezone readable" "Could not resolve /etc/localtime"
else
  record_result "B1" "PASS" "System timezone compliant" "$B1_TZ"
fi

B2_AUTO="$(defaults read /Library/Preferences/com.apple.timezone.auto Active 2>/dev/null || echo 'unknown')"
if [ "$B2_AUTO" = "0" ]; then
  record_result "B2" "PASS" "Auto-timezone disabled" "com.apple.timezone.auto Active=0"
elif [ "$B2_AUTO" = "1" ]; then
  record_result "B2" "FAIL" "Auto-timezone disabled" "Auto-timezone is ON (may silently revert to Asia/Shanghai); disable in System Settings -> Date & Time"
else
  record_result "B2" "WARN" "Auto-timezone disabled" "Could not read preference ($B2_AUTO); verify manually in System Settings -> Date & Time"
fi

# ======================================================================
# Domain C: Main Clash Verge TUN Baseline & System Leak Defense
# ======================================================================
printf "\n${CYAN}[Domain C] Main Network Baseline & System Leak Defense${NC}\n"

# C1. TUN utun interface active (check kernel route for Fake-IP 198.18.0.1 first, then ifconfig fallback)
C1_RT_IF="$(route -n get 198.18.0.1 2>/dev/null | awk '/interface:/ {print $2; exit}' || true)"
C1_TUN="$(ifconfig 2>/dev/null | awk '/^utun[0-9]+:/{iface=$1; sub(":","",iface); in_u=1; next} /^[^ \t]/{in_u=0} in_u && /inet 198\.1[89]\./{print iface " (" $2 ")"; exit}' || true)"
if [[ "$C1_RT_IF" == utun* ]]; then
  record_result "C1" "PASS" "Clash TUN virtual NIC active" "198.18.0.1 routes via $C1_RT_IF${C1_TUN:+ [$C1_TUN]}"
elif [ -n "$C1_TUN" ]; then
  record_result "C1" "PASS" "Clash TUN virtual NIC active" "Fake-IP utun detected: $C1_TUN"
elif [ "$BRIDGE_PORT" != "0" ]; then
  record_result "C1" "WARN" "Clash TUN virtual NIC active" "198.18.0.1 not routed via utun (if='${C1_RT_IF:-none}'); Claude CLI is still isolated via dedicated bridge"
else
  record_result "C1" "FAIL" "Clash TUN virtual NIC active" "No utun route for 198.18.0.1 found (enable TUN Mode in Clash Verge)"
fi

# Locate active Clash Verge Rev profile or runtime config
if [ -z "$CLASH_CONFIG" ]; then
  CV_DIR="$HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev"
  if [ -r "$CV_DIR/profiles.yaml" ]; then
    CURR_UID="$(awk '/^current:/ {print $2; exit}' "$CV_DIR/profiles.yaml" | tr -d "\"'" )"
    if [ -n "$CURR_UID" ] && [ -r "$CV_DIR/profiles/${CURR_UID}.yaml" ]; then
      CLASH_CONFIG="$CV_DIR/profiles/${CURR_UID}.yaml"
    fi
  fi
fi
if [ -z "$CLASH_CONFIG" ]; then
  UID_NUM="$(id -u)"
  for cand in \
    "/Library/Application Support/clash-verge-service/users/${UID_NUM}/runtime/config.yaml" \
    "$HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/clash-verge.yaml" \
    "$HOME/Library/Application Support/clash-verge/clash-verge.yaml"; do
    if [ -r "$cand" ]; then
      CLASH_CONFIG="$cand"
      break
    fi
  done
fi

if [ -n "$CLASH_CONFIG" ] && [ -r "$CLASH_CONFIG" ]; then
  if grep -qE '^[[:space:]]*ipv6:[[:space:]]*false' "$CLASH_CONFIG"; then
    record_result "C2a" "PASS" "Main Clash disables IPv6" "ipv6: false"
  else
    record_result "C2a" "$([ "$BRIDGE_PORT" != "0" ] && echo WARN || echo FAIL)" "Main Clash disables IPv6" "Missing 'ipv6: false' in $CLASH_CONFIG"
  fi

  if grep -q 'claude.ai' "$CLASH_CONFIG" && grep -q 'anthropic.com' "$CLASH_CONFIG" && grep -q 'statsig' "$CLASH_CONFIG" && grep -q 'datadog' "$CLASH_CONFIG"; then
    record_result "C2b" "PASS" "Main Clash Claude & telemetry rules" "claude.ai / anthropic.com / statsig / datadog present"
  else
    record_result "C2b" "$([ "$BRIDGE_PORT" != "0" ] && echo WARN || echo FAIL)" "Main Clash Claude & telemetry rules" "Missing one or more Claude/telemetry rules in $CLASH_CONFIG"
  fi

  if grep -q '3478' "$CLASH_CONFIG" && grep -q '19302' "$CLASH_CONFIG"; then
    record_result "C2c" "PASS" "Main Clash WebRTC STUN UDP block" "STUN ports 3478 & 19302 blocked"
  else
    record_result "C2c" "$([ "$BRIDGE_PORT" != "0" ] && echo WARN || echo FAIL)" "Main Clash WebRTC STUN UDP block" "Missing STUN UDP REJECT rules (3478/19302)"
  fi

  if grep -qE 'MATCH,[[:space:]]*DIRECT' "$CLASH_CONFIG"; then
    record_result "C2d" "$([ "$BRIDGE_PORT" != "0" ] && echo WARN || echo FAIL)" "Main Clash fallback fail-closed" "Found MATCH,DIRECT in $CLASH_CONFIG"
  elif grep -qE 'MATCH,' "$CLASH_CONFIG"; then
    MATCH_LINE="$(grep -E 'MATCH,' "$CLASH_CONFIG" | tail -n 1 | xargs)"
    record_result "C2d" "PASS" "Main Clash fallback fail-closed" "$MATCH_LINE"
  else
    record_result "C2d" "WARN" "Main Clash fallback fail-closed" "No MATCH rule found in $CLASH_CONFIG"
  fi
else
  record_result "C2a" "WARN" "Main Clash config inspection" "Active profile not auto-detected; pass --clash-config <path> if needed"
fi

# C3. Main TUN Egress (strictly checked when TUN-only; informational/non-CN check when dedicated bridge is enabled)
TUN_IPINFO="$(env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u all_proxy -u ALL_PROXY curl -sS --noproxy '*' --max-time 8 https://ipinfo.io/json 2>/dev/null || true)"
TUN_PARSE="$(python3 - "$TUN_IPINFO" <<'PY'
import json, sys
try:
    d = json.loads(sys.argv[1])
    print(f"{d.get('ip','')}|{d.get('country','')}|{d.get('city','')}|{d.get('org','')}")
except Exception:
    print("|||")
PY
)"
TUN_IP="$(echo "$TUN_PARSE" | cut -d'|' -f1)"
TUN_CC="$(echo "$TUN_PARSE" | cut -d'|' -f2)"
TUN_CITY="$(echo "$TUN_PARSE" | cut -d'|' -f3)"

if [ "$BRIDGE_PORT" = "0" ]; then
  if [ -z "$TUN_IP" ]; then
    record_result "C3" "FAIL" "Native TUN egress IP reachable" "Failed to query ipinfo.io without proxy env"
  elif echo "$TUN_CC" | grep -qE '^(CN|HK|MO|RU|BY|KP|IR)$'; then
    record_result "C3" "FAIL" "Native TUN egress IP & country" "RESTRICTED REGION: $TUN_IP ($TUN_CC / $TUN_CITY)"
  elif [ -n "$EXPECTED_IP" ] && [ "$TUN_IP" != "$EXPECTED_IP" ]; then
    record_result "C3" "FAIL" "Native TUN egress IP exact match" "Actual=$TUN_IP ($TUN_CC), Expected=$EXPECTED_IP"
  elif [ -n "$EXPECTED_COUNTRY" ] && [ "$TUN_CC" != "$EXPECTED_COUNTRY" ]; then
    record_result "C3" "FAIL" "Native TUN egress country match" "Actual=$TUN_CC ($TUN_IP), Expected=$EXPECTED_COUNTRY"
  else
    record_result "C3" "PASS" "Native TUN egress IP & country" "$TUN_IP ($TUN_CC / $TUN_CITY)"
  fi
else
  if [ -n "$TUN_IP" ]; then
    record_result "C3" "PASS" "Main TUN egress (decoupled from Claude)" "Main TUN=$TUN_IP ($TUN_CC); Claude traffic pinned strictly to dedicated bridge E3"
  else
    record_result "C3" "WARN" "Main TUN egress (decoupled from Claude)" "Main TUN unreachable; Claude traffic depends only on dedicated bridge E3"
  fi
fi

# C4. IPv6 leak blocked
if env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY curl -6 -sS --noproxy '*' --max-time 4 https://ipv6.google.com >/dev/null 2>&1; then
  record_result "C4" "FAIL" "IPv6 leak blocked" "IPv6 request succeeded (IPv6 must be disabled/blocked)"
else
  record_result "C4" "PASS" "IPv6 leak blocked" "IPv6 egress rejected/unreachable"
fi

# C5. DNS Fake-IP check (strict for TUN-only, informational for bridge mode since HTTP proxy resolves remotely)
C5_DNS="$(python3 - <<'PY'
import socket
domains = ["api.anthropic.com", "claude.ai", "statsig.anthropic.com"]
bad, ok = [], []
for d in domains:
    try:
        ips = sorted({info[4][0] for info in socket.getaddrinfo(d, 443, socket.AF_INET)})
        if any(ip.startswith("198.18.") for ip in ips):
            ok.append(f"{d}->{ips[0]}")
        else:
            bad.append(f"{d}->{','.join(ips)}")
    except Exception:
        bad.append(f"{d}->ERR")
print(f"{len(bad)}|{'; '.join(ok)}|{'; '.join(bad)}")
PY
)"
C5_BAD_CNT="$(echo "$C5_DNS" | cut -d'|' -f1)"
C5_OK_STR="$(echo "$C5_DNS" | cut -d'|' -f2)"
C5_BAD_STR="$(echo "$C5_DNS" | cut -d'|' -f3)"
if [ "${C5_BAD_CNT:-1}" -eq 0 ]; then
  record_result "C5" "PASS" "System DNS Fake-IP hijacking" "$C5_OK_STR"
elif [ "$BRIDGE_PORT" != "0" ]; then
  record_result "C5" "WARN" "System DNS Fake-IP hijacking" "Non-Fake-IP on host ($C5_BAD_STR); Claude CLI resolves remotely via bridge CONNECT"
else
  record_result "C5" "FAIL" "System DNS Fake-IP hijacking" "Non-Fake-IP or failed: $C5_BAD_STR"
fi

# C6. Tailscale accept-dns check (if installed)
if command -v tailscale >/dev/null 2>&1; then
  TS_PREFS="$(tailscale debug prefs 2>/dev/null || true)"
  if echo "$TS_PREFS" | grep -q '"CorpDNS": false'; then
    record_result "C6" "PASS" "Tailscale DNS non-interference" "CorpDNS=false (--accept-dns=false)"
  elif [ -z "$TS_PREFS" ]; then
    record_result "C6" "PASS" "Tailscale DNS non-interference" "Tailscale installed but daemon inactive"
  else
    record_result "C6" "FAIL" "Tailscale DNS non-interference" "Tailscale CorpDNS is ON; run 'tailscale set --accept-dns=false'"
  fi
else
  record_result "C6" "PASS" "Tailscale DNS non-interference" "Tailscale not installed"
fi

# ======================================================================
# Domain D: Claude Code CLI & Privacy Hardening
# ======================================================================
printf "\n${CYAN}[Domain D] Claude Code CLI & Privacy Hardening${NC}\n"

# D1. Claude Code CLI installed & executable
D1_BIN="$(command -v claude 2>/dev/null || true)"
D1_VER=""
if [ -n "$D1_BIN" ]; then
  D1_VER="$(claude --version 2>/dev/null | head -n 1 || true)"
fi
if [ -n "$D1_BIN" ] && [ -n "$D1_VER" ]; then
  record_result "D1" "PASS" "Claude Code CLI installed" "$D1_BIN ($D1_VER)"
else
  record_result "D1" "FAIL" "Claude Code CLI installed" "'claude --version' failed or binary not installed/broken symlink"
fi

# D2. ~/.claude/settings.json privacy + dual-layer proxy/TZ lock
D2_RES="$(python3 - "$HOME/.claude/settings.json" "$STAGE" "$BRIDGE_PORT" "$INJECTED_TZ" <<'PY'
import json, os, sys

path, stage, port, req_tz = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
if not os.path.isfile(path):
    print("FAIL|Missing ~/.claude/settings.json")
    sys.exit(0)
try:
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
except Exception as e:
    print(f"FAIL|Invalid JSON in settings.json: {e}")
    sys.exit(0)

env = data.get("env", {}) if isinstance(data, dict) else {}
required_priv = [
    "DISABLE_TELEMETRY",
    "DISABLE_ERROR_REPORTING",
    "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC",
    "DO_NOT_TRACK",
]
missing_priv = [k for k in required_priv if str(env.get(k, "")) != "1"]
bad_proxy = [k for k in ("ANTHROPIC_BASE_URL", "ANTHROPIC_API_KEY") if env.get(k)]
has_token = bool(env.get("CLAUDE_CODE_OAUTH_TOKEN"))

if bad_proxy:
    print(f"FAIL|Forbidden gateway keys in settings.json env: {', '.join(bad_proxy)}")
    sys.exit(0)
if missing_priv:
    print(f"FAIL|Missing privacy flags (=1): {', '.join(missing_priv)}")
    sys.exit(0)
if stage == "pre-login" and has_token:
    print("FAIL|CLAUDE_CODE_OAUTH_TOKEN already set during pre-login stage")
    sys.exit(0)

if port != "0":
    expected_proxy = f"http://127.0.0.1:{port}"
    for k in ("HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy"):
        if env.get(k) != expected_proxy:
            print(f"FAIL|settings.json env.{k} is '{env.get(k)}', expected '{expected_proxy}'")
            sys.exit(0)
    if env.get("ALL_PROXY", None) != "" or env.get("all_proxy", None) != "":
        print("FAIL|settings.json must explicitly set ALL_PROXY and all_proxy to empty string \"\"")
        sys.exit(0)

tz_val = env.get("TZ", "")
if req_tz and tz_val != req_tz:
    print(f"FAIL|settings.json env.TZ is '{tz_val}', expected '{req_tz}'")
    sys.exit(0)

tok_note = "token=present" if has_token else "token=unset"
tz_note = f"TZ={tz_val}" if tz_val else "TZ=unset"
print(f"PASS|Privacy flags OK, dual-layer proxy/TZ locked ({tz_note}, {tok_note})")
PY
)"
record_result "D2" "${D2_RES%%|*}" "settings.json privacy & dual-layer lock" "${D2_RES#*|}"

# D3. No third-party reverse-proxy pool running locally
D3_RP="$(ps -axo comm,args | grep -iE '(cliproxyapi|sub2api|one-api|new-api|easycliproxy)' | grep -v grep || true)"
if [ -z "$D3_RP" ]; then
  record_result "D3" "PASS" "No local reverse-proxy pool detected" "Clean native connection path"
else
  record_result "D3" "FAIL" "No local reverse-proxy pool detected" "Detected prohibited proxy tool: $(echo "$D3_RP" | head -n 1)"
fi

# D4. Stage-specific auth verification
if [ "$STAGE" = "pre-login" ]; then
  record_result "D4" "PASS" "Pre-login readiness" "Clean and ready to receive account/setup-token"
else
  HAS_TOKEN="$(python3 - "$HOME/.claude/settings.json" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    t = d.get("env", {}).get("CLAUDE_CODE_OAUTH_TOKEN", "")
    print("1" if t.startswith("sk-ant-oat01-") else "0")
except Exception:
    print("0")
PY
)"
  HAS_CRED_FILE=0
  [ -s "$HOME/.claude/.credentials.json" ] && HAS_CRED_FILE=1
  HAS_KC_FIND=0
  if [ -n "$A4_CLI" ] || security find-generic-password -s "Claude Code-credentials" >/dev/null 2>&1; then
    HAS_KC_FIND=1
  fi
  HAS_OAUTH_ACCT="$(python3 - "$HOME/.claude.json" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    print("1" if isinstance(d.get("oauthAccount"), dict) and d["oauthAccount"] else "0")
except Exception:
    print("0")
PY
)"
  CLI_AUTH_OK=0
  if command -v claude >/dev/null 2>&1; then
    if claude auth status 2>/dev/null | grep -qiE '"loggedIn"[[:space:]]*:[[:space:]]*true|logged in'; then
      CLI_AUTH_OK=1
    fi
  fi

  if [ "$HAS_TOKEN" = "1" ]; then
    record_result "D4" "PASS" "Post-login auth present (Mode A)" "Valid setup-token configured in settings.json"
  elif [ "$HAS_KC_FIND" = "1" ]; then
    record_result "D4" "PASS" "Post-login auth present (Mode B)" "Native OAuth Keychain credential present"
  elif [ "$HAS_CRED_FILE" = "1" ]; then
    record_result "D4" "PASS" "Post-login auth present (Mode B)" "Native OAuth credentials file (~/.claude/.credentials.json) present"
  elif [ "$CLI_AUTH_OK" = "1" ]; then
    record_result "D4" "PASS" "Post-login auth present (Mode B)" "Verified via 'claude auth status'"
  elif [ "$HAS_OAUTH_ACCT" = "1" ]; then
    record_result "D4" "PASS" "Post-login auth present (Mode B)" "oauthAccount present in ~/.claude.json (Keychain unreadable in sandbox)"
  else
    record_result "D4" "FAIL" "Post-login auth present" "No setup-token, Keychain entry, .credentials.json, or active 'claude auth status' found"
  fi
fi

# ======================================================================
# Domain E: Dedicated Fail-Closed Local Bridge & TZ Injection
# ======================================================================
ACTUAL_CLAUDE_IP="$TUN_IP"
ACTUAL_CLAUDE_CC="$TUN_CC"

if [ "$BRIDGE_PORT" != "0" ]; then
  printf "\n${CYAN}[Domain E] Dedicated Fail-Closed Bridge & TZ Injection (127.0.0.1:%s)${NC}\n" "$BRIDGE_PORT"

  BRIDGE_CFG="$HOME/.config/claude-bridge/config.yaml"
  HOOK_FILE="$HOME/.config/claude-bridge/shell-hook.zsh"
  PLIST_LABEL="com.user.claude-dedicated-bridge"

  # E1. Bridge port listening & LaunchAgent loaded
  if nc -z -G 2 127.0.0.1 "$BRIDGE_PORT" >/dev/null 2>&1; then
    LA_LOADED="$(launchctl list 2>/dev/null | grep -F "$PLIST_LABEL" || true)"
    if [ -n "$LA_LOADED" ]; then
      record_result "E1" "PASS" "Dedicated bridge LaunchAgent active" "127.0.0.1:$BRIDGE_PORT listening ($PLIST_LABEL)"
    else
      record_result "E1" "WARN" "Dedicated bridge port listening" "127.0.0.1:$BRIDGE_PORT listening, but LaunchAgent $PLIST_LABEL not found in launchctl list"
    fi
  else
    record_result "E1" "FAIL" "Dedicated bridge LaunchAgent active" "127.0.0.1:$BRIDGE_PORT not listening (run scripts/setup_claude_bridge.sh)"
  fi

  # E2. Bridge config Fail-Closed static audit (single node, ipv6: false, MATCH,claude-dedicated, chmod 600)
  E2_RES="$(python3 - "$BRIDGE_CFG" "$BRIDGE_PORT" <<'PY'
import os, re, stat, sys

path, port = sys.argv[1], sys.argv[2]
if not os.path.isfile(path):
    print(f"FAIL|Missing {path}||")
    sys.exit(0)
mode = stat.S_IMODE(os.stat(path).st_mode)
raw = open(path, "r", encoding="utf-8", errors="replace").read()

issues = []
if mode & 0o077:
    issues.append(f"loose permissions {oct(mode)} (run chmod 600)")
if not re.search(rf"mixed-port:\s*{re.escape(port)}\b", raw):
    issues.append(f"mixed-port != {port}")
if not re.search(r"ipv6:\s*false\b", raw):
    issues.append("missing ipv6: false")
if re.search(r"MATCH,\s*DIRECT", raw):
    issues.append("unsafe MATCH,DIRECT found")
if not re.search(r"MATCH,\s*claude-dedicated\b", raw):
    issues.append("missing fail-closed MATCH,claude-dedicated")

# Count proxy entries & extract relay server
in_proxies = False
proxy_cnt = 0
relay_server = ""
for ln in raw.splitlines():
    if re.match(r"^proxies:\s*$", ln):
        in_proxies = True
        continue
    if in_proxies:
        if re.match(r"^[A-Za-z0-9_-]+:", ln):
            break
        if re.match(r"^\s*-\s+", ln):
            proxy_cnt += 1
        m_srv = re.search(r"server:\s*['\"]?([^'\",\s}]+)", ln)
        if m_srv and not relay_server:
            relay_server = m_srv.group(1)

if proxy_cnt != 1:
    issues.append(f"expected exactly 1 dedicated proxy node, found {proxy_cnt}")

if issues:
    print(f"FAIL|{'; '.join(issues)}|{relay_server}")
else:
    print(f"PASS|Single-node fail-closed (MATCH,claude-dedicated, ipv6:false, chmod 600)|{relay_server}")
PY
)"
  E2_STATUS="$(echo "$E2_RES" | cut -d'|' -f1)"
  E2_DETAIL="$(echo "$E2_RES" | cut -d'|' -f2)"
  RELAY_SERVER="$(echo "$E2_RES" | cut -d'|' -f3)"
  record_result "E2" "$E2_STATUS" "Bridge Fail-Closed config audit" "$E2_DETAIL"

  # E3. Dedicated bridge egress IP exact match (independent of main Clash Verge selection)
  BR_IPINFO="$(curl -sS --max-time 10 --proxy "http://127.0.0.1:$BRIDGE_PORT" https://ipinfo.io/json 2>/dev/null || true)"
  BR_PARSE="$(python3 - "$BR_IPINFO" <<'PY'
import json, sys
try:
    d = json.loads(sys.argv[1])
    print(f"{d.get('ip','')}|{d.get('country','')}|{d.get('city','')}|{d.get('org','')}")
except Exception:
    print("|||")
PY
)"
  BR_IP="$(echo "$BR_PARSE" | cut -d'|' -f1)"
  BR_CC="$(echo "$BR_PARSE" | cut -d'|' -f2)"
  BR_CITY="$(echo "$BR_PARSE" | cut -d'|' -f3)"
  BR_ORG="$(echo "$BR_PARSE" | cut -d'|' -f4)"
  ACTUAL_CLAUDE_IP="$BR_IP"
  ACTUAL_CLAUDE_CC="$BR_CC"

  BR_IPIFY="$(curl -sS --max-time 8 --proxy "http://127.0.0.1:$BRIDGE_PORT" https://api.ipify.org 2>/dev/null || true)"

  if [ -z "$BR_IP" ]; then
    record_result "E3" "FAIL" "Dedicated bridge egress IP match" "Bridge failed to reach ipinfo.io via 127.0.0.1:$BRIDGE_PORT"
  elif echo "$BR_CC" | grep -qE '^(CN|HK|MO|RU|BY|KP|IR)$'; then
    record_result "E3" "FAIL" "Dedicated bridge egress IP match" "RESTRICTED REGION: $BR_IP ($BR_CC / $BR_CITY)"
  elif [ -n "$EXPECTED_IP" ] && [ "$BR_IP" != "$EXPECTED_IP" ]; then
    record_result "E3" "FAIL" "Dedicated bridge egress IP match" "Actual=$BR_IP ($BR_CC), Expected=$EXPECTED_IP"
  elif [ -n "$EXPECTED_COUNTRY" ] && [ "$BR_CC" != "$EXPECTED_COUNTRY" ]; then
    record_result "E3" "FAIL" "Dedicated bridge egress country match" "Actual=$BR_CC ($BR_IP), Expected=$EXPECTED_COUNTRY"
  elif [ -n "$BR_IPIFY" ] && [ "$BR_IPIFY" != "$BR_IP" ]; then
    record_result "E3" "FAIL" "Dedicated bridge egress consistency" "ipify=$BR_IPIFY vs ipinfo=$BR_IP"
  else
    record_result "E3" "PASS" "Dedicated bridge egress IP match" "$BR_IP ($BR_CC / $BR_CITY / $BR_ORG)"
  fi

  # E4. Anthropic API TLS reachability via dedicated bridge
  E4_CODE="$(curl -sS --max-time 10 --proxy "http://127.0.0.1:$BRIDGE_PORT" -o /dev/null -w '%{http_code}' https://api.anthropic.com/v1/messages 2>/dev/null || echo '000')"
  if [ "$E4_CODE" = "405" ] || [ "$E4_CODE" = "401" ] || [ "$E4_CODE" = "400" ]; then
    record_result "E4" "PASS" "Anthropic API reachable via bridge" "HTTPS /v1/messages returned HTTP $E4_CODE via 127.0.0.1:$BRIDGE_PORT"
  else
    record_result "E4" "FAIL" "Anthropic API reachable via bridge" "Unexpected HTTP $E4_CODE via 127.0.0.1:$BRIDGE_PORT"
  fi

  # E5. Anti-double-hop routing check for relay server
  if [ -n "$RELAY_SERVER" ]; then
    RT_IF="$(route -n get "$RELAY_SERVER" 2>/dev/null | awk '/interface:/ {print $2; exit}' || true)"
    if [ -n "$RT_IF" ] && [[ "$RT_IF" != utun* ]]; then
      record_result "E5" "PASS" "Relay server direct route (anti-double-hop)" "$RELAY_SERVER routes via physical interface $RT_IF"
    elif [ -n "$CLASH_CONFIG" ] && grep -q "${RELAY_SERVER}/32,DIRECT" "$CLASH_CONFIG" 2>/dev/null; then
      record_result "E5" "PASS" "Relay server direct rule (anti-double-hop)" "$RELAY_SERVER/32,DIRECT present in main Clash rules (if=$RT_IF)"
    else
      record_result "E5" "WARN" "Relay server anti-double-hop" "$RELAY_SERVER currently routes via '$RT_IF'; add ${RELAY_SERVER}/32 to main Clash DIRECT / TUN skip-dst-address"
    fi
  else
    record_result "E5" "WARN" "Relay server anti-double-hop" "Could not extract relay IP from bridge config"
  fi

  # E6. Zsh Fail-Closed wrapper & TZ injection check
  if [ -f "$HOOK_FILE" ] && grep -Fq "$HOOK_FILE" "$HOME/.zshrc" 2>/dev/null; then
    E6_ISSUES=""
    grep -q 'nc -z' "$HOOK_FILE" || E6_ISSUES="$E6_ISSUES missing-nc-probe"
    grep -q "_CLAUDE_BRIDGE_PORT=\"${BRIDGE_PORT}\"" "$HOOK_FILE" || E6_ISSUES="$E6_ISSUES wrong-port"
    grep -q 'ALL_PROXY=""' "$HOOK_FILE" || E6_ISSUES="$E6_ISSUES missing-clear-all-proxy"
    if [ -n "$INJECTED_TZ" ]; then
      grep -q "_CLAUDE_BRIDGE_TZ=\"${INJECTED_TZ}\"" "$HOOK_FILE" || E6_ISSUES="$E6_ISSUES wrong-tz"
    fi
    if [ -z "$E6_ISSUES" ]; then
      HOOK_TZ="$(awk -F'"' '/^_CLAUDE_BRIDGE_TZ=/ {print $2; exit}' "$HOOK_FILE")"
      record_result "E6" "PASS" "Zsh Fail-Closed wrapper & TZ injection" "Active in ~/.zshrc (nc probe + port=$BRIDGE_PORT + TZ=$HOOK_TZ)"
    else
      record_result "E6" "FAIL" "Zsh Fail-Closed wrapper & TZ injection" "Hook issues:$E6_ISSUES"
    fi
  else
    record_result "E6" "FAIL" "Zsh Fail-Closed wrapper & TZ injection" "Missing $HOOK_FILE or not sourced in ~/.zshrc"
  fi

  # E7. Browser Guard (shims/open + BROWSER=/usr/bin/true + settings.json deny)
  OPEN_SHIM="$HOME/.config/claude-bridge/shims/open"
  E7_ISSUES=""
  if [ ! -x "$OPEN_SHIM" ]; then
    E7_ISSUES="$E7_ISSUES missing-open-shim"
  else
    SHIM_TEST="$("$OPEN_SHIM" "https://claude.ai/test-browser-guard" 2>&1 || true)"
    if ! echo "$SHIM_TEST" | grep -q "Claude Browser Guard"; then
      E7_ISSUES="$E7_ISSUES open-shim-did-not-block"
    fi
  fi
  if [ ! -f "$HOOK_FILE" ] || ! grep -q 'BROWSER="/usr/bin/true"' "$HOOK_FILE" || ! grep -q '_CLAUDE_SHIMS_DIR' "$HOOK_FILE"; then
    E7_ISSUES="$E7_ISSUES hook-missing-browser-guard"
  fi
  E7_SETTINGS="$(python3 - "$HOME/.claude/settings.json" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    env_ok = d.get("env", {}).get("BROWSER") == "/usr/bin/true"
    deny = d.get("permissions", {}).get("deny", [])
    deny_ok = "Bash(open *claude.ai*)" in deny and "Bash(open *anthropic.com*)" in deny
    print("OK" if (env_ok and deny_ok) else f"env_browser={env_ok},deny_rules={deny_ok}")
except Exception as e:
    print(f"err={e}")
PY
)"
  if [ "$E7_SETTINGS" != "OK" ]; then
    E7_ISSUES="$E7_ISSUES settings($E7_SETTINGS)"
  fi
  if [ -z "$E7_ISSUES" ]; then
    record_result "E7" "PASS" "Browser Guard (prevent system browser leaks)" "shims/open live-blocked claude.ai + BROWSER=/usr/bin/true + settings.json deny"
  else
    record_result "E7" "FAIL" "Browser Guard (prevent system browser leaks)" "Issues:$E7_ISSUES (run setup_claude_bridge.sh --browser-guard-only)"
  fi
else
  # TUN-only mode: verify Anthropic reachability over TUN
  C7_CODE="$(env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY curl -sS --noproxy '*' -o /dev/null -w '%{http_code}' --max-time 8 https://api.anthropic.com/v1/messages 2>/dev/null || echo '000')"
  if [ "$C7_CODE" = "405" ] || [ "$C7_CODE" = "401" ] || [ "$C7_CODE" = "400" ]; then
    record_result "C7" "PASS" "Anthropic API reachable via TUN" "HTTPS /v1/messages returned HTTP $C7_CODE"
  else
    record_result "C7" "FAIL" "Anthropic API reachable via TUN" "Unexpected HTTP $C7_CODE from api.anthropic.com"
  fi
fi

# ======================================================================
# Summary
# ======================================================================
echo ""
echo "========================================================================"
if [ "$FAIL_COUNT" -eq 0 ]; then
  printf "${GREEN}VERIFICATION RESULT: ALL PASSED (PASS=%d, WARN=%d, FAIL=%d)${NC}\n" "$PASS_COUNT" "$WARN_COUNT" "$FAIL_COUNT"
else
  printf "${RED}VERIFICATION RESULT: FAILED (PASS=%d, WARN=%d, FAIL=%d)${NC}\n" "$PASS_COUNT" "$WARN_COUNT" "$FAIL_COUNT"
fi
echo "========================================================================"

if [ "$JSON_OUT" -eq 1 ]; then
  python3 - "$RESULTS_TMP" "$STAGE" "$BRIDGE_PORT" "$PASS_COUNT" "$WARN_COUNT" "$FAIL_COUNT" "$ACTUAL_CLAUDE_IP" "$ACTUAL_CLAUDE_CC" "$B1_TZ" <<'PY'
import json, sys

path, stage, bport, p, w, f, ip, cc, tz = sys.argv[1:10]
checks = []
with open(path, "r", encoding="utf-8") as fh:
    for line in fh:
        parts = line.rstrip("\n").split("\t")
        if len(parts) == 4:
            checks.append({"id": parts[0], "status": parts[1], "title": parts[2], "detail": parts[3]})
report = {
    "stage": stage,
    "bridge_port": int(bport),
    "passed": int(f) == 0,
    "summary": {"pass": int(p), "warn": int(w), "fail": int(f)},
    "environment": {"claude_egress_ip": ip, "claude_egress_country": cc, "system_timezone": tz},
    "checks": checks,
}
print(json.dumps(report, ensure_ascii=False, indent=2))
PY
fi

[ "$FAIL_COUNT" -eq 0 ]
