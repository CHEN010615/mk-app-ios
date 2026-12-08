# MineKnowledge iOS

`MineKnowledge Fake` 支持 PDF 导入与分组、向量库、不联网检索、带引用的对话和历史记录。点检索结果或对话引用可在 PDF 中定位原文。齿轮入口管理模型和厂商，并显示当前 Core 版本。工程以 iOS 27.0 为最低版本，使用 Xcode 27.1、Swift 6.4 和 Swift 6 语言模式。iPhone 和 Apple Silicon 模拟器均链接 arm64 切片。

## 本地运行

工程与本地 `AppModules` 包都精确依赖公开 mk-core 的 `v0.2.0-rc.1`，产品为 `MKCoreFake`。Xcode 使用已提交的 `Package.resolved`，首次构建从公开 Release 下载 XCFramework。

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

真机验证结果和复验决定见 [B1b 验收交接说明](docs/handoff/B1b-acceptance.md)。导入、建库、检索与 PDF 定位、多轮问答、删除后的历史、模型切换及失败状态码的图片见 [模拟器截图索引](docs/verification/b1b/README.md)。

## 工程边界

- `App/` 管理 Core 生命周期，创建适配器并调用 `openCore`。
- `AppModules/Sources/MKCoreAdapters/` 保存不依赖 SwiftUI 的平台基础代码。包含安全作用域文件和文件夹、书签、Keychain、前台任务调度以及流包装。
- `AppModules/Sources/MKPages/` 保存 SwiftUI 页面及包含状态码文案的中文 String Catalog。CI 检查页面引用 `openCore` 或具体适配器类型时失败。

Core 的私有数据位于 `Application Support/MineKnowledge`，缓存位于 `Caches/MineKnowledge`。整个 `data_dir` 已设置排除 iCloud 备份（api-v0 §2，用户 2026-12-08 确认）。从 iCloud 备份恢复后需重新导入 PDF 并重新向量化，对话和检索历史不会随备份恢复。正常启动使用持久化的 Fake 场景。UI 测试在独立目录运行公开夹具，使用单独的 Keychain 服务。

Fake 场景中的问答和连接测试使用夹具。真实 Core target 在 C1 接入。
