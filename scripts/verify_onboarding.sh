#!/usr/bin/env bash
# Deterministic macOS verification gate for Claude Code CLI onboarding.
# Checks 4 domains:
#   A. Cleanliness & zero legacy Claude/Desktop traces
#   B. macOS timezone & anti-location-drift settings
#   C. Clash Verge TUN leak-proof routing, IPv6 block, DNS Fake-IP, exact egress IP
#   D. Claude Code CLI installation, privacy settings.json, login stage verification
#
# Exit codes:
#   0 = All required checks PASSED (WARNs allowed)
#   1 = One or more required checks FAILED

set -u

STAGE="pre-login"
EXPECTED_IP=""
EXPECTED_COUNTRY=""
EXPECTED_TZ=""
CLASH_CONFIG=""
JSON_OUT=0

usage() {
  cat <<EOF
Usage: bash scripts/verify_onboarding.sh [options]

Options:
  --stage <pre-login|post-login>   Verification stage (default: pre-login)
  --expected-ip <IPv4>             Require egress IP to match this exact IPv4
  --expected-country <CC>          Require egress country code (e.g. US, SG)
  --expected-tz <IANA_TZ>          Require exact macOS timezone (e.g. America/Los_Angeles)
  --clash-config <path>            Explicit path to active Clash/Mihomo runtime config.yaml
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
echo "  Claude Code CLI — macOS Onboarding Verification Report"
echo "  Stage: $STAGE | Time: $(date '+%Y-%m-%d %H:%M:%S %z')"
[ -n "$EXPECTED_IP" ] && echo "  Expected Egress IP      : $EXPECTED_IP"
[ -n "$EXPECTED_COUNTRY" ] && echo "  Expected Egress Country : $EXPECTED_COUNTRY"
[ -n "$EXPECTED_TZ" ] && echo "  Expected System TZ      : $EXPECTED_TZ"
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
  for sub in projects history.jsonl statsig telemetry backups; do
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

# A8. LaunchAgents
A8_LA=""
shopt -s nullglob
for f in "$HOME"/Library/LaunchAgents/*claude* "$HOME"/Library/LaunchAgents/*anthropic* /Library/LaunchAgents/*claude* /Library/LaunchAgents/*anthropic*; do
  A8_LA="$A8_LA $f"
done
shopt -u nullglob
if [ -z "$A8_LA" ]; then
  record_result "A8" "PASS" "No conflicting Claude LaunchAgents" "0 entries"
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
# Domain C: Clash Verge TUN Leak-Proof Network & Egress IP
# ======================================================================
printf "\n${CYAN}[Domain C] Network Leak-Proofing & Egress IP${NC}\n"

# C1. TUN utun interface active with Fake-IP 198.18.0.x
if ifconfig 2>/dev/null | grep -A 2 -E 'utun[0-9]+:' | grep -q '198.18.0.'; then
  record_result "C1" "PASS" "Clash TUN virtual NIC active" "utun with 198.18.0.x Fake-IP detected"
else
  record_result "C1" "FAIL" "Clash TUN virtual NIC active" "No utun interface with 198.18.0.x found (enable TUN Mode in Clash Verge)"
fi

# Locate active Clash runtime config or Clash Verge Rev active profile
if [ -z "$CLASH_CONFIG" ]; then
  UID_NUM="$(id -u)"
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
  # C2a: ipv6: false
  if grep -qE '^[[:space:]]*ipv6:[[:space:]]*false' "$CLASH_CONFIG"; then
    record_result "C2a" "PASS" "Clash config disables IPv6" "ipv6: false in runtime config"
  else
    record_result "C2a" "FAIL" "Clash config disables IPv6" "Missing 'ipv6: false' in $CLASH_CONFIG"
  fi

  # C2b: Claude + telemetry rules
  if grep -q 'claude.ai' "$CLASH_CONFIG" && grep -q 'anthropic.com' "$CLASH_CONFIG" && grep -q 'statsig' "$CLASH_CONFIG" && grep -q 'datadog' "$CLASH_CONFIG"; then
    record_result "C2b" "PASS" "Clash Claude & telemetry proxy rules" "claude.ai / anthropic.com / statsig / datadog present"
  else
    record_result "C2b" "FAIL" "Clash Claude & telemetry proxy rules" "Missing one or more of claude.ai, anthropic.com, statsig, datadog in $CLASH_CONFIG"
  fi

  # C2c: WebRTC STUN UDP block
  if grep -q '3478' "$CLASH_CONFIG" && grep -q '19302' "$CLASH_CONFIG"; then
    record_result "C2c" "PASS" "Clash WebRTC STUN UDP block" "STUN ports 3478 & 19302 blocked"
  else
    record_result "C2c" "FAIL" "Clash WebRTC STUN UDP block" "Missing STUN UDP REJECT rules (3478/19302) in $CLASH_CONFIG"
  fi

  # C2d: MATCH,PROXY fallback (no MATCH,DIRECT)
  if grep -qE 'MATCH,[[:space:]]*DIRECT' "$CLASH_CONFIG"; then
    record_result "C2d" "FAIL" "Clash fallback rule fail-closed" "Found unsafe MATCH,DIRECT in $CLASH_CONFIG"
  elif grep -qE 'MATCH,' "$CLASH_CONFIG"; then
    MATCH_LINE="$(grep -E 'MATCH,' "$CLASH_CONFIG" | tail -n 1 | xargs)"
    record_result "C2d" "PASS" "Clash fallback rule fail-closed" "$MATCH_LINE"
  else
    record_result "C2d" "FAIL" "Clash fallback rule fail-closed" "No MATCH rule found in $CLASH_CONFIG"
  fi
else
  record_result "C2a" "WARN" "Clash runtime config inspection" "Runtime config not readable without root; pass --clash-config <path> to audit static rules"
fi

# C3. Egress IP & Country via native TUN (explicitly bypass HTTP_PROXY env vars)
IPINFO_JSON="$(env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u all_proxy -u ALL_PROXY curl -sS --noproxy '*' --max-time 8 https://ipinfo.io/json 2>/dev/null || true)"
EGRESS_PARSE="$(python3 - "$IPINFO_JSON" <<'PY'
import json, sys
try:
    d = json.loads(sys.argv[1])
    print(f"{d.get('ip','')}|{d.get('country','')}|{d.get('city','')}|{d.get('org','')}")
except Exception:
    print("|||")
PY
)"
ACTUAL_IP="$(echo "$EGRESS_PARSE" | cut -d'|' -f1)"
ACTUAL_CC="$(echo "$EGRESS_PARSE" | cut -d'|' -f2)"
ACTUAL_CITY="$(echo "$EGRESS_PARSE" | cut -d'|' -f3)"
ACTUAL_ORG="$(echo "$EGRESS_PARSE" | cut -d'|' -f4)"

if [ -z "$ACTUAL_IP" ]; then
  record_result "C3" "FAIL" "Native TUN egress IP reachable" "Failed to query https://ipinfo.io/json without proxy env"
elif echo "$ACTUAL_CC" | grep -qE '^(CN|HK|MO|RU|BY|KP|IR)$'; then
  record_result "C3" "FAIL" "Native TUN egress IP & country" "RESTRICTED REGION DETECTED: $ACTUAL_IP ($ACTUAL_CC / $ACTUAL_CITY)"
elif [ -n "$EXPECTED_IP" ] && [ "$ACTUAL_IP" != "$EXPECTED_IP" ]; then
  record_result "C3" "FAIL" "Native TUN egress IP exact match" "Actual=$ACTUAL_IP ($ACTUAL_CC), Expected=$EXPECTED_IP"
elif [ -n "$EXPECTED_COUNTRY" ] && [ "$ACTUAL_CC" != "$EXPECTED_COUNTRY" ]; then
  record_result "C3" "FAIL" "Native TUN egress country match" "Actual=$ACTUAL_CC ($ACTUAL_IP), Expected=$EXPECTED_COUNTRY"
else
  record_result "C3" "PASS" "Native TUN egress IP & country" "$ACTUAL_IP ($ACTUAL_CC / $ACTUAL_CITY / $ACTUAL_ORG)"
fi

# C4. Secondary independent IP check (api.ipify.org, zero proxy env)
IPIFY_IP="$(env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u all_proxy -u ALL_PROXY curl -sS --noproxy '*' --max-time 8 https://api.ipify.org 2>/dev/null || true)"
if [ -n "$IPIFY_IP" ] && [ "$IPIFY_IP" = "$ACTUAL_IP" ]; then
  record_result "C4" "PASS" "Cross-endpoint egress consistency" "api.ipify.org == ipinfo.io ($IPIFY_IP)"
else
  record_result "C4" "FAIL" "Cross-endpoint egress consistency" "ipify='$IPIFY_IP' vs ipinfo='$ACTUAL_IP'"
fi

# C5. IPv6 leak blocked
if env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY curl -6 -sS --noproxy '*' --max-time 4 https://ipv6.google.com >/dev/null 2>&1; then
  record_result "C5" "FAIL" "IPv6 leak blocked" "IPv6 request succeeded (IPv6 must be blocked to prevent carrier IPv6 leak)"
else
  record_result "C5" "PASS" "IPv6 leak blocked" "IPv6 egress rejected/unreachable"
fi

# C6. DNS Fake-IP check for Claude core + telemetry domains
C6_DNS="$(python3 - <<'PY'
import socket
domains = ["api.anthropic.com", "claude.ai", "statsig.anthropic.com"]
bad = []
ok = []
for d in domains:
    try:
        ips = sorted({info[4][0] for info in socket.getaddrinfo(d, 443, socket.AF_INET)})
        if any(ip.startswith("198.18.") for ip in ips):
            ok.append(f"{d}->{ips[0]}")
        else:
            bad.append(f"{d}->{','.join(ips)}")
    except Exception as e:
        bad.append(f"{d}->ERR")
print(f"{len(bad)}|{'; '.join(ok)}|{'; '.join(bad)}")
PY
)"
C6_BAD_CNT="$(echo "$C6_DNS" | cut -d'|' -f1)"
C6_OK_STR="$(echo "$C6_DNS" | cut -d'|' -f2)"
C6_BAD_STR="$(echo "$C6_DNS" | cut -d'|' -f3)"
if [ "${C6_BAD_CNT:-1}" -eq 0 ]; then
  record_result "C6" "PASS" "DNS Fake-IP hijacking for Claude/telemetry" "$C6_OK_STR"
else
  record_result "C6" "FAIL" "DNS Fake-IP hijacking for Claude/telemetry" "Non-Fake-IP or failed: $C6_BAD_STR"
fi

# C7. Anthropic API TLS reachability (expect 405 Method Not Allowed or 401; never 403 CF block or 000)
C7_CODE="$(env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY curl -sS --noproxy '*' -o /dev/null -w '%{http_code}' --max-time 8 https://api.anthropic.com/v1/messages 2>/dev/null || echo '000')"
if [ "$C7_CODE" = "405" ] || [ "$C7_CODE" = "401" ] || [ "$C7_CODE" = "400" ]; then
  record_result "C7" "PASS" "Anthropic API endpoint reachable" "HTTPS /v1/messages returned HTTP $C7_CODE (clean TLS & CF pass)"
else
  record_result "C7" "FAIL" "Anthropic API endpoint reachable" "Unexpected HTTP $C7_CODE from api.anthropic.com (403 may indicate IP/CF block)"
fi

# C8. Tailscale accept-dns check (if Tailscale is installed)
if command -v tailscale >/dev/null 2>&1; then
  TS_PREFS="$(tailscale debug prefs 2>/dev/null || true)"
  if echo "$TS_PREFS" | grep -q '"CorpDNS": false'; then
    record_result "C8" "PASS" "Tailscale DNS non-interference" "CorpDNS=false (--accept-dns=false)"
  elif [ -z "$TS_PREFS" ]; then
    record_result "C8" "PASS" "Tailscale DNS non-interference" "Tailscale installed but daemon inactive"
  else
    record_result "C8" "FAIL" "Tailscale DNS non-interference" "Tailscale CorpDNS is enabled; run 'tailscale set --accept-dns=false'"
  fi
else
  record_result "C8" "PASS" "Tailscale DNS non-interference" "Tailscale not installed"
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

# D2. ~/.claude/settings.json privacy hardening & no third-party proxy URL
D2_RES="$(python3 - "$HOME/.claude/settings.json" "$STAGE" <<'PY'
import json, os, sys

path, stage = sys.argv[1], sys.argv[2]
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
required = [
    "DISABLE_TELEMETRY",
    "DISABLE_ERROR_REPORTING",
    "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC",
    "DO_NOT_TRACK",
]
missing = [k for k in required if str(env.get(k, "")) != "1"]
bad_proxy = [k for k in ("ANTHROPIC_BASE_URL", "ANTHROPIC_API_KEY") if env.get(k)]
has_token = bool(env.get("CLAUDE_CODE_OAUTH_TOKEN"))

if bad_proxy:
    print(f"FAIL|Forbidden gateway keys in settings.json env: {', '.join(bad_proxy)}")
elif missing:
    print(f"FAIL|Missing privacy env flags (=1): {', '.join(missing)}")
elif stage == "pre-login" and has_token:
    print("FAIL|CLAUDE_CODE_OAUTH_TOKEN already set during pre-login stage")
else:
    tok_note = "token=present" if has_token else "token=unset"
    print(f"PASS|All 4 privacy flags enabled, no gateway URL ({tok_note})")
PY
)"
record_result "D2" "${D2_RES%%|*}" "settings.json privacy & anti-gateway check" "${D2_RES#*|}"

# D3. No third-party reverse-proxy pool running locally
D3_RP="$(ps -axo comm,args | grep -iE '(cliproxyapi|sub2api|one-api|new-api|easycliproxy)' | grep -v grep || true)"
if [ -z "$D3_RP" ]; then
  record_result "D3" "PASS" "No local reverse-proxy pool detected" "Clean native connection path"
else
  record_result "D3" "FAIL" "No local reverse-proxy pool detected" "Detected prohibited proxy tool: $(echo "$D3_RP" | head -n 1)"
fi

# D4. Stage-specific auth verification
if [ "$STAGE" = "pre-login" ]; then
  record_result "D4" "PASS" "Pre-login readiness" "Ready to receive account/setup-token after 0-FAIL report"
else
  HAS_TOKEN="$(python3 - "$HOME/.claude/settings.json" <<'PY'
import json, os, sys
try:
    d = json.load(open(sys.argv[1]))
    t = d.get("env", {}).get("CLAUDE_CODE_OAUTH_TOKEN", "")
    print("1" if t.startswith("sk-ant-oat01-") else "0")
except Exception:
    print("0")
PY
)"
  if [ "$HAS_TOKEN" = "1" ]; then
    record_result "D4" "PASS" "Post-login auth present (Mode A)" "Valid setup-token format configured in settings.json"
  elif [ -n "$A4_CLI" ]; then
    record_result "D4" "PASS" "Post-login auth present (Mode B)" "Native OAuth Keychain credential present"
  else
    record_result "D4" "FAIL" "Post-login auth present" "Neither setup-token nor Keychain OAuth credential found"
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
  python3 - "$RESULTS_TMP" "$STAGE" "$PASS_COUNT" "$WARN_COUNT" "$FAIL_COUNT" "$ACTUAL_IP" "$ACTUAL_CC" "$B1_TZ" <<'PY'
import json, sys

path, stage, p, w, f, ip, cc, tz = sys.argv[1:9]
checks = []
with open(path, "r", encoding="utf-8") as fh:
    for line in fh:
        parts = line.rstrip("\n").split("\t")
        if len(parts) == 4:
            checks.append({"id": parts[0], "status": parts[1], "title": parts[2], "detail": parts[3]})
report = {
    "stage": stage,
    "passed": int(f) == 0,
    "summary": {"pass": int(p), "warn": int(w), "fail": int(f)},
    "environment": {"egress_ip": ip, "egress_country": cc, "timezone": tz},
    "checks": checks,
}
print(json.dumps(report, ensure_ascii=False, indent=2))
PY
fi

[ "$FAIL_COUNT" -eq 0 ]
