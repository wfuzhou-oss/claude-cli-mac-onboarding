# macOS Claude 9 大模块痕迹清理目标清单

本清单列出 macOS 上 Claude Desktop App、Claude Code CLI 与浏览器扩展可能留存的全部旧账号关联痕迹。`scripts/audit_claude_traces.sh` 与 `scripts/cleanup_claude_mac.sh` 均以此清单为事实源。

## 1. 运行中的残留进程

若进程仍在后台运行，退出时会把内存中的旧 Token 与设备 ID 回写到磁盘，必须在清理文件前先终止：

- `/Applications/Claude.app` 及主进程 `Claude` / `Claude Helper*`
- `chrome-native-host`（Claude Desktop 驻留的浏览器原生通信桥进程）
- `claude`（Claude Code CLI 终端会话进程）

## 2. 桌面客户端与 CLI 独立分发包

- `/Applications/Claude.app`
- `~/Applications/Claude.app`
- `~/.local/share/claude`（原生安装器落盘的独立二进制与版本缓存）
- `~/.local/state/claude`
- `~/.cache/claude*`

*(注：全局 npm/homebrew 安装的干净 `claude` 二进制可在清理后保留或重新安装，重点是彻底移除 Desktop App 与用户态数据。)*

## 3. 用户主目录配置与设备标识

- `~/.claude`（含旧 `projects/`、`sessions/`、`history.jsonl`、`statsig/`、`telemetry/`、`backups/`、`session-env/`、`file-history/`、`settings.json`）
- `~/.claude.json` 与 `~/.claude.json.backup*`（包含本机随机生成的 `userID`、`machineID`、旧 `oauthAccount` 缓存）
- `~/.config/claude*`

## 4. `~/Library` 应用支撑与硬件/虚拟机指纹

Claude Desktop App 会在以下路径写入强关联设备注册表（如 `ant-device-registry.json`）、内置虚拟机 `machineIdentifier`、虚拟 MAC 地址与 Electron 本地存储：

- `~/Library/Application Support/Claude`
- `~/Library/Application Support/com.anthropic.claudefordesktop*`
- `~/Library/Caches/com.anthropic.claudefordesktop*`
- `~/Library/Caches/Claude`
- `~/Library/Logs/Claude`
- `~/Library/Preferences/com.anthropic.claudefordesktop*.plist`
- `~/Library/HTTPStorages/com.anthropic.claudefordesktop*`
- `~/Library/Saved Application State/com.anthropic.claudefordesktop*.savedState`
- `~/Library/WebKit/com.anthropic.claudefordesktop*`
- `~/Library/Cookies/com.anthropic.claudefordesktop*.binarycookies`

## 5. macOS 系统钥匙串（Keychain）凭据

- `Claude Safe Storage`（Account 通常为 `Claude Key`，Desktop 本地加密主密钥）
- `Claude Code-credentials`（默认 CLI 凭据槽）
- `Claude Code-credentials-*`（隔离配置目录哈希凭据槽）
- 其他服务名包含 `claude.ai` 或 `anthropic` 的通用密码项

## 6. 浏览器 NativeMessagingHost 与官方扩展

- `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.anthropic.*`
- `~/Library/Application Support/Microsoft Edge/NativeMessagingHosts/com.anthropic.*`
- `~/Library/Application Support/BraveSoftware/Brave-Browser/NativeMessagingHosts/com.anthropic.*`
- `~/Library/Application Support/Arc/User Data/NativeMessagingHosts/com.anthropic.*`
- `~/Library/Application Support/Chromium/NativeMessagingHosts/com.anthropic.*`

## 7. 常规浏览器历史会话 Cookies

即使只使用 CLI，若常规主力浏览器（Chrome / Edge / Arc / Brave / Safari）仍留有旧企业号或封禁号的 `claude.ai` / `anthropic.com` Cookie，后续打开 OAuth 授权页或文档页时极易触发跨号会话合并：

- Chromium 系浏览器各 Profile 下的 `Cookies` SQLite 数据库中所有 `host_key` 匹配 `%claude.ai%`、`%anthropic.com%`、`%claudeusercontent.com%` 的记录（清理前必须先完全退出浏览器）。
- Safari 需在「设置 → 隐私 → 管理网站数据」手动删除 `claude.ai` 与 `anthropic.com`。

## 8. Shell 环境变量与旧中转配置

检查 `~/.zshrc`、`~/.zprofile`、`~/.zshenv`、`~/.bashrc`、`~/.bash_profile` 中的非注释配置：

- `ANTHROPIC_BASE_URL`（旧公司网关或第三方中转站地址，极易导致新号流量错打进中转）
- `ANTHROPIC_AUTH_TOKEN` / `ANTHROPIC_API_KEY`
- `CLAUDE_CODE_OAUTH_TOKEN`（旧账号 Token）
- `CLAUDE_CODE_USE_BEDROCK` / `CLAUDE_CODE_USE_VERTEX` / `CLAUDE_CODE_USE_FOUNDRY`
- 旧的 `claude` 包装别名或函数（指向废弃代理端口或旧网关脚本）

## 9. LaunchAgents 与开机自启动项

- `~/Library/LaunchAgents/*claude*`、`~/Library/LaunchAgents/*anthropic*`
- 系统「登录项」中的 Claude Desktop 自启动项（防止开机时代理尚未就绪即抢先直连暴露本机 IP）
