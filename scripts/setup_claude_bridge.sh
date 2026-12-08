#!/usr/bin/env bash
# Deploy a dedicated, single-node, fail-closed local proxy bridge (LaunchAgent)
# + Zsh Fail-Closed wrapper (nc probe + TZ injection + proxy lock)
# + ~/.claude/settings.json dual-layer proxy/TZ/privacy lock.
#
# Why: Even if the user switches nodes in main Clash Verge (or exits Clash),
# Claude CLI traffic remains pinned to the dedicated exit IP and FAILS CLOSED
# (interrupts instead of falling back to direct/other proxies) if the bridge or relay goes down.

set -euo pipefail

SUB_URL=""
SUB_FILE=""
PROXY_MATCH=""
BRIDGE_PORT=27895
TARGET_TZ="America/Los_Angeles"
EXTRA_NO_PROXY=""
MIHOMO_BIN=""
DRY_RUN=0
BROWSER_GUARD_ONLY=0

usage() {
  cat <<EOF
Usage: bash scripts/setup_claude_bridge.sh (--sub-url <URL> | --sub-file <PATH> | --browser-guard-only) [options]

Required (one of):
  --sub-url <URL>          Clash subscription URL to extract the dedicated node from
  --sub-file <PATH>        Local Clash YAML file to extract the dedicated node from
  --browser-guard-only     Only install/update Browser Guard (shims/open + BROWSER + settings.json deny)
                           without modifying an already-running bridge or LaunchAgent

Options:
  --proxy-name <substr>    Substring to pick a specific proxy node (default: first proxy in YAML)
  --port <port>            Local bridge port (default: 27895)
  --tz <IANA_TZ>           Process timezone injected into Claude CLI (default: America/Los_Angeles)
  --extra-no-proxy <list>  Comma-separated extra NO_PROXY domains/CIDRs (e.g. corp intranet)
  --mihomo-bin <path>      Explicit path to mihomo / verge-mihomo binary
  --dry-run                Preview actions without writing files or loading LaunchAgent
  -h, --help               Show this help
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --sub-url) SUB_URL="${2:-}"; shift ;;
    --sub-file) SUB_FILE="${2:-}"; shift ;;
    --proxy-name) PROXY_MATCH="${2:-}"; shift ;;
    --port) BRIDGE_PORT="${2:-}"; shift ;;
    --tz) TARGET_TZ="${2:-}"; shift ;;
    --extra-no-proxy) EXTRA_NO_PROXY="${2:-}"; shift ;;
    --mihomo-bin) MIHOMO_BIN="${2:-}"; shift ;;
    --dry-run) DRY_RUN=1 ;;
    --browser-guard-only) BROWSER_GUARD_ONLY=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
  shift
done

BRIDGE_DIR="$HOME/.config/claude-bridge"
BRIDGE_CFG="$BRIDGE_DIR/config.yaml"
BRIDGE_LOG="$BRIDGE_DIR/bridge.log"
SHIMS_DIR="$BRIDGE_DIR/shims"
OPEN_SHIM="$SHIMS_DIR/open"
HOOK_FILE="$BRIDGE_DIR/shell-hook.zsh"
PLIST_LABEL="com.user.claude-dedicated-bridge"
PLIST_PATH="$HOME/Library/LaunchAgents/${PLIST_LABEL}.plist"
SETTINGS_FILE="$HOME/.claude/settings.json"

