# 额度监控（CreditMonitor）

macOS 桌面桌宠：一颗装着能量液的果冻玻璃球，盯着各家 AI 订阅的剩余额度。

- 能量液高度 = 五家平均剩余，液体颜色青绿 / 橙黄 / 红对应充裕 / 偏紧 / 告急
- 表情跟着最紧张的那家变：开心（都在 50% 以上）、平静、皱眉冒汗（有一家低于 15%）、打瞌睡（还没数据）
- 绕球公转的 5 颗卫星：Claude、Codex、Gemini、Antigravity、DeepSeek，卫星越小剩得越少，低于 10% 闪红光
- 眼睛跟着鼠标转；刷新时眼珠打转，刷新完弹一下
- 鼠标悬停：桌宠说一句现在最要紧的事；额度跌破 20% 或回满时也会主动冒气泡
- 单击：展开「夜空能量站」详情（各时间窗口剩余、回满时间、DeepSeek 余额）；拖动：移动位置，自动记住
- 右键：立即刷新 / 设置 DeepSeek API Key / 开机自动启动 / 退出
- 每 5 分钟、唤醒后、打开详情时（距上次超过 1 分钟）自动刷新

桌宠用 CoreGraphics 绘制、8 位图层、自适应帧率（闲置 10 帧，鼠标靠近或有动作时 24 帧），常驻 CPU 约 3%。

## 数据来源

| 家 | 凭证 | 接口 |
|---|---|---|
| Claude | 钥匙串 `Claude Code-credentials[-<sha256(配置目录)前8位>]` | `api.anthropic.com/api/oauth/usage` |
| Codex | `~/.codex/auth.json` | `chatgpt.com/backend-api/wham/usage` |
| Gemini | agy 命令行的登录 | `agy -p /usage --output-format json` 中 "Gemini Models" 组（5 小时 + 每周） |
| Antigravity | 同上 | 同上，其它组（Claude、GPT 等） |
| DeepSeek | 钥匙串 `CreditMonitor.DeepSeek`，没有时读 opencode 的 key | `api.deepseek.com/user/balance` |

Claude、Codex 只读凭证不续期（它们的 refresh token 会轮换，自己续期会把 CLI 登录挤掉），过期时打开一次对应 CLI 即可。Gemini、Antigravity 的登录续期由 agy 自己处理。

## 构建

```bash
./scripts/build.sh            # 产出 build/CreditMonitor.app
./scripts/build.sh --install  # 装到 /Applications 并重启
.build/release/CreditMonitor --probe   # 不开界面，打印各家额度，排查用
```
