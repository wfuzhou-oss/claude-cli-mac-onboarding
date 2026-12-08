#!/usr/bin/env bash
# Read-only audit of macOS Claude Desktop, Claude Code CLI, Keychain, Browser, and Shell traces.
# Safe to run anytime; makes zero changes to the system.

set -u

RED='\033[0;31m'
YELLOW='\033[0;33m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
NC='\033[0m'

FOUND_MODULES=0

section() {
  printf "\n${CYAN}=== %s ===${NC}\n" "$1"
}

mark_found() {
  printf "${YELLOW}[FOUND]${NC} %s\n" "$1"
}

mark_clean() {
  printf "${GREEN}[CLEAN]${NC} %s\n" "$1"
}

echo "========================================================================"
echo "  Claude macOS Read-Only Trace Audit (Zero Modification)"
echo "  Host: $(scutil --get ComputerName 2>/dev/null || hostname) | User: $(whoami) | Time: $(date '+%Y-%m-%d %H:%M:%S %z')"
echo "========================================================================"

# 1. Running processes
section "1. Running Claude / Anthropic Processes"
PROCS="$(ps -axo pid,ppid,comm,args | grep -iE '(/Claude\.app|chrome-native-host|anthropic|[ /]claude( |$))' | grep -v grep | grep -v 'audit_claude_traces\.sh' | grep -v 'cleanup_claude_mac\.sh' | grep -v 'verify_onboarding\.sh' || true)"
if [ -n "$PROCS" ]; then
  mark_found "Active processes detected (must stop before cleanup):"
  echo "$PROCS"
  FOUND_MODULES=$((FOUND_MODULES + 1))
else
  mark_clean "No running Claude / Anthropic processes"
fi

# 2. Desktop App & local CLI packages
section "2. Desktop App & Local Claude Packages"
APP_HITS=0
for p in \
  "/Applications/Claude.app" \
  "$HOME/Applications/Claude.app" \
  "$HOME/.local/share/claude" \
  "$HOME/.local/state/claude"; do
  if [ -e "$p" ]; then
    size="$(du -sh "$p" 2>/dev/null | awk '{print $1}')"
    mark_found "$p ($size)"
    APP_HITS=$((APP_HITS + 1))
  fi
done
for p in "$HOME"/.cache/claude*; do
  if [ -e "$p" ]; then
    size="$(du -sh "$p" 2>/dev/null | awk '{print $1}')"
    mark_found "$p ($size)"
    APP_HITS=$((APP_HITS + 1))
  fi
done
if [ "$APP_HITS" -eq 0 ]; then
  mark_clean "No Claude Desktop App or ~/.local/share/claude packages"
else
  FOUND_MODULES=$((FOUND_MODULES + 1))
fi

# 3. Home directory configs & fingerprints
section "3. Home Directory Configs & Device IDs (~/.claude*)"
HOME_HITS=0
for p in "$HOME/.claude" "$HOME/.claude.json" "$HOME"/.claude.json.backup* "$HOME"/.config/claude*; do
  if [ -e "$p" ]; then
    size="$(du -sh "$p" 2>/dev/null | awk '{print $1}')"
    mark_found "$p ($size)"
    HOME_HITS=$((HOME_HITS + 1))
  fi
done
if [ "$HOME_HITS" -eq 0 ]; then
  mark_clean "No ~/.claude or ~/.claude.json traces"
else
  FOUND_MODULES=$((FOUND_MODULES + 1))
fi

# 4. ~/Library traces
section "4. ~/Library Application Support, Device Registry, Caches & Logs"
LIB_HITS=0
LIB_PATHS=(
  "$HOME/Library/Application Support/Claude"
  "$HOME/Library/Caches/Claude"
  "$HOME/Library/Logs/Claude"
)
for p in "${LIB_PATHS[@]}"; do
  if [ -e "$p" ]; then
    size="$(du -sh "$p" 2>/dev/null | awk '{print $1}')"
    mark_found "$p ($size)"
    LIB_HITS=$((LIB_HITS + 1))
  fi
