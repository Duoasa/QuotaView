<p align="center"><img src="docs/media/readme/0.9.1/app-icon.png" alt="QuotaView" width="96"></p>

<h1 align="center">QuotaView</h1>

<p align="center"><strong>在 Mac 灵动岛里管理 AI 编程任务</strong><br>在屏幕顶部查看 Codex、Claude Code、Antigravity 等 Agent 的任务进度和剩余额度，处理审批请求，一键回到对应的会话。QuotaView 由 Duoasa 开发，支持 macOS 14 及以上版本。可用操作取决于客户端和版本。</p>

<p align="center"><a href="https://quotaview.app/zh-hans/"><strong>QuotaView 官网</strong></a> · <a href="#highlights">开源版功能</a> · <strong><a href="https://quotaview.app/zh-hans/?utm_source=github&amp;utm_medium=readme&amp;utm_campaign=macos&amp;utm_content=zh_official#tour">Mac 实机演示 ↗</a></strong> · <a href="#supported-agents">支持的 Agent</a> · <a href="#installation">安装</a> · <a href="#windows">Windows</a></p>

<p align="center"><strong>简体中文</strong> · <a href="README.md">English</a></p>

<p align="center"><img src="https://img.shields.io/badge/macOS-14%2B-111111" alt="macOS 14+"> <a href="https://github.com/Duoasa/QuotaView/actions/workflows/ci.yml"><img src="https://github.com/Duoasa/QuotaView/actions/workflows/ci.yml/badge.svg" alt="CI"></a> <a href="LICENSE"><img src="https://img.shields.io/badge/Open_Source-GPL--3.0--only-blue.svg" alt="Open source · GPL-3.0-only"></a></p>

<p align="center"><a href="https://trendshift.io/repositories/336817#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/336817/daily?language=Swift" width="250" height="55" alt="QuotaView 获 Trendshift Swift 日榜第 5 名"></a></p>

<p align="center">
  <a href="docs/media/readme/1.0/zh-CN/form-notch-zh-hans.png"><img src="docs/media/readme/1.0/zh-CN/form-notch-zh-hans.png" width="48%" alt="QuotaView 1.0 正式版展开后显示多个 Agent 的任务"></a>
  <a href="docs/media/readme/1.0/zh-CN/usage-overview-zh-hans.png"><img src="docs/media/readme/1.0/zh-CN/usage-overview-zh-hans.png" width="48%" alt="QuotaView 1.0 Pro 跨 Agent 用量总览"></a>
  <br><sub><a href="https://quotaview.app/zh-hans/?utm_source=github&amp;utm_medium=readme&amp;utm_campaign=macos&amp;utm_content=zh_preview">Mac 正式版 · 1.0 截图</a> · 任务列表与 Pro 跨 Agent 用量总览 · <a href="#in-action">更多截图</a></sub>
</p>

<p align="center"><strong><a href="https://quotaview.app/download/macos">下载开源版</a></strong> <a href="https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.7">0.9.9 Build 7</a>　·　<strong><a href="https://quotaview.app/download/macos/official">下载 Mac 正式版</a></strong> <a href="https://github.com/Duoasa/QuotaView/releases/tag/macos-official-v1.0.5-build.9">1.0.5 Build 9</a>　·　<a href="#editions">版本对比 ↓</a></p>

<a name="editions"></a>
<h2>Mac 版本对比</h2>

本仓库提供 Mac 开源版源码，现有功能继续免费，后续仅修复 Bug。正式版闭源发布，两个版本独立更新。首次打开正式版可免费试用 Pro 48 小时，无需绑卡。试用结束后可继续使用免费模式，或买断 Pro。