install_open_shim() {
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[DRY-RUN] Would write Browser Guard shim: $OPEN_SHIM (chmod 755)"
    return 0
  fi
  mkdir -p "$SHIMS_DIR"
  chmod 700 "$BRIDGE_DIR"
  cat > "$OPEN_SHIM" <<'SHIM'
#!/usr/bin/env bash
# Claude Browser Guard shim (scoped only to Claude CLI subprocess PATH)
# Blocks auto-opening Anthropic/Claude web URLs in the system default browser,
# while passing local files, apps, and localhost dev URLs through to /usr/bin/open.
for arg in "$@"; do
  if echo "$arg" | grep -qiE '(^|://|\.)(claude\.ai|anthropic\.com|clau\.de)(/|:|$|\?)'; then
    echo "[Claude Browser Guard] Blocked auto-opening URL in system browser: $arg" >&2
    echo "  (Open manually in an isolated browser profile only if explicitly needed.)" >&2
    exit 0
  fi
done
exec /usr/bin/open "$@"
SHIM
  chmod 755 "$OPEN_SHIM"
  echo "✅ Installed Browser Guard shim: $OPEN_SHIM"
}

write_shell_hook() {
  local port="$1"
  local tz="$2"
  local no_proxy="$3"
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[DRY-RUN] Would write $HOOK_FILE with Fail-Closed + TZ + Browser Guard and source in ~/.zshrc"
    return 0
  fi
  mkdir -p "$BRIDGE_DIR"
  cat > "$HOOK_FILE" <<EOF
# Managed by claude-cli-mac-onboarding (setup_claude_bridge.sh)
# Guarantees:
#   1. Fail-Closed: refuses to start Claude CLI if 127.0.0.1:${port} is unreachable.
#   2. Proxy Isolation: pins HTTP(S)_PROXY to dedicated bridge and clears ALL_PROXY.
#   3. Timezone Lock: forces TZ="${tz}" for every Claude CLI invocation.
#   4. Browser Guard: injects BROWSER=/usr/bin/true, PATH shim for 'open', and guards --chrome.

_CLAUDE_BRIDGE_PORT="${port}"
_CLAUDE_BRIDGE_TZ="${tz}"
_CLAUDE_BRIDGE_NO_PROXY="${no_proxy}"
_CLAUDE_SHIMS_DIR="${SHIMS_DIR}"

claude-bridge-status() {
  echo "Bridge Port : 127.0.0.1:\${_CLAUDE_BRIDGE_PORT}"
  echo "Injected TZ : \${_CLAUDE_BRIDGE_TZ}"
  echo "BrowserGuard: BROWSER=/usr/bin/true + \${_CLAUDE_SHIMS_DIR}/open"
  if nc -z -G 1 127.0.0.1 "\${_CLAUDE_BRIDGE_PORT}" >/dev/null 2>&1; then
    echo "Port State  : LISTENING"
    local info
    info="\$(curl -sS -m 8 --proxy "http://127.0.0.1:\${_CLAUDE_BRIDGE_PORT}" https://ipinfo.io/json 2>/dev/null || echo 'UNREACHABLE')"
    echo "Egress Info : \$info"
  else
    echo "Port State  : DOWN (Claude CLI launch is blocked fail-closed)"
    echo "Hint        : launchctl kickstart -k gui/\$(id -u)/${PLIST_LABEL}"
    return 1
  fi
}

claude() {
  if ! nc -z -G 1 127.0.0.1 "\${_CLAUDE_BRIDGE_PORT}" >/dev/null 2>&1; then
    print -u2 "\033[1;31m[Claude Fail-Closed]\033[0m Dedicated proxy bridge 127.0.0.1:\${_CLAUDE_BRIDGE_PORT} is DOWN!"
    print -u2 "Refusing to launch Claude CLI to prevent IP leak or fallback to another proxy."
    print -u2 "Check service: launchctl list | grep ${PLIST_LABEL}"
    return 1
  fi
  if [[ -z "\${ALLOW_CLAUDE_CHROME:-}" ]]; then
    local _arg
    for _arg in "\$@"; do
      if [[ "\$_arg" == "--chrome" ]]; then
        print -u2 "\033[1;31m[Claude Browser Guard]\033[0m Blocked '--chrome' flag to protect system browser isolation."
        print -u2 "Pass ALLOW_CLAUDE_CHROME=1 only if you explicitly intend to attach Chrome."
        return 1
      fi
    done
  fi
  local _claude_path="\$PATH"
  [[ -d "\${_CLAUDE_SHIMS_DIR}" ]] && _claude_path="\${_CLAUDE_SHIMS_DIR}:\$PATH"
  /usr/bin/env \
    PATH="\${_claude_path}" \
    BROWSER="/usr/bin/true" \
    HTTP_PROXY="http://127.0.0.1:\${_CLAUDE_BRIDGE_PORT}" \
    HTTPS_PROXY="http://127.0.0.1:\${_CLAUDE_BRIDGE_PORT}" \
    http_proxy="http://127.0.0.1:\${_CLAUDE_BRIDGE_PORT}" \
    https_proxy="http://127.0.0.1:\${_CLAUDE_BRIDGE_PORT}" \
    ALL_PROXY="" \
    all_proxy="" \
    NO_PROXY="\${_CLAUDE_BRIDGE_NO_PROXY}" \
    no_proxy="\${_CLAUDE_BRIDGE_NO_PROXY}" \
    TZ="\${_CLAUDE_BRIDGE_TZ}" \
    command claude "\$@"
}
EOF
  chmod 600 "$HOOK_FILE"

  local zshrc="$HOME/.zshrc"
  touch "$zshrc"
  if ! grep -Fq "$HOOK_FILE" "$zshrc"; then
    cat >> "$zshrc" <<EOF

# Claude Dedicated Fail-Closed Bridge, TZ & Browser Guard Wrapper
[[ -f "$HOOK_FILE" ]] && source "$HOOK_FILE"
EOF
    echo "✅ Hooked $HOOK_FILE into $zshrc"
  else
    echo "✅ $zshrc already sources $HOOK_FILE"
  fi
}

