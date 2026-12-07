# Claude Code CLI 双登录接入指南

仅在 `scripts/verify_onboarding.sh --stage pre-login` 全部通过（退出码 `0`）且交付方确认放行后，再按以下两种模式之一完成接入。

---

## Mode A（推荐 · 商业化 / 跨人交付首选）：`setup-token` 无密码接入

**核心优势**：
- 接收方电脑全程**无需登录 `claude.ai` 网页端**、无需接触账号密码或注册邮箱，杜绝浏览器指纹与 Cookie 污染；
- Token 通过官方原生直连 Anthropic API，非第三方反代，有效期约 1 年。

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
- 设置严格文件权限：`chmod 600 ~/.claude/settings.json`。
- **必须关闭并重开一个新的终端窗口**使配置生效。

### Mode A 日常使用说明
- `setup-token` 仅具备模型推理权限（无 `user:profile` 权限），终端内敲 `/usage` 或接入第三方菜单栏额度插件报 `403` 属正常现象，切勿安装第三方探额插件反复重试。
- 需要查询实时剩余额度时，由交付方在其专属指纹浏览器查看 `https://claude.ai/settings/usage`。

---

## Mode B（备选 · 全权移交）：原生 `claude login` OAuth 授权

仅在交付方明确将完整账号使用权交由接收方时采用：

1. 确认 `verify_onboarding.sh --stage pre-login` 已全部通过（出口 IP 精确锁定，浏览器旧 Cookie 已清零）；
2. 在新开终端执行 `claude` 或 `claude login`，选择订阅账号登录，复制终端输出的授权 URL；
3. 在独立干净的浏览器 Profile（或已清空旧 `claude.ai` Cookie 且禁用 WebRTC 的窗口）打开授权链接，完成邮箱验证码登录并授权；
4. 授权回跳完成后，在终端执行 `/status` 核对当前邮箱与订阅档位；
5. **后续纪律**：登录完成后关闭网页端标签页，日常仅使用 CLI，切勿在不同网络/手机端随意登录同一账号。

---

## 日常防封红线（两种模式通用）

1. **代理先行**：每次启动 `claude` 前确保 Clash Verge TUN 处于开启状态且出口锁定为约定 IP；切勿在无代理/切回国内直连或随意更换国家节点时运行 CLI。
2. **禁止反代与并发共享**：严禁将账号或 `setup-token` 接入任何本地/云端反代中转池（如 CLIProxyAPI、sub2api、One-API），严禁多人同时并发调用。
3. **避开高危行为**：勿用脚本自动化高频刷额，勿跑逆向工程/脱壳/安全渗透类任务；单窗口额度接近 90–95% 时正常停手等待重置。
4. **避免开机抢跑**：不要重新安装 Claude Desktop App，避免系统重启后在代理尚未接管前抢先发起直连请求。