done
for pattern in \
  "$HOME/Library/Application Support/com.anthropic."* \
  "$HOME/Library/Caches/com.anthropic."* \
  "$HOME/Library/Preferences/com.anthropic."* \
  "$HOME/Library/HTTPStorages/com.anthropic."* \
  "$HOME/Library/Saved Application State/com.anthropic."* \
  "$HOME/Library/WebKit/com.anthropic."* \
  "$HOME/Library/Cookies/com.anthropic."*; do
  if [ -e "$pattern" ]; then
    size="$(du -sh "$pattern" 2>/dev/null | awk '{print $1}')"
    mark_found "$pattern ($size)"
    LIB_HITS=$((LIB_HITS + 1))
  fi
done
if [ "$LIB_HITS" -eq 0 ]; then
  mark_clean "No ~/Library Claude/Anthropic traces"
else
  FOUND_MODULES=$((FOUND_MODULES + 1))
fi

# 5. macOS Keychain credentials (metadata only, never prints secrets)
section "5. macOS Keychain Credentials (Metadata Only)"
KC_ITEMS="$(security dump-keychain 2>/dev/null | awk '
  /"svce"<blob>=/ {
    line=$0
    if (tolower(line) ~ /claude|anthropic/) {
      print line
    }
  }
' | sort -u || true)"
if [ -n "$KC_ITEMS" ]; then
  mark_found "Keychain entries found:"
  echo "$KC_ITEMS"
  FOUND_MODULES=$((FOUND_MODULES + 1))
else
  mark_clean "No Claude/Anthropic entries in login Keychain"
fi

# 6. Browser NativeMessagingHosts
section "6. Browser NativeMessagingHosts"
NMH_HITS=0
for base in \
  "$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts" \
  "$HOME/Library/Application Support/Microsoft Edge/NativeMessagingHosts" \
  "$HOME/Library/Application Support/BraveSoftware/Brave-Browser/NativeMessagingHosts" \
  "$HOME/Library/Application Support/Arc/User Data/NativeMessagingHosts" \
  "$HOME/Library/Application Support/Chromium/NativeMessagingHosts"; do
  for f in "$base"/com.anthropic.*; do
    if [ -e "$f" ]; then
      mark_found "$f"
      NMH_HITS=$((NMH_HITS + 1))
    fi
  done
done
if [ "$NMH_HITS" -eq 0 ]; then
  mark_clean "No Anthropic NativeMessagingHosts files"
else
  FOUND_MODULES=$((FOUND_MODULES + 1))
fi

# 7. Chromium Browser Cookies (read-only copy to avoid DB lock)
section "7. Browser Cookies (Chrome / Edge / Arc / Brave)"
COOKIE_REPORT="$(python3 - <<'PY'
import glob, os, shutil, sqlite3, tempfile

home = os.path.expanduser("~")
roots = [
    ("Chrome", os.path.join(home, "Library/Application Support/Google/Chrome")),
    ("Edge", os.path.join(home, "Library/Application Support/Microsoft Edge")),
    ("Brave", os.path.join(home, "Library/Application Support/BraveSoftware/Brave-Browser")),
    ("Arc", os.path.join(home, "Library/Application Support/Arc/User Data")),
    ("Chromium", os.path.join(home, "Library/Application Support/Chromium")),
]

hits = []
for name, root in roots:
    if not os.path.isdir(root):
        continue
    candidates = glob.glob(os.path.join(root, "*", "Cookies")) + glob.glob(os.path.join(root, "*", "Network", "Cookies"))
    seen = set()
    for db in sorted(candidates):
        if db in seen or not os.path.isfile(db):
            continue
        seen.add(db)
        tmp = None
        try:
            fd, tmp = tempfile.mkstemp(prefix="claude_cookie_audit_", suffix=".db")
            os.close(fd)
            shutil.copy2(db, tmp)
            conn = sqlite3.connect(tmp)
            cur = conn.cursor()
            cur.execute(
                "SELECT COUNT(*) FROM cookies WHERE host_key LIKE '%claude.ai%' OR host_key LIKE '%anthropic.com%' OR host_key LIKE '%claudeusercontent.com%'"
            )
            cnt = cur.fetchone()[0]
            conn.close()
            if cnt > 0:
                rel = os.path.relpath(db, root)
                hits.append(f"{name} ({rel}): {cnt} cookie(s)")
        except Exception as e:
            hits.append(f"{name} ({db}): unreadable ({e})")
        finally:
            if tmp and os.path.exists(tmp):
                os.remove(tmp)

for h in hits:
    print(h)
PY
)"
if [ -n "$COOKIE_REPORT" ]; then
  mark_found "Browser Claude/Anthropic cookies detected:"
  echo "$COOKIE_REPORT"
  FOUND_MODULES=$((FOUND_MODULES + 1))