update_settings_json() {
  local mode="$1"
  local port="$2"
  local tz="$3"
  local no_proxy="$4"
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[DRY-RUN] Would update $SETTINGS_FILE (mode=$mode) with Browser Guard + proxy/TZ/privacy lock"
    return 0
  fi
  mkdir -p "$HOME/.claude"
  chmod 700 "$HOME/.claude"
  python3 - "$SETTINGS_FILE" "$mode" "$port" "$tz" "$no_proxy" <<'PY'
import json, os, sys

path, mode, port, tz, no_proxy = sys.argv[1:6]
data = {}
if os.path.isfile(path):
    try:
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f) or {}
    except Exception:
        data = {}

if not isinstance(data, dict):
    data = {}
env = data.get("env")
if not isinstance(env, dict):
    env = {}

if mode == "full":
    for bad in ("ANTHROPIC_BASE_URL", "ANTHROPIC_API_KEY"):
        env.pop(bad, None)
    proxy_url = f"http://127.0.0.1:{port}"
    env.update({
        "HTTP_PROXY": proxy_url,
        "HTTPS_PROXY": proxy_url,
        "http_proxy": proxy_url,
        "https_proxy": proxy_url,
        "ALL_PROXY": "",
        "all_proxy": "",
        "NO_PROXY": no_proxy,
        "no_proxy": no_proxy,
        "TZ": tz,
        "DISABLE_TELEMETRY": "1",
        "DISABLE_ERROR_REPORTING": "1",
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
        "DO_NOT_TRACK": "1",
    })

env["BROWSER"] = "/usr/bin/true"
data["env"] = env

perms = data.get("permissions")
if not isinstance(perms, dict):
    perms = {}
deny = perms.get("deny")
if not isinstance(deny, list):
    deny = []

guard_rules = [
    "Bash(open *claude.ai*)",
    "Bash(open *anthropic.com*)",
    "Bash(open *clau.de*)",
]
for rule in guard_rules:
    if rule not in deny:
        deny.append(rule)
perms["deny"] = deny
data["permissions"] = perms

with open(path, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write("\n")
os.chmod(path, 0o600)
PY
  echo "✅ Updated $SETTINGS_FILE with Browser Guard (BROWSER=/usr/bin/true + permissions.deny)"
}

