# 额度监控（CreditMonitor）

macOS 桌面悬浮球，显示各家 AI 订阅的剩余额度。外圈从顶部顺时针分 5 段：Claude、Codex、Gemini、Antigravity、DeepSeek，每段长度是该家剩余比例（低于 10% 变红）；中间的小脸按最紧张的那家变表情。

- 单击：展开详情（各时间窗口剩余百分比、重置时间、DeepSeek 余额）
- 拖动：移动位置，自动记住
- 右键：立即刷新 / 设置 DeepSeek API Key / 开机自动启动 / 退出
- 每 5 分钟、唤醒后、打开详情时（距上次超过 1 分钟）自动刷新

## 数据来源

| 家 | 凭证 | 接口 |
|---|---|---|
| Claude | 钥匙串 `Claude Code-credentials[-<sha256(配置目录)前8位>]` | `api.anthropic.com/api/oauth/usage` |
| Codex | `~/.codex/auth.json` | `chatgpt.com/backend-api/wham/usage` |
| Gemini | `~/.gemini/antigravity-cli/antigravity-oauth-token` | `cloudcode-pa…/fetchAvailableModels` 中 Google 模型 |
| Antigravity | 同上 | 同上，非 Google 模型（Claude 等） |
| DeepSeek | 钥匙串 `CreditMonitor.DeepSeek`，没有时读 opencode 的 key | `api.deepseek.com/user/balance` |

Claude、Codex 只读凭证不续期（它们的 refresh token 会轮换，自己续期会把 CLI 登录挤掉），过期时打开一次对应 CLI 即可。Antigravity 的 access token 过期后在内存里用 refresh token 续期，不回写文件。

## 构建

```bash
./scripts/build.sh            # 产出 build/CreditMonitor.app
./scripts/build.sh --install  # 装到 /Applications 并重启
.build/release/CreditMonitor --probe   # 不开界面，打印各家额度，排查用
```
