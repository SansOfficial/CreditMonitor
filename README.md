# 额度监控（CreditMonitor）

<img src="Resources/AppIcon.png" width="128" alt="图标">

macOS 桌面上的刻度环，常驻显示各家 AI 订阅的剩余额度。

- 圆环等分四段，从 12 点起顺时针：Claude、Codex、Antigravity、DeepSeek，颜色取自各家 App 图标的主题色（Claude 陶土橙、Codex 青蓝到粉紫、Antigravity 红黄绿蓝、DeepSeek 鲸鱼蓝），段内是对应的渐变
- 每段按剩余比例顺时针填色，段内刻度是 25% / 50% / 75%；订阅取最紧的时间窗口，DeepSeek 以 ¥10 为满
- 低于 10% 的段描边并亮红点；读不到数据的段显示灰色虚线框
- 鼠标停在哪一段：那段外扩、其余变暗，圆心显示读数，旁边只弹出这一家的详情（各窗口剩余和回满时间，DeepSeek 显示余额）
- 鼠标停在圆心：各段一起微微外扩，旁边弹出各家的完整读数（每家所有时间窗口的剩余和回满时间、DeepSeek 余额明细、出错原因）
- 动效：启动时各段从 0 扫到当前值，刷新后平滑涨落；悬停切换、圆心读数、气泡和详情面板都是缓动淡入淡出
- Antigravity 显示 agy 返回的全部分组（Gemini 组和 Claude/GPT 组）。Google AI 订阅的 Gemini 额度就在这里：个人版 Gemini CLI 的订阅额度已并入 Antigravity，所以不再单列 Gemini
- 额度跌破 20% 或回满时会主动冒一句提醒
- 单击：展开各家详情面板；拖动：移动位置，自动记住
- 右键：立即刷新 / 设置 DeepSeek API Key / 开机自动启动 / 退出
- 每 5 分钟、唤醒后、打开详情时（距上次超过 1 分钟）自动刷新

刻度环用 CoreGraphics 绘制，有动画时 60 帧，静止时只低频检查变化。

## 数据来源

| 家 | 凭证 | 接口 |
|---|---|---|
| Claude | 钥匙串 `Claude Code-credentials[-<sha256(配置目录)前8位>]` | `api.anthropic.com/api/oauth/usage` |
| Codex | `~/.codex/auth.json` | `chatgpt.com/backend-api/wham/usage` |
| Antigravity | agy 命令行的登录 | `agy -p /usage --output-format json` 的全部分组（Gemini、Claude/GPT 等，各有 5 小时和每周窗口） |
| DeepSeek | 钥匙串 `CreditMonitor.DeepSeek`，没有时读 opencode 的 key | `api.deepseek.com/user/balance` |

Claude、Codex 只读凭证不续期（它们的 refresh token 会轮换，自己续期会把 CLI 登录挤掉），过期时打开一次对应 CLI 即可。Antigravity 的登录续期由 agy 自己处理。

## 构建

```bash
./scripts/build.sh            # 产出 build/CreditMonitor.app
./scripts/build.sh --install  # 装到 /Applications 并重启
./scripts/make-icon.sh        # 改了配色或刻度环样式后重新生成图标
.build/release/CreditMonitor --probe   # 不开界面，打印各家额度，排查用
```