if [ "$BROWSER_GUARD_ONLY" -eq 1 ]; then
  # Preserve existing port/TZ/NO_PROXY from current hook if already installed
  CUR_PORT="$BRIDGE_PORT"
  CUR_TZ="$TARGET_TZ"
  CUR_NO_PROXY="localhost,127.0.0.1,::1,*.local,*.lan,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16"
  if [ -f "$HOOK_FILE" ]; then
    p_found="$(awk -F'"' '/^_CLAUDE_BRIDGE_PORT=/ {print $2; exit}' "$HOOK_FILE" || true)"
    t_found="$(awk -F'"' '/^_CLAUDE_BRIDGE_TZ=/ {print $2; exit}' "$HOOK_FILE" || true)"
    n_found="$(awk -F'"' '/^_CLAUDE_BRIDGE_NO_PROXY=/ {print $2; exit}' "$HOOK_FILE" || true)"
    [ -n "$p_found" ] && CUR_PORT="$p_found"
    [ -n "$t_found" ] && CUR_TZ="$t_found"
    [ -n "$n_found" ] && CUR_NO_PROXY="$n_found"
  fi
  echo "========================================================================"
  echo "  Claude Browser Guard Incremental Patch (--browser-guard-only)"
  echo "  Preserving Bridge Port: 127.0.0.1:$CUR_PORT | TZ: $CUR_TZ"
  echo "========================================================================"
  install_open_shim
  write_shell_hook "$CUR_PORT" "$CUR_TZ" "$CUR_NO_PROXY"
  update_settings_json "guard-only" "$CUR_PORT" "$CUR_TZ" "$CUR_NO_PROXY"
  echo ""
  echo "Done! Open a new terminal (or run 'source ~/.zshrc') for the Browser Guard wrapper to take effect."
  exit 0
fi

if [ -z "$SUB_URL" ] && [ -z "$SUB_FILE" ]; then
  echo "[ERROR] Must specify --sub-url <URL>, --sub-file <PATH>, or --browser-guard-only" >&2
  usage
  exit 1
fi

# Locate mihomo binary (prefers Clash Verge bundled verge-mihomo)
if [ -z "$MIHOMO_BIN" ]; then
  for cand in \
    "/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo" \
    "/Library/Application Support/clash-verge-service/cores/verge-mihomo" \
    "$(command -v mihomo 2>/dev/null || true)"; do
    if [ -n "$cand" ] && [ -x "$cand" ]; then
      MIHOMO_BIN="$cand"
      break
    fi
  done
fi

if [ -z "$MIHOMO_BIN" ]; then
  echo "[ERROR] Could not find verge-mihomo or mihomo binary. Install Clash Verge or pass --mihomo-bin." >&2
  exit 1
fi

BASE_NO_PROXY="localhost,127.0.0.1,::1,*.local,*.lan,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16"
if [ -n "$EXTRA_NO_PROXY" ]; then
  FULL_NO_PROXY="${BASE_NO_PROXY},${EXTRA_NO_PROXY}"
else
  FULL_NO_PROXY="${BASE_NO_PROXY}"
fi

echo "========================================================================"
echo "  Claude Dedicated Fail-Closed Bridge Setup"
echo "  Mihomo Bin  : $MIHOMO_BIN"
echo "  Bridge Port : 127.0.0.1:$BRIDGE_PORT"
echo "  Injected TZ : $TARGET_TZ"
echo "  Dry-Run     : $DRY_RUN"
echo "========================================================================"

TMP_SUB="$(mktemp /tmp/claude_bridge_sub.XXXXXX)"
trap 'rm -f "$TMP_SUB"' EXIT

if [ -n "$SUB_FILE" ]; then
  if [ ! -r "$SUB_FILE" ]; then
    echo "[ERROR] Subscription file not readable: $SUB_FILE" >&2
    exit 1
  fi
  cp "$SUB_FILE" "$TMP_SUB"
