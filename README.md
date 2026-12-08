# Claude Code CLI — macOS Clean Onboarding & Verification Kit (v2)

面向 macOS 设备的 **Claude Code CLI 登录前净化、独立 Fail-Closed 代理桥接隔离、时区注入与确定性验收** 标准化工作流，专为 AI Agent（如 Codex）直接执行，并配套一键客观校验脚本，适用于跨人交付与商业化发号场景。

## 核心防御架构（三层物理隔离 + Fail-Closed）

1. **9 大模块彻底去关联**：全量备份后将旧 Claude Desktop App、设备注册表（`ant-device-registry.json`）、虚拟机指纹、Keychain（`Claude Safe Storage` & `Claude Code-credentials`）、浏览器 NativeHost/Cookies、Shell 旧中转变量移入带时间戳的 `~/.Trash`（零 `rm -rf`）。
2. **独立单节点透明桥接（与主 Clash 彻底解耦）**：通过 `scripts/setup_claude_bridge.sh` 从交付方订阅中提取唯一指定节点，拉起独立 `LaunchAgent` 本地桥接（`127.0.0.1:27895`，`ipv6: false`，唯一规则 `MATCH,claude-dedicated`）。
   - **主 Clash 切错节点零影响**：接收方在主 Clash Verge 里切香港/日本/机场节点或退出主 Clash，Claude CLI 流量不受影响；
   - **断桥即中断（Fail-Closed）**：桥接进程异常时，Zsh `claude()` 包装器前置 `nc -z` 探活直接阻断启动（`rc=1`）；运行中若中继节点故障，桥接内无 `DIRECT` 也无备选节点，连接直接失败中断，绝不回落直连或其他代理；
   - **双保险锁死 + Browser Guard（Shell + `settings.json`）**：Zsh 包装器与 `~/.claude/settings.json` 同时锁死 `HTTP(S)_PROXY`、清空 `ALL_PROXY`、强制注入进程级 `TZ`、开启 4 项隐私防遥测开关，并通过 `BROWSER=/usr/bin/true` + 进程级 `shims/open` + `permissions.deny` 拦住 Claude CLI 自动拉起系统默认浏览器打开 `claude.ai`/`anthropic.com`（不影响 `localhost` 开发预览）。
3. **5 大域 25+ 项确定性验收**：交付前运行 `scripts/verify_onboarding.sh --stage pre-login`，返回严格退出码（`0=ALL PASS` / `1=FAIL`）与脱敏报告，交付方核验无误后再放行凭据。

## 目录结构

| 文件 | 角色 |
| :--- | :--- |
| `ONBOARDING.md` | **Agent 主执行手册**（Phase 0 → Phase 5，按序推进，含明确完成标准与人工确认闸门） |
| `references/cleanup-targets.md` | macOS 9 大模块 Claude 软硬件残留清理目标清单 |
| `references/login-modes.md` | 双登录接入指南（首选 `setup-token` 无密码交付，备选原生 `claude login` OAuth） |
| `scripts/audit_claude_traces.sh` | 只读审计脚本：零修改扫描本机旧 Claude 痕迹 |
| `scripts/cleanup_claude_mac.sh` | 安全清理脚本：先打包备份 → 杀进程 → 注销 Keychain → 移入 `~/.Trash`（默认 `--dry-run`，传 `--confirm` 执行） |
| `scripts/setup_claude_bridge.sh` | **独立 Fail-Closed 桥接部署脚本**：提取单节点 → 注册 LaunchAgent → 安装 Zsh Fail-Closed 包装器与 `TZ` 注入 → 写入 `settings.json` 双保险 |
| `scripts/verify_onboarding.sh` | **确定性验收脚本**：5 大域硬校验（残留净化 + 时区 + 主网络防漏 + CLI 隐私 + 独立桥接/防双跳/Fail-Closed/TZ 注入），支持 `--stage pre-login\|post-login` 与 `--json` |

---

## 快速使用（发给目标电脑上的 Codex）

> **前提**：请使用 **Codex** 或未登录 Claude 的普通终端执行，**严禁在正在运行的 Claude Code 会话内执行清理**。

将以下提示词复制发给目标 Mac 上的 Codex（替换尖括号参数）：

```text
请克隆 https://github.com/wfuzhou-oss/claude-cli-mac-onboarding.git 到 /tmp/claude-onboarding，完整阅读其中的 ONBOARDING.md，严格按 Phase 0 到 Phase 4 帮我配置这台 Mac 的 Claude Code CLI 独立隔离环境：
- Clash 订阅链接：<填入交付方私下提供的订阅链接>
- 预期 Claude 出口 IP：<填入交付方提供的预期公网 IP>
- 预期出口国家代码：<例如 US 或 SG>
- 注入给 Claude CLI 的时区：<例如 America/Los_Angeles 或 Asia/Singapore>
- 本地独立桥接端口：27895

要求：
1. 动手清理前先运行 scripts/audit_claude_traces.sh 做只读审计并向我展示清单，等我回复 CONFIRM 后再执行清理与桥接部署。
2. 必须部署独立 Fail-Closed 桥接（setup_claude_bridge.sh），确保主 Clash 切错节点不影响 Claude CLI，且桥接异常时强制中断不逃逸。
3. 全程不要登录任何 Claude 账号。
4. 全部完成后，运行：
   bash /tmp/claude-onboarding/scripts/verify_onboarding.sh \
     --stage pre-login \
     --bridge-port 27895 \
     --expected-ip <预期出口 IP> \
     --expected-country <预期国家代码> \
     --injected-tz <注入时区>
   把完整验收报告原样输出给我，等我发给交付方核验后再进行 Phase 5 登录。
```

---

## 交付方（发号侧）操作清单

1. **旧端解绑冷凝**：若该账号此前曾在旧电脑登录过 CLI，先在旧电脑注销退出（如多号机仅删除该号对应的 Keychain 槽位）并静置 **2–4 小时**，避免双端并发在线。
2. **下发配置任务**：将上方提示词（填入私下提供的订阅链接、预期出口 IP 与目标时区）发给接收方，让其用 Codex 跑完 Phase 0–4。
3. **核验确定性报告**：接收方发回 `verify_onboarding.sh --stage pre-login` 的完整输出，确认 5 大域 **0 FAIL**，尤其是 **Domain E（独立桥接 Fail-Closed + 精确出口 IP + 防双跳 + Zsh/settings.json 双层 TZ 锁死）** 全部绿灯。
4. **交付登录凭据**（详见 `references/login-modes.md`）：
   - **Mode A（推荐 · 无密码交付）**：交付方先在受控环境通过 `claude setup-token` 签发 1 年期长效 Token（`sk-ant-oat01-...`）交给接收方写入 `~/.claude/settings.json`，接收方全程无需登录网页或邮箱；
   - **Mode B（全权移交备选）**：仅在接收方验证通过后，按原生 `claude login` 流程授权。
5. **登录后终验**：接收方完成 Phase 5 后，运行 `verify_onboarding.sh --stage post-login --bridge-port 27895 --expected-ip <IP> --expected-country <CC> --injected-tz <TZ>` 确认接入成功。
