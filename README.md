# MineKnowledge iOS

「MineKnowledge Fake」启动后进入「问答 → 不联网检索」。「资料、历史、设置、问答」共用一条系统底栏。蓝灰色气泡标识「问答」，默认位于最右端。在「设置 → 通用 → 问答入口位置」选择偏左或偏右，立即生效，下次启动沿用。切换标签会保留各页的导航位置。

- **资料**　在「文档」分组、导入 PDF 或文件夹，然后切到「向量库」点「＋」，选择资料建库。
- **问答**　选择「不联网检索」查找本机原文，或选择「联网问答」后点向量库开始多轮对话。切换模式不会发送草稿。点击检索结果或回答引用可定位到 PDF 高亮处。
- **历史**　查看已保存的检索快照，或打开之前的会话继续提问。
- **设置**　调整问答入口位置，管理三方模型与向量化模型，查看核心版本。

工程以 iOS 27.0 为最低版本，使用 Xcode 27.1、Swift 6.4 和 Swift 6 语言模式。iPhone 和 Apple Silicon 模拟器均链接 arm64 切片。

## 本地运行

工程与本地 `AppModules` 包都精确依赖公开 mk-core 的 `v0.2.0-rc.2`，产品为 `MKCoreFake`。Xcode 使用已提交的 `Package.resolved`，首次构建从公开 Release 下载 XCFramework。

```bash
scripts/check-page-boundary.py
xcodebuild -project MineKnowledge.xcodeproj -scheme 'MineKnowledge Fake' \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0' \
  -derivedDataPath "$TMPDIR/mk-ios-derived" -onlyUsePackageVersionsFromResolvedFile \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
  CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= test
```

在 Xcode 中打开 `MineKnowledge.xcodeproj`，选择共享的 `MineKnowledge Fake` scheme。Fake 的 bundle identifier 为 `com.mineknowledge.ios.fake`。Xcode 可选读取已忽略的 `Config/Signing.local.xcconfig`，模拟器和 CI 使用 Xcode 本地 ad hoc 签名，让 App 宿主里的 Keychain 测试获得系统授权。该签名无需开发者账号、证书或描述文件。

本地命令将 DerivedData 放在系统临时目录，避免 iCloud 同步为 `~/Documents` 下的构建产物添加影响签名的扩展属性。切换签名方式时请使用干净的 DerivedData。

推送和 PR 运行单元测试与两项 UI 冒烟测试。完整的系统文件选择器、问答、历史和模型切换测试由 `ios-ui-full` 运行；将草稿 PR 标记为待评审时会测试该提交，也可手动选择提交所在分支运行。完整结果包包含 XCTest 截图。

新版导航见 [界面方案与执行计划](docs/design/2026-12-12-ios-navigation.md)。此前的真机验证见 [B1b 验收交接说明](docs/handoff/B1b-acceptance.md)。

## 工程边界

- `App/` 管理 Core 生命周期，创建适配器并调用 `openCore`。
- `AppModules/Sources/MKCoreAdapters/` 保存不依赖 SwiftUI 的平台基础代码。包含安全作用域文件和文件夹、书签、Keychain、前台任务调度以及流包装。
- `AppModules/Sources/MKPages/` 保存 SwiftUI 页面及包含状态码文案的中文 String Catalog。CI 检查页面引用 `openCore` 或具体适配器类型时失败。

Core 的私有数据位于 `Application Support/MineKnowledge`，缓存位于 `Caches/MineKnowledge`。整个 `data_dir` 已设置排除 iCloud 备份（api-v0 §2，用户 2026-12-08 确认）。从 iCloud 备份恢复后需重新导入 PDF 并重新向量化，对话和检索历史不会随备份恢复。正常启动使用持久化的 Fake 场景。UI 测试在独立目录运行公开夹具，使用单独的 Keychain 服务。

Fake 场景中的问答和连接测试使用夹具。真实 Core target 在 C1 接入。
