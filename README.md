# Claude Code CLI — macOS Clean Onboarding & Verification Kit

面向 macOS 设备的 **Claude Code CLI 登录前净化、网络防漏加固与确定性验收** 标准化工作流，专为 AI Agent（如 Codex）直接读取执行，并配套一键客观校验脚本，确保目标 Mac 在接入新账号前满足零旧号残留、零 IP 泄漏与环境合规要求。

## 适用场景

- 目标 Mac 此前登录过旧的/公司提供的 Claude 账号或安装过 **Claude Desktop App**；
- 需要彻底切断旧设备指纹、Keychain 凭据、浏览器 Cookie 与旧代理变量关联；
- 需要通过 **Clash Verge TUN 模式** 锁定固定海外出口 IP、阻断 IPv6 与 WebRTC 泄露；
- 交付方需要在交出账号或长效 Token 前，通过**可复核的确定性自检报告**确认目标机器已 100% 配置到位。

## 目录结构

| 文件 | 角色 |
| :--- | :--- |
| `ONBOARDING.md` | **Agent 主执行手册**（Phase 0 → Phase 5，按序推进，含明确完成标准与人工确认闸门） |
| `references/cleanup-targets.md` | macOS 9 大模块 Claude 软硬件残留清理目标清单 |
| `references/login-modes.md` | 双登录接入指南（首选 `setup-token` 无密码交付，备选原生 `claude login` OAuth） |
| `scripts/audit_claude_traces.sh` | 只读审计脚本：零修改扫描本机旧 Claude 痕迹 |
| `scripts/cleanup_claude_mac.sh` | 安全清理脚本：先打包备份 → 杀进程 → 注销 Keychain → 移入 `~/.Trash`（默认 `--dry-run`，传 `--confirm` 执行） |
| `scripts/verify_onboarding.sh` | **确定性验收脚本**：20+ 项硬校验（残留净化 + 系统时区 + TUN 防漏与精确出口 IP + CLI 隐私加固），支持 `--stage pre-login\|post-login` 与 `--json` |

---

## 快速使用（发给目标电脑上的 Codex）

> **前提**：请使用 **Codex** 或未登录 Claude 的普通终端执行，**严禁在正在运行的 Claude Code 会话内执行清理**。

将以下提示词复制发给目标 Mac 上的 Codex（替换两个尖括号参数）：

```text
请克隆 https://github.com/wfuzhou-oss/claude-cli-mac-onboarding.git 到 /tmp/claude-onboarding，完整阅读其中的 ONBOARDING.md，并严格按 Phase 0 到 Phase 4 逐步帮我配置这台 Mac 的 Claude Code CLI 环境：
- 我的 Clash 订阅链接：<填入交付方私下提供的订阅链接>
- 预期出口 IP：<填入交付方提供的预期公网 IP>
- 预期国家代码：<例如 US 或 SG>
- 预期系统时区：<例如 America/Los_Angeles 或 Asia/Singapore>

要求：
1. 在执行任何清理或系统修改前，先运行只读审计并向我展示将要变更的清单，等我回复 CONFIRM 后再动手。
2. 全程不要登录任何 Claude 账号。
3. 全部完成后，运行 verify_onboarding.sh --stage pre-login --expected-ip <预期出口 IP> --expected-country <预期国家代码>，把完整验收报告原样输出给我，等我发给交付方核验后再进行 Phase 5 登录。
```

---

## 交付方（发号侧）操作清单

1. **旧端解绑冷凝**：若该账号此前曾在其他电脑登录过 CLI，先在旧电脑注销退出并静置 **2–4 小时**，避免双端同时在线。
2. **下发配置任务**：将上方提示词（填入私下提供的订阅链接、预期出口 IP 与国家）发给接收方，让其用 Codex 跑完 Phase 0–4。
3. **核验确定性报告**：接收方发回 `verify_onboarding.sh --stage pre-login` 的完整输出，确认核心项 **0 FAIL** 且实测出口 IP 与预期 100% 一致。
4. **交付登录凭据**（详见 `references/login-modes.md`）：
   - **Mode A（推荐 · 无密码交付）**：交付方在自己的隔离指纹浏览器内通过 `claude setup-token` 签发 1 年期长效 Token（`sk-ant-oat01-...`）交给接收方写入 `~/.claude/settings.json`，接收方全程无需登录网页或邮箱；
   - **Mode B（全权移交备选）**：仅在接收方验证通过后，按原生 `claude login` 流程授权。
5. **登录后终验**：接收方完成 Phase 5 后，运行 `verify_onboarding.sh --stage post-login --expected-ip <IP> --expected-country <CC>` 确认接入成功。
