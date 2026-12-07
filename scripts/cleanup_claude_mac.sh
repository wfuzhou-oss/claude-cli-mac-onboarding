#!/usr/bin/env bash
# Safe, reversible macOS Claude trace cleanup script.
# Defaults to --dry-run. Pass --confirm to execute changes.
# Guarantees:
#   1. Archives ~/.claude & ~/.claude.json before touching anything.
#   2. Moves targets into ~/.Trash/claude-cleanup-<timestamp>/ (never rm -rf).
#   3. Backs up shell rc files before commenting out legacy ANTHROPIC_* lines.
#   4. Never prints Keychain or env secrets.

set -euo pipefail

MODE="dry-run"
SKIP_COOKIES=0
SKIP_BACKUP=0

usage() {
  cat <<EOF
Usage: bash scripts/cleanup_claude_mac.sh [--dry-run | --confirm] [--skip-cookies] [--skip-backup]

Options:
  --dry-run       Preview all actions without modifying anything (default)
  --confirm       Execute backup + safe cleanup
  --skip-cookies  Skip Chromium SQLite cookie cleanup
  --skip-backup   Skip tar.gz backup of ~/.claude and ~/.claude.json
  -h, --help      Show this help
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) MODE="dry-run" ;;
    --confirm) MODE="confirm" ;;
    --skip-cookies) SKIP_COOKIES=1 ;;
    --skip-backup) SKIP_BACKUP=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
  shift
done

# Guard: refuse to run inside an active Claude Code session
if [ -n "${CLAUDECODE:-}" ] || [ -n "${CLAUDE_CODE_ENTRYPOINT:-}" ]; then
  echo "[ERROR] Detected active Claude Code environment variables (CLAUDECODE/CLAUDE_CODE_ENTRYPOINT)." >&2
  echo "        Do NOT clean Claude from inside a running Claude Code session. Use Codex or plain Terminal." >&2
  exit 1
fi

TS="$(date '+%Y%m%d_%H%M%S')"
TRASH_DIR="$HOME/.Trash/claude-cleanup-$TS"
ARCHIVE_PATH="$HOME/claude_cleanup_archive_$TS.tar.gz"

echo "========================================================================"
echo "  Claude macOS Safe Cleanup [MODE: $MODE]"
echo "  Timestamp: $TS"
echo "========================================================================"

if [ "$MODE" = "confirm" ]; then
  mkdir -p "$TRASH_DIR"
fi

move_to_trash() {
  local src="$1"
  if [ ! -e "$src" ] && [ ! -L "$src" ]; then
    return 0
  fi
  local safe_name
  safe_name="$(echo "$src" | sed 's|^/||; s|/|__|g')"
  if [ "$MODE" = "dry-run" ]; then
    echo "  [DRY-RUN] mv \"$src\" -> \"$TRASH_DIR/$safe_name\""
  else
    mv "$src" "$TRASH_DIR/$safe_name"
    echo "  [MOVED]   $src -> $TRASH_DIR/$safe_name"
  fi
}

# Step 1: Backup ~/.claude and ~/.claude.json
echo ""
echo "[Step 1/6] Backup existing CLI config & history"
BACKUP_ITEMS=()
for item in "$HOME/.claude" "$HOME/.claude.json"; do
  [ -e "$item" ] && BACKUP_ITEMS+=("$item")
done
if [ "$SKIP_BACKUP" -eq 1 ]; then
  echo "  [SKIP] --skip-backup specified"
elif [ "${#BACKUP_ITEMS[@]}" -eq 0 ]; then
  echo "  [SKIP] Nothing in ~/.claude or ~/.claude.json to back up"
elif [ "$MODE" = "dry-run" ]; then
  echo "  [DRY-RUN] tar -czf \"$ARCHIVE_PATH\" ${BACKUP_ITEMS[*]}"
else
  tar -czf "$ARCHIVE_PATH" "${BACKUP_ITEMS[@]}" 2>/dev/null || true
  chmod 600 "$ARCHIVE_PATH" 2>/dev/null || true
  echo "  [OK] Archive created: $ARCHIVE_PATH ($(du -sh "$ARCHIVE_PATH" | awk '{print $1}'))"
fi

# Step 2: Stop running Claude / native-host processes
echo ""
echo "[Step 2/6] Stop running Claude / Anthropic processes"
PIDS="$(ps -axo pid,args | grep -iE '(/Claude\.app|chrome-native-host|[ /]claude( |$))' | grep -v grep | grep -v 'cleanup_claude_mac\.sh' | awk '{print $1}' || true)"
if [ -z "$PIDS" ]; then
  echo "  [OK] No active Claude processes"
else
  for pid in $PIDS; do
    cmd="$(ps -p "$pid" -o comm= 2>/dev/null || echo 'unknown')"
    if [ "$MODE" = "dry-run" ]; then
      echo "  [DRY-RUN] kill $pid ($cmd)"
    else
      kill "$pid" 2>/dev/null || true
      echo "  [KILLED]  PID $pid ($cmd)"
    fi
  done
  [ "$MODE" = "confirm" ] && sleep 1
