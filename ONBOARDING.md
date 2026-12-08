# Agent Execution Runbook: macOS Claude Code CLI Onboarding (v2)

本手册供 macOS 本机上的执行 Agent（如 Codex）按顺序执行，完成 Claude Code CLI 登录前的彻底净化、**独立 Fail-Closed 本地代理桥接隔离**、进程级时区注入与确定性验收。

## Operating Rules

1. **执行主体隔离**：仅在 Codex 或未登录 Claude 的普通终端运行本流程；若检测到当前处于 Claude Code 会话内，立刻停止并要求用户换用 Codex 或系统 Terminal。
2. **安全清理优先**：所有旧文件移除一律先打包归档，再通过 `scripts/cleanup_claude_mac.sh` 移入带时间戳的 `~/.Trash/claude-cleanup-<ts>/` 目录，严禁直接 `rm -rf`。
3. **人工闸门（Gate）**：在 Phase 2（执行清理）与 Phase 3（修改系统时区与部署 LaunchAgent 桥接）动手前，必须先向用户展示变更清单并等待其明确回复 `CONFIRM`。
4. **零明文泄漏**：日志、摘要和回传报告中禁止输出订阅链接内的密码/密钥、OAuth Token 或个人邮箱密码。

---

## Phase 0: 参数收集与环境检查

向用户确认以下运行参数（若初始提示词已给出则直接沿用，缺项再补问）：

- `SUBSCRIPTION_URL`：交付方提供的 Clash 订阅链接（必填，用于导入主 Clash 并提取独立桥接节点）
- `EXPECTED_IP`：预期的唯一海外出口公网 IPv4（必填）
- `EXPECTED_COUNTRY`：预期出口国家两位代码，如 `US` / `SG`（必填）
- `INJECTED_TZ`：强制注入给 Claude CLI 进程的 IANA 时区，须与出口地区一致（如美西 `America/Los_Angeles`，新加坡 `Asia/Singapore`）
- `BRIDGE_PORT`：本地独立桥接端口，默认 `27895`（设为 `0` 仅在明确要求纯主 Clash TUN 模式时使用）
- `EXTRA_NO_PROXY`：可选，需要直连的公司内网域名列表（逗号分隔）

**Completion criterion**：上述必填参数已明确，且确认当前为 macOS 非 Claude Code 会话。

---

## Phase 1: 只读全面审计（Zero Modification）

运行只读审计脚本，摸清本机全部 9 大模块旧痕迹：

```bash
bash scripts/audit_claude_traces.sh
```

需要核对每项残留的具体路径与关联风险时，查阅 [`references/cleanup-targets.md`](references/cleanup-targets.md)。

将审计摘要完整呈现给用户，重点标出：运行中的 `Claude.app`/`chrome-native-host`/`claude` 进程、Desktop App 与 `~/Library` 残留、Keychain 凭据、Chromium Cookies 条目数、Shell 旧 `ANTHROPIC_*` 变量。

**Completion criterion**：已向用户展示完整的只读审计清单与即将执行的清理/桥接计划，并收到用户明确的 `CONFIRM` 指令。

---

## Phase 2: 彻底净化旧 Claude 痕迹与指纹脱钩

1. 提醒用户先手动退出（`Cmd+Q`）所有浏览器（Chrome / Edge / Arc / Brave / Safari）和 Claude Desktop App，防止数据库锁死或退出回写。
2. 演练确认清理清单：
   ```bash
   bash scripts/cleanup_claude_mac.sh --dry-run
   ```
3. 执行正式清理（先打包归档 `~/claude_cleanup_archive_<ts>.tar.gz`，再杀进程、注销 Keychain、移入 `~/.Trash/claude-cleanup-<ts>/`、清零 Chromium Cookies、备份并禁用 Shell 旧变量）：
   ```bash
   bash scripts/cleanup_claude_mac.sh --confirm
   ```
