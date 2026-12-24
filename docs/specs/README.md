# QuotaView SDD 注册表

## macOS 开源 0.9.9 Build 7（已发布）

[开源版接入修复](agent-integrations.md#开源版-099-build-7)涵盖 Antigravity 跳转和 Claude Code 费用估算。[键盘焦点](../design/QUOTAVIEW_UI_RULES.md#灵动岛键盘焦点099-build-7)随可见内容切换。[更新与公告](brand-announcement.md#099-build-7-公告)记录官网链接、PR 署名及旧版活动回执。[Build 7](release-0.9.9.md#build-7) 已发布至 GitHub Latest 和开源 Sparkle 更新源。[发布证据及回滚](../../VERSION_HISTORY.md#macos-099-build-7)。

## macOS 开源 0.9.9 Build 6（已发布，进入维护模式）

[Build 6](release-0.9.9.md#build-6) 已发布到 GitHub Latest 与开源版 Sparkle 更新源。[发布证据与回滚](../../VERSION_HISTORY.md#macos-099-build-6)

[维护模式与正式版公告](brand-announcement.md#099-build-6-公告)于本次更新首次启动时展示，可通过官网了解正式版，选择下载正式版或继续使用开源版。Build 6 源码保留在公开仓库，后续仅修复问题。[中文 README](../../README.zh-CN.md#editions) 和 [English README](../../README.md#editions) 并列介绍两个版本。

[Agent 接入](agent-integrations.md#开源版-099-build-6)支持单独启用或停用各个 Agent。[用量胶囊](island-floating-usage.md#开源版-099-build-6)沿用首个额度来源，[任务卡片](task-card-settings.md#开源版-099-build-6)保留四卡上限。[开发交接](../../HANDOFF.md#工作区与版本定位)

## macOS 正式版 1.0.1 Build 19

[1.0.1 Build 19](https://github.com/Duoasa/QuotaView/releases/tag/macos-official-v1.0.1-build.19) 支持多 Agent 桌面小组件，Pro 用户可在灵动岛同时显示 3–6 个任务。详见[官网版本对比](https://quotaview.app/zh-hans/compare/)。正式版与开源版使用独立的[更新渠道](../workflow/RELEASE.md)。[版本与回滚](../../VERSION_HISTORY.md#当前最新版本)

## macOS 开源 0.9.9 Build 5 随包公告

[更新说明与首次启动提醒](brand-announcement.md#099-build-5-公告)已随开源 Build 5 发布。[发布与回滚](release-0.9.9.md#build-5)

## macOS 开源 0.9.9 Build 5

[Claude Desktop 额度](claude-code-support.md#099-build-5--claude-desktop-额度)与[首位 Agent 胶囊](island-floating-usage.md#099-build-5--首位额度来源)。

## 0.9.9 Build 4 / 灵动岛、用量与公告

[玻璃外壳与 Agent 额度页](island-expanded-glass.md#099-build-4-开源开发版)、[四张任务卡](task-card-settings.md#macos-开源版-099-build-4)及[首次启动与远程公告](brand-announcement.md#099-build-4-版本公告)已随 macOS 开源版发布。[渠道验证与回滚](../../VERSION_HISTORY.md#macos-099-build-4)

## macOS 0.9.9 Build 3 / 正式发布

0.9.9 Build 3（内部 295）已合入 main，发布至 GitHub Latest 和 Sparkle 全量更新通道。线上实测从 Build 2 可更新至 Build 3。回滚标签为 `v0.9.9-build.2`，提交 `90193c8`。[发布证据与回滚入口](../../VERSION_HISTORY.md#macos-099-build-3)

## 0.9.9 Build 13 / Codex 发送按钮与审批问答宽度

真实前台季节题已从灵动岛一次确认送达。审批与问答复用展开宽度。[前台发送按钮命中](codex-desktop-confirmation-sync.md#099-build-13-前台发送按钮命中) · [灵动岛展开宽度](island-expanded-width.md#宽度契约)

## 0.9.9 Build 12 / Codex 前台确认并发送

灵动岛确认后读回前台原题答案，点击同题发送按钮并等待回执。后台题保留跳转入口。[前台确认并发送](codex-desktop-confirmation-sync.md#099-build-12-前台确认并发送)

## 0.9.9 Build 11 / Codex 前台填入与后台跳转

已有请求通道时直接回复。普通桌面异步单题按前台可见性提供填入或跳转。前台填入已由点心题实测确认。[问答路由与实测范围](codex-desktop-confirmation-sync.md#099-build-11-前台填入与后台跳转)

## 0.9.9 Build 10 / Codex 原题选项点击

显式确认后切回原聊天，核验前台原题并点击选中的单选项。[原题选项点击](codex-desktop-confirmation-sync.md#099-build-10-原题选项点击)

## 0.9.9 Build 9 / Codex 选项读回

Build 9 实机已核实原题收到草稿「飞机」。调用发送动作后原卡仍保留草稿，原轮次未收到回答，岛内直接发送验收未通过。[原题选项读回](codex-desktop-confirmation-sync.md#099-build-9-原题选项读回)

## 0.9.9 Build 8 / Codex 原题发送

[验证草稿后发送](codex-desktop-confirmation-sync.md#099-build-8-验证草稿后发送)记录原生单选动作的实机结果、草稿两种表示及原题回执处理。

## 0.9.9 Build 7 / Codex 单题响应

[单题响应与排查](codex-desktop-confirmation-sync.md#099-build-7-单题响应与排查)记录后台题的草稿展示、确认时原题检查、滚动遮罩状态更新及故障定位方式。

## 0.9.9 Build 6 / Codex 原生单选提交

[单选提交与回执](codex-desktop-confirmation-sync.md#099-build-6-原生单选提交)记录 Build 5 真实点选的剩余步骤及 Build 6 的原生选项处理。

## 0.9.9 Build 5 / Codex 后台会话问答

[Codex 后台会话单题](codex-desktop-confirmation-sync.md#099-build-5-后台会话单题)记录岛内草稿、显式切换、原题核验与回执。[DSH 接单复测](dsh-interactive-approvals.md#2026-11-29-接单协议复测)记录模拟脚本和正式插件的协议差异。

## 0.9.9 Build 4 / 岛内审批与问答

[DSH 旧偏好兼容](dsh-interactive-approvals.md#099-build-4-旧偏好兼容)记录用户旧配置的回归场景。[跨 Agent 审批与问答排查](agent-integrations.md#099-build-4-审批与问答排查)列出设置入口、各端回传能力与排查边界。

## macOS 0.9.9 Build 2 / 正式发布

正式版 Build 2（内部 284）包含 Antigravity 直接父子归组与 Claude Code 角色名修复。GitHub 与 Sparkle 均已发布。已用正式 Build 1 的 Sparkle 确认可以查询到 Build 2。上一稳定版为 `v0.9.9-build.1` / `b0afb04`。[发布证据及回滚入口](../../VERSION_HISTORY.md#当前最新版本)

## 0.9.9 Build 3 / Claude Code 并行子 Agent

[Claude Code 子行名称](claude-code-support.md#099-build-3--并行子-agent-名称)记录并行会话的角色更新与结束行为。

## 0.9.9 Build 2 / Antigravity 直接父子会话

[Antigravity 直接父子会话](agent-integrations.md#099-build-2--antigravity-直接父子会话)记录身份来源、迟到收编与用量边界。

## 0.9.9 Build 1 / 正式发布与公告

[发布规格](release-0.9.9.md)记录 macOS 稳定版与 Sparkle 更新准入。[版本历史](../../VERSION_HISTORY.md#当前最新版本)列出公开交付证据。

[0.9.9 公告定稿](brand-announcement.md#099-公告定稿)记录当时的版本与官网预告，以及自 0.9.7 以来的十条更新和改进。

## 0.9.7 Build 42–43 / 步骤标题与计划进度

[Antigravity 步骤与计划](agent-integrations.md#build-4243--antigravity-步骤与计划)和 [Claude Code 复杂任务进度](claude-code-support.md#build-43--复杂任务进度)记录各来源的字段与回执。真实客户端的卡片和详情待人工验收。

## 0.9.7 Build 41 / Swift 6 模块试点与并发审计

[编译边界与快照](macos-architecture.md#build-41-编译边界与快照)记录四个 SwiftPM 模块、原生 Xcode 归属和旧 Widget 文件兼容性。[并发审计](macos-architecture.md#并发审计)列出同步、回调与释放责任。

## 0.9.7 Build 40 / 活动状态与观察

[活动与观察](macos-architecture.md#build-40-活动与观察)记录异步身份、计时器取消、六个场景的视图更新次数和各 Store 的观察策略。

## 0.9.7 Build 39 / 多来源接入

运行时归属、交互能力和独立断开的约束见[多来源运行时归属](agent-integrations.md#build-39--多来源运行时归属)。

## 0.9.7 Build 35 / DSH 请求回传

[DSH 交互状态归属](dsh-interactive-approvals.md#build-35-交互状态归属)记录请求身份、轮次、命名空间和提交后的结算规则。

## 0.9.7 Build 34 / OpenCode 请求回传

[OpenCode 请求回传](agent-integrations.md#build-34-opencode-请求回传)记录适配器职责、主通路与原实例 SDK 兜底的选择、重复通知及换轮后的旧卡处理。

## 0.9.7 Build 33 / 设置窗口与旧菜单清理

[设置窗口](../design/QUOTAVIEW_UI_RULES.md#设置窗口)记录灵动岛与系统重开 App 的窗口复用规则。设置窗口和费用图表模型已独立，旧菜单面板与专属绘制代码已移除。

## 0.9.7 Build 32 / 跨 Agent 问答与确认

[Agent 接入](agent-integrations.md#build-32-跨-agent-问答与确认)记录 DSH 与 Antigravity 的单题、OpenCode 原实例备用接口、Devin 双端权限回传和终端来源匹配。

## 0.9.7 Build 31 / Codex 岛内文本回答

[确认同步](codex-desktop-confirmation-sync.md#build-31-岛内文本回答)记录默认启动下通过辅助功能向 Codex 原问题卡提交文本的路径。2026-11-25 用户在岛上选择「樱桃」，原轮次收到匹配回执，单题点选通过人工验收。

## 0.9.7 Build 30 / 后台完成任务卡高亮

[进度效果适配协议](PROGRESS_EFFECT_ADAPTATION.md#097-build-30-任务列表单卡高亮)记录当前选中项与完成动画的关系。

## 0.9.7 Build 29 / Antigravity 命令审批

[Agent 接入](agent-integrations.md#antigravity-原生审批)记录网络命令等选择式权限表单的识别、授权范围与原卡回传。

## 0.9.7 Build 28 / Antigravity 原生审批

[Agent 接入](agent-integrations.md#antigravity-原生审批)记录真实权限卡识别、批准范围和原生按钮回传。

## 0.9.7 Build 27 / 桌面任务跳转

[Agent 接入](agent-integrations.md#桌面会话导航)记录授权或侧栏变化后的入口刷新。用户已验证 Antigravity 和 DSH 新会话的实际跳转。

## 0.9.7 Build 26 / DeepSeek 余额

[Agent 接入](agent-integrations.md)记录 DSH 已保存凭据的读取顺序和官方余额查询。

## 0.9.7 Build 25 / 整行拖动与弹性避让

[Agent 接入](agent-integrations.md)支持拖动整行预览落点，其他行随指针位置让位，松手后保存。

## 0.9.7 Build 23 / Agent 列表排序

[Agent 接入](agent-integrations.md)支持通过左侧手柄调整列表顺序，并在本机保存。

## 0.9.7 Build 22 / Agent 列表留白与详情标题

[Agent 接入](agent-integrations.md)恢复原来的列表行高，并在二级页标题中复用品牌图标。

## 0.9.7 Build 21 / Agent 品牌图标

[Agent 接入](agent-integrations.md)的单行列表在名称左侧使用原有的 26 pt 品牌图标。

## 0.9.7 Build 20 / Agent 接入开关

[Agent 接入](agent-integrations.md)记录一级列表的开关、状态图标和进入二级页检查连接的方式。

## 0.9.7 Build 19 / 终端自动化授权

[Agent 接入](agent-integrations.md)支持从设置页发起 Terminal 或 iTerm2 的首次系统授权。

## 0.9.7 Build 18 / Agent 列表导航

[Agent 接入](agent-integrations.md)列表的详情箭头位于连接按钮右侧。

## 0.9.7 Build 17 / Agent 接入状态点

[Agent 接入](agent-integrations.md)说明名称后状态点的颜色及异常优先级。

## 0.9.7 Build 16 / 统一接入

[Agent 接入](agent-integrations.md)记录 11 个设置入口、按能力显示状态、账户读取和 OpenCode 1.x 原生问答。[Codex 确认同步](codex-desktop-confirmation-sync.md)记录本机共享服务已加载会话的只读探测。

## 0.9.7 Build 15 / 本地会话只读实测

11 月 24 日 08:52 用户实测，岛内为只读，橙色是在 Codex 原生界面选择。桌面 26.1117.41037（29803）的本地 host 在 08:50 通过 stdio 完成握手，WebSocket 属于 durable host。桌面为本地 host 添加配置覆盖项，而原生 daemon 启动分支要求覆盖列表为空。Build 15 对该精确构建停止提供无效的共享重启，保留命令 Hook、旧版桌面回答，以及对确实匹配同一服务的题目的处理。这个版本的普通本地会话仍需在 Codex 内作答。

## 前序开发：0.9.7 Build 14 / Hook 授权联动选择题回答

设置现可在 Hook 授权后准备共享启动。已授权用户在同一页连接回答，当前 Codex 由用户自行退出后重开一次。开发运行包与隔离原生回答已验证，真实桌面交互待测。详见[确认同步](codex-desktop-confirmation-sync.md)。

## 前序开发：0.9.7 Build 13 / 新版 Codex 回答通道

[确认同步](codex-desktop-confirmation-sync.md)记录同一原生共享服务的异步题目能力、带轮次核对的单次回答、断线处理与旧版兼容。开发运行包已更新；生产客户端对本机原生隔离服务的回答与接受回执验证通过。真实桌面仍需通过共享模式脚本重启，岛内交互待用户验收。

## 前序开发：0.9.7 Build 12 / Codex 命令审批

[确认同步](codex-desktop-confirmation-sync.md)记录原生 PermissionRequest 回传与旧版桌面通道兼容条件。11 月 23 日用户确认命令确认类审批正常；当时异步选择题只能查看，随后授权的兼容实现见 Build 13。

## 前序开发：0.9.7 Build 11 / Codex 审批断线提示

[确认同步](codex-desktop-confirmation-sync.md)记录网络审批的实际断线证据及只读占位在重连前后的展示。

## 前序开发：0.9.7 Build 10 / Claude Code 前往对话

[Agent 接入](agent-integrations.md#桌面会话导航)记录 Claude 桌面普通及第三方模式、Terminal 标签页、iTerm2 分屏和各终端自动化权限。

## 前序开发：0.9.7 Build 9 / 原生额度读取

[Agent 接入](agent-integrations.md)记录七个来源的原生额度读取、登录要求和离线行为。

## 前序开发：0.9.7 Build 8 / Codex 回答通道与内嵌额度读取

[确认同步](codex-desktop-confirmation-sync.md)记录重启、断线与题目身份的联合处理。[Agent 接入](agent-integrations.md)记录可选后台额度、账户来源与内嵌读取程序。

## 前序开发：0.9.7 Build 7 / Antigravity 后台额度

[Antigravity 用量](agent-integrations.md)优先读取已安装的 agy，详情页提供可选安装，桌面端继续作为备用来源。

## 前序开发：0.9.7 Build 6 / 直接读取 Antigravity 桌面端额度

[Antigravity 用量](agent-integrations.md)优先读取桌面端，使用已有的 macOS 辅助功能权限，无需安装额度工具。

## 前序开发：0.9.7 Build 5 / 异步问题回放与实时额度

[确认同步](codex-desktop-confirmation-sync.md)记录已回答问题的跨启动恢复。[Antigravity 用量](agent-integrations.md)补充离线展示和官方 CLI 的实测结果。

## 前序开发：0.9.7 Build 3 / 设置导航按钮

[设置标题栏](../design/QUOTAVIEW_UI_RULES.md#设置标题栏build-41)的前进和后退按钮共用液态玻璃胶囊。

## 前序开发：0.9.7 Build 2 / 设置标题栏

[设置页标题与历史导航](../design/QUOTAVIEW_UI_RULES.md#设置页标题与历史导航097-build-2)改由原生标题栏承载。

## 前序开发：0.9.7 Build 1 / macOS 发布

[0.9.7 Build 1](release-0.9.7.md) 已发布为 macOS Stable / Latest，公开 ZIP 与在线签名 appcast 已核验。

## 前序开发：0.9.4 Build 48 / 更新与公告

[公告](brand-announcement.md)新增三条简述，介绍会话跳转、Agent 接入及设置布局。

## 前序开发：0.9.4 Build 47 / 退出按钮同心圆角

[退出按钮](../design/QUOTAVIEW_UI_RULES.md#设置侧栏退出入口build-46)的左下角与窗口左下角采用同心连续圆角。

## 前序开发：0.9.4 Build 46 / 设置侧栏退出入口

[退出按钮](../design/QUOTAVIEW_UI_RULES.md#设置侧栏退出入口build-46)固定于设置左栏底部，点击后弹出退出确认框。

## 前序开发：0.9.4 Build 45 / 原生窗口控制按钮

[设置窗口控制按钮](../design/QUOTAVIEW_UI_RULES.md#设置窗口控制按钮build-45)交由 AppKit 排列，与系统设置标题栏对齐。

## 前序开发：0.9.4 Build 44 / 通用与显示

[外观](island-glass-appearance.md)移至「通用与显示」首行，经典纯色下仍可调整设置窗口的浅色、深色或自动外观。

## 前序开发：0.9.4 Build 43 / 设置详情行图标

[常规设置行图标](../design/QUOTAVIEW_UI_RULES.md#设置详情行图标build-43)采用系统「聚焦」应用列表的 20 pt 尺寸，「Agent 接入」沿用 26 pt。

## 前序开发：0.9.4 Build 42 / 统一设置列表排版

八个页面及 Agent 二级页共用[设置列表排版](../design/QUOTAVIEW_UI_RULES.md#设置列表排版build-42)。行高、图标、标题与说明间距、分隔线沿用 Agent 列表的系统实测值。

## 前序开发：0.9.4 Build 41 / 设置标题栏与滚动分隔线

[设置标题栏](../design/QUOTAVIEW_UI_RULES.md#设置标题栏build-41)采用系统设置的标题栏尺寸和纯色背景，内容滚动后显示底部分隔线。

## 前序开发：0.9.4 Build 40 / Agent 接入行尺寸

[Agent 接入列表](agent-integrations.md#agent-接入设置)采用本机系统设置通知列表的行高、图标尺寸与内边距。

## 前序开发：0.9.4 Build 39 / 预览区滚动分隔线

[固定预览区](../design/QUOTAVIEW_UI_RULES.md#灵动岛设置预览区纯色背景build-38)滚动时显示底部分隔线。

## 前序开发：0.9.4 Build 38 / 设置预览区纯色背景

[预览区背景](../design/QUOTAVIEW_UI_RULES.md#灵动岛设置预览区纯色背景build-38)与标题栏同色，滚动时固定。

## 前序开发：0.9.4 Build 37 / 设置窗口配色

[设置窗口配色与玻璃外观联动](../design/QUOTAVIEW_UI_RULES.md#设置窗口与外观联动build-44)记录浅色、深色、自动模式和蓝色选中态。

## 前序开发：0.9.4 Build 36 / Agent 接入二级页面

[Agent 接入设置](agent-integrations.md#agent-接入设置)采用分组列表、独立详情和设置窗口双向导航。

## 前序开发：0.9.4 Build 35 / Agent 连接详情原位展开

[Agent 接入设置](agent-integrations.md#agent-接入设置)定义展开栏、标题行和接入开关的交互。

## 前序开发：0.9.4 Build 34 / Agent 接入顶部的辅助功能权限

[桌面会话导航](agent-integrations.md#桌面会话导航)记录系统权限的适用范围和开关行为。

## 前序开发：0.9.4 Build 33 / 修复 DSH 普通任务的会话跳转

官方 DSH 普通任务按原会话 ID 生成跳转目标，审批与完成详情均经过插件事件冒烟验证。

## 前序开发：0.9.4 Build 32 / 多客户端原对话跳转

Claude Code、官方 DSH、Antigravity App、Cursor 和 Devin Desktop 沿用 Codex 的详情入口。精确定位条件见[接入规格](agent-integrations.md#桌面会话导航)，标题行规则见[交互规格](../design/quotaview-island-production-interaction-review-2026-09-30.md#多客户端原对话跳转build-32)。

## 前序开发：0.9.4 Build 31 / 命令预览文字按钮

命令预览底部的查看、收起和复制操作使用纯文字按钮。

## 前序开发：0.9.4 Build 30 / 审批标题行跳转

[审批详情](../design/quotaview-island-production-interaction-review-2026-09-30.md#codex-各状态详情跳转build-28-本地测试)将跳转入口并入审批标题行右端。用户已在实际网络审批中确认标题对齐与审批按钮表现。

## 前序开发：0.9.4 Build 29 / Codex 网络审批兼容

[Codex 桌面审批同步](codex-desktop-confirmation-sync.md#build-29--codex-desktop-v13-网络审批)已适配本机 v13 状态广播。

## 前序开发：0.9.4 Build 28 / Codex 各状态详情跳转

[详情右上角的「前往对话」](../design/quotaview-island-production-interaction-review-2026-09-30.md#codex-各状态详情跳转build-28-本地测试)已覆盖所有可定位的 Codex 任务，审批与回答沿用原有操作。

## 前序开发：0.9.4 Build 27 / 完成结果标题栏

[完成结果详情](../design/quotaview-island-production-interaction-review-2026-09-30.md#codex-完成结果跳转build-26-本地测试)统一标题与跳转按钮的文字基线，按钮使用圆圈右转箭头。

## 前序开发：0.9.4 Build 26 / Codex 完成结果跳转

[完成结果详情](../design/quotaview-island-production-interaction-review-2026-09-30.md#codex-完成结果跳转build-26-本地测试)右上角可前往对应 Codex 桌面对话。实机交互待验收。

## 前序开发：0.9.4 Build 25 / 用量页优化公告

用户已验收用量页布局与切换性能，[公告](brand-announcement.md)新增对应改进。

## 前序开发：0.9.4 Build 24 / 用量页切换性能

[用量图表](island-expanded-width.md#用量适配)按来源缓存，活动热力图统一绘制。

## 前序开发：0.9.4 Build 23 / Antigravity 套餐并入汇总卡

[用量页](agent-integrations.md)将套餐放入全宽汇总卡底行末列。

## 前序开发：0.9.4 Build 22 / Antigravity 紧凑用量页

[Antigravity 用量页](agent-integrations.md)沿用 Claude Code 的双栏布局，右侧仅展示套餐信息。

## 前序开发：0.9.4 Build 21 / Antigravity 订阅卡

[Antigravity 账户栏](agent-integrations.md)在账户信息下方展示白底套餐卡，视觉待验收。

## 前序开发：0.9.4 Build 20 / 用量统计合并卡片

三款 Agent 的[额度与 Token 汇总卡](../design/QUOTAVIEW_UI_RULES.md#用量统计汇总卡)已接入开发版，视觉待验收。

## 前序开发：0.9.4 Build 19 / Antigravity 公告与跨机测试

用户已验收 Antigravity 读取文件审批。[应用内公告](brand-announcement.md)新增 Antigravity 任务、用量和工具审批。本批为本地开发测试包，稳定版见[版本历史](../../VERSION_HISTORY.md#当前最新版本)。

## 前序开发：0.9.4 Build 18 / Antigravity 读取文件审批

[工具审批](agent-integrations.md)补入桌面客户端实际发出的 read_file 和文档中的 view_file。带目标路径的新读取调用可在现有确认卡处理。

## 前序开发：0.9.4 Build 17 / Antigravity 用量页排布

[用量页](agent-integrations.md)左侧依次显示 Gemini、Claude/GPT 额度，右侧显示精简套餐名。

## 前序开发：0.9.4 Build 16 / Antigravity 账户额度与工具审批

[Antigravity 接入](agent-integrations.md)补齐圆形来源图标、套餐、分模型组额度和工具确认卡。当时的实机记录包含 Starter Quota、Gemini 和 Claude/GPT 周额度及各自重置时间。

## 前序开发：0.9.4 Build 15 / Antigravity 任务与用量

[Antigravity 接入](agent-integrations.md)已支持会话标题、公开回复和独立用量页，并修正了工具调用前的回执。

## 前序开发：0.9.4 Build 14 / 完成动效公告

用户已验收实际任务卡的冲击波和 AI 球。应用内公告新增两条亮点，覆盖中心扩散、边缘呼吸和绿色 AI 球的对号保持。见[公告规格](brand-announcement.md)。

## 前序开发：0.9.4 Build 13 / 完成态 AI 球

[进度效果适配协议](PROGRESS_EFFECT_ADAPTATION.md)记录了球内极光成形、对号保持一轮呼吸和舒展的时序。开发台方案已获用户认可，实际任务卡待验收。

## 前序开发：0.9.4 Build 12 / 任务卡完成动效

[进度效果适配协议](PROGRESS_EFFECT_ADAPTATION.md)记录了中心冲击波和原生高光渐入的时序。实际任务卡的视觉验收由用户完成。

## 前序开发：0.9.4 Build 11 / Antigravity

[Agent 接入](agent-integrations.md)新增 Antigravity，速率口径见[任务输出速率](task-output-rate.md)。运行与验证见 Handoff。

## 前序开发：0.9.4 Build 9 / 卡片设置与公告

`QV-PRODUCT-TASK-CARD-SETTINGS-001` · [任务卡片显示设置](task-card-settings.md) · Accepted / Verifying。新增独立设置页，速率、任务 Token、耗时、模型四项默认开启、独立保存、即时生效。隐藏后释放布局空间，数据保留；4 项定向冒烟、本地化、增量构建与开发运行核验通过，视觉由用户验收。公告及源码已通过 [PR #144](https://github.com/Duoasa/QuotaView/pull/144) 合并 main；Build 9 已运行，8 项本地定向检查、PR 及精确 main CI 均通过（各 809 测试、7 跳过、0 失败及契约），见 Handoff。

## 前序开发：0.9.4 Build 7 / 任务速率公告与源码集成

`QV-PRODUCT-TASK-OUTPUT-RATE-001` · [任务输出速率](task-output-rate.md) · Implemented / User Accepted（当前展示）。用户已认可快照、右下角统计与细竖线，并授权更新[公告](brand-announcement.md)、源码推送合并 main；9 个 Agent 入口，缺少输出数据时隐藏。完成均值仅保存在进程内当前卡片，未实现磁盘持久化。7 项定向冒烟、本地化与开发运行核验通过，[PR #143](https://github.com/Duoasa/QuotaView/pull/143) 已合并 main，PR 与精确 main CI 均通过（各 807 测试、7 跳过、0 失败）；状态与证据见 Handoff。本轮不发布 Release/appcast。

## 当前版本：0.9.3 Build 1 / 正式发布

[发布规格](release-0.9.3.md) · `Released / User Acceptance Pending`：0.9.3 Build 1 / 内部 189 经 PR #142 合入 main；PR/main CI、签名公证、公开 ZIP 回下载与在线签名 appcast 核验通过，Stable / Latest。重置动效、设置、清理图标与公告同步，中英 README Agent 图标统一圆角底。旧版回滚与 Windows 独立通道保留，开发包已同步；完整事实见 [版本历史](../../VERSION_HISTORY.md#当前最新版本)。

## 前序开发：0.9.2 Build 31 / 同步任务卡清理公告

[公告规格](brand-announcement.md#任务卡清理公告2026-11-13092-build-31) · `Implemented / User Acceptance Pending`：公告新增任务卡清理，共五条精简内容，多语言同步，正式提醒名单保持。内容/本地化/增量构建及运行核验通过，Build 31 / 内部 188 已重启；仅本地未推送/发布，证据见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 30 / 自绘刷子清理图标

[界面规范](../design/QUOTAVIEW_UI_RULES.md#自绘刷子清理图标2026-11-13092-build-30) · `Implemented / User Acceptance Pending`：按用户刷子参考自绘模板 SVG，替换系统橡皮擦；命中区、hover 与清理行为保持，无新增文字提示。SVG/资产编译及运行核验通过，Build 30 / 内部 187 已重启；仅本地未推送/发布，证据见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 29 / 任务卡清理图标

[界面规范](../design/QUOTAVIEW_UI_RULES.md#任务卡清理图标2026-11-13092-build-29) · `Implemented / User Acceptance Pending`：卡片 hover 操作由 archivebox 改为 eraser 清理图标，不新增可见文字或 Tooltip；辅助功能标签同步清理，底层操作不变。图标加载、本地化和增量构建/运行核验通过，Build 29 / 内部 186 已重启；仅本地未推送/发布，证据见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 28 / 公告与设置源码集成

[公告规格](brand-announcement.md#092-设置公告与源码集成2026-11-11build-28) · `Implemented / User Acceptance Pending`：四条精简公告覆盖重置卡与设置改进，多语言同步；包含右下角柔和红色玻璃退出按钮、等距留白及 680 pt 最小高度。10 项隔离冒烟与本地化通过，Build 28 / 内部 185 已重启。已通过 [PR #141](https://github.com/Duoasa/QuotaView/pull/141) 合入 main，PR/main CI 均通过（各 805 项、7 跳过、0 失败）；合并后本地验收补记见 [Handoff](../../HANDOFF.md)，未发布 Release/appcast。

## 前序开发：0.9.2 Build 27 / 固定退出按钮与最小高度

[界面规范](../design/QUOTAVIEW_UI_RULES.md#固定退出按钮与最小高度2026-11-11092-build-27) · `Implemented / User Acceptance Pending`：退出按钮固定在右下角，右/底各 40 pt，与内容列右缘对齐；最小窗口高度 680 pt，独立底部区域保证间隔。既有玻璃/hover/确认保持，本地化、增量编译与运行核验通过，Build 27 / 内部 184 已重启。仅本地未推送/发布，证据见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 26 / 柔和红色玻璃退出按钮

[界面规范](../design/QUOTAVIEW_UI_RULES.md#退出按钮复用柔和红色玻璃2026-11-11092-build-26) · `Implemented / User Acceptance Pending`：用户否定蓝底红字，改为复用重置按钮玻璃表面，默认柔和红色、hover 加深、白字，紧凑右对齐。原重置参数不变。本地化、增量编译与运行核验通过，Build 26 / 内部 183 已重启；仅本地未推送/发布，证据见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 25 / 右下角玻璃退出按钮

[界面规范](../design/QUOTAVIEW_UI_RULES.md#退出按钮使用液态玻璃2026-11-11092-build-25) · `Implemented / User Acceptance Pending`：退出改为内容区右下方液态玻璃胶囊，与设置卡片右缘对齐；保留红色和原生确认。本地化、增量编译与运行核验通过，Build 25 / 内部 182 已重启，精简公告保留。仅本地未推送/发布，证据见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 24 / 精简更新公告

[公告规格](brand-announcement.md#092-开发公告精简2026-11-11build-24) · `Implemented / User Acceptance Pending`：以公开 0.9.2 Build 1 为基线，替换为重置卡动效、状态提示、性能优化三条精简公告，多语言同步。内容与本地化检查通过，Build 24 / 内部 181 已重启；正常接入和正式提醒名单保持，仅本地未推送/发布，运行证据见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 23 / 采用优化动效并恢复正常接入

[当前规则](codex-quota-reset.md#build-23-采用优化动效并恢复正常接入2026-11-07) · `Implemented / Motion Accepted`：用户接受 Build 22 参数，原样保留粒子/递补实现；移除临时 Demo、恢复正常账户数据，真实重置仍需确认。33 项隔离检查与本地化通过，Build 23 / 内部 180 已运行、Demo 偏好已清理。已通过 [PR #140](https://github.com/Duoasa/QuotaView/pull/140) 合入 main，PR/main CI 均通过（各 805 项、7 项跳过、0 失败）；合并后本地验收补记见 [Handoff](../../HANDOFF.md)，未发布 Release/appcast。

## 前序开发：0.9.2 Build 22 / 粒子减量与递补交接

[本批规格](codex-quota-reset.md#build-22-粒子减量与递补重叠合成2026-11-07) · `Implemented / User Acceptance Pending`：粒子由 24,240 减为 12,155；递补画布减约 76%，用原生 mask 替代 SwiftUI 外层遮罩，保留时序和卡面完整性。45 项检查通过，离屏 GPU P95 下降约 40–47%，Build 22 / 内部 179 已运行。Demo 保持、未推送/发布；实际重叠流畅度待用户复测，见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 21 / 粒子合成性能

[排查与修正](codex-quota-reset.md#build-21-粒子合成路径与画布开销2026-11-07) · `Implemented / User Acceptance Pending`：移除 SwiftUI 粒子遮罩、顶部渐隐并入 shader，裁去下方空白，画布减少三分之一；原扩散与节奏保持。45 项隔离检查通过，Build 21 / 内部 178 已运行，Demo 保持。离屏 GPU 对照未证明渐隐计算是实际卡顿根因，系统合成/流畅度仍待复测。证据见 [Handoff](../../HANDOFF.md)，本批未推送/发布。

## 前序开发：0.9.2 Build 20 / Demo 粒子扩散

[微调规格](codex-quota-reset.md#build-20-粒子扩散与-demo-微调2026-11-07) · `Implemented / User Acceptance Pending`：恢复本地两张 Demo 与归零重进统计页补卡；粒子移出 ScrollView 裁切，扩散更宽更高并柔化边缘。45 项隔离检查/本地化通过，Build 20 / 内部 177 已运行，Demo 偏好读回；证据见 [Handoff](../../HANDOFF.md)。本批未推送/发布，main 保持 Build 19 正常接入。

## 前序开发：0.9.2 Build 19 / 重置动效与正常接入

[当前规则](codex-quota-reset.md#build-19-恢复正常接入与共享卡片2026-11-07) · `Implemented / User Acceptance Pending`：移除生产 Demo，正常服务端成功后播放粒子/递补；共享暗色不透明 ∅ 空卡与鼠标倾斜，Claude 仅卡片共用、命令操作不变。32 项隔离检查及本地化通过，Build 19 / 内部 176 已运行并清理 Demo 偏好。源码已通过 [PR #139](https://github.com/Duoasa/QuotaView/pull/139) 合入 main `7c93acc`，PR/main CI 均通过，合并后证据本地补记于 [Handoff](../../HANDOFF.md)；未发布。

## 前序开发：0.9.2 Build 18 / 暗色空卡

[空卡与交互](codex-quota-reset.md#build-18-暗色不透明空卡与鼠标交互)：缓存暗色不透明卡面与几何 ∅，恢复鼠标倾斜、移除高光/扫光，23 项检查通过且已运行；后由 Build 19 接回正常数据。

## 前序开发：0.9.2 Build 17 / 两页空卡与 Demo 同步

[统一规则](codex-quota-reset.md#build-17-两页统一空卡与统计页-demo-接管) · `Implemented / User Acceptance Pending`：统计页重置卡共用 Demo 次数，两页/页间飞行/零次递补统一 ∅ 和 45% 透明度。重置页返回统计页保留零次；退出统计流程后再进才补到 2 张。22 项定向检查、本地化与增量构建通过，Build 17 / 内部 174 已启动，Demo 开启、2 张已读回；证据见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 16 / 零次卡面入场

[零次入场规则](codex-quota-reset.md#build-16-零次卡面也播放入场) · `Implemented / User Acceptance Pending`：零次展示卡也走淡入/上移/回弹，避免粒子结束后直接跳出；次数保持 0，重进补回 2 张。11 项状态检查及增量构建通过，Build 16 / 内部 173 已启动，Demo 开启、2 张已读回；运行证据见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 15 / Demo 循环补卡

[循环测试规则](codex-quota-reset.md#build-15-归零后重进自动补卡) · `Implemented / User Acceptance Pending`：Demo 归零后返回用量页、重新打开重置页补到 2 张；停留/刷新保留零，正数保持。12 项 Demo/导航检查和增量构建通过，Build 15 / 内部 172 已启动，Demo 开启、2 张已读回；运行证据见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 14 / 取消独立空卡

[样式恢复](codex-quota-reset.md#build-14-取消独立空卡) · `Implemented / User Acceptance Pending`：移除半透明与 ∅ 空卡分支，恢复原卡片；零次数禁用逻辑、粒子/递补与性能优化保持。2 项相关检查和增量构建通过，Build 14 / 内部 171 已重启，Demo 补回 2 次；运行证据见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 13 / Demo 默认 2 次

[Demo 次数](codex-quota-reset.md#build-13-demo-默认-2-次) · `Implemented`：初始化与每次重启补到 2 次，覆盖前批 5 张规则，动效、∅ 空卡和性能优化保持。10 项状态检查及增量构建通过，Build 13 / 内部 170 已启动，Demo 开启、2 次已读回；证据见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 12 / 动效性能与空集标志

[优化规格](codex-quota-reset.md#build-12-显示同步与资源复用空集标志) · `Implemented / User Acceptance Pending`：粒子改为视图显示同步（最高请求 120 Hz），编译/上传后台化并跨宿主复用；原动效参数保持。空卡标志改为 ∅，Demo 重启补满 5 张。18 项定向检查与增量构建通过，Build 12 / 内部 169 已运行；[离屏基准与限制](../design/reset-demo-performance-2026-11-07.md)，运行证据见 [Handoff](../../HANDOFF.md)。实际流畅度待用户验收。

## 前序开发：0.9.2 Build 11 / 零次数空卡

[空卡规格](codex-quota-reset.md#build-11-零次数空状态卡) · `Implemented / User Acceptance Pending`：Codex 重置页已知零次数显示半透明卡面和空托盘标志，停止扫光/倾斜；最后一张粒子消散后显示空卡，不递补。保留提前衔接与 Demo 隔离，重启补满 5 张。16 项相关检查与增量构建通过，Build 11 / 内部 168 已启动；证据见 [Handoff](../../HANDOFF.md)，实际外观由用户验收。

## 前序开发：0.9.2 Build 10 / 粒子尾段提前递补

[衔接规格](codex-quota-reset.md#build-10-粒子尾段提前递补) · `Implemented / User Acceptance Pending`：粒子实际渲染约 1.15 秒时新卡开始淡入，粒子持续至 1.7 秒；保持快速回弹、文字避让与独立完成交接。16 项定向检查及增量构建通过，Build 10 / 内部 167 已启动，Demo 开启并补满 5 张。运行证据见 [Handoff](../../HANDOFF.md)，实际衔接由用户验收。

## 前序开发：0.9.2 Build 9 / 递补避让文字与回弹

[递补修订](codex-quota-reset.md#build-9-避让文字与快速回弹) · `Implemented / User Acceptance Pending`：缩短入场位移并在递补层下缘渐隐，避让标题；0.48 秒快速入场，强化过冲与回弹，保持无旋转和消耗粒子。Demo 重启补满 5 张；10 项检查与增量构建通过，Build 9 / 内部 166 已启动。运行证据见 [Handoff](../../HANDOFF.md)，实际视觉由用户验收。

## 前序开发：0.9.2 Build 8 / 新卡正下方递补

[递补修订](codex-quota-reset.md#build-8-正下方直线递补) · `Implemented / User Acceptance Pending`：新卡从正下方垂直上移并渐显，无旋转、横移与缩放，保留缓入缓出、轻微过冲与收稳。消耗保持粒子消散，Demo 每次重启补满 5 张。10 项定向检查与增量构建通过，Build 8 / 内部 165 已替换启动；证据见 [Handoff](../../HANDOFF.md)，实际视觉待用户验收。

## 前序开发：0.9.2 Build 7 / 新卡逆时针滑入

[递补修订](codex-quota-reset.md#build-7-逆时针滑入递补) · `Implemented / User Acceptance Pending`：消耗保持粒子消散，只有下一张沿弧线逆时针滑入并淡入，采用缓入缓出、轻微过冲与错开收稳。Demo 保持隔离，重启补满 5 张。14 项定向冒烟和增量构建通过，Build 7 / 内部 164 已替换启动，运行证据见 [Handoff](../../HANDOFF.md)。实际视觉由用户验收。

## 前序开发：0.9.2 Build 6 / Demo 启动补卡

[启动补卡规则](codex-quota-reset.md#build-6-启动时补满-5-张) · `Implemented / User Acceptance Pending`：每次启动/重启开发版将 Demo 补满 5 张，当前运行仍支持编辑和模拟扣减；保留粒子消散、3D 递补与红色确认光晕，不触达真实消费。8 项状态冒烟通过，Build 6 / 内部 163 已启动并读回 5 张，运行证据见 [Handoff](../../HANDOFF.md)，视觉由用户验收。

## 前序开发：0.9.2 Build 5 / Demo 卡片递补

[递补规格](codex-quota-reset.md#build-5-下一张卡片-3d-递补) · `Implemented / User Acceptance Pending`：消散后复用原 3D 飞行动画递补下一张，独立阶段保持静态卡隐藏和重复重置保护；不额外扣次数，红色确认光晕与 Demo 隔离保持。12 项定向冒烟与 1 项共享飞行动画生命周期检查通过，Build 5 / 内部 162 已替换启动，实际节奏待用户验收，证据见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 4 / Demo 重置特效

[重置特效规格](codex-quota-reset.md#demo-卡片消散与红色确认光晕2026-11-07092-build-3) · `Implemented / User Acceptance Pending`：确认 Demo 重置时显示原色粒子消散，二次确认复用审批呼吸光晕并改为红色。Build 3 用户反馈无粒子，Build 4 修复真实卡面 16 位图片无法加载 Metal 纹理的问题，改为 RGBA8；11 项针对性检查及真实资源纹理加载通过，Build 4 / 内部 161 已启动。保持 Demo/真实消费隔离，实际显示待用户复测，运行证据见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.9.2 Build 2 / 重置页 Demo

[重置 Demo 规格](codex-quota-reset.md#开发版重置页-demo2026-11-07092-build-2) · `Implemented / User Acceptance Pending`：直接复用当前灵动岛前端，开发身份和显式偏好门禁下，Codex 重置页使用独立模拟数据；顶部 `demo`，点击次数编辑，确认仅扣模拟次数，页内刷新不连接 Codex。21 项隔离冒烟、本地化与 Debug arm64 编译通过，0.9.2 Build 2 / 内部 159 已替换启动；运行证据见 [Handoff](../../HANDOFF.md)。仅本地未发布，生产模拟注入须在提交/推送/发布前清理，其他页面保持。

## 0.9.2 正式发布

[发布规格](release-0.9.2.md) · `Released / User Acceptance Pending`：Build 1 / 内部 158 已经 PR #137 合入 main，PR/main CI、签名公证和公开 ZIP 回下载验签通过；Release 为 Stable / Latest，签名 appcast 已推送。用户要求“无需核对”后停止剩余线上检查。两组增量为鼠标跟随、DSH 审批与信息/最终回答；完整事实见[版本历史](../../VERSION_HISTORY.md#当前最新版本)。

## 公告增量范围：0.9.1 Build 24

[更新与公告](brand-announcement.md#仅展示公开版后的增量2026-11-05build-24) · `Implemented / User Acceptance Pending`：按最新公开版 Build 16 到开发版的差异，仅展示鼠标跨屏跟随、DSH 审批与结果两条，移除已公开的六条。多语言与内容检查通过，开发运行核验见 [Handoff](../../HANDOFF.md)；仅本地，实际排版由用户验收。

## 鼠标跟随屏幕：0.9.1 Build 22

[屏幕跟随规格](island-screen-follow.md) · `Accepted / Complete / User Acceptance Confirmed`：增加互斥的鼠标所在屏幕跟随，150 ms 停留、交互暂缓和按需轻量采样；6 项定向冒烟及本地化检查通过。开发运行核验见 [Handoff](../../HANDOFF.md)，用户已反馈试用无问题，源码经 [PR #136](https://github.com/Duoasa/QuotaView/pull/136) 合入 main `070333b`；PR/main CI 各 791 项测试（7 跳过、0 失败）及 44 项契约检查通过。258 生产输入与已验收 Build 22 一致；仅源码交付，不发布。

Windows 当前发布：**0.8.3-win.13** · Released / User Acceptance Pending。包括终态通知修复、设置精简和默认开启自动检查更新；已接入独立签名 appcast，现有关闭偏好保留。完整证据见[版本历史](../../VERSION_HISTORY.md#当前最新版本)。下方 win.11/12 为开发阶段记录。

Windows 设置精简后续：本地开发版 `0.8.3-win.12` 已改为以标题、控件和状态表达用途，详情折叠、说明按需出现。构建通过，视觉待用户验收；见 [Windows Handoff](../../Windows/HANDOFF.md)，未推送或发布。

## Windows 本地修复：0.8.3-win.11

[终态与通知修复](windows-channel.md#windows-终态与通知修复2026-10-31) · `Accepted / Verifying`：Issue #114 的轮次去重、重复日志合并和断线终态稳定，以及设置页说明精简。定向检查与原生适配通过，本地开发包已启动；反馈者现场和视觉待验收。未推送或发布，运行定位见 [Windows Handoff](../../Windows/HANDOFF.md)。

## 0.9.1 正式发布

[发布规格](release-0.9.1.md) · `Released / User Acceptance Pending`：0.9.1 Build 16 / 内部 149 已合入 main，PR/main CI、签名公证、公开 ZIP 回下载与在线签名 appcast 核验通过，GitHub Stable / Latest。双语 README 全部采用新产品图、CN/EN 封面和新图标；默认检查更新开启，既有偏好保留，正式公告名单为 102 / 149。开发包同步更新；不可变发布事实见[版本历史](../../VERSION_HISTORY.md#当前最新版本)，真实环境与视觉待用户验收。下方各批未发布描述保留为历史阶段。

2026-11-03 README 完善：用户确认双语预览，六组 Highlights、10 个 Agent 官方图标及能力表、独立 Windows 备注已落地；全套新产品图保留，链接与资源检查通过。文档及一处既有测试夹具修正，同组 11 项冒烟通过；用户已授权提交、推送并以 PR 合入 main，应用发布保持，见[后续完善记录](release-0.9.1.md#readme-后续完善2026-11-03)。

## 前序开发：0.9.1 Build 15

[公告内容更新](brand-announcement.md#091-公告更新2026-11-02build-15) · `Implemented / User Acceptance Pending`：六条精简内容同步 Devin Desktop/CLI、重置卡到期列表、中性完成底色与性能优化；六语言覆盖，3 项公告策略冒烟通过。Build 15 / 内部 148 已重启，257 输入/19 资源一致。保留三组布局与正式自动展示名单内部 102，仅本地修改，实际视觉待验收。

## 前序开发：0.9.1 Build 14

[首批性能优化](../design/quotaview-performance-review-2026-11-02.md#首批性能优化2026-11-02091-build-14) · `Implemented / User Acceptance Pending`：Codex 首行有界缓存、Claude 转录/标题后台读取及有序提交、圆球按需创建；31 项定向冒烟通过。24 文件 × 40 轮询的首行微基准读取 960 → 24 次，未量化整机收益。Build 14 / 内部 147 已重启，257 输入/19 资源与运行包核对一致；仅本地，保留 Build 13 完成卡片中性背景，实际体验待验收。所属契约：[Codex 信息](codex-island-information-contract.md#长会话恢复与显示元数据)、[Claude 后台读取](claude-code-support.md#后台转录读取2026-11-02091-build-14)、[渲染器](PROGRESS_EFFECT_ADAPTATION.md#1-修改边界)。

## 前序开发：0.9.1 Build 13

[完成卡片中性底色](../design/QUOTAVIEW_UI_RULES.md#完成卡片取消背景染色2026-11-02091-build-13) · `Implemented / User Acceptance Pending`：完成态普通/hover、选中/未选中与实体回退取消状态染色，3 项冒烟通过；Build 13 / 内部 146 开发包已重启，257 输入/19 资源核对一致。另完成[性能报告复核](../design/quotaview-performance-review-2026-11-02.md)，静态风险与实测边界分开记录，未实施整批性能建议。本批仅本地，视觉待验收。

## 前序开发：0.9.1 Build 12

[Devin 模型与用量](agent-integrations.md#devin-当前任务模型与用量2026-11-02091-build-12) · `Implemented / User Acceptance Pending`：根据最新版 Desktop / `swe-2-max` 实测反馈补读本机会话模型、本轮输入输出 Token，兼容 SQLite/文件存储、请求去重、末次延迟写入与轮次重置。14 项定向冒烟、运行包辅助程序 1 项复验及官方 CLI 建库/迁移夹具解码通过；Build 12 / 内部 145 已重启，257 输入/19 资源与加载核对通过。源码经 [PR #130](https://github.com/Duoasa/QuotaView/pull/130) 合入 main `0a20049`，PR/main CI 均通过（各 781 测试、7 跳过、0 失败、44 契约）。朋友真实环境仍待复测；原 Build 11 DMG 不含此修复。

## 前序开发：0.9.1 Build 11

[Devin 双入口](agent-integrations.md#devin-双入口2026-11-01091-build-10) / [Grok 修复](../design/quotaview-bug-fixes-2026-11-01.md)：修复 PR CI 旧 Swift 对 `strdup` 输入数组的类型推断不兼容，8 项针对性冒烟通过。用户授权立即制作签名好友测试 DMG，与 CI/合并并行；Build 11 / 内部 144 已重启运行，Universal DMG 已 Developer ID 签名、Apple 公证/Staple 并交付。11 项 ingress 检查通过，修正旧公共目录夹具；源码经 [PR #129](https://github.com/Duoasa/QuotaView/pull/129) 合入 main `f8d82c3`，PR/main CI 均通过（各 774 测试、7 跳过、0 失败、44 契约）。用户要求朋友实测，未进行包内 UI/启动验收。产物完整身份与证据见 Handoff，未公开发布或加入自动更新。

## 前序开发：0.9.1 Build 10

[Devin 双入口](agent-integrations.md#devin-双入口2026-11-01091-build-10) · `Implemented / User Acceptance Pending`：Devin Desktop / Devin CLI 独立开关、状态和任务身份，共用 JSONC 配置安全编辑及来源分流。7 项 Devin 专项和 6 项既有 NativeAgent 检查通过，1 项 OpenCode opt-in 跳过；本地化通过。Build 10 / 内部 143 已更新重启，256 输入/19 资源与实际加载核对通过。临时应用夹具曾触发系统弹窗，已移除并更换验证方式；真实客户端与视觉待验收，仅本地。

## 前序开发：0.9.1 Build 9

[Grok 报告复核与修复](../design/quotaview-bug-fixes-2026-11-01.md) · `Implemented / User Acceptance Pending`：20 项确认问题修复及 L26 部分清理，107 项隔离测试、TOML 往返与本地化检查通过；Build 9 / 内部 142 开发包已更新重启，254 输入/18 资源与加载路径核对通过。本批仅本地，未推送或发布；剩余条目及边界逐项记录，实际效果由用户验收。

## 前序开发：0.9.1 Build 8

源码已通过 [PR #128](https://github.com/Duoasa/QuotaView/pull/128) 合入 main `1d10b40`；PR/main CI 均通过（各 753 项测试、7 跳过、0 失败及 44 项契约检查）。254 个生产输入与当前 Build 8 运行包一致，未发布 Release/tag/appcast；完整证据见 [Handoff](../../HANDOFF.md)。

[清除模拟与真实列表](codex-quota-reset.md#清除模拟与源码集成准备2026-11-01091-build-8) · `Implemented / User Acceptance Pending`：六卡模拟、演示 UI 和对应偏好已清除，仅使用真实一周内到期卡片；左右排版、精简时间和「即将到期」保持。17 项隔离重置冒烟及本地化检查通过，Build 8 / 内部 141 开发包已运行，254 输入/18 资源、完整包与加载路径一致。本批获准推送合并，结果见 Handoff；未消耗真实卡，视觉由用户验收。下方演示描述为历史。

## 前序开发：0.9.1 Build 7

[重置卡文案](codex-quota-reset.md#左右排版与精简时间2026-11-01091-build-6) · `Implemented / User Acceptance Pending`：列表左侧改为「即将到期 / Expiring soon」，六语言同步。Build 7 / 内部 140 已更新运行，254 输入/18 资源及包/加载路径一致，本地化检查通过。保留六卡 DEBUG 演示供用户查看，仅本地，模拟注入提交前移除。

## 前序开发：0.9.1 Build 6

[到期列表左右排版](codex-quota-reset.md#左右排版与精简时间2026-11-01091-build-6) · `Implemented / User Acceptance Pending`：卡名左侧、精简日期时间右侧，完整日期/时区保留悬停及辅助功能，继续六卡 DEBUG 演示。Build 6 / 内部 139 已更新运行，254 输入/18 资源及包/加载路径一致；本地化、六语言日期格式冒烟通过。仅本地，视觉待用户检查，模拟注入提交前移除。

## 前序开发：0.9.1 Build 5

[六卡演示](codex-quota-reset.md#六张卡片开发演示2026-11-01091-build-5) · `User Preview`：用户要求在重置页模拟 6 张卡；限定 Debug/开发身份/显式偏好，标注 DEBUG、真实重置控件隔离，可点击「结束演示」关闭。Build 5 / 内部 138 已编译更新运行，254 输入/18 资源、完整包/加载路径及演示开关核对通过，本地化检查通过。仅本地保留供用户查看；提交/推送/发布前清除模拟注入。

## 前序开发：0.9.1 Build 4

[一周内到期卡片列表](codex-quota-reset.md#一周内到期卡片列表2026-11-01091-build-4) · `Implemented / User Acceptance Pending`：仅列出未来 7 天内到期的有效卡，每卡独立一行、时间升序，无符合条件的卡隐藏列表。17 项隔离重置冒烟及六语言文案检查通过；Build 4 / 内部 137 已编译并更新运行，254 输入/18 资源、完整包及实际加载路径核对通过。仅本地，未消耗真实重置卡，视觉由用户验收。

## 前序开发：0.9.1 Build 3

源码已通过 [PR #127](https://github.com/Duoasa/QuotaView/pull/127) 合入 main `37a10e9`；PR/main CI 均通过（各 752 测试、7 跳过、0 失败及 44 契约检查）。254 个生产输入与当前 Build 3 运行包一致，未发布 Release/tag/appcast。完整证据见 [Handoff](../../HANDOFF.md)；下方「仅本地」为历史阶段事实。

[重置卡到期日期](codex-quota-reset.md#重置卡到期日期2026-11-01091-build-3) · `Implemented / User Acceptance Pending`：次数下方显示最近到期日期与时分，缺失日期保留未知语义，与消费选择共用有效卡片筛选，覆盖六语言。16 项隔离重置冒烟及本地化检查通过；Build 3 / 内部 136 已编译并更新运行，254 输入/18 资源、完整包与加载路径核对通过。仅本地，未消耗真实重置卡，视觉由用户验收；完整证据见 Handoff。

## 前序开发：0.9.1 Build 2

源码已通过 [PR #126](https://github.com/Duoasa/QuotaView/pull/126) 合入 main `d4b5557`；PR/main CI 均通过（750 测试、7 跳过、0 失败及 44 契约检查）。254 个生产输入与当前开发运行包一致，未发布 Release/tag/appcast。证据及完整提交见 [Handoff](../../HANDOFF.md)。

[公告 PNG 图标](../design/quotaview-app-icon.md#公告直接读取-png091-build-22026-11-01) · `Implemented / User Acceptance Pending`：公告直接读取独立原始 PNG，保留 64 pt 尺寸、原色及高光，采用高质量插值并移除额外阴影。Build 2 / 内部 135 开发包已更新运行，254 输入与实际加载路径核对、3 项公告策略及 PNG 解码/一致性冒烟通过；视觉由用户检查。

## 前序开发：0.9.1 Build 1

[精简更新公告](brand-announcement.md#091-精简更新内容2026-11-01) · `Implemented / User Acceptance Pending`：用户批准五项精简文案并要求开发版升至 0.9.1；公告含外观、设置、Agent 预览接入、语言与重置保护，六语言覆盖，保留现有提醒策略。App/Widget 为 0.9.1 Build 1 / 内部 134，Debug arm64 增量构建并更新运行通过，253 输入/18 资源与实际加载路径一致；仅本地开发，未发布或加入自动更新序列。完整验证记录见 Handoff。

## 前序开发：0.8.7 Build 31

[真实接入链路与终态修复](agent-integrations.md#可用链路验证与结束事件2026-11-01087-build-31) · `Implemented / User Acceptance Pending`：修复 OpenCode 客户端退出截断完成事件。官方 OpenCode 1.19.5 + 本地模型已贯通任务卡 thinking → completed；三个命令 Hook 贯通实际辅助程序/listener/任务模型，尚无这三家真实客户端结论。7 个相关用例最终通过；Build 31 / 内部 133 开发包已运行，253 输入/18 资源与运行核验通过。仅本地。

## 前序开发：0.8.7 Build 30

[四来源接入](agent-integrations.md#四来源扩展2026-11-01087-build-30) · `Implemented / User Acceptance Pending`：新增 Cursor、Gemini CLI、OpenCode 1.x、GitHub Copilot CLI，默认独立关闭，使用官方图标。4 项新接入隔离冒烟、既有 DSH 冒烟及运行包辅助程序 4 路 IPC 通过。Debug arm64 构建、253 输入/18 资源与实际运行核验通过，当前已运行 Build 30 / 内部 132。仅本地修改，真实客户端与视觉由用户验收。

## 前序开发：0.8.7 Build 29

[退出行右侧图标](../design/QUOTAVIEW_UI_RULES.md#退出入口右侧图标2026-11-01087-build-29) · `Implemented / User Acceptance Pending`：退出行右侧添加同色电源图标，保留整行点击与确认。Debug arm64 增量构建、启动冒烟和 241 输入/运行核验通过，已运行 Build 29 / 内部 131。已通过 [PR #125](https://github.com/Duoasa/QuotaView/pull/125) 合入 main `267aff0`，PR/main CI 均通过（各 743 测试、6 跳过、0 失败，44 契约检查）；实际视觉由用户检查。

[重置卡到期优先](codex-quota-reset.md) · 现有实现已按到期时间优先使用可用卡，缺少到期时间的排后；本轮补充 3 项隔离冒烟并通过，覆盖多卡乱序、无效卡过滤和重试固定原卡。未消费真实重置卡，生产逻辑与运行版本保持。

## 前序开发：0.8.7 Build 28

[设置固定宽度](../design/QUOTAVIEW_UI_RULES.md#设置固定宽度与完成配色回调2026-11-01087-build-28)与[恢复原完成配色](PROGRESS_EFFECT_ADAPTATION.md#087-build-28恢复原完成配色2026-11-01) · `Implemented / User Acceptance Pending`：设置窗口固定 820 pt、最大化置灰，完成态恢复紫—蓝—青 6 秒循环；继承多语言、32 pt 代理输入、非聚焦淡色与深黑侧栏。5 项相关冒烟、原生增量构建及 241 输入/运行核验通过，已运行 Build 28 / 内部 130。已由 [PR #124](https://github.com/Duoasa/QuotaView/pull/124) 合入 main `14f5193`，PR/main CI 均通过（各 741 测试、6 跳过、0 失败，44 契约检查），241 运行输入与合并提交一致；实际效果由用户检查，未发布。

## 前序开发：0.8.7 Build 27

[完成态蓝青绿流动描边](PROGRESS_EFFECT_ADAPTATION.md#087-build-27完成态蓝青绿流动描边2026-11-01)与[卡片/侧栏样式](../design/QUOTAVIEW_UI_RULES.md#完成描边非聚焦着色与深色侧栏2026-11-01087-build-27) · `Implemented / User Acceptance Pending`：完成描边蓝—青—绿 6 秒循环，非聚焦卡片复用 AI 球状态色并淡化，侧栏进一步压黑。7 项冒烟、原生增量构建及 241 输入/运行核验通过，已运行 Build 27 / 内部 129。本批仅本地，用户明确实际效果由其检查。

## 前序开发：0.8.7 Build 26

[代理输入框高度](../design/QUOTAVIEW_UI_RULES.md#代理输入框高度2026-11-01087-build-26) · `Implemented / User Acceptance Pending`：地址与端口输入框统一为 32 pt 高，完整背景/焦点框与 10 pt 水平内边距。原生增量构建和 241 输入/运行核验通过，已运行 Build 26 / 内部 128。仅本地修改，实际效果由用户检查。

## 前序开发：0.8.7 Build 25

[应用多语言](app-localization.md) · `Implemented / User Acceptance Pending`：新增日语、韩语、繁体中文与西班牙语，保留简体中文/English与系统跟随；设置、灵动岛、菜单、重置与小组件共用翻译，用户数据原样保留。14 项定向冒烟、708 个源码模板覆盖及 715 条目录文案检查通过。原生增量构建与 241 输入/运行核验通过，已运行 Build 25 / 内部 127。本批仅本地，视觉和交互待用户检查。

## 前序开发：0.8.7 Build 24

[预览背景明暗联动](../design/QUOTAVIEW_UI_RULES.md#预览背景明暗联动2026-11-01087-build-24) · `Implemented / User Acceptance Pending`：预览壁纸深色压暗、浅色提亮，自动跟随实际系统外观；前景和真实岛体保持。增量构建与运行包核验通过，已运行 Build 24 / 内部 126。本批已由 [PR #123](https://github.com/Duoasa/QuotaView/pull/123) 合入 main `93888fd`，PR/main CI 均通过（各 731 测试、6 跳过、0 失败，44 契约检查）。视觉由用户检查；未发布。

## 前序开发：0.8.7 Build 23

[系统滚动边缘分层](../design/QUOTAVIEW_UI_RULES.md#系统滚动边缘分层2026-11-01087-build-23) · `Implemented / User Acceptance Pending`：macOS 26+ 改用系统 safeAreaBar 和 soft scroll edge effect，移除当前系统路径的自绘面板。保留设置归类、四色侧栏、原始图标加载、GitHub 入口和重置禁用保护。增量构建及运行核验通过；当前运行 Build 23 / 内部 125。用户已授权本批源码推送/合并，集成状态见 Handoff，视觉继续由用户检查。

## 前序开发：0.8.7 Build 22

[窗口内原生磨砂与留白](../design/QUOTAVIEW_UI_RULES.md#窗口内原生磨砂与留白2026-11-01087-build-22) · `Implemented / User Acceptance Pending`：明确 withinWindow 原生磨砂，预览下方 28 pt、左栏顶部新增 12 pt 留白；关于页改为优先原始 PNG，图标文件未修改。增量编译及运行包核验通过，当前运行 0.8.7 Build 22 / 内部 124，仅本地；实际效果由用户验收。

## 前序开发：0.8.7 Build 21

[重置卡禁用保护](codex-quota-reset.md#禁用重置卡使用2026-11-01087-build-21) · `Implemented / User Acceptance Pending`：用量显示新增保护开关，禁用按钮并撤销旧确认，发送前再次拦截；偏好持久化，验证未使用真实重置卡。

[固定预览与原生滚动分层](../design/QUOTAVIEW_UI_RULES.md#原生滚动位置与宽度对齐修正2026-11-01087-build-21) · `Implemented / User Acceptance Pending`：原生滚动量控制渐显磨砂，同一可用宽度对齐预览与设置；恢复双材质独立选项，通用页接回交互/隐私和屏幕设置，侧栏四色，Agent 接入与关于 GitHub 入口已更新。增量构建、15 项定向检查和 239 输入/运行包核验通过，当前已运行 Build 21 / 内部 123；仅本地，视觉由用户继续检查。

## 前序开发：0.8.7 Build 17

[紧凑选择与底色分组](../design/QUOTAVIEW_UI_RULES.md#紧凑选择与底色分组2026-10-31087-build-17) · `Implemented / User Acceptance Pending`：任务特效/玻璃外观改为同行紧凑选择，灵动岛重组为外观、布局与显示、交互与隐私；设置框使用底色，左栏仅用间距分组。增量编译、3 项定向冒烟及运行包核验通过，开发包已更新；本批仅本地，视觉待用户检查。

## 前序开发：0.8.7 Build 16

[最新 App 图标与 Dock 预览](../design/quotaview-app-icon.md) · `Implemented / User Acceptance Pending`：Build 16 已按用户要求替换最新 `QV-icon-iOS-Solid@1x.png`，源码已由 [PR #122](https://github.com/Duoasa/QuotaView/pull/122) 合入 main `57864ea`，PR/main CI 均通过（各 727 测试、6 跳过、0 失败及 44 契约检查），239 项输入与当时运行的 Build 16 一致。独立 Dock 预览后续已清理；未发布。

[关于页信息补全](../design/QUOTAVIEW_UI_RULES.md#关于页信息补全2026-10-31087-build-12) · `Implemented / User Acceptance Pending`：图标放大 50% 至 96 pt，增加实际包构建日期与版权；0.8.7 Build 12 开发运行包已更新，视觉由用户验收。

[最新 App 图标](../design/quotaview-app-icon.md) · `Implemented / User Acceptance Pending`：用户新 PNG 已装入 0.8.7 Build 11，完整图标尺寸及运行包核对通过，保留纯色关于页；仅本地试装。

[关于页纯色居中布局](../design/QUOTAVIEW_UI_RULES.md#关于页纯色与居中布局2026-10-31087-build-10) · `Implemented / User Acceptance Pending`：移除壁纸横幅，图标与真实产品信息纵向居中；Build 10 开发包已更新，保留更新操作，视觉由用户查看。

[App 图标试装](../design/quotaview-app-icon.md) · `Implemented / User Acceptance Pending`：用户 PNG 已装入 0.8.7 Build 9 开发版，图标资源、构建和运行包核对通过；仅本地，视觉由用户查看。

## 前序开发：0.8.7 Build 8

[标签图标尺寸与原色](../design/quotaview-provider-icons.md) · `Accepted / Verifying`：圆底/标志缩至 16/11 pt，左内距 4 pt 保持同心；图标完整不透明度绘于独立玻璃背景上方。重置卡保持发行版灰色渐变。本轮已通过 [PR #117](https://github.com/Duoasa/QuotaView/pull/117) 合入 main `6c3f55f`，PR/main CI 均成功（各 727 测试、6 跳过、0 失败，44 契约检查）；239 项运行输入与源码/合并提交一致。完整证据见 Handoff，视觉由用户检查；未发布。

## 前序开发：0.8.7 Build 7

[标签圆底与重置卡恢复](../design/quotaview-provider-icons.md) · `Accepted / Verifying`：用量标签圆形图标与胶囊左端同心，重置卡恢复 0.8.6 Build 21 原始灰色渐变素材。运行核验及用户已授权的本轮源码推送/main 合并结果见 Handoff；视觉待用户检查，未授权发布或 appcast。

## 前序开发：0.8.7 Build 5

[退出入口仅文字](../design/QUOTAVIEW_UI_RULES.md#退出入口仅保留文字2026-10-30087-build-5) · `Accepted / Verifying`：移除退出行图标及占位，保留危险动作样式和确认流程。开发包更新与核验见 Handoff，视觉由用户检查，仅本地修改。

## 前序开发：0.8.7 Build 4

[设置图标圆角底托](../design/QUOTAVIEW_UI_RULES.md#单色图标保留圆角底托2026-10-30087-build-4) · `Accepted / Verifying`：按 macOS 设置参考，将子页面功能图标统一为灰色圆角底与白色符号，覆盖页标题、设置行、反馈及退出入口；Build 3 排版保持。构建与开发包状态见 Handoff，视觉由用户验收，仅本地修改。

## 前序开发：0.8.7 Build 3

[设置排版与单色图标](../design/QUOTAVIEW_UI_RULES.md#子页面单色图标与统一间距2026-10-30087-build-3) · `Accepted / Verifying`：子页面功能图标改为单色，统一设置框尺寸规则、页顶留白及分组/组内间距；品牌图标保留官方素材。增量编译、开发包更新与加载路径核验通过（239 输入、14 资源），既有控件对齐冒烟结果见 Handoff；视觉由用户验收。本批仅本地修改。

## 前序开发：0.8.7 Build 2

[官方来源图标](../design/quotaview-provider-icons.md) · `Accepted / Verifying`：Claude 使用官方应用包内橙底白标，ChatGPT/Codex 用量与重置卡使用官方 Blossom 路径；截图仅作参考。增量构建、开发运行包核验、四项资源解码及官方素材一致性检查通过；239 输入、14 资源，视觉与小尺寸效果由用户验收。仅本地开发，运行证据见 [Handoff](../../HANDOFF.md#工作区与版本定位)。

## 前序开发：0.8.7 Build 1

2026-10-30 按用户要求初始化 0.8.7 / Build 1 / 内部 103。App、Widget 与兼容 Info.plist 同步，保留开发身份；功能沿用 0.8.6 Build 21，具体功能范围尚未指定，暂无新增功能规格。Debug arm64 增量构建及开发包更新启动完成，237 输入、完整包与实际加载路径核对通过；本次初始化 `Complete`，具体功能待定。证据见 [Handoff](../../HANDOFF.md#工作区与版本定位)。仅本地开发，未授权发布或 appcast 准入。

## 最近公开发布：0.8.6 Build 21

[0.8.6 发布](release-0.8.6.md) · `Released / User Acceptance Pending`：Build 21 / 内部 102，PR/main CI、签名公证、公开 ZIP 与签名 appcast 已验证；公告已启用，Codex 缓存误报已修复，默认检查更新开启。公开 README 未改，视觉及真实升级体验由用户验收。


2026-10-29：用户接受 Build 19 的公告与设置修改后，本轮已由 [PR #113](https://github.com/Duoasa/QuotaView/pull/113) 合入 main `691eed6`；PR 与 main CI 均通过（726 测试、6 跳过、0 失败，44 契约检查），运行包 237 输入与合并源码一致。未发布；完整事实见 Handoff。下方各批「本地修改」保留为阶段记录。


[设置恢复原宽度](../design/QUOTAVIEW_UI_RULES.md#恢复原默认宽度2026-10-29086-build-19) · `Accepted / Verifying`：按用户要求恢复默认 780 × 680、最小 740 × 560、内容最大宽 560；保留紧凑元素与上下材质选项。Build 19 已增量构建并更新开发运行包，输入/产物/加载路径核对通过；证据见 Handoff，视觉由用户验收。


[公告与设置元素尺寸](../design/QUOTAVIEW_UI_RULES.md#公告与设置元素尺寸2026-10-29086-build-18) · `Accepted / Verifying`：收紧图标、标题、行高和控件；设置窗口宽 620，恢复发行版玻璃/纯色上下双选项。公告隐藏系统交通灯，保留底部按钮与键盘关闭。Build 18 已构建并更新开发运行包，既有设置行布局冒烟通过；运行证据见 Handoff，视觉由用户验收。

## 前序开发：0.8.6 Build 15

[网络代理仅保留设置](../design/QUOTAVIEW_UI_RULES.md#网络代理仅保留设置2026-10-29086-build-15) · `Accepted / Verifying`：用户否定当前可视化方案并要求移除，专用视图、绘制与动画已清理，恢复无可视化的代理设置布局。Build 13–14 方案不再作为实施目标；运行核验见 Handoff。本次仅本地开发。

## 前序开发：0.8.6 Build 14

[当前通路蓝色描边](../design/QUOTAVIEW_UI_RULES.md#当前通路蓝色描边2026-10-29086-build-14) · `Accepted / Verifying`：补齐参考中的蓝色路径与节点选中轮廓，保留无额外填充底板和已有动效。运行核验见 Handoff，视觉待用户查看；仅本地开发。

## 前序开发：0.8.6 Build 13

[代理路径动效](../design/QUOTAVIEW_UI_RULES.md#代理路径动效2026-10-29086-build-13) · `Accepted / Verifying`：用户授权在开发版实现参考中的路径层级表达，保留公开版背景、无额外图标底托和说明。两条路线随草稿切换并沿线流动，真实测试状态独立表达；三个隔离冒烟、增量编译及运行包核验通过，实际动效待用户验收。本批仅本地开发。

## 前序开发：0.8.6 Build 12

[网络代理布局](../design/QUOTAVIEW_UI_RULES.md#移除网络代理可视化2026-10-29086-build-12) · `Accepted / Verifying`：移除顶部可视化及专用动画，标题后直接显示真实设置。开发构建与运行状态见 Handoff；Build 10–12 已通过 [PR #112](https://github.com/Duoasa/QuotaView/pull/112) 合入 main，PR 与精确 main CI 均成功。新的可视化仍为独立设计方案，未接入应用；未发布 Release。

## 前序开发：0.8.6 Build 11

[原生设置下拉](../design/QUOTAVIEW_UI_RULES.md#原生下拉选择2026-10-29086-build-11) · `Accepted / Verifying`：按用户系统设置参考，四处下拉共用原生弹出式选择控件，系统管理选中勾选、高亮和定位。增量编译、开发运行包与加载路径核对通过；视觉待用户验收，仅本地修改。

## 前序开发：0.8.6 Build 10

[更新与公告](brand-announcement.md) · `Review / Verifying`：原公告扩展为可滚动、可折叠的通用内容窗口，支持亮点、新功能、改进、公告和提醒；保留指定发布版本各展示一次的规则，正式名单为空。Build 18 进一步调整元素尺寸为 460 × 580 并隐藏交通灯；原提醒策略保持，构建与运行证据见 Handoff，视觉由用户验收。

## 前序开发：0.8.6 Build 9

[设置说明与信息层级](../design/QUOTAVIEW_UI_RULES.md#信息层级与重复说明清理2026-10-29086-build-9) · `Accepted / User Verified`：移除页头/语言/外观等重复解释，用分段选择和 Agent 就近展开表达关系，合并 Claude 重复启用开关与更新按钮标题；保留操作限制、错误及未保存提示，中英文同步。Build 9 / 内部 90 增量编译、运行包加载与既有设置行布局冒烟通过。用户已接受本次调整；[PR #111](https://github.com/Duoasa/QuotaView/pull/111) 已合入 main，PR 与精确 main CI 均通过（723 项测试、6 跳过、0 失败，另 44 项契约检查），运行输入与合并源码一致。证据见 Handoff；未发布 Release 或 appcast。

## 前序开发：0.8.6 Build 8

[聚焦待确认特效](PROGRESS_EFFECT_ADAPTATION.md) · `Accepted / User Verified`：用户确认实际灵动岛临时审批卡效果无问题。Build 8 已清理模拟卡、全部 Debug 注入及临时启动参数，恢复真实任务展示；两个文件恢复预览前生产基线。0.8.6 / Build 8 / 内部 89 增量编译、运行包和加载路径核对通过，生产临时标记扫描零匹配。仅本地修改，未推送或发布；验收范围限本次查看的效果。

## 前序开发：0.8.6 Build 7

用户要求直接在实际灵动岛检查审批卡。临时 `DEBUG` 任务以 65% 待批准状态注入开发会话显示副本，默认聚焦列表，可点击进入审批页；仅模拟交互，不执行真实命令或审批。独立预览已退出并清理；Build 7 / 内部 88 增量编译、运行包更新、参数及加载路径核对通过。临时注入已在用户验收后由上方 Build 8 清理；详见 [Handoff](../../HANDOFF.md)。

## 前序开发：0.8.6 Build 6

[应用更新](../design/quotaview-app-updates-0.3.5.md) · `Accepted / Verifying`：后续 Release 默认开启自动检查更新，正式打包门禁同步校验；保持用户可关闭、24 小时周期和手动下载安装。Build 6 / 内部 87 增量编译与运行包启动、产物更新配置、加载路径和发布脚本语法检查通过。此追加变更仅本地；未发布包或 appcast。

## 前序开发：0.8.6 Build 5

[聚焦待确认特效](PROGRESS_EFFECT_ADAPTATION.md) · `Accepted / Verifying`：移除待确认状态对整个进度特效的隐藏/禁播，列表聚焦卡与审批头卡保留所选特效及原进度，确认边缘光保持。三种特效与首次待确认、状态切换、可见性/离窗、减少动态的宿主级回归通过；相关渲染和审批冒烟共 12 项通过，Debug arm64 增量编译通过。[PR #110](https://github.com/Duoasa/QuotaView/pull/110) 已合入 main，PR 与精确 main CI 均通过（723 项测试、6 跳过、0 失败，另 44 项契约检查）；Build 5 开发运行包已更新启动并核对加载路径。用户已暂缓任务列表/审批页隔离模拟截图，临时预览已清理，后续实际灵动岛效果已获用户验收；源码合并与运行包状态见 [Handoff](../../HANDOFF.md#工作区与版本定位)。本次仅源码集成和本地开发运行包更新，不发布 Release、安装包或 appcast。

## 前序开发：0.8.6 Build 4

[任务来源图标](../design/quotaview-provider-icons.md#task-provider-icons) · `Accepted / User Verified`：Claude、DSH、Kimi 任务卡使用圆角矩形真实 Logo，用户已确认图标无问题；Build 4 清理三张模拟卡及全部临时注入，恢复纯真实任务展示。0.8.6 / Build 4 / 内部 85 增量编译、运行包、无预览参数启动及加载路径核对通过。图标验收不扩展为真实来源协议或其他场景验收。源码已由 [PR #109](https://github.com/Duoasa/QuotaView/pull/109) 合入 main，PR 与精确 main 提交 CI 均通过，证据见 Handoff；未获发布/appcast 准入；当前运行证据见 [Handoff](../../HANDOFF.md#工作区与版本定位)。

## 前序开发：0.8.6 Build 1

2026-10-28 按用户要求更新开发版本为 0.8.6 / Build 1 / 内部 82，App、Widget 与兼容 Info.plist 同步；增量编译及运行包更新、启动和加载路径核对通过。功能沿用 0.8.5，具体改动等待用户指示，暂无新增功能规格。仅本地开发，未授权发布或 appcast 准入；公开稳定版仍为 0.8.5 Build 1，证据与当前运行定位见 [Handoff](../../HANDOFF.md#工作区与版本定位)。

## 前序发布：0.8.5 Build 1

[Codex 手动额度重置](codex-quota-reset.md) · `Released / User Acceptance Pending`：明确确认后调用官方接口，绑定具体卡片、账户和持久化幂等操作；隔离模拟验证，不消费本机真实卡。[0.8.5 发布](release-0.8.5.md)已完成 PR/main CI、签名公证、GitHub Stable/Latest 与 macOS appcast 上线及公开回下载核验。中英文 README 与开发版已更新，回滚基线 0.8.3 Build 1；真实扣卡与视觉待用户验收。完整事实见版本历史，当前运行状态见 Handoff。

## 前序开发：0.8.3 Build 6

[重置操作区深浅适配](island-glass-appearance.md#重置操作区深浅适配2026-10-27) · `Accepted / Verifying`：Claude 复制按钮和两种来源的操作说明接入统一玻璃外观；危险重置保留白字并加强浅色红底。只作用于重置操作区，保留自动与实体回退。增量编译、开发运行包与加载路径核对通过，证据见 Handoff；视觉待用户验收。

## 前序开发：0.8.3 Build 5

[重置页额度左右对齐](island-expanded-glass.md#重置页额度左右对齐2026-10-27) · `Accepted / Verifying`：按用户修订恢复左标签/右百分比，两侧共用须知的 14 pt 内容内距，上下间距各 16 pt；增量编译、开发运行包及加载路径核对通过，证据见 Handoff；视觉待用户验收。

## 前序开发：0.8.3 Build 4

[任务特效前移](island-glass-appearance.md#任务特效前移2026-10-27) · `Accepted / Verifying`：特效三选项移动到顶部预览正下方，后续依次为外观与布局、显示内容、自动展开；绑定、尺寸和保存行为不变。增量编译、开发包及实际加载路径核对通过，证据见 Handoff；视觉待用户验收。

## 前序开发：0.8.3 Build 3

[重置页额度摘要](island-expanded-glass.md#重置页额度摘要排版2026-10-27) · `Superseded by Build 5`：“剩余额度 + 百分比”并入重置次数下方的居中摘要，标签 10.5 pt Regular、数值 12 pt Medium，保留真实/旧数据/未知态。增量编译、开发运行包及加载路径核对通过，证据见 Handoff；视觉待用户验收，仅本地修改。

## 前序开发：0.8.3 Build 2

[重置说明深色玻璃](island-expanded-glass.md#重置说明卡片统一深色玻璃2026-10-27) · `Accepted / Verifying`：须知/空态/Claude 说明容器接入用量卡片相同的深色玻璃与辅助功能回退。增量编译、开发运行包及加载路径核对通过；视觉待用户验收，当前修改仅本地，详见 Handoff。

## Windows 首个正式版：0.8.3-win

[Windows 工程与独立更新通道](windows-channel.md) · `Released / User Acceptance Pending`：公开名称 `0.8.3-win · Windows`，包内和更新版本保留 `0.8.3-win.10`。原始 ZIP 已发布并公开回下载验签，首个条目加入独立 Windows appcast；中英文 README 增加上线与功能降级适配说明。macOS Release 仅补充平台名称，原更新通道不变。完整事实见[版本历史](../../VERSION_HISTORY.md#当前最新版本)，真实升级体验待用户验收。

## 前序发布：0.8.3 Build 1

[0.8.3 发布规格](release-0.8.3.md) · `Released / User Acceptance Pending`：GitHub Stable / Latest 与签名 appcast 已发布，源码 PR/main CI、公开 ZIP 与 Feed 验证通过。中英文 README 已更新，回滚基线 0.8.2 Build 2；完整发布事实见版本历史，开发运行包见 Handoff。

## 前序开发：0.8.2 Build 10

[Widget 字体归档兼容](../design/quotaview-widgetkit-solution.md#macos-27-字体归档兼容2026-10-15) · `Accepted / Verifying`：针对实机 NotificationCenter 的 invalidFont 解码错误，扩展改用保留随包文件 URL 的字体 descriptor，主应用字体不变。开发构建与运行包已更新；用户另授权备份替换本机安装，已签名安装 Build 10，并确认桌面恢复显示。本机当前 Medium 场景已验收，其他设备/尺寸/状态仍待验证。源码经 PR #100 合入 main，CI 与交付见 Handoff。

## 已合入源码：0.8.2 Build 9

[底部玻璃与胶囊统一外观](island-glass-appearance.md) · `Accepted / Verifying`：浅色 / 深色 / 自动三选项只在液态玻璃显示，统一底栏与胶囊；黑色渐变和深色卡片保留，设置按外观与布局、显示内容、任务特效、自动展开分组。Build 6 已修正非激活按钮前景发灰，Build 7 按用户要求统一工具图标为 11 pt Semibold，Build 8 将四处导航文案改为 12 pt Regular 并增加来源标签右内距；Build 9 移除胶囊独立染色，与岛体/预览共用 clear 玻璃；编译与开发包核对通过；前序 3 项定向冒烟通过。用户已授权推送源码并合并 main，GitHub 结果与运行状态见 [Handoff](../../HANDOFF.md)，视觉待用户验收。

## 前序本地适配：macOS 27 深色玻璃

`Accepted / Verifying`：按用户参考图继续调深至 0.8.2 Build 4（内部 68）。macOS 27 近黑表面采用未染色 clear 玻璃与原强度独立底色，修正 Build 3 过亮；共用于任务、用量卡片、深色胶囊及预览。macOS 26 与辅助功能回退保持原样；[调校规格](island-expanded-glass.md#macos-27-炭灰玻璃调校2026-10-15覆盖-build-3)。增量编译与开发运行包核对通过，证据见 [Handoff](../../HANDOFF.md)，视觉待用户验收。此适配已纳入上方 0.8.3 发布。

## 前序发布：0.8.2 Build 2

[0.8.2 发布规格](release-0.8.2.md) · `Released / User Acceptance Pending`。版本 `0.8.2 / 2 / 66` 已发布 GitHub Stable / Latest 并推送签名 appcast。本次为显示位置设置与子 Agent 排版修复的小更新。完整事实见[版本历史](../../VERSION_HISTORY.md#当前最新版本)，运行状态见 [Handoff](../../HANDOFF.md)。前一稳定版 [0.8.1](release-0.8.1.md) 保留为回滚基线；实际多屏与视觉由用户验收。

文档编号：`QV-SDD-INDEX-001` · 状态：`Accepted` · 整理：2026-10-08。

当前源码与运行包只在 [Handoff](../../HANDOFF.md#工作区与版本定位) 维护；公开版本在[版本历史](../../VERSION_HISTORY.md#当前最新版本)维护。本表不复制 PID、构建流水或完整测试计数。

字体容错、用量 hover 与额度窗口横排遵循[界面规范](../design/QUOTAVIEW_UI_RULES.md#用量重置与共用工具区)；本次开发包交付及待验收边界见 [Handoff](../../HANDOFF.md)。
完成后百分比、收起态完成提示 3 秒后跟随运行任务、完成球慢速运动遵循[灵动岛与卡片规则](../design/QUOTAVIEW_UI_RULES.md#灵动岛与卡片)；2026-10-08 已通过定向类型检查，按用户“更新包”授权完成增量构建并进入开发运行包；本轮源码已由 [PR #86](https://github.com/Duoasa/QuotaView/pull/86) 合入 main，交互待用户验收。

灵动岛设置页按 [Figma 165:17](https://www.figma.com/design/hS0Dwc9S9EJGEbkkplxH4v/QuotaView?node-id=165-17) 接入桌面壁纸与紧凑静态预览；按后续用户修订移除晶钻前沿并迁移旧偏好，保留三种效果。最新比例、底部圆角和完整固定示例已进入开发包并随 PR #86 合入 main；尺寸、资源及不运行真实岛的边界见[设置窗口规则](../design/QUOTAVIEW_UI_RULES.md#设置窗口)，本地编译/运行状态见 Handoff，视觉等待用户验收。

2026-10-09 隐私预览修复：恢复设置隐私开关与静态示例的联动；通用任务名和“内容已隐藏”代替任务内容，关闭后恢复完整示例。源码定向类型检查通过，已按用户“启动替换”授权进入开发运行包；尚未推送，详情见 Handoff。

2026-10-09 用量标签与 Claude 图标：来源标签增加对应图标，Claude 系统星号替换为官网原始矢量标志，任务卡、子任务与重置卡同步复用。见[图标记录](../design/quotaview-provider-icons.md)；源码和资源检查通过，已按用户“启动替换”授权进入开发运行包；尚未推送。

2026-10-09 用量来源标签后续修订：两个标志统一无底框，选中态改为与用量按钮同高的 28 pt 胶囊；图文内距和字号共用工具栏参数。类型与资源检查通过，已按用户“运行”授权于 09:03 进入开发运行包；视觉待用户验收。

<a id="当前规格"></a>

2026-10-09 连接页整理：Codex 采用 Claude 的简洁设置行，连接详情统一折叠，错误与授权入口保持可见；移除套餐、额度、Tokens 和成本统计，保留实际连接控制。见[Claude 规格](claude-code-support.md#连接设置布局2026-10-09)与[界面规范](../design/QUOTAVIEW_UI_RULES.md#设置窗口)，本地构建/运行状态见 Handoff。

2026-10-09 设置微调：三种任务特效图片视口加高至 56 pt，连接页分组标题增加 22 pt 圆角图标。首个加高包经用户截图发现横向溢出，已补充独立列宽约束与裁切，重新编译并进入开发包，视觉待复验。规则见[设置窗口](../design/QUOTAVIEW_UI_RULES.md#设置窗口)；本地源码与运行包状态见 Handoff。

2026-10-09 其他设置页新样式：按 UI2 的通用、用量和连接画板调整窗口、导航与静态壁纸预览；保留当前实际菜单内容，沿用三项效果与连接控制。资源及尺寸见[接入记录](../design/quotaview-settings-style-20261009.md)，构建与运行状态见 Handoff，视觉待用户验收。

同日用户后续修订：用量显示与 Bug 反馈移除顶部可视化；代理与关于保留壁纸视口，去掉摘要外层黑色面板；导航选中图标和文字统一白色。已完成增量编译并进入当前开发运行包，视觉待验收；当前规则见[设置窗口](../design/QUOTAVIEW_UI_RULES.md#设置窗口)。用户已持续授权每次应用改动后更新运行开发版，见 [AGENTS.md](../../AGENTS.md#验收与开发工具) 和[验证规则](../workflow/VALIDATION.md)。

同日代理与关于可视化优化：用户否定首轮大色块与偏左布局后，代理改为等宽节点、小面积玻璃底托与顺序流光；关于移除版本色块，按图文固有宽度居中。尺寸和动画/性能边界见[设置窗口](../design/QUOTAVIEW_UI_RULES.md#设置窗口)，当前源码及运行状态见 [Handoff](../../HANDOFF.md)。实际观感待用户验收。

2026-10-09 源码合入：[PR #87](https://github.com/Duoasa/QuotaView/pull/87) 已将当前设置、品牌图标及 DSH / Kimi 接入合并至 main `4dd1e50`；PR 提交 `736d397` 与合并提交的 CI 均通过。首轮 CI 中过时的 32 pt 高度断言已同步为用户要求的 56 pt，保留圆角和裁切检查。该次合并时的开发运行包输入与 main 匹配；后续本地功能与当前包以 Handoff 为准，独立历史文档整理和原型保留本地，未发布正式包。

## 当前跨版本规格

2026-11-04：[DSH 岛内审批](dsh-interactive-approvals.md)（`QV-DSH-APPROVAL-001`，`Accepted / Complete`）已进入本地开发。本次允许、拒绝及原客户端交接；Build 17 的 33 项定向冒烟遗漏最终展示权限，实测发现完整参数到达后仍被降为只读。Build 18 修复此问题，7 项包含最终展示数据的冒烟通过；Build 19 补读恢复会话的公开标题/模型，3 项相关复验通过；当前 Build 20 / 内部 153 新增 Runtime 精确会话标题补读，2 项联动冒烟通过并重启开发包。真实客户端与视觉由用户验收，未推送或发布。

| Spec ID | 文档 | 状态 | 范围 |
|---|---|---|---|
| `QV-BRAND-ANNOUNCEMENT-001` | [更新与公告](brand-announcement.md) | Implemented / User Acceptance Pending | 0.9.1 六项精简内容，含 Devin、重置卡到期与性能优化；六语言；正式自动展示名单为内部 102 / 149 |
| `QV-WINDOWS-CHANNEL-001` | [Windows 工程与独立更新通道](windows-channel.md) | `Released / User Acceptance Pending` | 完整 Windows 源码统一维护，首个正式版发布并加入独立签名 appcast；支持用户触发下载安装，真实升级体验待验收。 |
| `QV-SETTINGS-LIVE-PREVIEW-001` | [设置实时特效预览](settings-live-effect-preview.md) | `Accepted / Verifying` | 三个效果选项与上方卡片实时播放；24 fps / 1 像素每 pt，不可见停播；已编译运行，实机性能待验收。 |
| `QV-ISLAND-EXPANDED-WIDTH-001` | [展开宽度与窄屏图表](island-expanded-width.md) | `Accepted / Verifying` | 任务列表/用量页 560–680 pt 调节与刘海安全下限，实时设置预览同比例联动；图表横向滚动并默认显示最近数据。当前编译/运行证据见 Handoff，实机视觉待验收。 |
| `QV-PRODUCT-AGENT-INTEGRATIONS-001` | [Agent 连接与任务接入](agent-integrations.md) | `Accepted / Verifying` | Build 12 为 Devin Desktop/CLI 补读会话模型与本轮 Token，14 项定向冒烟、运行包 helper 复验通过；朋友真实环境待复测。保留既有 OpenCode 实测结论。 |
| `QV-PRODUCT-CLAUDE-CODE-001` | [Claude Code 适配](claude-code-support.md) | `Accepted / Verifying` | 生命周期和审批开关修复已在开发包运行；19 项冒烟通过，真实交互待验收。 |
| `QV-PRODUCT-CODEX-ISLAND-INFORMATION-001` | [Codex 与灵动岛的信息契约](codex-island-information-contract.md) | `Accepted / Verifying` | 来源、轮次、等待结算与本地退场；原生问题组关闭仍未完成。 |
| `QV-ISLAND-GLASS-APPEARANCE-001` | [底部玻璃与胶囊统一外观](island-glass-appearance.md) | `Accepted / Verifying` | 仅液态玻璃显示浅色/深色/自动三选项，底栏与胶囊统一；设置分组、自动跟随和偏好持久化，视觉待用户验收。 |
| `QV-ISLAND-EXPANDED-GLASS-001` | [展开态玻璃](island-expanded-glass.md) | `Accepted / Verifying` | 外观页持久化玻璃/经典纯色切换；55%–80% 渐变、连续曲率任务卡与无框图标；玻璃宿主移除祖先遮罩，视觉/性能仍待验收。 |
| `QV-PRODUCT-ACTIVITY-ISLAND-BACKGROUND-MEMORY-001` | [记忆整理的来源、生命周期与底栏展示](../design/quotaview-background-memory-2026-10-03.md) | `Accepted / Verifying` | 依据原生来源和精确轮次识别记忆，独立底栏展示；真实场景待持续验收。 |
| `QV-CODEX-DESKTOP-CONFIRMATION-SYNC-001` | [Desktop 确认详情与双向同步](codex-desktop-confirmation-sync.md) | `Accepted / Verifying` | 新版共享服务回答、旧版 Desktop 兼容与 PermissionRequest 命令审批；命令审批获用户验证，共享模式真实桌面交互待验收；ACK 不等于原生界面关闭。 |
| `QV-PRODUCT-ACTIVITY-ISLAND-PRODUCTION-003` | [刘海生产交互与显示规则](../design/quotaview-island-production-interaction-review-2026-09-30.md) | `Accepted / Verifying` | 生产多任务、请求与归档；详情一/两格、内部滚动和紧凑排版，子 Agent 纳入父卡第三行，实际效果待用户验收。 |

## 保留的独立开发台

| Spec ID | 文档 | 状态 | 范围 |
|---|---|---|---|
| `QV-PROTOTYPE-ISLAND-TEXT-018` | [灵动岛内容控制台](../design/quotaview-island-text-console.md) | `Accepted / Released` | 永久内容开发工具；保留手动控制和生产隔离。 |

## 历史发布与继承规格

版本号表示规格起源；状态保留既有交付记录，不表示当前整套体验已验收。被新入口替代的设置、布局和历史待办以当前生产规格为准。

| Spec ID | 文档 | 原交付状态 |
|---|---|---|
| `QV-PRODUCT-FEEDBACK-001` | [0.7.5 设置反馈入口](../design/quotaview-feedback-settings-0.7.5.md) | `Accepted / Released` |
| `QV-PRODUCT-MENU-QUOTA-022` | [0.5.1 菜单栏额度快捷显示](../design/quotaview-menu-quota-0.5.1.md) | `Accepted / Released` |
| `QV-PRODUCT-ISLAND-MOTION-021` | [0.5.0 灵动岛动画接入](../design/quotaview-island-motion-0.5.0.md) | `Accepted / Released` |
| `QV-FIX-EFFECT-LONGEVITY-020` | [特效长时间稳定性](../design/quotaview-effect-longevity.md) | `Accepted / Released` |
| `QV-FIX-CODEX-FIRST-CONNECTION-019` | [0.4.8 首次连接引导](../design/quotaview-codex-first-connection-0.4.8.md) | `Accepted / Released` |
| `QV-PRODUCT-PROXY-017` | [0.4.7 自定义代理](../design/quotaview-proxy-settings-0.4.7.md) | `Accepted / Released` |
| `QV-PROTOTYPE-QUANTUM-MOTION-016` | [量子噪点动效与控制台](../design/quotaview-quantum-motion-console.md) | `Accepted / Released` |
| `QV-FIX-CODEX-TOKEN-COMPATIBILITY-015` | [0.4.6 Token 兼容修复](../design/quotaview-codex-token-compatibility-0.4.6.md) | `Accepted / Released` |
| `QV-RELEASE-0.4.5-001` | [0.4.5 Build 1 发布](../design/quotaview-0.4.5-release.md) | `Accepted / Released` |
| `QV-PRODUCT-ACTIVITY-ISLAND-CONFIRMATION-REMINDER-014` | [0.4.5 灵动岛等待确认提醒](../design/quotaview-activity-island-confirmation-reminder-0.4.5.md) | `Accepted / Released` |
| `QV-PRODUCT-ACTIVITY-ISLAND-TURN-TOKENS-013` | [0.4.5 灵动岛本次任务 Token](../design/quotaview-activity-island-turn-token-usage-0.4.5.md) | `Accepted / Released` |
| `QV-PRODUCT-ACTIVITY-ISLAND-HOVER-TRANSPARENCY-012` | [灵动岛悬停透明](../design/quotaview-activity-island-hover-transparency-0.4.5.md) | `Accepted / Verifying` |
| `QV-PRODUCT-CODEX-SOCKET-AUTOCONNECT-011` | [0.4.5 Codex 本地任务流自动连接](../design/quotaview-codex-socket-autoconnect-0.4.5.md) | `Accepted / Released` |
| `QV-RELEASE-0.4.3-001` | [0.4.3 Build 1 发布](../design/quotaview-0.4.3-release.md) | `Accepted / Released` |
| `QV-PRODUCT-ACTIVITY-ISLAND-QUANTUM-NOISE-009` | [量子噪点效果修正](../design/quotaview-quantum-noise-effect-correction.md) | `Accepted / Released` |
| `QV-RELEASE-0.4.2-001` | [0.4.2 Build 1 发布](../design/quotaview-0.4.2-release.md) | `Accepted / Released` |
| `QV-PRODUCT-ACTIVITY-ISLAND-LIFECYCLE-008` | [0.4.2 任务连续性修正](../design/quotaview-activity-island-lifecycle-continuity-0.4.2.md) | `Accepted / Released` |
| `QV-PRODUCT-ACTIVITY-ISLAND-PROGRESS-EFFECTS-007` | [0.4.2 进度条效果库](../design/quotaview-progress-effects-0.4.2.md) | `Accepted / Released` |
| `QV-RELEASE-0.4.1-001` | [0.4.1 发布](../design/quotaview-0.4.1-release.md) | `Accepted / Released` |
| `QV-PRODUCT-ACTIVITY-ISLAND-STATE-SMOKE-006` | [进度条灵动岛](../design/quotaview-codex-activity-island-state-smoke-0.4.0.md) | `Accepted / Released` |
| `QV-PRODUCT-ACTIVITY-ISLAND-SIZE-005` | [灵动岛展开尺寸](../design/quotaview-codex-activity-island-size-0.4.0.md) | `Superseded / Released` |
| `QV-PRODUCT-QUOTA-WINDOWS-003` | [多周期额度展示](../design/quotaview-quota-windows-0.3.6-build.3.md) | `Accepted / Released` |
| `QV-PRODUCT-ACTIVITY-ISLAND-004` | [稳定单任务灵动岛](../design/quotaview-codex-activity-island-0.3.6.md) | `Accepted / Released` |
| `QV-PRODUCT-APP-UPDATES-003` | [应用检查与更新](../design/quotaview-app-updates-0.3.5.md) | `Accepted / Verifying` |
| `QV-PRODUCT-ACTIVITY-ISLAND-CODEX-PLAN-010` | [0.4.4 Codex 多步计划兼容](../design/quotaview-codex-plan-compatibility-0.4.4.md) | `Accepted / Superseded` |
| `QV-RELEASE-0.4.0-001` | [0.4.0 大版本开发](../design/quotaview-0.4.0-development.md) | `Superseded / Released` |

## 按需参考

以下条目原为参考路由，第三列是阅读条件，不是交付状态。

| ID | 文档 | 何时阅读 |
|---|---|---|
| `QV-PRODUCT-ACTIVITY-ISLAND-MULTITASK-001` | [0.3.2 多任务 Preview](../design/quotaview-codex-activity-island-multitask.md) | 仅研究公开 Preview；不能静默迁入稳定版 |
| `QV-PRODUCT-TOKEN-ACTIVITY-001` | [Token 活动](../design/quotaview-token-activity.md) | 修改范围、网格、Tooltip 或面板收展时 |
| `QV-PRODUCT-USAGE-OVERVIEW-002` | [用量概览](../design/quotaview-usage-overview-0.3.4.md) | 修改主额度、Spark、30 日用量或成本时 |
| `QV-DESIGN-WIDGET-001` | [WidgetKit 契约](../design/quotaview-widgetkit-solution.md) | 修改 Widget Target、共享快照、App Group 或布局时 |
| `QV-EXEC-CORE-002` | [核心架构摘要](../design/quotaview-core-architecture-evolution.md) | 修改 Provider、刷新、投影或写操作边界时 |
| `QV-EVIDENCE-CORE-0.2.0-001` | [0.2.0 重构报告](../design/quotaview-core-refactor-0.2.0-report.md) | 调查 0.2.0 架构回归时 |
| `QV-EVIDENCE-DESIGN-QA-001` | [Design QA](../../design-qa.md) | 核对历史视觉验收结论时 |

## 维护规则

- 已知规格时直接读取相关章节；新功能注册唯一 ID，已有行为修复复用原编号。
- 目标写在所属规格，当前证据写在 Handoff，发布事实写在版本历史，用户视觉结论写在 Design QA。
- 修订既有段落，不在文件顶部持续追加互相覆盖的“最新”记录；变更过程可进入带日期的归档。
- 授权、状态词汇与完成条件见 [SDD 流程](DEVELOPMENT_PROCESS.md)；历史计划不构成新任务授权。

- [灵动岛显示位置](island-display-placement.md)：QV-PRODUCT-ISLAND-DISPLAY-001，已实现，待用户多屏验收。

2026-11-04：[DSH 最终回答](agent-integrations.md#dsh-最终回答2026-11-04build-21)已按用户授权进入 Build 21 / 内部 154。3 项联动冒烟及实际会话离线回放通过，开发包已重启；仅同步新完成轮次正文，排除思考和工具输出，真实操作与视觉待用户验收。DSH 本批源码已通过 [PR #135](https://github.com/Duoasa/QuotaView/pull/135) 合入 main `dc20f05`；PR/main 各 788 测试、7 跳过、0 失败及 44 契约检查通过。未发布，完整交付证据见 Handoff。