else
  mark_clean "0 Claude/Anthropic cookies across detected Chromium browsers"
fi
echo "  (Note: Safari cookies are protected by macOS TCC; manually check Safari -> Settings -> Privacy -> Manage Website Data if used.)"

# 8. Shell RC & environment variables
section "8. Shell Config & Current Environment (ANTHROPIC_* / CLAUDE_*)"
RC_HITS=0
for rc in "$HOME/.zshrc" "$HOME/.zprofile" "$HOME/.zshenv" "$HOME/.bashrc" "$HOME/.bash_profile"; do
  if [ -f "$rc" ]; then
    MATCHES="$(grep -nE '^[[:space:]]*(export[[:space:]]+)?(ANTHROPIC_BASE_URL|ANTHROPIC_AUTH_TOKEN|ANTHROPIC_API_KEY|CLAUDE_CODE_OAUTH_TOKEN|CLAUDE_CODE_USE_BEDROCK|CLAUDE_CODE_USE_VERTEX|CLAUDE_CODE_USE_FOUNDRY)=' "$rc" 2>/dev/null || true)"
    if [ -n "$MATCHES" ]; then
      # Redact values so secrets are never printed
      SAFE_MATCHES="$(echo "$MATCHES" | sed -E 's/=.*$/=<REDACTED>/')"
      mark_found "$rc:"
      echo "$SAFE_MATCHES"
      RC_HITS=$((RC_HITS + 1))
    fi
  fi
done
ENV_MATCHES="$(env | grep -E '^(ANTHROPIC_BASE_URL|ANTHROPIC_AUTH_TOKEN|ANTHROPIC_API_KEY|CLAUDE_CODE_OAUTH_TOKEN|CLAUDE_CODE_USE_BEDROCK|CLAUDE_CODE_USE_VERTEX)=' | sed -E 's/=.*$/=<REDACTED>/' || true)"
if [ -n "$ENV_MATCHES" ]; then
  mark_found "Current shell env contains:"
  echo "$ENV_MATCHES"
  RC_HITS=$((RC_HITS + 1))
fi
if [ "$RC_HITS" -eq 0 ]; then
  mark_clean "No legacy ANTHROPIC_* / gateway env vars in shell rc files"
else
  FOUND_MODULES=$((FOUND_MODULES + 1))
fi

# 9. LaunchAgents
section "9. LaunchAgents"
LA_HITS=0
for f in "$HOME"/Library/LaunchAgents/*claude* "$HOME"/Library/LaunchAgents/*anthropic* /Library/LaunchAgents/*claude* /Library/LaunchAgents/*anthropic*; do
  if [ -e "$f" ]; then
    mark_found "$f"
    LA_HITS=$((LA_HITS + 1))
  fi
done
if [ "$LA_HITS" -eq 0 ]; then
  mark_clean "No Claude/Anthropic LaunchAgents found"
else
  FOUND_MODULES=$((FOUND_MODULES + 1))
fi

# Bonus snapshot: Timezone & Network
section "Snapshot: System Timezone & Network"
TZ_LINK="$(readlink /etc/localtime 2>/dev/null | sed 's|.*/zoneinfo/||' || echo 'unknown')"
echo "  System Timezone : $TZ_LINK"
TUN_MATCH="$(ifconfig 2>/dev/null | awk '/^utun[0-9]+:/{iface=$1; sub(":","",iface); in_u=1; next} /^[^ \t]/{in_u=0} in_u && /inet 198\.1[89]\./{print iface " (" $2 ")"; exit}' || true)"
if [ -n "$TUN_MATCH" ]; then
  echo "  Clash TUN utun  : ACTIVE ($TUN_MATCH)"
else
  echo "  Clash TUN utun  : NOT DETECTED"
fi
echo "  Claude CLI bin  : $(command -v claude 2>/dev/null || echo 'not installed')"

echo ""
echo "========================================================================"
if [ "$FOUND_MODULES" -eq 0 ]; then
  printf "${GREEN}Audit Summary: 0 / 9 trace modules found (Machine is CLEAN)${NC}\n"
else
  printf "${YELLOW}Audit Summary: %d / 9 trace modules require cleanup before onboarding${NC}\n" "$FOUND_MODULES"
fi
echo "========================================================================"