else
  echo "▶ Fetching subscription YAML..."
  if ! curl -fsSL --max-time 15 "$SUB_URL" -o "$TMP_SUB"; then
    echo "[ERROR] Failed to fetch subscription URL" >&2
    exit 1
  fi
fi

# Extract single dedicated proxy node using Python (supports PyYAML or lightweight YAML block parser)
PARSED_META="$(python3 - "$TMP_SUB" "$PROXY_MATCH" "$BRIDGE_PORT" "$BRIDGE_CFG" "$DRY_RUN" <<'PY'
import os, re, sys

sub_path, match_substr, port, out_path, dry_run = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4], int(sys.argv[5])

with open(sub_path, "r", encoding="utf-8", errors="replace") as f:
    raw = f.read()

proxy_dict = None
server_host = ""

try:
    import yaml  # type: ignore
    data = yaml.safe_load(raw) or {}
    proxies = data.get("proxies") or []
    if not isinstance(proxies, list) or not proxies:
        raise ValueError("No proxies[] list found in subscription YAML")
    chosen = None
    if match_substr:
        for p in proxies:
            if isinstance(p, dict) and match_substr.lower() in str(p.get("name", "")).lower():
                chosen = dict(p)
                break
        if chosen is None:
            raise ValueError(f"No proxy matching '{match_substr}' found")
    else:
        chosen = dict(proxies[0])
    server_host = str(chosen.get("server", ""))
    chosen["name"] = "claude-dedicated"
    cfg = {
        "mode": "rule",
        "mixed-port": port,
        "ipv6": False,
        "log-level": "warning",
        "proxies": [chosen],
        "rules": ["MATCH,claude-dedicated"],
    }
    rendered = yaml.safe_dump(cfg, sort_keys=False, allow_unicode=True)
except ModuleNotFoundError:
    # Fallback parser for standard Clash YAML without PyYAML installed
    lines = raw.splitlines()
    in_proxies = False
    blocks = []
    cur = []
    for line in lines:
        if re.match(r"^proxies:\s*$", line):
            in_proxies = True
            continue
        if in_proxies:
            if re.match(r"^[A-Za-z0-9_-]+:", line):
                break
            if re.match(r"^\s*-\s+", line):
                if cur:
                    blocks.append(cur)
                cur = [line]
            elif cur and (line.startswith(" ") or line.startswith("\t") or line.strip() == ""):
                if line.strip() != "":
                    cur.append(line)
    if cur:
        blocks.append(cur)
    if not blocks:
        print("ERR|No proxies[] found in subscription YAML (and PyYAML not installed)")
        sys.exit(1)
    chosen_block = None
    if match_substr:
        for b in blocks:
            joined = "\n".join(b)
            if match_substr.lower() in joined.lower():
                chosen_block = b
                break
        if chosen_block is None:
            print(f"ERR|No proxy matching '{match_substr}' found")
            sys.exit(1)
    else:
        chosen_block = blocks[0]

    out_block = []
    for ln in chosen_block:
        m_srv = re.search(r"server:\s*['\"]?([^'\",\s}]+)", ln)
        if m_srv:
            server_host = m_srv.group(1)
        if re.search(r"name:\s*", ln):
            ln = re.sub(r"(name:\s*)(['\"].*?['\"]|[^,}]+)", r'\1"claude-dedicated"', ln, count=1)
        out_block.append(ln)

    rendered = (
        f"mode: rule\n"
        f"mixed-port: {port}\n"
        f"ipv6: false\n"
        f"log-level: warning\n"
        f"proxies:\n"
        + "\n".join(out_block)
        + "\nrules:\n"
        f"  - MATCH,claude-dedicated\n"
    )
except Exception as e:
    print(f"ERR|{e}")
    sys.exit(1)