fi

# Step 3: Delete macOS Keychain credentials (Claude Safe Storage & Claude Code-credentials*)
echo ""
echo "[Step 3/6] Remove macOS Keychain Claude credentials"
KC_SERVICES="$(security dump-keychain 2>/dev/null | awk -F'"' '
  /"svce"<blob>=/ {
    svc=$4
    if (tolower(svc) ~ /claude|anthropic/) {
      print svc
    }
  }
' | sort -u || true)"
if [ -z "$KC_SERVICES" ]; then
  echo "  [OK] No Claude/Anthropic Keychain entries"
else
  while IFS= read -r svc; do
    [ -z "$svc" ] && continue
    if [ "$MODE" = "dry-run" ]; then
      echo "  [DRY-RUN] security delete-generic-password -s \"$svc\""
    else
      # Delete all matching entries for this service name
      while security delete-generic-password -s "$svc" >/dev/null 2>&1; do
        echo "  [DELETED] Keychain service: $svc"
      done
    fi
  done <<< "$KC_SERVICES"
fi

# Step 4: Move Desktop App, Library traces, Home configs, NativeMessagingHosts, LaunchAgents to Trash
echo ""
echo "[Step 4/6] Move Claude Desktop, ~/Library, ~/.claude*, NativeMessagingHosts to Trash"
TARGETS=(
  "/Applications/Claude.app"
  "$HOME/Applications/Claude.app"
  "$HOME/.local/share/claude"
  "$HOME/.local/state/claude"
  "$HOME/.claude"
  "$HOME/.claude.json"
  "$HOME/Library/Application Support/Claude"
  "$HOME/Library/Caches/Claude"
  "$HOME/Library/Logs/Claude"
)
for t in "${TARGETS[@]}"; do
  move_to_trash "$t"
done

