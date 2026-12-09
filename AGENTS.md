# AGENTS.md（mk-app-ios）

本文件是在 `mk-app-ios` 里工作的智能体和人必须遵守的开发规范。它在 MineKnowledge 整合仓库的 `AGENTS.md` 之上，只补充本仓库特有的内容，不改写那份规则；两者冲突时，用户在对话里的明确要求优先，其次是离文件最近的 `AGENTS.md`。

**开工前先读这三样，读完再动手：**

1. 本文件。
2. 交接文档 [`docs/handoff/B1-handoff.md`](docs/handoff/B1-handoff.md)：任务范围、当前进度、要做的事和完成标准。
3. 整合仓库的设计文档，在本机的同级目录 `../MineKnowledge/`（私有仓库，只读）：
   - `AGENTS.md`（全局开发规范，特别是 §1 归属、§2 协作流程、§3 不写防御性代码、§3.7 状态码）；
   - `docs/api-v0.md`（core 对外接口的语义，iOS 重点读 §1.4 流、§1.6 `Status`、§1.8 向前兼容、§10.3 前后台、§13 平台适配器、§14 Fake 版）；
   - `docs/status-codes.md`（状态码表）、`docs/v1-scope.md`（功能和规则）、`docs/architecture.md` §5.5；
   - `docs/plans/tasks/B1-ios-app.md`（B1 任务说明的原件）。

  读不到 `../MineKnowledge/` 时停下来告诉用户，不要凭记忆或猜测开发。

## 1. 归属和范围

1. **只改 `mk-app-ios`。** 不修改 `mk-core`、`MineKnowledge` 或任何其他仓库；发现它们有问题，写进 PR 描述的“接口问题”或交接说明，由编排者处理，不顺手修，也不在 App 里绕过。
2. **不写 core 的业务逻辑。** 导入、去重、分块、检索、融合、对话、历史、模型下载和切换、任务队列全部在 core 里。App 只做界面、平台适配器和把 core 的结果显示出来。
3. 第一版只做 iPhone、只有中文界面、最低 iOS 27.0；Xcode 27.1，Swift 6.4，Swift 6 语言模式（严格并发）。
4. 不添加第三方依赖，除非用户或编排者明确同意；系统框架（SwiftUI、PDFKit、Security 等）可以直接用。

## 2. 必须严格按 mk-core 的对外接口开发

core 的对外接口是 App 唯一的依据。**接口以两份东西为准：**

- **编译期的事实**：`mk-core` 发布 tag 里自动生成的 Swift 绑定（模块 `MKCore`，随 SwiftPM 的 `MKCoreFake` product 提供）。本工程依赖的 tag 写在 `Package.resolved` 和 README 里，当前是 `v0.2.0-rc.2`。
- **语义**：`../MineKnowledge/docs/api-v0.md` 和 `docs/status-codes.md`。

绑定和文档不一致、或文档没说清楚时：**停下来写下来问**（用户或编排者），不按猜测实现。

具体要求：