if not dry_run:
    os.makedirs(os.path.dirname(out_path), mode=0o700, exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        f.write(rendered)
    os.chmod(out_path, 0o600)

print(f"OK|{server_host}")
PY
)"

if [[ "$PARSED_META" != OK\|* ]]; then
  echo "[ERROR] Failed to build bridge config: $PARSED_META" >&2
  exit 1
fi
RELAY_SERVER="${PARSED_META#OK|}"
echo "▶ Extracted single dedicated relay server: $RELAY_SERVER (Fail-Closed rule: MATCH,claude-dedicated)"

if [ "$DRY_RUN" -eq 1 ]; then
  echo "[DRY-RUN] Would write $BRIDGE_CFG (chmod 600)"
  echo "[DRY-RUN] Would write $PLIST_PATH and load LaunchAgent ($PLIST_LABEL)"
  install_open_shim
  write_shell_hook "$BRIDGE_PORT" "$TARGET_TZ" "$FULL_NO_PROXY"
  update_settings_json "full" "$BRIDGE_PORT" "$TARGET_TZ" "$FULL_NO_PROXY"
  exit 0
fi

# Step 1: Write LaunchAgent plist & load
mkdir -p "$HOME/Library/LaunchAgents" "$BRIDGE_DIR"
chmod 700 "$BRIDGE_DIR"

cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${PLIST_LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>${MIHOMO_BIN}</string>
        <string>-d</string>
        <string>${BRIDGE_DIR}</string>
        <string>-f</string>
        <string>${BRIDGE_CFG}</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>${BRIDGE_LOG}</string>
    <key>StandardErrorPath</key>
    <string>${BRIDGE_LOG}</string>
</dict>
</plist>
EOF

UID_NUM="$(id -u)"
launchctl bootout "gui/${UID_NUM}" "$PLIST_PATH" >/dev/null 2>&1 || true
launchctl bootstrap "gui/${UID_NUM}" "$PLIST_PATH"
sleep 2

if nc -z -G 2 127.0.0.1 "$BRIDGE_PORT" >/dev/null 2>&1; then
  echo "✅ Dedicated bridge LaunchAgent running on 127.0.0.1:$BRIDGE_PORT"
else
  echo "[ERROR] Bridge port 127.0.0.1:$BRIDGE_PORT not listening. Check $BRIDGE_LOG" >&2
  tail -n 10 "$BRIDGE_LOG" 2>/dev/null || true
  exit 1
fi

# Step 2: Install Browser Guard shim + Fail-Closed Zsh wrapper hook
install_open_shim
write_shell_hook "$BRIDGE_PORT" "$TARGET_TZ" "$FULL_NO_PROXY"

# Step 3: Dual-layer lock in ~/.claude/settings.json (protects non-shell / IDE launches too)
update_settings_json "full" "$BRIDGE_PORT" "$TARGET_TZ" "$FULL_NO_PROXY"

# Step 4: Quick live egress smoke test through dedicated bridge
echo ""
echo "▶ Testing dedicated bridge egress (127.0.0.1:$BRIDGE_PORT)..."
EGRESS_OUT="$(curl -sS -m 10 --proxy "http://127.0.0.1:$BRIDGE_PORT" https://ipinfo.io/json 2>/dev/null || echo 'FAILED')"
echo "$EGRESS_OUT"
echo ""
echo "========================================================================"
echo "  Setup Complete!"
echo "  - Relay Server : $RELAY_SERVER (ensure main Clash routes $RELAY_SERVER/32 DIRECT to avoid double-hop)"
echo "  - Bridge Port  : 127.0.0.1:$BRIDGE_PORT (Fail-Closed: MATCH,claude-dedicated)"
echo "  - Injected TZ  : $TARGET_TZ"
echo "  - BrowserGuard : BROWSER=/usr/bin/true + $OPEN_SHIM + settings.json deny"
echo "  - IMPORTANT    : Open a new terminal (or run 'source ~/.zshrc') so the claude() wrapper takes effect."
echo "========================================================================"
