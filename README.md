# MineKnowledge iOS

「MineKnowledge」和「MineKnowledge Fake」启动后进入「问答 → 不联网检索」。「资料、历史、设置、问答」共用一条系统底栏。蓝灰色气泡标识「问答」，默认位于最右端。在「设置 → 通用 → 问答入口位置」选择偏左或偏右，立即生效，下次启动沿用。切换标签会保留各页的导航位置。

- **资料**　在「文档」分组、导入 PDF 或文件夹，然后切到「向量库」点「＋」，选择资料建库。
- **问答**　选择「不联网检索」查找本机原文，或选择「联网问答」后点向量库开始多轮对话。切换模式不会发送草稿。点击检索结果或回答引用可定位到 PDF 高亮处。
- **历史**　查看已保存的检索快照，或打开之前的会话继续提问。
- **设置**　调整问答入口位置，管理三方模型与向量化模型，查看核心版本。

工程以 iOS 27.0 为最低版本，使用 Xcode 27.1、Swift 6.4 和 Swift 6 语言模式。iPhone 和 Apple Silicon 模拟器均链接 arm64 切片。

## 运行和验证

直接打开 `MineKnowledge.xcodeproj`。主工程和 `AppModules/Package.swift` 均精确依赖远端 mk-core `0.3.0`。Xcode 和 SwiftPM 分别维护 [工程锁](MineKnowledge.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) 和 [模块锁](AppModules/Package.resolved)，本版对应提交 `390c3ffff72134cc184973d0b137b8a6145c0dfa`。首次解析时 SwiftPM 下载并校验发布包。

| 共享方案 | SwiftPM 产品 | 原生库 | App 标识 |
| --- | --- | --- | --- |
| `MineKnowledge` | `MKCore` | `MKCore.xcframework` | `com.mineknowledge.ios` |
| `MineKnowledge Fake` | `MKCoreFake` | `MKCoreFake.xcframework` | `com.mineknowledge.ios.fake` |

真实版在 Debug 和 Release 中定义 `MK_REAL_CORE`，启动时传 `fake: nil`，加载真实版厂商目录。Fake 使用原有测试场景。两个产品的 Swift 模块名和版本号相同。检查构建日志的 `ProcessXCFramework` 和链接参数就能判断使用了哪个产品。

`AppModules/Real/` 下的两个相对符号链接让两组 SwiftPM target 共用 `Sources/` 中的源码和资源。真实版使用 `MKRealCoreAdapters` 和 `MKRealPages`，Fake 及测试使用 `MKCoreAdapters` 和 `MKPages`，每组只依赖对应的 Core 产品。编辑页面时只需修改 `Sources/`。

```bash
scripts/check-page-boundary.py
scripts/check-core-products.py
swift package --package-path AppModules --force-resolved-versions resolve
xcodebuild -project MineKnowledge.xcodeproj -scheme MineKnowledge \
  -destination 'generic/platform=iOS' -derivedDataPath "$TMPDIR/mk-ios-real" \
  -packageAuthorizationProvider netrc -onlyUsePackageVersionsFromResolvedFile build
xcodebuild -project MineKnowledge.xcodeproj -scheme 'MineKnowledge Fake' \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0' \
  -derivedDataPath "$TMPDIR/mk-ios-fake" -packageAuthorizationProvider netrc \
  -onlyUsePackageVersionsFromResolvedFile -parallel-testing-enabled NO \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= test
```

真机签名团队可写入已忽略的 `Config/Signing.local.xcconfig`。仅验证真实版模拟器构建时，将目标换为 `generic/platform=iOS Simulator`。模拟器测试使用 ad hoc 签名，让 App 宿主里的 Keychain 测试获得系统授权。Fake 使用独立场景，测试不会调用在线厂商。

升级版本时同步修改工程和模块清单，再运行 `xcodebuild -resolvePackageDependencies -project MineKnowledge.xcodeproj -scheme MineKnowledge -packageAuthorizationProvider netrc` 和 `swift package --package-path AppModules resolve`，核对两份锁与远端标签的提交。预发布联调工具 `scripts/prepare-local-core.py` 仅生成独立的开发工程，正式构建和回归直接使用主工程。

本地命令将 DerivedData 放在系统临时目录，避免 iCloud 同步为 `~/Documents` 下的构建产物添加影响签名的扩展属性。切换签名方式时请使用干净的 DerivedData。

推送和 PR 先构建真实版模拟器目标，再运行 Fake 单元测试与两项 UI 冒烟测试。完整的系统文件选择器、问答、历史和模型切换测试由 `ios-ui-full` 运行。将草稿 PR 标记为待评审时会测试该提交，也可手动选择提交所在分支运行。

`ios-ui-full` 的作业时限为 90 分钟。运行页分步显示真实版构建、Fake 与测试构建、模拟器启动和完整测试的耗时。测试步骤记录 XCTest 启动、收尾和各套件耗时，逐项显示仓库中声明的测试类名、方法名、结果和耗时，标出失败用例并汇总失败和跳过的用例数。套件报告的失败次数可能包含同一用例的多条断言。

如果完整测试命令在首条 XCTest 套件或用例记录前失败，计时脚本会显示退出码，并按诊断特征标为模拟器连接、测试进程启动或其他执行错误。退出码本身不用于推断原因。

完整回归在启动模拟器前会关闭并清除目标模拟器状态，再启动同一台 iPhone 17 模拟器，避免复用上一轮运行的残留状态。

计时脚本不转发原始断言、路径或诊断内容。无论测试成功还是失败，工作流都不上传 `.xcresult` 结果包或 XCTest 截图。

新版导航见 [界面方案与执行计划](docs/design/2026-12-12-ios-navigation.md)。此前的真机验证见 [B1b 验收交接说明](docs/handoff/B1b-acceptance.md)。

## 工程边界

- `App/` 管理 Core 生命周期，创建适配器并调用 `openCore`。
- `AppModules/Sources/MKCoreAdapters/` 保存不依赖 SwiftUI 的平台基础代码。包含安全作用域文件和文件夹、书签、Keychain、前台任务调度以及流包装。
- `AppModules/Sources/MKPages/` 保存 SwiftUI 页面及包含状态码文案的中文 String Catalog。CI 检查页面引用 `openCore` 或具体适配器类型时失败。

真实版在 Application Support 和 Caches 下分别使用 `MineKnowledge-Real`。Fake 继续使用原来的 `MineKnowledge`。Core 数据目录和厂商配置目录均排除 iCloud 备份。从备份恢复后需要重新导入 PDF 并向量化，对话和检索历史不会随备份恢复。

真实版、Fake 和 UI 测试分别使用独立的厂商配置和 Keychain 服务。真实版首次使用时请在「设置 → 三方模型」中保存密钥，选择默认模型。联网问答在首次授权后，将新问题、当前会话的历史和检索到的片段发给所选厂商。真实版的连接测试也会联网。
