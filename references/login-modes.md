# Claude Code CLI 双登录接入指南

仅在 `scripts/verify_onboarding.sh --stage pre-login` 全部通过（退出码 `0`）且交付方确认放行后，再按以下两种模式之一完成接入。

---

## Mode B（单人实测 / 满血体验首选）：跨机代点原生 OAuth 授权

**核心优势**：
- **100% 满血原生体验**：`/usage`、`/status`、5 小时/周实时额度与自动静默续签全部正常；
- **凭据加密隔离**：Access/Refresh Token 直接加密存入接收方 macOS Keychain，无明文 Token 裸露在配置文件里；
- **零网页/邮箱接触**：接收方全程不需要在自己浏览器登录 `claude.ai` 或账号邮箱，由交付方在隔离指纹浏览器内代点授权。

### 协同操作步骤（30 秒完成，需双方同出口 IP）

1. **前置确认**：确保接收方已重开新终端（使 `claude()` Fail-Closed 包装器生效），且交付方隔离浏览器与接收方独立桥接使用**同一个公网出口 IP**。
2. **接收方发起登录**：在接收方新终端执行：
   ```bash
   claude auth login
   ```
   *(若终端尝试自动拉起本机浏览器，无需在接收方浏览器登录，直接复制终端打印的完整授权链接发给交付方；若需强制禁止弹本机浏览器并直接走手填码页，可加 `BROWSER=none claude auth login` 或 `SSH_CONNECTION=1 claude auth login`。)*
3. **交付方代点授权**：交付方将链接粘贴到该账号专属的隔离指纹浏览器窗口中打开，核对账号后点击 `Authorize`。
4. **回传授权码并落盘**：
   - **常规情况（网页显示授权码）**：交付方将网页生成的授权码复制发给接收方，接收方粘贴回终端回车，凭据自动写入 macOS Keychain；
   - **极少数兜底情况（若浏览器尝试跳转 `http://localhost:<port>/callback?...` 显示无法访问）**：交付方直接复制浏览器地址栏完整 URL 发给接收方，接收方在自己终端执行 `curl "<完整URL>"` 即可完成本地回调落盘。
5. **核验**：接收方在终端执行 `claude auth status` 确认已登录且为目标订阅档位，随后运行 `verify_onboarding.sh --stage post-login`。

---

## Mode A（异步发号 / 批量商业化备选）：`setup-token` 无密码接入

**适用场景**：需要提前签发凭据、像卡密一样异步自助交付（无需双方实时在线配合）。  
**已知取舍**：`setup-token` 仅含推理作用域（无 `user:profile` 权限），终端内敲 `/usage` 会报 `403`（由交付方在隔离浏览器查看 `https://claude.ai/settings/usage`），且明文存放于 `settings.json`。

### Step 1：交付方在受控环境签发 Token
交付方在自己已绑定该账号固定出口的终端与隔离指纹浏览器中执行：
1. 终端运行 `claude setup-token`，获取官方 OAuth 授权链接；
2. 将链接复制到该账号专属的指纹浏览器窗口打开并点击 `Authorize`；
3. 将网页返回的授权码粘回终端，生成以 `sk-ant-oat01-` 开头的长效 Token，私下加密发给接收方。

### Step 2：接收方写入 `~/.claude/settings.json`
由接收方（或 Codex 协助）先备份现有 `~/.claude/settings.json`，再将 `CLAUDE_CODE_OAUTH_TOKEN` 与订阅档位标识**合并**写入 `env`（**务必保留 Phase 3.3 已写入的独立桥接 `HTTP(S)_PROXY`、`ALL_PROXY=""`、`TZ` 与 4 项隐私防遥测开关**）：

```json
{
  "env": {
    "CLAUDE_CODE_OAUTH_TOKEN": "<填入交付方提供的 sk-ant-oat01-...>",
    "CLAUDE_CODE_SUBSCRIPTION_TYPE": "pro",
    "HTTP_PROXY": "http://127.0.0.1:27895",
    "HTTPS_PROXY": "http://127.0.0.1:27895",
    "http_proxy": "http://127.0.0.1:27895",
    "https_proxy": "http://127.0.0.1:27895",
    "ALL_PROXY": "",
    "all_proxy": "",
    "NO_PROXY": "localhost,127.0.0.1,::1,*.local,*.lan,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16",
    "no_proxy": "localhost,127.0.0.1,::1,*.local,*.lan,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16",
    "TZ": "America/Los_Angeles",
    "DISABLE_TELEMETRY": "1",
    "DISABLE_ERROR_REPORTING": "1",
    "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
    "DO_NOT_TRACK": "1"
  }
}
```

- 若为 Max / Ultra 账号，将 `CLAUDE_CODE_SUBSCRIPTION_TYPE` 改为 `"max"`，并补加 `"CLAUDE_CODE_RATE_LIMIT_TIER": "default_claude_max_20x"`。
- 设置严格文件权限：`chmod 600 ~/.claude/settings.json`，随后**重开新终端**生效。

---

## 日常防封红线（两种模式通用）

1. **代理先行**：每次启动 `claude` 前确保 Clash Verge TUN 处于开启状态且出口锁定为约定 IP；切勿在无代理/切回国内直连或随意更换国家节点时运行 CLI。
2. **禁止反代与并发共享**：严禁将账号或 `setup-token` 接入任何本地/云端反代中转池（如 CLIProxyAPI、sub2api、One-API），严禁多人同时并发调用。
3. **避开高危行为**：勿用脚本自动化高频刷额，勿跑逆向工程/脱壳/安全渗透类任务；单窗口额度接近 90–95% 时正常停手等待重置。
4. **避免开机抢跑**：不要重新安装 Claude Desktop App，避免系统重启后在代理尚未接管前抢先发起直连请求。