1. **只调用绑定里公开的类型和方法**。不读 core 的源码去利用内部行为，不依赖 Fake 的实现细节（延迟、随机性、夹具内容），不假设 Fake 和真实版的差别。同一份代码要能在 Fake 和以后的真实版 core 上都对。
2. **不绕过接口**：不直接读写 core 的 `data_dir`（`Application Support/MineKnowledge`）里的数据库和文件，唯一例外是接口返回的 PDF 路径（`pdf_file_path`）；不自己解析 PDF 去匹配片段位置，PDF 高亮只用 core 返回的 `rects`；不在 App 里重新计算 core 已经给出的结果（排序、覆盖数、状态、引用位置）。
3. **接口缺什么就报告，不绕过**。需要接口里没有的字段、方法或行为时，不要在 App 里模拟、拼凑或猜测；写进 PR 描述的“接口问题”（需要什么、为什么、你的建议），等编排者在 MineKnowledge 里提提案并评审。**评审通过之前，不要在代码里预先实现，也不写“等接口有了再启用”的分支。**
4. **状态是状态码，不是 Swift 枚举。** `Status { code, retryable }` 和各种状态记录（任务、导入、向量化、向量库、下载、对话轮次）都用数字状态码；按 `status.code` 判断，不能穷举 `switch`。每个可选数据字段只在文档写明的状态码下读取（例如导入结果的 `doc_id` 只在 20000 时有），读不到是 core 违反约定，用 `precondition` 报错，不补默认值。
5. **不认识的状态码按回退规则处理**：先按 `code / 100`（HTTP 状态）、再按第一位大类（1 未结束、2 成功、4 需要处理、5 出错）显示通用文案。**通用的“重试”按钮只看 `Status.retryable`**，App 不自己查表推断。用户主动取消或停止（49900、49901）不是出错，没有通用的“重试”按钮，但接口单独定义了由用户发起的操作，入口按接口规定的前置条件显示，**不看 `retryable`**：`retry_last` 在最后一轮状态码为 49900 或 4xxxx、5xxxx 时可用（重新生成），`retry_failed` 在向量库状态为 20600 时可用（失败的成员包括被取消的 49900）。依据 `../MineKnowledge/docs/status-codes.md` 第 1 节第 3 条。
6. **文案只在 App 里**，按状态码集中映射到 String Catalog（`MKPages` 的 `Localizable.xcstrings`），覆盖 `status-codes.md` 第 2 节的每个状态码。core 不传任何描述文字，App 也不显示、不记录第三方库或系统 API 的错误描述字符串。
7. **流**：把 `AnswerStream`、`JobStream`、`ChangeStream` 包装成 `AsyncThrowingStream`；包装层终止时**只释放流对象，不调用 `cancel()`**（释放不等于取消，core 里的工作照常进行）；要停止工作，显式调用 `stop()`、`cancel_job()` 等。同一个流对象不并发调用 `next()`。UniFFI 的 async 方法不可取消：取消 Swift `Task` 不会停止 core 里的工作。
8. **字符范围是 UTF-16**（检索高亮、引用范围），可以直接用于 `NSRange`，不要再按 `Character` 换算。
9. **核对版本**：升级 core 的 tag 时，更新 `Package.resolved`，重新跑全部检查；绑定里有改名或删除时按新接口改调用处，不留兼容壳。

## 3. 工程结构（不要打破）

- 页面视觉可参考同级仓库 `../MineKnowledge-legacy` 的提交 `e368fa4`，样式集中在 `iosApp/iosApp/UI/`。参考范围限于配色、排版、间距和控件外观。交互按当前设计文档实现，后台行为以当前 core 接口为准。
- `App/`：组合根，**唯一**调用 `openCore` 和创建适配器具体实例的地方，管理 Core 生命周期。
- `AppModules/Sources/MKCoreAdapters/`：不依赖 SwiftUI 的平台基础代码（5 个平台适配器、流的包装、状态码到文案的映射）。
- `AppModules/Sources/MKPages/`：SwiftUI 页面和中文 String Catalog。页面只依赖 core 生成的接口类型和 `MKCoreAdapters` 的包装，**不能引用 `openCore` 和适配器的具体类型**，`scripts/check-page-boundary.py` 在 CI 里检查，违规时 CI 失败。
- 当前只有 `MineKnowledge Fake` 这个 target（依赖 `MKCoreFake`）。真实版 target 等 core 发布真实版（`MKCore` product）后由编排者安排，现在不建空壳。一个 target 只能依赖一个 product。

## 4. 不写防御性代码（Swift 版）

遵守整合仓库 `AGENTS.md` §3。核心是：**快速失败，错误只在边界处理一次**。边界只有：平台适配器（系统 API 的错误映射成 `AdapterError.Failure(code:)`，只用 api-v0 §13 列出的 6 个状态码）、用户输入的校验（API Key、地址、名称等）、core 返回的错误（映射成状态码文案）。