> 🎄 **[圣诞跨年活动 · Pro 全员限免](https://quotaview.app/zh-hans/holiday/)**
>
> 北京时间 **2026 年 12 月 24 日 00:00 至 2027 年 1 月 2 日 16:00**，联网打开 Mac 正式版即可免费使用全部 Pro 功能，试用已过期也能参加。无需绑卡，到期不扣费。
>
> 活动期间，**买断和续购均享 7 折**，结账时自动减免。买断 1 台 Mac **$13.9**、2 台 **$20.9**、3 台 **$27.9**，续购一年更新 **$6.9**（美元，税前）。

| 功能与授权 | 开源版 0.9.9 Build 7 | 正式版 1.0.5 Pro | 正式版 1.0.5 免费模式 |
| --- | :---: | :---: | :---: |
| 价格 | 免费 | 一次买断 | 免费 |
| 顶层任务卡上限 | 4 | 完整任务列表 · 同时显示 3–6 个 | 2 |
| Agent 接入项 | 17 | 18 | 18 |
| WorkBuddy | 仅国际版 | 国内版和国际版 | 国内版和国际版 |
| 任务详情 | ✓ | ✓ | ✓ |
| 单 Agent 用量、成本与热图 | ✓ | ✓ | ✓ |
| 任务卡缓存命中率 | ✗ | ✓ | ✓ |
| 任务与重置提示音效 | ✗ | ✓ | ✓ |
| 可自定义键盘快捷键 | ✗ | ✓ | ✓ |
| 跨 Agent 用量总览 | ✗ | ✓ | ✗ |
| 岛内审批与问答 | ✓ | ✓ | ✗ |
| 一键前往原对话 | ✓ | ✓ | ✗ |
| 重置雷达 | ✗ | 持续使用 | 每台 Mac 体验 1 次 |
| 查看 Codex 重置卡 | ✓ | ✓ | ✓ |
| 在 App 内使用重置卡 | ✓ | ✓ | ✗ |
| 任务特效 | 旧版 3 种 | 全部 3 种 + 后续新增 | 量子噪点 |
| 桌面小组件 | 仅支持 Codex | 三种尺寸 · 多 Agent 自定义排列 | ✗ |
| 后续新功能与新 Agent | ✗ | ✓ | 按功能开放 |
| Bug 修复 | ✓ | ✓ | ✓ |
| 源码公开 | ✓ | ✗ | ✗ |
| 应用内更新渠道 | 开源版 | 正式版 | 正式版 |
| macOS | [下载](https://quotaview.app/download/macos) | [购买 Pro](https://quotaview.app/zh-hans/pricing?utm_source=github&utm_medium=readme&utm_campaign=macos&utm_content=zh_plans) | [下载](https://quotaview.app/download/macos/official) |

单台 Mac 买断原价 US$19.90，含 365 天 App 内更新。更新到期后可按需续购，Pro 授权永久有效。各档位当前价格见[定价页](https://quotaview.app/zh-hans/pricing)。审批、跳转、额度和积分支持因客户端而异。

**Mac 正式版 1.0.5 Build 9 更新亮点**

- **WorkBuddy（国内版）和 WorkBuddy AI（国际版）可分别启用**。切换模型后可继续跟踪同一会话，查看回复摘要和工具执行进度。需要审批或回答问题时，请回到对应应用中的原对话。
- **任务卡片和用量历史显示 WorkBuddy 消耗的积分**，跨 Agent 总览仍按 Token 汇总。查看任务与本机用量无需额外登录。
- **积分余额可在后台自动刷新**。在「设置 → Agent 接入」中选择对应版本，使用与客户端相同的个人账号登录即可。登录为可选项。无法自动刷新时，可通过辅助功能读取余额。
- **重置雷达**按 Mac 本地时区显示预告时间，并区分 Gemini 的 5 小时额度和周额度。
- **灵动岛**支持从 MacBook 刘海中央或两侧悬停展开。切换统计周期时，占比色块保持原有顺序。

**重置雷达与缓存命中率**

- [重置雷达](https://quotaview.app/zh-hans/reset-radar/) 支持 Codex、Claude Code 和 Antigravity 中的 Gemini。除 Pro 试用外，免费模式下每台 Mac 还能跟踪一次额度重置或 Codex 重置卡发放，从预告到确认到账不限时。雷达不会自动使用重置卡。
- 当 Agent 提供缓存明细时，任务卡会显示**缓存命中率**，可在设置中关闭。估算费用时，命中缓存的 Token 不再重复按普通输入计费。

[官网版本对比](https://quotaview.app/zh-hans/compare/) · [正式版接入指南](https://quotaview.app/zh-hans/guide/) · [桌面小组件](https://quotaview.app/zh-hans/#widgets) · [从源码构建](#build)

<p><sub>QuotaView 是 Duoasa 开发的 Mac 应用，与 Google Cloud Service Usage API 中的同名枚举无关。</sub></p>

<a name="highlights"></a>
<h2>开源版功能亮点</h2>

<p>以下介绍 macOS 开源版 0.9.9 Build 7。<a href="#windows">Windows 版</a>有独立的功能范围和下载入口。</p>

<table class="highlights">
<tr>
<td width="50%" valign="top">
<p><strong>👀 多 Agent，统一看状态</strong></p>
<ul>
<li>同时追踪多个本地会话，查看思考、执行、待确认、完成和失败状态。</li>
<li>在卡片中查看来源可提供的任务标题、模型、Token、耗时和当前工具。</li>
<li>展开任务详情、查看公开完成内容，以及有明确父子关系的子 Agent 活动。</li>
<li>支持卡片清理、悬停展开和固定展开，让当前工作留在眼前。</li>
</ul>
</td>
<td width="50%" valign="top">
<p><strong>✋ 审批与问题，就地处理</strong></p>
<ul>
<li>在确认之前查看命令、工作目录、原因和权限范围。</li>
<li>在灵动岛直接允许或拒绝来自兼容客户端的请求。</li>
<li>支持的 Codex 问题与 Claude Code 单选问题可在岛内回复。</li>
<li>不支持的请求或表单提示回到原客户端处理，保留原生确认流程。</li>
</ul>
</td>
</tr>
<tr>
<td width="50%" valign="top">
<p><strong>📊 额度、Token 与成本</strong></p>
<ul>
<li>按 Agent 查看剩余额度和重置时间，包括客户端提供的 5 小时额度和每周额度。</li>
<li>按 Agent 查看近 30 天的 Token 用量、预估费用和活动热图。</li>
<li>Codex 显示账户可提供的套餐与 Credits。Claude 官方额度可按需开启采集。</li>
<li>悬浮胶囊显示首个额度来源，桌面可添加小号或中号 Codex 小组件。</li>
</ul>
</td>
<td width="50%" valign="top">
<p><strong>🎟️ 查看即将到期的重置卡</strong></p>
<ul>
<li>查看 Codex 可用重置卡，按到期时间列出未来一周内到期的卡片。</li>
<li>将指针悬停在到期时间上，可查看完整日期与时区。</li>
<li>提供使用保护开关，每次重置均需确认。中断后可手动安全重试。</li>
<li>Claude Code 可复制 /limit-reset，回到原客户端执行重置。</li>
</ul>
</td>
</tr>
<tr>
<td width="50%" valign="top">
<p><strong>🎨 适配你的桌面</strong></p>
<ul>
<li>液态玻璃与经典纯色两种外观，实时预览状态烟雾、量子噪点和液态涌浪。</li>
<li>调整展开宽度、胶囊显示、隐私模式与自动展开。完成卡片采用中性底色。</li>
<li>多屏环境跟随活动窗口或鼠标所在屏幕，也可固定在指定显示器。</li>
<li>支持简体中文、繁體中文、English、日本語、한국어 和 Español。</li>
</ul>
</td>
<td width="50%" valign="top">
<p><strong>⚡ 本地处理，按需工作</strong></p>
<ul>
<li>可单独启用或停用每个 Agent，并查看其连接状态。</li>
<li>通过本地接口、会话记录、Hook 或插件接入，在本机处理任务信息。</li>
<li>减少后台重复读取，Claude 转录后台解析，特效渲染器按需加载。</li>
<li>可按需关闭未使用的接入，下载和安装更新由你确认。</li>
</ul>
</td>
</tr>
</table>

<p><sub>原生液态玻璃需要 macOS 26+。macOS 14–15 使用半透明材质。额度与元数据取决于来源，缺失数据保留未知。成本为估算值。</sub></p>

<a name="supported-agents"></a>
<h2>支持的 Agent</h2>

<p>开源版支持下列 17 个接入项，可在「设置 → Agent 接入」中按需启用。Devin Desktop 和 Devin CLI 可分别开关。列表中的 WorkBuddy 对应国际版 WorkBuddy AI。</p>

<table class="agents">
<tr>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/CodexProviderIcon256.png" alt="" width="38"><br><strong>Codex</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/ClaudeApplicationIcon.imageset/ClaudeApplicationIcon.png" alt="" width="38"><br><strong>Claude Code</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/AntigravityApplicationIcon.imageset/Antigravity.png" alt="" width="38"><br><strong>Antigravity</strong></td>
<td align="center" width="25%" valign="top"><img src="docs/media/readme/agents/dsh.svg" alt="" width="38"><br><strong>DeepSeek Harness</strong></td>
</tr>
<tr>
<td align="center" width="25%" valign="top"><img src="docs/media/readme/agents/kimi.svg" alt="" width="38"><br><strong>Kimi Code CLI</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/GrokBuildProviderIcon.imageset/GrokBuild.png" alt="" width="38"><br><strong>Grok Build</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/GeminiCLIProviderMark.imageset/GeminiCLIProviderMark.svg" alt="" width="38"><br><strong>Gemini CLI</strong></td>
<td align="center" width="25%" valign="top"><img src="docs/media/readme/agents/opencode.svg" alt="" width="38"><br><strong>OpenCode</strong></td>
</tr>
<tr>
<td align="center" width="25%" valign="top"><img src="docs/media/readme/agents/copilot.svg" alt="" width="38"><br><strong>GitHub Copilot CLI</strong></td>
<td align="center" width="25%" valign="top"><img src="docs/media/readme/agents/devin.svg" alt="" width="38"><br><strong>Devin Desktop / CLI</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/OrcaApplicationIcon.imageset/Orca.png" alt="" width="38"><br><strong>Orca</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/T3CodeApplicationIcon.imageset/T3Code.png" alt="" width="38"><br><strong>T3 Code</strong></td>
</tr>
<tr>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/WorkBuddyProviderMark.imageset/WorkBuddyProviderMark.svg" alt="" width="38"><br><strong>WorkBuddy AI</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/ZCodeProviderMark.imageset/ZCode.png" alt="" width="38"><br><strong>ZCode</strong></td>
<td align="center" width="25%" valign="top"><img src="docs/media/readme/agents/pi.svg" alt="" width="38"><br><strong>Pi</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/QoderProviderIcon.imageset/Qoder.png" alt="" width="38"><br><strong>Qoder</strong></td>
</tr>
</table>

<p>任务状态、审批与用量取决于客户端版本和已授予的权限。能定位原会话时，可从任务详情跳回对应窗口或终端。DeepSeek Harness 和 Antigravity 的部分操作需要辅助功能权限。</p>
<p>Grok Build 兼容原 Cursor 接入配置。Orca 和 T3 Code 调用 Codex 时，只有匹配到同一轮对话才会合并卡片。</p>

<details>
<summary><strong>查看开源版各 Agent 的能力范围</strong></summary>

<table>
<thead><tr><th>Agent</th><th>任务状态</th><th>审批与回复</th><th>模型与用量</th></tr></thead>
<tbody>
<tr><td>Codex</td><td>任务、工具、父子任务</td><td>岛内审批与问答</td><td>额度、Credits、Token 历史与估算成本</td></tr>
<tr><td>Claude Code</td><td>任务、工具、计划和结果</td><td>岛内审批与单选回复</td><td>可选官方额度、本机 Token 与估算成本</td></tr>
<tr><td>Antigravity</td><td>任务步骤、工具和子任务</td><td>岛内处理兼容请求</td><td>实时额度与本机 Token 历史</td></tr>
<tr><td>DeepSeek Harness</td><td>插件事件、子会话和结果</td><td>岛内处理兼容请求</td><td>DeepSeek 余额与本机 Token 历史</td></tr>
<tr><td>Kimi Code CLI</td><td>Hook 任务和工具状态</td><td>在 Kimi 中确认</td><td>额度与本机 Token 历史</td></tr>
<tr><td>Grok Build</td><td>本地任务和工具状态</td><td>在原客户端处理</td><td>兼容账号的额度</td></tr>
<tr><td>Gemini CLI</td><td>Hook 任务和工具状态</td><td>在 Gemini CLI 中确认</td><td>额度与本机 Token 历史</td></tr>
<tr><td>OpenCode</td><td>1.x 插件任务、工具和子会话</td><td>岛内处理兼容请求</td><td>OpenCode Go 额度与本机 Token 历史</td></tr>
<tr><td>GitHub Copilot CLI</td><td>Hook 任务和工具状态</td><td>在 Copilot CLI 中确认</td><td>额度与本机 Token 历史</td></tr>
<tr><td>Devin Desktop</td><td>本机 Devin Local 会话</td><td>兼容命令可在岛内审批</td><td>与 CLI 共用组织额度，读取本机记录</td></tr>
<tr><td>Devin CLI</td><td>本机命令行任务</td><td>兼容命令可在岛内审批</td><td>与桌面端共用组织额度</td></tr>
<tr><td>Orca</td><td>工作区对话和终端任务</td><td>在原客户端处理</td><td>用量归属执行任务的 Agent</td></tr>
<tr><td>T3 Code</td><td>本机会话和等待状态</td><td>在原客户端处理</td><td>模型与本机 Token 历史</td></tr>
<tr><td>WorkBuddy AI（国际版）</td><td>会话、运行和等待状态</td><td>在 WorkBuddy AI 中处理</td><td>模型与本机 Token 历史</td></tr>
<tr><td>ZCode</td><td>任务、工具和中断状态</td><td>在 ZCode 中确认</td><td>模型与本机 Token 历史</td></tr>
<tr><td>Pi</td><td>任务、工具和上下文压缩</td><td>在 Pi 中处理</td><td>模型与本机 Token 历史</td></tr>
<tr><td>Qoder</td><td>任务、工具和子任务</td><td>在 Qoder 中确认</td><td>客户端记录的模型与 Token</td></tr>
</tbody>
</table>
<p><a href="docs/specs/agent-integrations.md">接入说明与兼容范围</a></p>
</details>

<a name="in-action"></a>
<h2>Mac 正式版预览</h2>

<p>以下截图来自 <strong>1.0 正式版</strong>。正式版的岛内审批、会话跳转和使用 Codex 重置卡需要试用或买断 Pro。开源版保留原有的对应功能。</p>

<table>
<tr>
<td width="33%" valign="top"><a href="docs/media/readme/1.0/zh-CN/flow-approval-zh-hans.png"><img src="docs/media/readme/1.0/zh-CN/flow-approval-zh-hans.png" alt="1.0 Pro 岛内审批"></a><br><strong>审核请求</strong><br>先查看命令和工作目录，再决定是否允许。</td>
<td width="33%" valign="top"><a href="docs/media/readme/1.0/zh-CN/flow-jump-zh-hans.png"><img src="docs/media/readme/1.0/zh-CN/flow-jump-zh-hans.png" alt="1.0 Pro 从任务结果跳回原会话"></a><br><strong>回到原对话</strong><br>读完执行结果，直接打开对应的会话。</td>
<td width="33%" valign="top"><a href="docs/media/readme/1.0/zh-CN/usage-codex-zh-hans.png"><img src="docs/media/readme/1.0/zh-CN/usage-codex-zh-hans.png" alt="1.0 正式版 Codex 用量与重置卡"></a><br><strong>查看 Codex 用量</strong><br>了解额度何时重置，查看 Token 用量与预估费用。</td>
</tr>
</table>

<p align="center"><strong><a href="https://quotaview.app/zh-hans/?utm_source=github&amp;utm_medium=readme&amp;utm_campaign=macos&amp;utm_content=zh_gallery">前往官网了解 Mac 正式版 ↗</a></strong></p>

<a name="installation"></a>
<h2>安装与更新</h2>

<p>两个版本均支持 macOS 14 及以上版本，兼容 Apple 芯片和 Intel Mac。上方直链始终提供各自的最新版，Homebrew 可能稍晚更新。详见<a href="VERSION_HISTORY.md#当前最新版本">版本历史</a>和<a href="https://quotaview.app/zh-hans/guide/">安装与兼容指南</a>。</p>

<p><strong>通过 Homebrew 安装</strong>（<a href="https://github.com/Duoasa/homebrew-tap"><code>Duoasa/homebrew-tap</code></a>）：</p>

```bash
# Mac 正式版（含 48 小时 Pro 试用与免费模式）
brew install --cask duoasa/tap/quotaview

# 开源稳定版（GPL-3.0-only）
brew install --cask duoasa/tap/quotaview-oss
```

<ol>
<li>选择<a href="https://quotaview.app/download/macos">开源稳定版</a>，解压后打开 <code>QuotaView.app</code>。也可以<a href="https://quotaview.app/download/macos/official">下载正式版</a>，解压后打开 DMG，将 App 拖入「应用程序」。</li>
<li>打开「设置 → Agent 接入」，启用本机已有的 Agent。Codex 可自动发现本地任务。</li>
<li>安装 Hook 或插件后，按提示开启新会话或重启相应客户端。</li>
<li>要添加小组件，右键点按桌面，选择「编辑小组件」，搜索 QuotaView。Pro 试用期间或买断后，可在「设置 → 小组件」中为每种尺寸单独选择和排列 Agent，查看额度与 DeepSeek 账户余额。</li>
</ol>

<p>两个版本独立更新，可在设置中关闭自动检查。从开源版切换到正式版时，请手动下载并安装正式版。</p>

<details>
<summary><strong>开源版 0.9.9 Build 7 更新内容</strong></summary>
<ul>
<li>从灵动岛打开新版 Antigravity 时，可以再次回到原会话。</li>
<li>开启 macOS 键盘导航时，收起灵动岛后不再残留额度按钮的蓝色焦点框。</li>
<li>Claude Code 每日费用估算分别按缓存读取和写入的单价计算，修复了费用偏高的问题。 <a href="https://github.com/Duoasa/QuotaView/pull/191">PR #191 · @code2rich</a></li>
</ul>
<p><a href="https://github.com/Duoasa/QuotaView/releases">全部发行版本</a> · <a href="VERSION_HISTORY.md">版本历史</a></p>
</details>

<a name="windows"></a>
<h2>Windows · 单独说明</h2>

<p>Windows 当前版本为 <strong>0.8.3-win.13</strong>，使用独立发布和更新通道。上方的版本对比和 Agent 列表仅适用于 macOS。</p>

<ul>
<li>提供纯色灵动岛、任务状态、兼容客户端的审批和问题回复、用量统计、AI 球与量子噪点。</li>
<li>功能按 Windows 能力适配。不包含 macOS 原生液态玻璃和桌面小组件，Agent 范围以 Windows 说明为准。</li>
<li>需要 Windows x64 和 WebView2 Evergreen Runtime。完整解压后运行 <code>QuotaView.Native.exe</code>，请保留整个应用目录。</li>
</ul>

<p><a href="https://github.com/Duoasa/QuotaView/releases/download/v0.8.3-win.13/QuotaView-Windows-0.8.3-win.13-x64.zip"><strong>下载 Windows 版</strong></a> · <a href="https://github.com/Duoasa/QuotaView/releases/tag/v0.8.3-win.13">Windows 发布说明</a> · <a href="Windows/README.md">安装与连接</a></p>


<a name="privacy"></a>
<h2>隐私与本地处理</h2>

<p>QuotaView 在 Mac 本机处理任务。对话、审批内容和 Agent 账号凭据留在本机。启用接入时会备份客户端配置，仅管理 QuotaView 自身条目。额度查询和重置直接连接对应服务商。正式版的购买、授权激活和邮箱找回使用在线服务。开启重置雷达后，正式版会在线获取公开公告，并在本机核对额度是否到账。<a href="https://quotaview.app/zh-hans/privacy">隐私政策</a></p>

<p>Codex 重置仅保存用于安全重试的本地操作记录。反馈问题时，请勿附带凭据或原始会话日志。</p>


<a name="build"></a>
<h2>从源码构建开源版</h2>

<pre><code>git clone https://github.com/Duoasa/QuotaView.git
cd QuotaView
swift test
swift run QuotaView</code></pre>

<p>需要 Swift 6 或兼容的 Xcode 工具链。DSH 插件测试还需要 Node.js。完整 App 与小组件使用 <code>QuotaView.xcodeproj</code>，选择 <strong>QuotaView</strong> Scheme 和 <strong>My Mac</strong> 后运行。</p>

<p><a href="docs/workflow/RELEASE.md">发布流程</a> · <a href="Windows/README.md">Windows 构建</a></p>


<a name="feedback"></a>
<h2>项目与反馈</h2>

<p><a href="https://github.com/Duoasa/QuotaView/issues/new/choose">提交问题</a> · <a href="CONTRIBUTING.md">贡献指南</a> · <a href="docs/specs/README.md">设计与行为规格</a></p>

<p>QQ 反馈群 <strong>1108649282</strong></p>

<p align="center"><img src="docs/media/readme/shared/feedback-qr.jpg" alt="QuotaView QQ 反馈群二维码" width="240"></p>

<h2>许可证</h2>

<p>版权所有 © 2026 Duoasa。本仓库中的 QuotaView 开源版源码采用 <a href="LICENSE">GNU 通用公共许可证第 3 版（仅限此版本，GPL-3.0-only）</a>。单独标明许可或署名的组件和素材沿用各自的条款。</p>

<p>此前按 MIT 发布的版本（包括 <a href="https://github.com/Duoasa/QuotaView/blob/v0.9.9-build.1/LICENSE">macOS 0.9.9 Build 1</a>）继续适用<a href="LICENSES/MIT.txt">原 MIT 许可证</a>。</p>

<hr>

<p align="center"><a href="https://quotaview.app/zh-hans/reset-radar/">实时重置雷达</a> · <a href="https://quotaview.app/zh-hans/holiday/">🎄 圣诞跨年 Pro 限免</a> · <a href="https://quotaview.app/zh-hans/prompt-cache-calculator/">缓存命中率成本计算器</a> · <a href="https://quotaview.app/zh-hans/ai-coding-plan-calculator/">订阅 vs API 回本计算器</a> · <a href="https://quotaview.app/zh-hans/ai-coding-limits/">AI 编程额度与重置卡计算器</a> · <a href="https://quotaview.app/zh-hans/claude-code-usage-limit/">Claude Code 5h 与每周额度</a> · <a href="https://quotaview.app/zh-hans/codex-rate-limit/">Codex 重置卡</a> · <a href="https://quotaview.app/zh-hans/codexbar-alternative/">QuotaView vs CodexBar</a> · <a href="https://quotaview.app/zh-hans/notchnook-alternative/">vs NotchNook</a> · <a href="https://quotaview.app/zh-hans/vibe-island-alternative/">vs Vibe Island</a> · <a href="https://quotaview.app/zh-hans/ccusage-alternative/">vs ccusage</a> · <a href="https://quotaview.app/zh-hans/ai-agent-desktop-widgets/">Mac 桌面小组件</a> · <a href="https://quotaview.app/zh-hans/changelog/">更新日志</a></p>