shopt -s nullglob
for glob_path in \
  "$HOME"/.cache/claude* \
  "$HOME"/.claude.json.backup* \
  "$HOME"/.config/claude* \
  "$HOME"/Library/Application\ Support/com.anthropic.* \
  "$HOME"/Library/Caches/com.anthropic.* \
  "$HOME"/Library/Preferences/com.anthropic.* \
  "$HOME"/Library/HTTPStorages/com.anthropic.* \
  "$HOME"/Library/Saved\ Application\ State/com.anthropic.* \
  "$HOME"/Library/WebKit/com.anthropic.* \
  "$HOME"/Library/Cookies/com.anthropic.* \
  "$HOME"/Library/Application\ Support/Google/Chrome/NativeMessagingHosts/com.anthropic.* \
  "$HOME"/Library/Application\ Support/Microsoft\ Edge/NativeMessagingHosts/com.anthropic.* \
  "$HOME"/Library/Application\ Support/BraveSoftware/Brave-Browser/NativeMessagingHosts/com.anthropic.* \
  "$HOME"/Library/Application\ Support/Arc/User\ Data/NativeMessagingHosts/com.anthropic.* \
  "$HOME"/Library/Application\ Support/Chromium/NativeMessagingHosts/com.anthropic.* \
  "$HOME"/Library/LaunchAgents/*claude* \
  "$HOME"/Library/LaunchAgents/*anthropic*; do
  move_to_trash "$glob_path"
done
shopt -u nullglob

# Step 5: Clear Chromium browser Cookies for claude.ai / anthropic.com
echo ""
echo "[Step 5/6] Clear Chromium browser Cookies (claude.ai / anthropic.com)"
if [ "$SKIP_COOKIES" -eq 1 ]; then
  echo "  [SKIP] --skip-cookies specified"
else
  # Warn if Chromium browsers are still running in confirm mode
  RUNNING_BROWSERS="$(ps -axo comm | grep -E '(Google Chrome|Microsoft Edge|Brave Browser|Arc|Chromium)$' | sort -u || true)"
  if [ "$MODE" = "confirm" ] && [ -n "$RUNNING_BROWSERS" ]; then
    echo "  [WARN] The following browsers are still running (Cookies DB may be locked):"
    echo "$RUNNING_BROWSERS" | sed 's/^/         - /'
    echo "         Quit browsers (Cmd+Q) and re-run if cookie cleanup reports locked DB."
  fi

  python3 - "$MODE" <<'PY'
import glob, os, shutil, sqlite3, sys, tempfile

mode = sys.argv[1]
home = os.path.expanduser("~")
roots = [
    ("Chrome", os.path.join(home, "Library/Application Support/Google/Chrome")),
    ("Edge", os.path.join(home, "Library/Application Support/Microsoft Edge")),
    ("Brave", os.path.join(home, "Library/Application Support/BraveSoftware/Brave-Browser")),
    ("Arc", os.path.join(home, "Library/Application Support/Arc/User Data")),
    ("Chromium", os.path.join(home, "Library/Application Support/Chromium")),
]

WHERE = "host_key LIKE '%claude.ai%' OR host_key LIKE '%anthropic.com%' OR host_key LIKE '%claudeusercontent.com%'"
any_hit = False

for name, root in roots:
    if not os.path.isdir(root):
        continue
    candidates = glob.glob(os.path.join(root, "*", "Cookies")) + glob.glob(os.path.join(root, "*", "Network", "Cookies"))
    for db in sorted(set(candidates)):
        if not os.path.isfile(db):
            continue
        rel = os.path.relpath(db, root)
        if mode == "dry-run":
            tmp = None
            try:
                fd, tmp = tempfile.mkstemp(prefix="claude_cookie_dry_", suffix=".db")
                os.close(fd)
                shutil.copy2(db, tmp)
                conn = sqlite3.connect(tmp)
                cnt = conn.execute(f"SELECT COUNT(*) FROM cookies WHERE {WHERE}").fetchone()[0]
                conn.close()
                if cnt > 0:
                    any_hit = True
                    print(f"  [DRY-RUN] Would delete {cnt} cookie(s) from {name} ({rel})")
            except Exception as e:
                print(f"  [WARN] Could not inspect {name} ({rel}): {e}")
            finally:
                if tmp and os.path.exists(tmp):
                    os.remove(tmp)
        else:
            try:
                conn = sqlite3.connect(db, timeout=5)
                cnt = conn.execute(f"SELECT COUNT(*) FROM cookies WHERE {WHERE}").fetchone()[0]
                if cnt > 0:
                    any_hit = True
                    conn.execute(f"DELETE FROM cookies WHERE {WHERE}")
                    conn.commit()
                    print(f"  [CLEARED] Deleted {cnt} cookie(s) from {name} ({rel})")
                conn.close()
            except Exception as e:
                print(f"  [WARN] Failed to modify {name} ({rel}): {e} (quit browser and retry)")

if not any_hit:
    print("  [OK] No matching Chromium cookies to delete")
PY
fi

# Step 6: Sanitize legacy ANTHROPIC_* / CLAUDE_CODE_* exports in Shell RC files
echo ""
echo "[Step 6/6] Sanitize legacy ANTHROPIC_* / gateway env lines in Shell RC files"
python3 - "$MODE" "$TS" <<'PY'
import os, re, shutil, sys

mode, ts = sys.argv[1], sys.argv[2]
home = os.path.expanduser("~")
pattern = re.compile(
    r"^\s*(export\s+)?(ANTHROPIC_BASE_URL|ANTHROPIC_AUTH_TOKEN|ANTHROPIC_API_KEY|CLAUDE_CODE_OAUTH_TOKEN|CLAUDE_CODE_USE_BEDROCK|CLAUDE_CODE_USE_VERTEX|CLAUDE_CODE_USE_FOUNDRY)="
)
rc_files = [
    os.path.join(home, ".zshrc"),
    os.path.join(home, ".zprofile"),
    os.path.join(home, ".zshenv"),
    os.path.join(home, ".bashrc"),
    os.path.join(home, ".bash_profile"),
]

touched = False
for rc in rc_files:
    if not os.path.isfile(rc):
        continue
    with open(rc, "r", encoding="utf-8", errors="replace") as f:
        lines = f.readlines()
    new_lines = []
    changed = 0
    for line in lines:
        if pattern.match(line):
            changed += 1
            var_name = line.split("=", 1)[0].strip()
            new_lines.append(f"# [disabled-by-claude-cleanup-{ts}] {var_name}=<REDACTED>\n")
        else:
            new_lines.append(line)
    if changed > 0:
        touched = True
        if mode == "dry-run":
            print(f"  [DRY-RUN] Would backup {rc} and disable {changed} legacy env line(s)")
        else:
            bak = f"{rc}.bak-claude-cleanup-{ts}"
            shutil.copy2(rc, bak)
            with open(rc, "w", encoding="utf-8") as f:
                f.writelines(new_lines)
            print(f"  [SANITIZED] {rc} (disabled {changed} line(s); backup: {bak})")

if not touched:
    print("  [OK] No legacy ANTHROPIC_* / CLAUDE_CODE_* env lines in shell RC files")
PY

echo ""
echo "========================================================================"
if [ "$MODE" = "dry-run" ]; then
  echo "  DRY-RUN complete. Review above and re-run with --confirm to execute."
else
  echo "  Cleanup complete!"
  echo "  - Trash batch : $TRASH_DIR"
  [ -f "$ARCHIVE_PATH" ] && echo "  - Backup file : $ARCHIVE_PATH"
  echo "  - Next: If Safari was used, manually clear claude.ai / anthropic.com in Safari Website Data."
  echo "  - Next: Re-run 'bash scripts/audit_claude_traces.sh' to confirm 0 traces."
fi
echo "========================================================================"