4. **Safari 手动清理提醒**：若用户曾在 Safari 打开过 `claude.ai`，引导其在 `Safari → 设置 → 隐私 → 管理网站数据` 移除 `claude.ai` 与 `anthropic.com`。
5. **登录项与重启恢复窗口**：确认「系统设置 → 通用 → 登录项」无 Claude 自启动项；建议关机/重启时取消勾选「再次登录时重新打开窗口」。
6. 提醒用户将无需保留的备份包删除并清空废纸篓中的 `claude-cleanup-<ts>` 批次。

**Completion criterion**：再次运行 `bash scripts/audit_claude_traces.sh`，9 大残留模块全部归零。

---

## Phase 3: 系统时区合规 + 独立 Fail-Closed 代理桥接隔离

### 3.1 系统时区防撕裂 + 关闭自动时区与定位暴露
在获得用户确认后，将 macOS 系统时区调整为受支持地区（推荐对齐出口如 `America/Los_Angeles`；若用户日常习惯看 UTC+8，可设为 `Asia/Singapore` 或 `Asia/Taipei`，因为 Phase 3.3 会为 Claude CLI 进程强制注入 `INJECTED_TZ`），并**关闭自动设定时区**：

```bash
sudo systemsetup -setusingnetworktime on
sudo systemsetup -settimezone "<America/Los_Angeles 或 Asia/Singapore>"
sudo defaults write /Library/Preferences/com.apple.timezone.auto Active -bool false
```

由于 macOS 定位总开关受系统 TCC 保护无法由非 root 脚本直接读写，务必引导用户手动核对以下两项图形设置：
1. **日期与时间**：「系统设置 → 通用 → 日期与时间」确认已关闭「使用当前位置自动设定时区」；
2. **定位服务**：「系统设置 → 隐私与安全性 → 定位服务」建议关闭整体定位服务（或至少关闭浏览器定位及最底部「系统服务 → 设定时区」），防止应用或网页读取国内物理定位。

### 3.2 主 Clash Verge 防漏基线与防双跳确认
引导用户（或协助核对）主 Clash Verge：
1. 导入交付方提供的订阅并开启 **TUN 模式** 与 **Service Mode**（确保系统层 `ipv6: false` 与 WebRTC STUN 阻断生效）；
2. 确保中继节点服务器 IP 在主 Clash 规则中被设为 **`DIRECT`** 且位于 TUN `skip-dst-address`（防止主 Clash TUN 劫持独立桥接流量造成双跳断流）；
3. 若本机装有 Tailscale，执行 `tailscale set --accept-dns=false`。

### 3.3 部署独立 Fail-Closed 本地桥接 + Zsh 包装器 + `settings.json` 双保险
运行一键部署脚本，将 Claude CLI 与主 Clash Verge **彻底物理隔离**：

```bash
bash scripts/setup_claude_bridge.sh \
  --sub-url "$SUBSCRIPTION_URL" \
  --port "$BRIDGE_PORT" \
  --tz "$INJECTED_TZ"
  # 如有公司内网域名直连需求，追加：--extra-no-proxy "corp.example.com,.corp.example.com"
```

