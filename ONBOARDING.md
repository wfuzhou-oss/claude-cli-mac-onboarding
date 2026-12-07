# Agent Execution Runbook: macOS Claude Code CLI Onboarding

本手册供 macOS 本机上的执行 Agent（如 Codex）按顺序执行，完成 Claude Code CLI 登录前的彻底净化、网络防漏加固、环境配置与客观验收。

## Operating Rules

1. **执行主体隔离**：仅在 Codex 或未登录 Claude 的普通终端运行本流程；若检测到当前在运行中的 Claude Code 会话内，立刻停止并要求用户换用 Codex 或系统 Terminal。
2. **安全清理优先**：所有文件移除一律先打包归档，再通过 `scripts/cleanup_claude_mac.sh` 移入带时间戳的 `~/.Trash/claude-cleanup-<ts>/` 目录，严禁直接 `rm -rf`。
3. **人工闸门（Gate）**：在 Phase 2（执行清理）与 Phase 3（修改系统时区/网络配置）动手前，必须先列出具体变更清单并等待用户明确回复 `CONFIRM`。
4. **零明文泄漏**：日志、摘要和回传报告中禁止输出订阅链接内的密码/Token、API Key、OAuth Token 或个人邮箱密码。

---

## Phase 0: 参数收集与环境检查

向用户确认以下运行参数（若用户已在初始提示词中提供则直接沿用，缺项再补问）：

- `EXPECTED_IP`：预期的唯一海外出口公网 IPv4（必填）
- `EXPECTED_COUNTRY`：预期出口国家两位代码，如 `US` / `SG`（必填）
- `EXPECTED_TZ`：预期系统时区，推荐与出口同国（如美西 `America/Los_Angeles`，新加坡 `Asia/Singapore`；若用户需保留 UTC+8 显示可选 `Asia/Singapore` 或 `Asia/Taipei`，禁止中国大陆/港澳时区）
- `SUBSCRIPTION_URL`：交付方提供的 Clash 订阅链接（若 Clash Verge 尚未导入则必填）

**Completion criterion**：四个参数值已明确，且确认当前环境为 macOS 且非 Claude Code 自身会话。

---

## Phase 1: 只读全面审计（Zero Modification）

运行只读审计脚本，摸清本机所有旧 Claude Desktop App、CLI、Keychain、浏览器 Cookie、Shell 变量与网络现状：

```bash
bash scripts/audit_claude_traces.sh
```

若需要核对每一项残留的具体位置与风险原因，查阅 [`references/cleanup-targets.md`](references/cleanup-targets.md)。

将审计摘要完整呈现给用户，特别标出：
- 是否存在运行中的 `Claude.app` / `chrome-native-host` / `claude` 进程；
- 是否存在 `/Applications/Claude.app` 及 `~/Library/Application Support/Claude`（含设备注册表与虚拟机指纹）；
- Keychain 中是否残留 `Claude Safe Storage` 或 `Claude Code-credentials*`；
- Chrome / Edge / Arc / Brave 中 `claude.ai` 与 `anthropic.com` 的 Cookie 条目数；
- Shell 配置文件中是否残留旧的 `ANTHROPIC_BASE_URL` / `ANTHROPIC_AUTH_TOKEN` / 第三方中转配置。

**Completion criterion**：已向用户展示完整的只读审计清单与即将执行的清理计划，并收到用户明确的 `CONFIRM` 指令。

---

## Phase 2: 彻底净化旧 Claude 痕迹与指纹脱钩

1. 提醒用户先手动退出（`Cmd+Q`）所有浏览器（Chrome / Edge / Arc / Brave / Safari）和 Claude Desktop App，防止数据库锁死或退出回写。
2. 先演练确认清理清单：
   ```bash
   bash scripts/cleanup_claude_mac.sh --dry-run
   ```
3. 执行正式清理（强制先打包备份到 `~/claude_cleanup_archive_<ts>.tar.gz`，再杀进程、注销 Keychain、移入 `~/.Trash/claude-cleanup-<ts>/`、清零 Chromium 系 Claude Cookie、备份并净化 Shell 配置中的旧 `ANTHROPIC_*` 变量）：
   ```bash
   bash scripts/cleanup_claude_mac.sh --confirm
   ```
4. **Safari 手动清理提醒**（macOS TCC 沙箱禁止脚本直接改 Safari 数据库）：若用户曾在 Safari 打开过 `claude.ai`，引导用户打开 `Safari → 设置 → 隐私 → 管理网站数据`，搜索并移除所有 `claude.ai` 与 `anthropic.com`。
5. **开机自启动与恢复窗口检查**：确认「系统设置 → 通用 → 登录项」中无 Claude 相关自启动项；建议在 macOS 关机/重启弹窗中取消勾选「再次登录时重新打开窗口」。
6. 提醒用户妥善移走或删除备份包 `~/claude_cleanup_archive_<ts>.tar.gz`（若无需保留旧记录），并清空废纸篓中对应的 `claude-cleanup-<ts>` 批次。

**Completion criterion**：再次运行 `bash scripts/audit_claude_traces.sh`，9 大残留模块全部归零（进程 0、Desktop App 已移除、Keychain 0、Library 0、Chromium Cookies 0、Shell 旧变量 0）。

