# QuotaView 开发交接

公开稳定版及回滚入口见[版本历史](VERSION_HISTORY.md#当前最新版本)。本页记录 macOS 开发分支、已启动的运行包和本机待验收项。

## 工作区与版本定位

| 对象 | 当前状态 |
|---|---|
| macOS 正式版 | [1.0.2 Build 38](https://github.com/Duoasa/QuotaView/releases/tag/macos-official-v1.0.2-build.38) 已发布至[官网](https://quotaview.app/)和正式版自动更新源。Pro 试用和买断用户可使用多 Agent 桌面小组件。[购买状态](https://quotaview.app/pricing) · [版本与回滚](VERSION_HISTORY.md#当前最新版本) |
| macOS 开源稳定版 | [0.9.9 Build 6](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.6)（内部 302）已发布至 GitHub Latest 和开源 Sparkle 更新源。回滚至 `v0.9.9-build.5`（`0652e51`）。[发布证据](VERSION_HISTORY.md#macos-099-build-6) |
| macOS 开源开发版 | 0.9.9 Build 7（内部 303），分支 `codex/oss-099b7-maintenance`，基于公开 main 的 `9805314`。已获准合并、发布 GitHub Latest 并加入开源版 Sparkle，尚未发布 |
| 开源开发运行包 | `~/Library/Developer/QuotaView/oss-099b7/DevelopmentRuntime/QuotaView.app`，开发身份 `com.quotaview.development073` |
| Build 4 工作区 | `codex/0.9.9-build.4`，基于公开 `main` 的 `09d7dd8`，本次发布使用独立工作区 |
| Build 4 开发运行包 | `~/Library/Developer/QuotaView/0.9.9-Build4/DevelopmentRuntime/QuotaView.app`，开发身份 `com.quotaview.development073` |
| 历史开发工作区 | `/Users/sukduoasa/.codex/worktrees/quotaview-073/widget` |
| 历史重构分支 | `codex/macos-architecture`，Build 33/34 源码基线 `e49e139` |
| 当时的开发版 | 0.9.9 Build 13（内部 294），`com.quotaview.development073` |
| 当时的运行包 | `.build/DevelopmentRuntime/QuotaView.app`，本地未提交工作树构建，签名、版本、构建输入与实际加载路径见 `.build/macos-architecture/codex-question-hit-test/runtime-result.json` |
| Widget 试点保存点 | 本地分支 `spike/swift6-build35`，提交 `f841624`。Build 41 已恢复兼容夹具、验证 Swift 6 包模块及 App/Widget 的原生编译归属 |
| 工作进度 | Build 13 的前台单题已实测一次确认送达。审批与问答使用本机 560 pt 展开宽度，外观待用户验收。DSH 接单协议已完成对照复测 |

## macOS 开源 0.9.9 Build 7 / 维护更新

2026-12-24 修复 [Antigravity 原会话跳转](docs/specs/agent-integrations.md#开源版-099-build-7)和[收起灵动岛时的键盘焦点残留](docs/design/QUOTAVIEW_UI_RULES.md#灵动岛键盘焦点099-build-7)。基线包含 [PR #191 · @code2rich](https://github.com/Duoasa/QuotaView/pull/191) 的 Claude Code 缓存费用修正。[更新与公告](docs/specs/brand-announcement.md#099-build-7-公告)在三项修复前展示未读的限时活动，费用修正附原 PR 链接和署名。Build 7 随包提供公告，不依赖官网轮询。

30 项定向测试通过，其中 12 项覆盖公告。已核对六语文案与链接、活动时间边界、跨版本已读记录、App 与 Widget 开发签名、版本和运行包加载路径。实际跳转、键盘操作和公告视觉待用户验收。公开稳定版仍为 Build 6。

需要同时查看公告和额度时，使用正常开发环境，仅传 `--preview-brand-announcement`。该参数不写入公告已读记录。隔离网络及账号的测试环境无法用于验证实时额度。

## macOS 开源 0.9.9 Build 6 / 已发布，进入维护模式

2026-12-13 按用户确认的版本号，将未发布的本地功能与公告迭代（内部 298–301）合并为 Build 6，内部更新序号递增至 302。Build 6 是开源版最后一次功能更新。源码将继续保留在 GitHub 公开仓库，后续仅修复问题。新功能和新 Agent 仅在闭源正式版开发。

[中文 README](README.zh-CN.md#editions) 和 [English README](README.md#editions) 保留原截图，区分开源版四张任务卡、正式版免费模式两张任务卡及 Pro 权益。开源版下载已指向 [Build 6](docs/specs/release-0.9.9.md#build-6)。从 Build 5 查询更新可获得本版，正式版和 Windows 渠道保持独立。

[随包公告](docs/specs/brand-announcement.md#099-build-6-公告)首次启动时展示维护说明和正式版引导，保留官网、下载正式版与继续使用开源版三个入口。旧回执不影响本次展示。原四条更新说明保留。本次仅更新开源版 appcast。未改动远程公告、正式版安装或仓库可见性。

2026-12-13 本机已从开源开发包 301 切换至 302。核对了实际加载路径、460 × 580 公告窗口、App 与 Widget 的版本、开发签名和共享组。四项公告冒烟通过，覆盖六种语言、版本选择、独立回执和启动策略。两个 README 的接入名称、链接和本地图片均已核对。视觉与交互待用户验收。

基于 1.0.0 Build 184 的共用实现，更新[Agent 接入](docs/specs/agent-integrations.md#开源版-099-build-6)、任务详情与审批、用量读取、历史统计、滚动和布局。仍为开源版的八个设置页、[四张顶层任务卡](docs/specs/task-card-settings.md#开源版-099-build-6)及[首位额度胶囊](docs/specs/island-floating-usage.md#开源版-099-build-6)，保留原更新源和反馈页。无正式版授权、试用、邀请或引导页面。

2026-12-12 已启动本批源码对应的 arm64 Debug 运行包，正式版正常退出，安装及固定项保留。App 和 Widget 的版本、开发签名、开发 App Group 及主进程加载路径已核对。冒烟覆盖接入开关、用量来源、Claude Code Hook、Codex 隔离单题与多题回执、Orca 隔离运行时和 T3 Code 只读数据库。T3 在写入锁、文件替换和关闭客户端后的读取均已检查。未使用真实重置次数。实际账号、会话跳转和界面体验待用户验收。

## macOS 0.9.9 Build 4 / 灵动岛与 Agent 用量

开源版已发布连续圆角液态玻璃、黑色渐变遮罩、按 Agent 查看额度和两种公告。展开灵动岛最多显示四张顶层任务卡，隐藏的会话继续跟踪。官网公告入口已上线。回滚至 `v0.9.9-build.3`（`7c54abd`）。[发布证据](VERSION_HISTORY.md#macos-099-build-4) · [任务卡片](docs/specs/task-card-settings.md#macos-开源版-099-build-4) · [公告](docs/specs/brand-announcement.md#099-build-4-版本公告)

## macOS 0.9.9 Build 3 / 正式发布

0.9.9 Build 3（内部 295）已合入 main，发布至 GitHub Latest 和 Sparkle 全量更新通道。线上实测从 Build 2 可更新至 Build 3。回滚标签为 `v0.9.9-build.2`，提交 `90193c8`。[发布证据与回滚入口](VERSION_HISTORY.md#macos-099-build-3)

## 0.9.9 Build 13 / 原题发送与审批宽度

月相题、茶题均在 Build 12 的命中检查中停止。茶题实测首次返回外层容器，80 毫秒后返回正确按钮。Build 13 短暂复查并要求连续命中。审批与问答按现有展开宽度排版，本机偏好为 560 pt。39 项定向测试通过，仅开发版运行。22:42 季节题实测，岛上选中后派发一次发送点击，原轮次收到了「春天」。运行证据见 `.build/macos-architecture/codex-question-hit-test/season-receipt.log`。树题截图时 macOS 前台应用为 QuotaView，Build 13 按规则显示跳转。隔离回放另确认实际分页的题卡也会只读。[树题诊断](docs/specs/codex-desktop-confirmation-sync.md#树题只读与多题分页) · [前台发送](docs/specs/codex-desktop-confirmation-sync.md#099-build-13-前台发送按钮命中) · [宽度契约](docs/specs/island-expanded-width.md#宽度契约)

## 0.9.9 Build 12 / Codex 前台确认并发送

25 项问答测试通过，覆盖后台切换、重复确认、回执超时以及迟到回执按原题结算。隔离接收进程的原生发送按钮收到一次点击，相邻按钮零次。开发运行包已重启并核对实际加载路径。[前台确认并发送](docs/specs/codex-desktop-confirmation-sync.md#099-build-12-前台确认并发送)

## 0.9.9 Build 11 / Codex 前台填入与后台跳转

默认启动的桌面版本与最近公开的 26.1120 桌面版本系列一致。旧桌面 IPC 拒绝连接，共享控制 socket 缺失。已验证同一共享服务的实际 QuotaView 客户端可回答隔离测试题，原轮次收到匹配回执。命令审批、原题路由、填入状态和手动结算共 37 项定向测试通过，仅开发版运行。[规格和核验范围](docs/specs/codex-desktop-confirmation-sync.md#099-build-11-前台填入与后台跳转)

## 0.9.9 Build 10 / Codex 原题选项点击

岛内改选只更新草稿，点「打开原题并发送」后才允许切换原聊天。开发版向核实过的前台 Codex 原题选项发送一次窗口内鼠标点击，随后等待原轮次回执。27 项定向冒烟已通过，开发运行包已重启。构建、签名、进程和测试记录位于 `.build/macos-architecture/codex-option-click/`。[原题选项点击](docs/specs/codex-desktop-confirmation-sync.md#099-build-10-原题选项点击)

## 0.9.9 Build 9 / Codex 选项读回

Build 8 已定位到原题单选控件缺少勾选值，导致发送前中止。Build 9 在可验证的条件下继续准备和发送，已通过 26 项问答冒烟并核对签名与运行路径。证据在 `.build/macos-architecture/codex-question-readback/`。[原题读回](docs/specs/codex-desktop-confirmation-sync.md#099-build-9-原题选项读回)

交通工具题的实际点击已确认可写入「飞机」草稿。macOS 返回发送动作成功后，Codex 原卡仍保留草稿和发送按钮，原会话没有对应回执。本机默认启动的 Codex Desktop 岛内单选直接发送验收未通过。记录在 `.build/macos-architecture/codex-question-readback/traffic-result.json`。

## 0.9.9 Build 8 / Codex 原题发送

用户确认 Build 7 的唯一原题回执来自 Codex 内手动回答。Build 8 在核实原题草稿后使用单一发送动作，覆盖 Codex 已将草稿转换为选中项的情况。25 项定向冒烟通过，开发版已重启并通过签名及进程校验，真实提交待验收。证据在 `.build/macos-architecture/codex-question-send/`。[原题验证与发送](docs/specs/codex-desktop-confirmation-sync.md#099-build-8-验证草稿后发送)

## 0.9.9 Build 7 / Codex 单题响应

Build 6 颜色题收到了故障反馈，选项没有送达。Build 7 将已知桌面会话的原题扫描移至确认时，移除重复扫描；已打开原题时直接使用匹配的单选控件。滚动遮罩的状态更新已移出 SwiftUI 布局回调。44 项问答与滚动冒烟通过，开发签名、App 与 Widget 构建、运行路径已核对，仅开发版主进程运行。证据在 `.build/macos-architecture/codex-question-latency/`。真实岛内确认到原轮次回执的验收仍待完成。[单题响应与排查](docs/specs/codex-desktop-confirmation-sync.md#099-build-7-单题响应与排查)

## 0.9.9 Build 6 / Codex 原生单选提交

用户反馈 Build 5 的「蓝莓」已填入原题，仍需在原窗口手动发送。Build 6 将岛内选项匹配到原生单选控件，确认后激活一次。18 项定向冒烟通过，原生选项处理函数在隔离环境触发一次完成回调。开发签名、版本和运行路径已校验，真实桌面单选提交待用户验收。[单选提交与回执](docs/specs/codex-desktop-confirmation-sync.md#099-build-6-原生单选提交)

## 0.9.9 Build 5 / Codex 后台会话问答

Codex 主窗口停在其他聊天时，支持的单题可以先在岛上选择或输入。点「打开原题并发送」后才打开对应线程，核验原问题卡后发送一次。不同原生草稿和核验失败都可在岛内查看原因。原卡已打开时沿用「确认」。[确认与回执](docs/specs/codex-desktop-confirmation-sync.md#099-build-5-后台会话单题)

30 项定向冒烟均已通过，其中共享运行时用例在独立临时 Codex 数据目录执行，原轮次收到回答回执。另以本机 DSH 审批与问答服务复核正式插件的允许、拒绝和交回。开发版已重启并核对加载路径，仅开发版主进程运行。证据在 `.build/macos-architecture/codex-background-question/`。后台会话实际切换、桌面原卡发送与按钮体验待用户验收。[DSH 接单对照](docs/specs/dsh-interactive-approvals.md#2026-11-29-接单协议复测)

## 0.9.9 Build 4 / 岛内审批与问答

已在隔离环境复现旧灵动岛开关导致 DSH 只能提醒。相同偏好组合在本机 DSH 官方审批与问答服务上通过，覆盖允许、拒绝、交回、隐私或审批关闭，以及错误路由的检测与修复。共 11 项定向冒烟通过，含跨 Agent 偏好、Claude Code 隐私交回、Devin 双端、Antigravity、OpenCode 和 Codex 卡片与权限 Hook；六种界面的文案检查通过。

0.9.9 Build 4（内部 285）的 App 和 Widget 已完成 Xcode 增量编译与开发签名校验，主进程已从 DevelopmentRuntime 加载。已按用户要求正常退出正式版，仅开发版运行。DSH Desktop 和 Web 配置都指向开发插件，开发进程持有对应套接字，通道为可交互。证据在 `.build/macos-architecture/dsh-legacy-approval/`。设置页排版、真实 DSH 会话按钮及点击由用户验收。[审批与问答排查规格](docs/specs/agent-integrations.md#099-build-4-审批与问答排查)

## macOS 0.9.9 Build 2 / 正式发布

正式版 Build 2（内部 284）包含 Antigravity 直接父子归组与 Claude Code 角色名修复。GitHub 与 Sparkle 均已发布。已用正式 Build 1 的 Sparkle 确认可以查询到 Build 2。上一稳定版为 `v0.9.9-build.1` / `b0afb04`。[发布证据及回滚入口](VERSION_HISTORY.md#当前最新版本)

## 0.9.9 Build 3 / Claude Code 并行子 Agent 名称

隔离回归在修复前复现名称丢失。修复后 4 项定向测试通过，涵盖三个并行子行的省略与空白角色字段、单个角色显式更新、各子任务结束及父轮次持续运行。开发签名、App 与 Widget 版本及主进程加载路径已核验，仅开发版运行。测试与部署证据位于 `.build/macos-architecture/cc-child-roles/`。

使用 Claude Code 2.1.292 和本地模拟模型实际派生 Explore、Plan 与 general-purpose。验收脚本在转发子任务读取文件的工具事件时省略角色字段，三条子行并行显示期间用户确认成功。

## 0.9.9 Build 2 / Antigravity 直接父子识别

隔离测试 4 项通过。双父任务并行时，父关系迟到的子任务从独立卡迁到正确父卡，保留开始时间与活动状态，旧审批失效。子任务的计划已达 95%，结束后父任务的计划、最终回答、21 个 Token 与速率均独立，全局统计含子任务共 121 个 Token。旧版摘要库、系统消息头和多客户端歧义均有夹具覆盖。Xcode Debug 增量构建、开发签名及实际加载路径已核验。测试与部署记录位于 `.build/macos-architecture/anti-children/`。实际客户端交互待验收。

11 月 28 日并行验收期间，桌面摘要库中 3 个 `research` 会话具有同一个直接父 UUID。使用真实关系和模拟 Hook 事件在开发源码回放，1 张父卡显示 3 个子行，逐一结束后子行递减到 0，父卡持续运行。记录在 `.build/macos-architecture/anti-children/parallel-real-source-replay.log`。当时已安装 Build 1 与开发 Build 2 均有启用的 Anti Hook，两个在屏灵动岛窗口的位置和大小完全相同。随后按用户授权正常退出正式版，已确认在屏灵动岛只剩开发版进程 87886，开发通道 Hook 已启用，监听套接字存在。用户随后反馈单开开发版验收通过。

## 0.9.9 Build 1 / 正式发布

macOS 0.9.9 Build 1（内部 281）已发布到 [GitHub](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.1) 与 [Sparkle](https://duoasa.github.io/QuotaView/appcast.xml)。回滚基线为 `v0.9.7-build.1` / `8109feb`。发布验证在独立检出中完成。[版本历史与验证证据](VERSION_HISTORY.md#当前最新版本)

## 0.9.9 Build 1 / 更新与公告

四组十条公告已按用户定稿写入，覆盖六种界面语言。3 项公告提醒测试与本地化检查通过，已逐条核对简体中文标题、正文和分组顺序。Xcode Debug 开发包已启动，已核验进程加载路径、包内文案与翻译资源，以及 App 和 Widget 的 0.9.9 Build 1（内部 281）身份。用户可在「设置 → 关于 → 更新与公告 → 查看」验收。证据目录为 `.build/macos-architecture/announcement-099/`。

## Build 42–43 / 进行中步骤与计划进度

Build 42（内部 279）的隔离用例验证了 Antigravity 追加 `update_focus` 后，无需新的 Hook 即可在卡片和详情读取标题，完成后仍显示本轮最终回答。Build 43 同步 `update_steps` 状态和 Claude Code 的成功计划回执。复用原有进度效果与无计划估算，运行中计划上限 95%，真实成功结束后 100%。

Build 43 的 8 项 Swift 定向冒烟全部通过。Claude Code 2.1.292 的现代和旧版任务工具在隔离目录通过本地模拟模型实际执行。Xcode Debug 开发签名构建成功，已重新启动并核对本机运行包。证据在 `.build/macos-architecture/antigravity-focus/` 和 `.build/macos-architecture/agent-plans/`。实际客户端视觉与交互待用户验收。

## Build 41 / Swift 6 编译归属与旧快照兼容

独立 SwiftPM 构建覆盖四个 Swift 6 模块，原生 Xcode Debug 的 Core 使用 Swift 6，App、Widget 与 Hook 直接编入的共享源码继续使用 Swift 5。旧 Widget 快照经生产文件存储器读写逐字节一致。隔离全量 XCTest 发现 895 项，884 项通过、11 项按条件跳过，失败 0 项；另外 44 项问答契约通过。详见[编译矩阵与并发审计](docs/specs/macos-architecture.md#build-41-编译边界与快照)。待用户验收真实客户端、桌面窗口和视觉效果。

## Build 40 / 活动状态职责与浮层观察

107 项 Swift 定向测试通过。相同的 12 次跨分钟事件中，折叠、展开岛的 body 各从 12 次降到 0 次，额度浮层内容仍更新 12 次；真实任务和用量变化仍更新对应视图。六场景数据、各 Store 保留理由及调度审查见 macOS 架构规格。

## Build 39 / Devin、Antigravity 与通用 Hook 分离

36 项 Swift 定向测试中 34 项通过、2 项按条件跳过（本机登录窗口、外部历史样本），44 项问答契约通过。独立测试覆盖 Devin 双端与重复提交、取消并重启后的 Antigravity 旧扫描、只读 Hook 和来源独立断开。运行时与来源职责见 Agent 接入规格。

## Build 38 / App 分层与四个主文件拆分

设置、Board、活动灵动岛与烟雾渲染已按职责拆分，157 个原顶层类型逐项核对。90 项 Swift 定向测试通过。受控开发台在隔离目录完成准备与编译，Metal 源码逐字节相同，实际编译通过。两份用户本地原型使用副本核验；多任务旧准备脚本在重构前后均依赖已失效的 glowPath 锚点，冻结输入验证通过。详细结果见本批验证目录。

## Build 37 / 请求结算与占位展示解耦

状态机只依赖 Foundation 和 QuotaViewCore，App 层负责等待文案、卡片身份及提交态投影。独立编译通过，5 个无 UI 场景以及 43 项定向用例通过（含单独运行的隔离 native fixture）。详见本批验证目录。

## Build 36 / 请求生命周期物理拆分

请求状态机移至独立源文件，七个时间参数由调用方提供。抽出部分在排除时间默认值后与上一提交逐字相同。定向套件 39 项通过，另 1 项在隔离 native fixture 中补跑通过。展示模型的依赖留给 4b。

## Build 35 / DSH 交互适配器

DSH 请求、交回和标题读取已由独立适配器管理。10 项 Swift 定向测试及 44 项问答契约用例通过。SDK 测试入口修正及复验记录见 `.build/macos-architecture/3/scope-tests.json`。实际桌面操作待用户验收。

## 0.9.7 Build 34 / OpenCode 请求回传（本地开发）

OpenCode 的交互请求登记、一次性提交、回执超时与撤销已拆到 `OpenCodeInteractionAdapter.swift`，会话和监听仍由共用运行时管理。已在隔离夹具复现原客户端回答后，同轮重放 `question.asked` 会重新出现可答卡；插件现在按原生请求身份忽略这类重复通知。详见[OpenCode 请求回传](docs/specs/agent-integrations.md#build-34-opencode-请求回传)。

7 项 OpenCode 定向测试通过，零跳过。覆盖主通路优先、官方 SDK 1.19.5 在隔离传输中回传问答及权限、双击、回执丢失后禁止重发、原客户端结题、换轮及同 ID 新题。官方 CLI 1.19.5 使用本地模型完成任务状态冒烟。开发签名的 Build 34（内部 271）已启动，保留 Build 33 的设置窗口清理。实机交互待用户验收；证据在 `.build/opencode-097b34/`。

## 0.9.7 Build 33 / 设置窗口与旧菜单清理（本地开发）

设置窗口控制器、窗口类型与尺寸规则位于 `Sources/QuotaView/Settings/SettingsWindowController.swift`。灵动岛齿轮和重新打开 App 仍调用同一控制器。已核对生产端没有创建旧菜单控制器的入口，移除旧面板、状态栏标签、菜单重置演示和专属玻璃绘制，保留偏好兼容逻辑。灵动岛使用独立的 30 天费用模型 `Sources/QuotaView/Island/State/EstimatedCostChartModel.swift` 和原有额度倒计时格式。窗口复用及历史菜单的适用范围见[界面规范](docs/design/QUOTAVIEW_UI_RULES.md#设置窗口)。

15 项定向冒烟通过，覆盖原生设置窗口、费用计算、缺失数据、额度倒计时和偏好恢复。本地化检查与 Xcode Debug 构建通过。已核验 App 和 Widget 的开发签名、App Group、运行包内容与新进程的实际加载路径。本机已启动 Build 33（内部 270），证据在 `.build/settings-menu-097b33/`，窗口交互和费用图表外观待用户验收。

## 未完成项

- 用户实机检查设置窗口复用和费用图表，以及 OpenCode 原客户端结题、换轮后旧卡撤下。
- 跨 Agent 真实请求、辅助功能、多屏、Intel 与长时间运行的历史验收范围可按来源查阅。[交互规格](docs/specs/agent-integrations.md) · [设计验收记录](design-qa.md) · [此前未完成项](docs/archive/2026-11-26/HANDOFF.md#未完成项)

## 历史入口

Build 34 及以前的开发记录、原验证结果、历史下一步和故障排查已全文归档。查验本机源码时以目标工作区的分支、状态和已运行包为准。[完整开发交接归档](docs/archive/2026-11-26/HANDOFF.md) · [工作区约束](AGENTS.md)

<a id="展开宽度与图表横向滚动2026-10-09已进入开发包"></a>

[2026-10-09 展开宽度与图表横向滚动的交付记录](docs/archive/2026-11-26/HANDOFF.md#展开宽度与图表横向滚动2026-10-09已进入开发包)