该脚本自动完成五件事：
1. 提取唯一指定节点生成 `~/.config/claude-bridge/config.yaml`（`chmod 600`、`ipv6: false`、唯一规则 `MATCH,claude-dedicated`，**无 `DIRECT`、无其他备选节点**）；
2. 注册开机自启、崩溃自愈的 `LaunchAgent`（`com.user.claude-dedicated-bridge`，复用 Clash Verge 自带的 `verge-mihomo`）；
3. 安装进程级 **Browser Guard**（`~/.config/claude-bridge/shims/open`）：仅拦截 `claude.ai` / `anthropic.com` / `clau.de` 自动拉起系统默认浏览器，对本地文件与 `localhost` 开发预览正常透传，且仅作用于 Claude CLI 进程 `PATH`；
4. 在 `~/.zshrc` 接入 `~/.config/claude-bridge/shell-hook.zsh`：接管 `claude()` 命令，**启动前 `nc -z` 探活断桥即中断（Fail-Closed）**、拦截 `--chrome` 扩展桥、注入 `BROWSER=/usr/bin/true` 与 `shims/open`、强制覆盖 `HTTP(S)_PROXY=http://127.0.0.1:<BRIDGE_PORT>`、清空 `ALL_PROXY` 并注入 `TZ="$INJECTED_TZ"`；
5. 在 `~/.claude/settings.json` 写入**第二层双保险**（锁定桥接端口、`ALL_PROXY=""`、`TZ`、`BROWSER=/usr/bin/true`、4 项隐私防遥测开关以及 `permissions.deny` 禁止 Bash 执行 `open *claude.ai*` / `open *anthropic.com*`）。

**Completion criterion**：`setup_claude_bridge.sh` 成功退出，且实测经 `127.0.0.1:$BRIDGE_PORT` 输出的 `ipinfo.io` IP 精确等于 `EXPECTED_IP`。

---

## Phase 4: 安装官方 Claude Code CLI 与登录前确定性验收

1. **安装或核验官方原版 Claude Code CLI**（禁止使用任何第三方中转/魔改包装脚本）：
   ```bash
   claude --version || curl -fsSL https://claude.ai/install.sh | bash
   # 或：npm install -g @anthropic-ai/claude-code
   claude --version
   ```
2. **执行登录前 5 大域确定性验收（交付放行闸门）**：
   ```bash
   bash scripts/verify_onboarding.sh \
     --stage pre-login \
     --bridge-port "$BRIDGE_PORT" \
     --expected-ip "$EXPECTED_IP" \
     --expected-country "$EXPECTED_COUNTRY" \
     --injected-tz "$INJECTED_TZ"
   ```
3. 若有任何 `FAIL` 项，按报告提示逐项修复并重跑，直到退出码为 `0`（**0 FAIL**）。
4. 将完整验收报告原样呈现给用户，由用户发给交付方核验并领取登录凭据。

**Completion criterion**：`verify_onboarding.sh --stage pre-login` 退出码为 `0`（5 大域全部必检项 `PASS`），且尚未登录任何 Claude 账号。

---

## Phase 5: 接入登录与登录后终验（获交付方放行后执行）

根据交付方指定的接入方式，查阅 [`references/login-modes.md`](references/login-modes.md) 完成接入：
- **Mode B（单人实测 / 满血体验首选）**：重开终端（确保 `claude()` Fail-Closed 包装器生效）执行 `claude auth login`，将终端生成的授权链接发给交付方在其同出口隔离指纹浏览器点 `Authorize`，将回传的授权码粘贴回终端写入 macOS Keychain（全程零网页/邮箱接触，且 `/usage` 满血可用）；
- **Mode A（异步批量发号备选）**：将交付方签发的 `CLAUDE_CODE_OAUTH_TOKEN`（`sk-ant-oat01-...`）与 `CLAUDE_CODE_SUBSCRIPTION_TYPE` 合并写入 `~/.claude/settings.json` 的 `env`（保留 Phase 3.3 已写入的 `HTTP(S)_PROXY`、`ALL_PROXY=""`、`TZ` 与 4 项隐私开关）。

完成接入后，重开新终端并运行登录后终验：

```bash
bash scripts/verify_onboarding.sh \
  --stage post-login \
  --bridge-port "$BRIDGE_PORT" \
  --expected-ip "$EXPECTED_IP" \
  --expected-country "$EXPECTED_COUNTRY" \
  --injected-tz "$INJECTED_TZ"
```

**Completion criterion**：`verify_onboarding.sh --stage post-login` 退出码为 `0`，且在新开终端中运行极简测试（`claude -p "Reply with OK"`）正常返回响应。
