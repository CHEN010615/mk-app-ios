# MineKnowledge iOS

当前工程提供 `MineKnowledge Fake` App 和启动冒烟测试。App 打开 Fake Core 后显示由 Core 返回的版本。工程以 iOS 27.0 为最低版本，使用 Xcode 27.1、Swift 6.4 和 Swift 6 语言模式。iPhone 和 Apple Silicon 模拟器均链接 arm64 切片。

## 本地运行

工程与本地 `AppModules` 包都精确依赖公开 mk-core 的 `v0.2.0-rc.1`，产品为 `MKCoreFake`。Xcode 使用已提交的 `Package.resolved`，首次构建从公开 Release 下载 XCFramework。

```bash
scripts/check-page-boundary.py
xcodebuild -project MineKnowledge.xcodeproj -scheme 'MineKnowledge Fake' \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0' \
  -derivedDataPath DerivedData -onlyUsePackageVersionsFromResolvedFile \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
```

在 Xcode 中打开 `MineKnowledge.xcodeproj`，选择共享的 `MineKnowledge Fake` scheme。Fake 的 bundle identifier 为 `com.mineknowledge.ios.fake`。Xcode 可选读取已忽略的 `Config/Signing.local.xcconfig`，模拟器 CI 使用无开发签名构建。

## 工程边界

- `App/` 管理 Core 生命周期，创建适配器并调用 `openCore`。
- `AppModules/Sources/MKCoreAdapters/` 保存不依赖 SwiftUI 的平台基础代码。预发布启动仅接入空密钥目录、空后台调度和文件令牌查询的未找到响应。
- `AppModules/Sources/MKPages/` 保存 SwiftUI 页面及中文 String Catalog。CI 检查页面引用 `openCore` 或具体适配器类型时失败。

Core 的私有数据位于 `Application Support/MineKnowledge`，缓存位于 `Caches/MineKnowledge`。当前启动使用非持久化 Fake 场景，iCloud 备份策略待确认。

B1a 后续工作包括正式文件和 Keychain 适配器、流包装、前后台处理、状态码文案及其测试。B1b 负责完整页面和 PDFKit 验证。真实 Core target 在 C1 接入。
