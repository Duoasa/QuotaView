# QuotaView 版本历史

本页索引已发布的版本。开发构建与待验收项见[开发交接](HANDOFF.md#工作区与版本定位)。各次发布的资产、签名、公证、回下载及撤回记录保存在[完整版本历史](docs/archive/2026-11-26/VERSION_HISTORY.md)。

## 当前最新版本

| 平台 | 稳定版 | 回滚入口 |
|---|---|---|
| macOS 正式版 | [1.0.4 Build 23](https://github.com/Duoasa/QuotaView/releases/tag/macos-official-v1.0.4-build.23)，内部 563，2026-12-25 发布（北京时间） | [1.0.3 Build 4](https://github.com/Duoasa/QuotaView/releases/tag/macos-official-v1.0.3-build.4)，内部 540 |
| macOS 开源版 | [0.9.9 Build 7](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.7)，内部 303，2026-12-24 发布（北京时间） | [0.9.9 Build 6](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.6)，内部 302 |
| Windows | [0.8.3-win.13](https://github.com/Duoasa/QuotaView/releases/tag/v0.8.3-win.13)，使用独立签名 appcast | [Windows 首个正式版与回滚记录](docs/archive/2026-11-26/VERSION_HISTORY.md#windows-083-win首个正式版--windows-回滚基线) |

### macOS 1.0.0 Build 184

| 项目 | 发布信息 |
|---|---|
| 版本 | [1.0.0 Build 184](https://github.com/Duoasa/QuotaView/releases/tag/macos-official-v1.0.0-build.184)，内部 479，2026-12-12 发布（北京时间），Release ID `479361673` |
| 分发 | 标签 [`macos-official-v1.0.0-build.184`](https://github.com/Duoasa/QuotaView/releases/tag/macos-official-v1.0.0-build.184) 指向公开仓提交 [`356f8d419c3c86e265d175d3524093f78c8bee87`](https://github.com/Duoasa/QuotaView/commit/356f8d419c3c86e265d175d3524093f78c8bee87)。正式版使用独立源码，开源版保留 GitHub Latest |
| 官网安装包 | [QuotaView-macos-official-v1.0.0-build.184.dmg.zip](https://github.com/Duoasa/QuotaView/releases/download/macos-official-v1.0.0-build.184/QuotaView-macos-official-v1.0.0-build.184.dmg.zip)，40,142,098 字节，SHA-256 `65965a41f6011c3d6ac03dbeb3f502f6d513de3217bb484ffb1b014939d3b759` |
| 应用内更新 | [QuotaView-macos-official-v1.0.0-build.184.zip](https://github.com/Duoasa/QuotaView/releases/download/macos-official-v1.0.0-build.184/QuotaView-macos-official-v1.0.0-build.184.zip)，33,560,841 字节，SHA-256 `a8ee7c007ff66810a94e8ffdb2391bb1f0665bc61b1f99d8c32669986aa0b3d6` |
| 兼容性 | macOS 14 或更高版本，Apple 芯片与 Intel |
| 签名与公证 | App 与 DMG 均以 Developer ID 签名，已通过 Apple 公证并附加票据 |
| 自动更新 | [正式版 Sparkle 更新源](https://duoasa.github.io/QuotaView/updates/macos-official/appcast.xml) 已收录内部版本 479，[更新源提交](https://github.com/Duoasa/QuotaView/commit/6a21edded3825bd4c14b8102908259c4c47f1de7)，SHA-256 `516cdcd16c30215d942f830dcb6f436e971eb2021c2dbb04bcabd50d7e13eb59` |
| 更新包签名 | Ed25519 `tk+8hE0GJRGQgzct5EK0hvO5J0c60ChzN9OTNvzkAn4NB0Ri42MNO14vlAMAowT0mVoM6r8QBN4VezumjV+ABg==` |
| 回滚 | 首次正式发布。首发前的[已签名空更新源](https://github.com/Duoasa/QuotaView/blob/10b1aff59c88038c8338d39f1a35d080205ff7c7/updates/macos-official/appcast.xml)可供撤回时恢复。开源版独立维护 |

### macOS 0.9.9 Build 7

| 项目 | 发布证据 |
|---|---|
| 版本 | [0.9.9 Build 7](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.7)，内部 303，2026-12-24 发布（北京时间），GitHub Latest，Release ID `495551221` |
| 源码 | [PR #194](https://github.com/Duoasa/QuotaView/pull/194) 合入 main，`v0.9.9-build.7` 指向 [`b18e8738b7e7dfec70bc7a30dd0e242a7842487c`](https://github.com/Duoasa/QuotaView/commit/b18e8738b7e7dfec70bc7a30dd0e242a7842487c)。修复 Antigravity 跳转和灵动岛键盘焦点残留，包含 [PR #191 · @code2rich](https://github.com/Duoasa/QuotaView/pull/191) 的 Claude Code 缓存费用修正 |
| 资产 | [QuotaView-v0.9.9-build.7.zip](https://github.com/Duoasa/QuotaView/releases/download/v0.9.9-build.7/QuotaView-v0.9.9-build.7.zip)，34,160,366 字节，SHA-256 `37b47e38278ac5884d5e5b4c96389c27b5fe3ff7a7d903b75f6c8ea16d18623b`。公开下载与签名归档逐字节一致 |
| 验证 | [PR CI](https://github.com/Duoasa/QuotaView/actions/runs/51491698393) 通过。[main CI](https://github.com/Duoasa/QuotaView/actions/runs/51492933759) 的 macOS 构建通过，Swift 任务首次因无可用运行器取消。本次按维护者授权，以相同源码树的本地验证结果发布。本地 Swift 测试共 1,046 项，跳过 12 项，失败 0 项。44 项问答契约检查通过。App、Widget、辅助程序及框架支持 arm64 和 x86_64。已核对解压包隔离启动、首次更新公告窗口和动态库加载路径 |
| 签名与公证 | Developer ID 团队 `BUUH229D5Q`，Apple 公证 `1c7dc57a-c710-45cc-ba6d-0fc349ffc1a0` 已接受，Staple 和 Gatekeeper 通过 |
| 开源更新 | [appcast](https://duoasa.github.io/QuotaView/appcast.xml) 序列 303 / 302 / 297。[Pages 提交](https://github.com/Duoasa/QuotaView/commit/0775492ab45aa2ec352e704252f2ce35cefac756)，线上 SHA-256 `4f1680bc9d45c8213e831dcbac9166bddefe85f8867ab8137144f5768c88b9ab`。Build 6 与 Build 7 公钥均已验证更新源和安装包签名。Build 6 查询选中 303，Build 7 查询已是最新版本 |
| 官网下载 | [开源版](https://quotaview.app/download/macos) 返回 HTTP 302，目标为本版 ZIP。[正式版](https://quotaview.app/download/macos/official) 仍使用独立渠道 |
| ZIP EdDSA | `cAFkkI3kNfiPhVXL8yFVWMh5ZGTeE8BEDUbrGwQGED47tUem+EhWZ6e1b7PtLN0UUO9rVouZbp5sETt7TUjjAw==` |
| 回滚 | [v0.9.9-build.6](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.6)，内部 302。保留原安装包和[上一个签名更新源](https://github.com/Duoasa/QuotaView/blob/3752cb974826496052f1e6625a7becd2735c07c7/appcast.xml) |

### macOS 0.9.9 Build 6

| 项目 | 发布证据 |
|---|---|
| 版本 | [0.9.9 Build 6](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.6)，内部 302，2026-12-13 发布（北京时间），公开 Release ID `480369882` |
| 源码 | [PR #186](https://github.com/Duoasa/QuotaView/pull/186) 合入 main，`v0.9.9-build.6` 指向 [`4eab2c16f69367de52c3a3d20f2478d83d667046`](https://github.com/Duoasa/QuotaView/commit/4eab2c16f69367de52c3a3d20f2478d83d667046)。本版是 macOS 开源版最后一次功能更新，源码继续公开，后续仅修复问题 |
| 资产 | [QuotaView-v0.9.9-build.6.zip](https://github.com/Duoasa/QuotaView/releases/download/v0.9.9-build.6/QuotaView-v0.9.9-build.6.zip)，34,152,428 字节，SHA-256 `69bc1373b6133185366c50d4efd5f9df3331316eb72445fb9d92a87e2125babc`。公开下载与已签名归档逐字节一致 |
| 验证 | [PR CI](https://github.com/Duoasa/QuotaView/actions/runs/49106302909) 和 [main CI](https://github.com/Duoasa/QuotaView/actions/runs/49107022730) 通过。本地 Swift 测试共 1,037 项，跳过 12 项，失败 0 项。44 项问答契约检查通过。App、Widget、辅助程序及框架支持 arm64 和 x86_64。已核对解压后的隔离启动和动态库加载路径 |
| 签名与公证 | Developer ID 团队 `BUUH229D5Q`，Apple 公证 `bffaf728-2c87-4ac0-9c06-fdbc6719491b` 已接受，Staple 和 Gatekeeper 通过 |
| 开源更新 | [appcast](https://duoasa.github.io/QuotaView/appcast.xml) 保留序列 302 / 297 / 296。[Pages 提交](https://github.com/Duoasa/QuotaView/commit/9788f9b3d4931aea2988043c15429339b84e3fe5)。线上 SHA-256 `c049ca1fd9d184fb4afbd8f3269b741a2e473a245b0b424bf231bfe60081f996`。已用 Build 5 和 Build 6 的公钥验证更新源和安装包。Build 5 查询选中 302，Build 6 查询已是最新版本 |
| 官网下载 | [开源版](https://quotaview.app/download/macos) 返回 HTTP 302，目标为本版 ZIP。[正式版](https://quotaview.app/download/macos/official) 仍指向 1.0.0 Build 184，正式版更新源保持不变 |
| ZIP EdDSA | `poSJIo5UnLIBcAO7OsycZnIFkFxcJKbn9iPRSzODdywgyMCtKWl0Y7c+VZwBu9b5C8/N2dLuzoBu4qy2nNWFCg==` |
| 回滚 | [v0.9.9-build.5](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.5)，内部 297。保留原安装包和[上一个签名更新源](https://github.com/Duoasa/QuotaView/blob/6a21edded3825bd4c14b8102908259c4c47f1de7/appcast.xml) |

### macOS 0.9.9 Build 5

| 项目 | 发布证据 |
|---|---|
| 版本 | [0.9.9 Build 5](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.5)，内部 297，2026-12-08 发布（北京时间），公开 Release ID `473121605` |
| 源码 | 标签 `v0.9.9-build.5` 指向 [`0652e51632a0a4d4e06b49a848dc1caa8ecd6d6b`](https://github.com/Duoasa/QuotaView/commit/0652e51632a0a4d4e06b49a848dc1caa8ecd6d6b)。[额度与胶囊 #176](https://github.com/Duoasa/QuotaView/pull/176) · [随包公告 #177](https://github.com/Duoasa/QuotaView/pull/177) |
| 资产 | [QuotaView-v0.9.9-build.5.zip](https://github.com/Duoasa/QuotaView/releases/download/v0.9.9-build.5/QuotaView-v0.9.9-build.5.zip)，35,030,902 字节，SHA-256 `fe443da44b372ce77259f08aba88d4dcabad4e5c7514baee8d96486631558b30`，公开下载与签名归档逐字节一致 |
| 验证 | 公告、额度与胶囊 43 项定向测试通过。[PR CI](https://github.com/Duoasa/QuotaView/actions/runs/47857964371) 和 [main CI](https://github.com/Duoasa/QuotaView/actions/runs/47860363881) 通过。Universal arm64 / x86_64，已核对签名、解压后隔离启动和加载路径 |
| 签名与公证 | Developer ID 团队 `BUUH229D5Q`，Apple 公证 `e6da11da-c8e0-471d-ad0e-524017427715` 已接受，Staple 与 Gatekeeper 通过 |
| 开源更新 | [appcast](https://duoasa.github.io/QuotaView/appcast.xml)，版本序列 297 / 296 / 295。[Pages 提交](https://github.com/Duoasa/QuotaView/commit/10b1aff59c88038c8338d39f1a35d080205ff7c7)。线上 feed SHA-256 `2460b1e456bdb9778549871a34466a6701e0c536f165380c6cad691f3272e420`，Build 4 查询到 297，Build 5 查询返回已是最新版 |
| 官网下载 | [默认 macOS 下载入口](https://quotaview.app/download/macos) 返回 HTTP 302，目标为本版公开 ZIP |
| ZIP EdDSA | `OuUQFSbZvZjYGf191TR0jC91NpKa/AlcsNo5Es1c4I5YLaq7kOaGUFj/FZ4rtsEnqzr6F9M636jMVY4oMHBXDA==` |
| 回滚 | [v0.9.9-build.4](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.4)，内部 296，原安装包和签名资产保留 |

### macOS 0.9.9 Build 4

| 项目 | 发布证据 |
|---|---|
| 版本 | [0.9.9 Build 4](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.4)，内部 296，2026-12-05 发布（UTC） |
| 源码 | 标签 `v0.9.9-build.4` 指向 `3026498ddfc404f344706ac4a9536c4482397349`。[发布 PR #170](https://github.com/Duoasa/QuotaView/pull/170) 合并至 `b1d0a4c1c953f4f2168a4cebeb41b24ffe01784a`。已核对 321 个冻结构建输入 |
| 资产 | [QuotaView-v0.9.9-build.4.zip](https://github.com/Duoasa/QuotaView/releases/download/v0.9.9-build.4/QuotaView-v0.9.9-build.4.zip)，34,940,564 字节，SHA-256 `73b51dd92a698eb4a7747f3b6fe4247a4cc3fb416de1fa6a568e5abba9385fdf`。公开回下载逐字节一致 |
| 测试 | 隔离 XCTest 915 项，11 项按条件跳过，0 项失败。44 项原生问答契约通过。[PR CI](https://github.com/Duoasa/QuotaView/actions/runs/47518341830) · [main CI](https://github.com/Duoasa/QuotaView/actions/runs/47518911007) |
| 兼容性 | macOS 14+。App、Widget、Core、Hook 与 Sparkle 均含 arm64 和 x86_64。解压包隔离启动 15 秒并核对动态库加载路径 |
| 签名与公证 | Developer ID 团队 `BUUH229D5Q`，Apple 公证 `2e4c981f-f13a-49f8-947d-8bbedae6b168` 已接受。公开包通过签名、Staple、Gatekeeper 和 EdDSA 检查 |
| 更新渠道 | GitHub Latest 与 [Sparkle 全量更新](https://duoasa.github.io/QuotaView/appcast.xml) 已发布。线上序列为 296 / 295 / 284。使用正式 Build 3 实测选中 296，Build 4 查询返回已是最新版 |
| 更新源 | Build 3 和 Build 4 的内置公钥均已核验线上 Feed 和 ZIP。Feed SHA-256 `d51adc5d45c0750f70d354e3abea873b73ba5e7849c184209b853c858e6c347f`。[Pages 部署](https://github.com/Duoasa/QuotaView/actions/runs/47519574441)，提交 `b010beada5191e50209ce188c85686fcba2e56be` |
| ZIP EdDSA | `wod5Dk8Qev39sqLirt/yLm3L+qHsUll+EMJvk1Dzste8d46woJQNes+4b2ni1rU3cgt53mw0kOKCggEyGzjmBg==` |
| 回滚 | [0.9.9 Build 3](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.3)，内部 295，提交 `7c54abd0ed511dd7f39c1738db631b3c760ad303`。已回下载核对原 ZIP |

### macOS 0.9.9 Build 3

| 项目 | 发布证据 |
|---|---|
| 版本 | [0.9.9 Build 3](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.3)，内部 295，2026-11-29 发布（UTC） |
| 源码 | 标签 `v0.9.9-build.3` 指向 `7c54abd0ed511dd7f39c1738db631b3c760ad303`。[发布 PR #163](https://github.com/Duoasa/QuotaView/pull/163) 合并至 `856fd7be6475166a6387424ce4e534320acfc182`。324 个冻结构建输入已核对 |
| 资产 | [QuotaView-v0.9.9-build.3.zip](https://github.com/Duoasa/QuotaView/releases/download/v0.9.9-build.3/QuotaView-v0.9.9-build.3.zip)，34,634,523 字节，SHA-256 `43d0fd62e6d9ae0075e8ce0f5ee331cf6c8afc810ac530409007c72b13afb0b2`。公开回下载逐字节一致 |
| 测试 | XCTest 906 项，895 项通过，11 项按条件跳过，0 项失败。44 项原生问答契约通过。[PR CI](https://github.com/Duoasa/QuotaView/actions/runs/46275604132) · [main CI](https://github.com/Duoasa/QuotaView/actions/runs/46276052103) |
| 兼容性 | macOS 14+。App、Widget、Core、Hook、Sparkle 均支持 Intel 和 Apple 芯片。解压包已隔离启动 15 秒并核对加载路径 |
| 签名与公证 | Developer ID 团队 `BUUH229D5Q`，Apple 公证 `11a3b62c-ea2c-4c9d-b02b-e7773a8da233` 已接受。公开包通过签名、Staple、Gatekeeper 和 EdDSA 检查 |
| 更新渠道 | GitHub Latest 与 [Sparkle 全量更新](https://duoasa.github.io/QuotaView/appcast.xml) 均已发布。公开序列为 295 / 284 / 281。隔离的 Build 2 查询选中 295，Build 3 查询返回已是最新版 |
| 更新源 | 两个版本内置的公钥均通过线上 Feed 和 ZIP 验签。Feed SHA-256 `12e6901287764229138fada2615bdfbc9c5f7f7e74f8a829197db07cae0158e7`。[Pages 部署](https://github.com/Duoasa/QuotaView/actions/runs/46276643670)，提交 `0154ce4b4510090384a20eaef47dee888bdc2258` |
| ZIP EdDSA | `i+VPQDj9lp/MVDpBn8HCeVGD5xuttc8BVGE8Z/zsocSiYhWIHNqtTFh/D7fokTFSqYjEGMIC2Y4y3bWdMB/VCQ==` |
| 回滚 | [0.9.9 Build 2](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.2)，内部 284，标签 `v0.9.9-build.2`，提交 `90193c8581f1d4ca8e84d6c39089c1daec239736`。上版 ZIP 已独立回下载核对 |

### macOS 0.9.9 Build 2

| 项目 | 发布证据 |
|---|---|
| 版本 | [0.9.9 Build 2](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.2)，内部 284，2026-11-28 发布（UTC） |
| 源码 | `v0.9.9-build.2`，提交 `90193c8581f1d4ca8e84d6c39089c1daec239736`，[发布 PR](https://github.com/Duoasa/QuotaView/pull/161)。324 个冻结构建输入均与标签一致。合并提交 `30c1a7ce55fc23354392500330feeb21f1919f5f` 的 [main CI](https://github.com/Duoasa/QuotaView/actions/runs/46126079874) 通过 |
| 资产 | [QuotaView-v0.9.9-build.2.zip](https://github.com/Duoasa/QuotaView/releases/download/v0.9.9-build.2/QuotaView-v0.9.9-build.2.zip)，34,538,949 字节，SHA-256 `4d97029ec21d65e51da4d5b68101b6c1558ad3dc9058b5841aeaa0b7ab9dc8e9`，公开回下载逐字节一致 |
| 验证 | XCTest 899 项，888 项通过，11 项按条件跳过，0 项失败。44 项问答契约通过。[PR CI](https://github.com/Duoasa/QuotaView/actions/runs/46124470892) |
| 兼容性 | macOS 14+。App、Widget、Core、Hook 和 Sparkle 均包含 Intel 与 Apple 芯片架构。解压包隔离启动 15 秒，已核对实际加载路径 |
| 签名与公证 | Developer ID Application: Chenchen Xu (BUUH229D5Q)。Apple Accepted，公证 ID `7ee99f51-435b-4a66-8f22-ed52d2fb185f`。公开包通过签名、Staple、Gatekeeper 和 EdDSA 检查 |
| 更新渠道 | GitHub 与 [Sparkle](https://duoasa.github.io/QuotaView/appcast.xml) 已发布。更新序列为 284 / 281 / 238。正式 Build 1 的 Sparkle 查询选中 284，Build 2 查询返回已是最新版。两次查询均使用隔离副本 |
| 更新源验证 | 线上 Feed 与其指向的 ZIP 均通过 Build 1 和 Build 2 的内置公钥验签。Feed SHA-256 `b84c8eb142185740c622852742d1a7d30408d112e8c56c2f3ea2ebbb3f84dede`，[Pages 部署](https://github.com/Duoasa/QuotaView/actions/runs/46126640555)，提交 `13338bc6ccdefed75f94a13f2d8c5461ffd1f0ce` |
| ZIP EdDSA | `BSZnhcganMEhJByY3j+j8l7jACmcavTOAnnz+uGtU0lT5bIQR5GBrQBWW5G0xIDEpZArCX34wCAWfvwH993RDw==` |
| 回滚 | [0.9.9 Build 1](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.1)，内部 281，标签 `v0.9.9-build.1`，发布提交 `b0afb04f4cdb4b6621f6c962a68ce9afd2f9983f`。原 ZIP 已再次回下载核对 |

### macOS 0.9.9 Build 1

| 项目 | 发布证据 |
|---|---|
| 版本 | 0.9.9 Build 1（内部 281），[GitHub Stable Release](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.1) |
| 源码 | `v0.9.9-build.1`，发布提交 `b0afb04f4cdb4b6621f6c962a68ce9afd2f9983f`，[PR #158](https://github.com/Duoasa/QuotaView/pull/158)；322 个冻结构建输入已核对 |
| 资产 | [QuotaView-v0.9.9-build.1.zip](https://github.com/Duoasa/QuotaView/releases/download/v0.9.9-build.1/QuotaView-v0.9.9-build.1.zip)，34,493,734 字节，SHA-256 `694a215b967a5f065855e8cddb5f545260cbb4636cfeaec7a72e584ce861fdb0`；公开回下载逐字节一致 |
| 兼容性 | macOS 14+，App、Widget、Core、Hook、Sparkle 均为 arm64 和 x86_64。隔离启动 15 秒并核对解压包的动态库路径 |
| 签名与公证 | Developer ID Application: Chenchen Xu (BUUH229D5Q)；Apple Accepted，公证 ID `667f8f4d-99ba-4d8a-8e0c-cb42819a4d89`。本地与回下载包的签名、公证票据和 Gatekeeper 检查通过 |
| 验证 | 隔离 XCTest 共 896 项，跳过 11，失败 0；44 项问答契约通过。[PR CI](https://github.com/Duoasa/QuotaView/actions/runs/46004893009)、[发布 main CI](https://github.com/Duoasa/QuotaView/actions/runs/46005533474) 通过 |
| 自动更新 | [线上签名 appcast](https://duoasa.github.io/QuotaView/appcast.xml)，序列 281 / 238 / 189。ZIP 和线上 Feed 均通过 EdDSA 验签。[Pages 部署](https://github.com/Duoasa/QuotaView/actions/runs/46006673608)，提交 `cbf59fd7da2a097f80ae4cdf3ceb713dfc7ff410` |
| Feed SHA-256 | `3e5546310a13ec2912f0d77b0b8f0118881e54d7380373f1565c477b69396c7a` |
| ZIP EdDSA | `u3uwreHrH73szHrmqaCZKQimAW2i7nR0bRzH+BKqRKKqwmMwKRbgDrccgurEYxSuvjOBqEpDCMKECQ4WUYZlCw==` |
| 回滚 | [0.9.7 Build 1](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.7-build.1)，内部 238，标签 `v0.9.7-build.1`。本次再次回下载并核对原 ZIP 的 SHA-256 |

### macOS 0.9.7 Build 1


发布标签 `v0.9.7-build.1`，提交 `8109feb4dffaf6087692aa77e8ff412adcc7892e`，ZIP 的 SHA-256 为 `8d16a373952774a9b205b24b5c460e167d22c9f4c57ee0adfbce94d04988cb91`。发布时已核验公证、Universal 架构、解压启动与公开下载。[完整发布证据](docs/archive/2026-11-26/VERSION_HISTORY.md#macos-097-build-1)

<a id="macos-093-build-1上一-macos-稳定版--回滚基线"></a>

### macOS 0.9.3 Build 1（历史版本）

发布标签 `v0.9.3-build.1`，提交 `f0ee1ceb4372ba1b4a9e1df3b38f842a17d37985`。作为 0.9.7 的回滚版本，其公开 ZIP 已回下载并核对原始摘要。[回滚版本证据](docs/archive/2026-11-26/VERSION_HISTORY.md#macos-093-build-1上一-macos-稳定版--回滚基线)

### Windows 0.8.3-win.13

Windows 版本沿用独立渠道。归档保存其发布资产、签名及当时的 Windows CI 记录。[Windows 发布证据](docs/archive/2026-11-26/VERSION_HISTORY.md#windows-083-win13)

## 历史规格引用

- <a id="041-build-1"></a>[0.4.1 Build 1](docs/archive/2026-11-26/VERSION_HISTORY.md#041-build-1)
- <a id="037-build-1"></a>[0.3.7 Build 1](docs/archive/2026-11-26/VERSION_HISTORY.md#037-build-1)
- <a id="036-build-2"></a>[0.3.6 Build 2](docs/archive/2026-11-26/VERSION_HISTORY.md#036-build-2)
- <a id="035-build-5"></a>[0.3.5 Build 5](docs/archive/2026-11-26/VERSION_HISTORY.md#035-build-5)
- <a id="032-build-1-preview-1"></a>[0.3.2 Build 1 Preview 1](docs/archive/2026-11-26/VERSION_HISTORY.md#032-build-1-preview-1)
- <a id="031-build-2"></a>[0.3.1 Build 2](docs/archive/2026-11-26/VERSION_HISTORY.md#031-build-2)