---

## Phase 3: 系统时区对齐与 Clash Verge TUN 网络防漏加固

### 3.1 系统时区与定位防撕裂
在获得用户确认后，修正 macOS 时区（禁止 `Asia/Shanghai` / `PRC` / `Asia/Hong_Kong` / `Asia/Macau`）：

```bash
sudo systemsetup -setusingnetworktime on
sudo systemsetup -settimezone "$EXPECTED_TZ"
```

并引导用户在「系统设置 → 通用 → 日期与时间」中**关闭「使用当前位置自动设定时区」**（防止系统在 1 小时后自动切回上海时区），并在「隐私与安全性 → 定位服务」中关闭不必要的定位暴露。

### 3.2 Clash Verge TUN 防漏配置核对
引导用户（或协助核对）Clash Verge 已满足以下 5 项硬条件：
1. 已导入并激活交付方提供的订阅配置（`SUBSCRIPTION_URL`），且节点锁定为唯一指定出口；
2. **开启 TUN 模式（虚拟网卡接管）** 与 **Service Mode（系统服务模式）**，确保终端 CLI 流量不依赖环境变量也能 100% 走代理；
3. 运行配置中 `ipv6: false`（严禁 IPv6 绕路泄露）；
4. 规则包含：Claude 生态与遥测域名（`claude.ai` / `anthropic.com` / `statsig` / `datadog` / `withpersona`）走 `PROXY`、WebRTC STUN UDP（`3478` / `5349` / `19302`）为 `REJECT`、兜底规则为 `MATCH,PROXY`；
5. 若本机同时安装 Tailscale，确保已执行 `tailscale set --accept-dns=false`，防止劫持 Clash Fake-IP DNS。

**Completion criterion**：`readlink /etc/localtime` 为合规时区；`ifconfig` 出现带 `198.18.0.` 的 `utun` 网卡；空代理环境变量下 `curl --noproxy '*' https://ipinfo.io/json` 返回的 IP 精确等于 `EXPECTED_IP`。

---

## Phase 4: 安装官方 Claude Code CLI、配置隐私加固并跑通登录前验收

1. **安装或核验官方原版 Claude Code CLI**（若未安装或清理移除了旧原生包导致 `claude --version` 不可用，则通过官方渠道重新安装，禁止使用任何第三方中转/魔改包装脚本）：
   ```bash
   claude --version || curl -fsSL https://claude.ai/install.sh | bash
   # 或使用 npm：npm install -g @anthropic-ai/claude-code
   claude --version
   ```
2. **初始化 `~/.claude/settings.json` 隐私防遥测配置**（目录权限 `700`，严禁写入任何第三方 `ANTHROPIC_BASE_URL`）：
   ```json
   {
     "env": {
       "DISABLE_TELEMETRY": "1",
       "DISABLE_ERROR_REPORTING": "1",
       "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
       "DO_NOT_TRACK": "1"
     }
   }
   ```
   *(若系统时区选择了 `Asia/Singapore` / `Asia/Taipei` 而账号出口在美西，建议在 `~/.zshrc` 为 `claude` 启动函数注入 `TZ="America/Los_Angeles"`，并在启动前校验 TUN 网卡存在。)*
3. **执行登录前确定性验收（交付放行闸门）**：
   ```bash
   bash scripts/verify_onboarding.sh \
     --stage pre-login \
     --expected-ip "$EXPECTED_IP" \
     --expected-country "$EXPECTED_COUNTRY" \
     --expected-tz "$EXPECTED_TZ"
   ```
4. 若有任何 `FAIL` 项，按脚本输出的修复提示逐项修完并重跑，直到退出码为 `0`（**0 FAIL**）。
5. 将完整的验收输出原样呈现给用户，由用户转发给交付方核验并领取登录凭据。

**Completion criterion**：`verify_onboarding.sh --stage pre-login` 退出码为 `0`（全部必检项 `PASS`），且未提前登录任何 Claude 账号。

---

## Phase 5: 接入登录与登录后终验（获交付方放行后执行）

根据交付方提供的凭据形态，查阅 [`references/login-modes.md`](references/login-modes.md) 选择对应分支完成接入：
- **Mode A（推荐）**：写入交付方签发的长效 `CLAUDE_CODE_OAUTH_TOKEN`（`sk-ant-oat01-...`）与 `CLAUDE_CODE_SUBSCRIPTION_TYPE` 到 `~/.claude/settings.json`，全程无需打开浏览器登录网页；
- **Mode B（备选）**：使用原生 `claude login` 在隔离/已净化的浏览器中完成 OAuth 授权。

完成接入后，运行登录后终验：

```bash
bash scripts/verify_onboarding.sh \
  --stage post-login \
  --expected-ip "$EXPECTED_IP" \
  --expected-country "$EXPECTED_COUNTRY" \
  --expected-tz "$EXPECTED_TZ"
```

**Completion criterion**：`verify_onboarding.sh --stage post-login` 退出码为 `0`，且在新开终端中运行一次极简测试对话（如 `claude -p "Reply with OK"`）正常返回响应。