- 不用 `try?` 吞掉失败；不用 `?.`、`?? 默认值` 去掩盖必有的值；不对必有值用 `!`，要么 `precondition`，要么在入口校验后用类型保证。
- 不 `catch` 之后只打日志继续；不把失败变成空数组、空字符串、`false`、默认值。
- 不为“以后可能”加开关、配置项、兼容分支、转发用的别名。
- 新增 `catch`、`try?`、`??`、重试、兜底分支之前，必须能回答：这里是边界吗？有能复现的失败和测试吗？有文档写明的约定吗？评审时按关键词检查：`try?`、`catch`、`??`、`!`、`fallback`、`legacy`、`retry`、`continue`、`description`、`localizedDescription`。
- **状态码和描述**（整合仓库 `AGENTS.md` §3.7）：适配器返回的错误只带状态码，不带描述文字；日志只记录状态码和不敏感的标识，不记录 API Key、文档正文、用户问题、文件路径；程序错误的断言（`precondition`、`fatalError` 里的原因）不在此限。

## 5. 命令和完成标准

日常调试可以使用已连接的开发用 iPhone，涉及 Keychain、iCloud 文件或后台行为时可在真机复测。

所有命令在仓库根目录运行。声明完成前，**实际运行**下面的命令，在 PR 描述里贴出命令和结果；没运行的项目写“未验证”和原因，不写“应该能通过”。

```bash
scripts/check-page-boundary.py
xcodebuild -project MineKnowledge.xcodeproj -scheme 'MineKnowledge Fake' \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0' \
  -derivedDataPath "$TMPDIR/mk-ios-derived" -onlyUsePackageVersionsFromResolvedFile \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
  CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= test
```

- **用 ad hoc 签名，不要用 `CODE_SIGNING_ALLOWED=NO`**：完全不签名的进程访问 Keychain 会失败（`-34018`），UI 测试进不了首页。
- **`-derivedDataPath` 放在 `~/Documents` 之外**（例如 `$TMPDIR`）：`~/Documents` 在开启 iCloud 同步时，文件会被加上扩展属性，CodeSign 报 `resource fork, Finder information, or similar detritus not allowed`。同一个目录里切换签名方式前也要清理（`rm -rf`）。CI 的 runner 上没有这个问题，仍可用 `DerivedData`。

- 构建 0 个警告；测试全部通过；测试失败时修代码，不改测试去迁就代码，不跳过。
- 不用 `--no-verify`、`|| true`、`@unchecked Sendable` 之类的手段让检查通过（确有必要时单独说明理由，由编排者评审）。
- GitHub Actions 在 PR 上通过。

## 6. 协作、提交和合并

1. 每个里程碑一个分支（例如 `feat/b1a-foundation`、`feat/b1b-pages`），不直接在 `main` 上开发；PR 描述就是交接说明：做了什么、改了哪些文件、实际运行的命令和结果、没做完或没验证的、依赖的 core 版本、**接口问题**。
2. **不自己合并。** PR 由编排者验收通过后才合并；验收提出的修改在同一个分支上继续提交。
3. 提交信息用 `类型: 说明`（`feat`、`fix`、`docs`、`refactor`、`test`、`chore`），一个提交只做一件事；不改与任务无关的代码，不做大范围格式化。
4. **提交作者必须用 GitHub 的 noreply 邮箱**，不要用本机 git 配置里的个人邮箱：`git -c user.name=<GitHub 用户名> -c user.email=<数字 ID>+<用户名>@users.noreply.github.com commit ...`。已有提交里用的是什么，照着用。

## 7. 安全：本仓库是公开的

- 本机签名配置使用被忽略的 `*.local.xcconfig`。签名团队 ID 与其他私密记录留在 `docs/private/` 或 `.local/`，令牌使用系统钥匙串或 GitHub Actions secrets。推送前检查暂存区。
- **不提交**：签名团队 ID、证书、描述文件（`*.mobileprovision`）、`.p8`/`.p12`/`.pem`、令牌、API Key、`.env`、`.DS_Store`、`xcuserdata/`、构建目录（`DerivedData/`、`.build/`）、本地构建的 core 产物（`Vendor/`）。
- 模拟器 CI 不使用开发者签名。发布前的 Fake XCFramework 由 `mk-core` 构建，本地产物和构建目录不提交。
- 不要把 `../MineKnowledge/`（私有）里的设计文档整份复制进本仓库；需要时在交接文档里引用路径。
