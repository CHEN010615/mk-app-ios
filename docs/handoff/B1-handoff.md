# B1 交接：mk-app-ios（iOS App，对着 Fake 版 core 开发）

- 交接日期：2026-12-07
- 角色：编排者 → iOS 开发智能体
- 本文是任务的交接文档，原件是整合仓库里的 `../MineKnowledge/docs/plans/tasks/B1-ios-app.md`；两者不一致时以原件为准，并告诉编排者。
- **先读 [`AGENTS.md`](../../AGENTS.md)**：开发规范，以及“必须严格按 mk-core 的对外接口开发”的要求。本文不重复那里的规则。

## 1. 任务是什么

做 MineKnowledge 的 iOS App：用户把 PDF 导入，整理成文档和分组，挑文档建向量库，之后可以不联网检索，也可以用自己配置的三方大模型联网问答，每条检索结果和引用都能打开 PDF 并定位到原文。第一版只发布 iPhone（iPad 以兼容模式运行），只有中文界面，最低 iOS 27.0，自用或 TestFlight 分发。功能和规则见 `../MineKnowledge/docs/v1-scope.md`。

**App 只做界面和平台能力。** 所有业务规则（导入、去重、分块、检索、融合、对话、历史、模型下载和切换）都在 core 里，core 以 Swift 绑定的形式提供（`MKCore` 模块）。

B1 对着 **Fake 版 core**（`MKCoreFake` product）开发：Fake 是一个有状态的完整实现，接口和真实版完全相同，只是 PDF 提取、向量化和问答用夹具代替，所以界面可以先做完。真实版 core 由别的任务提供，到 C1 阶段再切换，那时本工程会新增一个依赖 `MKCore` 的 target。**不要为真实版预先写代码或空壳。**

## 2. 依赖的 core 版本

| 项 | 值 |
|---|---|
| core 仓库 | `https://github.com/CHEN010615/mk-core`（公开） |
| 依赖的 tag | `0.2.0-rc.1`（`v0.2.0-rc.1`），SwiftPM `exact`，product `MKCoreFake` |
| 模块名 | `import MKCore` |
| 令牌 | SwiftPM 按 tag 下载公开 Release 附件，不需要令牌 |

已验证的接入方式（编排者 2026-12-07 在 Xcode 27.1、iOS 27.1 模拟器上验证）：

- `openCore(config:secretStore:backgroundScheduler:sourceResolver:)` 是 `async throws`，返回 `Core`。`CoreConfig(dataDir:cacheDir:device:fake:)`，`DeviceProfile(maxThreads:memoryBudgetMb:embedBatchSize:)`，`FakeOptions(scenario:speed:persist:)`；场景名 `default`、`empty`、`errors`、`large`。
- 从 `Core` 取各服务：`documents()`、`groups()`、`libraries()`、`jobs()`、`chats()`、`history()`、`providers()`、`embeddingModels()`。
- 适配器的错误：`throw AdapterError.Failure(code: 40400)`（适配器只用 6 个状态码：40400、40301、50303、50302、50001、50000）；core 的错误：`catch CoreError.Failure(let status)`，读 `status.code` 和 `status.retryable`。
- `default` 场景实测：`coreVersion()` 是 `0.2.0`；20 个文档，第一页取 10 个；第一个文档的向量化状态码是 10100（排队中）；两个向量库的状态码是 10200（向量化中）和 20000（就绪）；查询不存在的文档 ID 抛出 40400，`retryable` 为 false。

## 3. 当前进度（分支 `feat/b1a-foundation`）

已完成：

- Xcode 工程和 `MineKnowledge Fake` App target、共享 scheme（bundle id `com.mineknowledge.ios.fake`）；工程与本地 `AppModules` 包都精确依赖 core `0.2.0-rc.1`。
- `AppModules` 本地包：`MKCoreAdapters`（目前只有启动用的 `BootstrapAdapters`）和 `MKPages`（目前只有 `LaunchPage` 和中文 String Catalog）。
- `scripts/check-page-boundary.py`：页面模块引用 `openCore` 或 `BootstrapAdapters` 时 CI 失败。
- 启动冒烟测试（`Tests/LaunchSmokeTests.swift`）；`.github/workflows/ci.yml` 在 `xcode-27` runner 上跑边界检查和模拟器测试（不签名）。
- `.gitignore` 忽略本机签名配置和私密记录。

**还没做的（B1 的剩余部分）：**

- B1a：5 个正式的平台适配器、流的包装、前后台处理、状态码到文案的映射及其测试（见 §5）。
- B1b：全部页面和 PDF 阅读（见 §6）。
- 页面边界检查现在只认 `openCore` 和 `BootstrapAdapters` 两个名字。**换成正式适配器后，要把正式适配器的具体类型名也加进检查**，并证明检查能发现违规（故意在页面里加一行，检查失败；再删掉）。

## 4. 开工前要处理的事

1. **`data_dir` 排除 iCloud 备份（用户 2026-12-08 已决定）**：整个 `data_dir`（`Application Support/MineKnowledge`）设置 `isExcludedFromBackup`，依据 api-v0 §2。原因：目录里有模型（约 0.6 GB）、索引和 PDF 副本，合计会超过 2 GB，普通用户的免费 iCloud 只有 5 GB。换机或恢复备份后需要重新导入 PDF 和重新向量化，对话和检索历史丢失，这在第一版自用和 TestFlight 阶段可接受。实现见 `B1b-acceptance-review.md` §E.2 第 4 项。
2. 签名：团队 ID 只放在被忽略的 `Config/Signing.local.xcconfig`（已有规则），不提交。

## 5. B1a：基础层

### 5.1 平台适配器（`../MineKnowledge/docs/api-v0.md` §13.1～§13.3 的 iOS 列）

| 适配器 | 要点 |
|---|---|
| `FileSource` | `UIDocumentPickerViewController`（`asCopy: false`）的安全作用域 URL；第一次 `read` 时 `startAccessingSecurityScopedResource()`，用 `NSFileCoordinator` 读（会触发 iCloud 下载）；`finish()` 时停止访问；**每个来源恰好 `finish()` 一次**，包括读取失败和取消的情况 |
| `FolderSource` | 选择文件夹的安全作用域 URL，`FileManager.enumerator` 递归枚举 PDF；未下载的 iCloud 占位文件（`.名称.pdf.icloud`）按 `名称.pdf` 列出；子文件的访问依赖文件夹的安全作用域，所以文件夹最后 `finish()` |
| `SourceResolver` | `persistent_token` 返回 `bookmarkData()` 的 Base64；`resolve_*` 用 `URL(resolvingBookmarkData:bookmarkDataIsStale:)` 还原，失效时返回 40301；`release` 释放 |
| `SecretStore` | Keychain，`kSecClassGenericPassword`，`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`，不同步 iCloud；首次解锁前返回 50302；键名以 `mk.` 开头；`list_keys` 只列 core 写入的键 |
| `BackgroundScheduler` | 第一版空实现，直接返回成功（v1-scope §3.7） |

适配器是跨语言边界：系统 API 的错误在这里映射一次，只返回 `AdapterError.Failure(code:)`，**不带任何描述文字**，不吞掉，不返回空结果。

### 5.2 流的包装

把 `AnswerStream`、`JobStream`、`ChangeStream` 包装成 `AsyncThrowingStream`，页面只看到 Swift 习惯的 API。规则见 `AGENTS.md` §2 第 7 条（释放不等于取消）。

### 5.3 前后台（api-v0 §10.3）

- `openCore` 之后调用一次 `jobs().enterForeground()`；回到前台时也调用。
- 进入后台时，在 `beginBackgroundTask` 里等待 `jobs().enterBackground()` 返回，再结束后台任务。
- 后台时间到期的回调里调用 `suspendStreams()`（正在生成的回答以状态码 50401 保存）。
- 向量化、模型下载、模型切换任务运行期间（状态码 10200）设置 `isIdleTimerDisabled = true`，没有运行中的这类任务时恢复。

### 5.4 状态码和文案

- 一处集中映射：状态码 → 文案。文案取 `../MineKnowledge/docs/status-codes.md` 第 2 节的“App 文案（建议）”，可以改写。
- 不认识的状态码按回退规则处理（`AGENTS.md` §2 第 5 条）。

### 5.5 B1a 的测试

- 适配器：`FileSource` 读完、读取失败、取消时都恰好 `finish()` 一次；`SecretStore` 的增删查和 `list_keys` 只列 `mk.` 开头的键；书签失效返回 40301。
- 流包装：页面释放时没有调用 `cancel()`；`next()` 返回 `None` 后包装正常结束。
- 状态码文案：`status-codes.md` 第 2 节的每个码都有文案；不认识的码（例如 40499、59900）按回退规则得到通用文案。
- 页面边界检查：故意违规时检查失败。

## 6. B1b：页面

`../MineKnowledge/docs/v1-scope.md` §6.3 列出的全部页面：

| 页面 | 要点 |
|---|---|
| 导入 | 多选文件或选文件夹；目标分组；进度；结果按状态码分成已导入（20000）、已存在跳过（20800）、失败（4xxxx/5xxxx，带原因文案）、需要重新选择（41000）、未处理（49901）；可取消 |
| 文档与分组 | 按分组浏览（文档列表分页，api-v0 §1.7）、改名、移动、删除；分组的新建、改名、删除；“未分组”不能删除或改名 |
| 向量库 | 建库（选文档或分组）、增删成员、状态（空 20400 / 就绪 20000 / 向量化中 10200 带进度 / 部分失败 20600）、失败文档和重试、首次下载模型的进度 |
| 不联网检索 | 选库、输入、结果列表（文档名、页码、片段、关键词高亮用 `highlights` 的 UTF-16 范围）；`coverage.semantic_docs < total_docs` 时按“模型是否已下载”区分提示“本次未完整使用语义检索”或“部分文档仍在向量化” |
| 对话 | 新建（选库）、首次联网提示（40302 时显示）、流式显示、停止、换模型、改名、引用点击后打开 PDF 定位；向量库已删除时只读（40303） |
| 历史记录 | 对话和检索混排、分页、打开、删除；已删除文档的片段显示“文档已删除”占位 |
| 设置 | 三方模型：内置和自定义厂商、API Key（只存 Keychain）、模型、测试连接（显示状态码文案和延迟）、默认模型；向量化模型：目录、下载进度、切换（开始前提示下载量和空间）、取消 |
| PDF 阅读 | PDFKit 渲染；跳到命中页并用 core 返回的 `rects`（PDF 用户空间，api-v0 §6.3）叠加高亮；**不用 PDFKit 自己提取的文字去匹配**；覆盖示例 PDF 里旋转 90 度、裁剪框原点不为 0、跨多行的片段 |

## 7. 容易踩的坑

- 一个 target 只能依赖 `MKCore` 和 `MKCoreFake` 之一，两者导出相同的 C 符号。
- UniFFI 的 async 方法不可取消：取消 Swift `Task` 不会停止 core 里的工作，停止只能显式调用 `stop()`、`cancel()`、`cancel_job()`。
- 状态记录不是 Swift 枚举，不能穷举 `switch`；按状态码判断，`default` 分支走回退文案。
- Swift 6 严格并发：适配器的回调可能在任意线程被 core 调用，实现要满足 `Sendable`；不要用 `@unchecked Sendable` 绕过检查，确有必要时单独说明理由。
- Fake 的 `default` 场景有 20 个文档、2 个向量库、5 条历史、2 个已配置的厂商；`errors` 场景里每个失败状态码都有触发方式；`large` 场景用来测分页和列表性能；用户自己选的 PDF 也能导入和打开，但检索结果的高亮位置只对 Fake 自带的示例 PDF 有意义。

## 8. 完成标准

| 检查 | B1a | B1b |
|---|---|---|
| 构建 | `xcodebuild` 构建 `MineKnowledge Fake`（iOS 27.0 模拟器）通过，0 个警告 | 同左 |
| 测试 | §5.5 的测试全部通过 | 页面的关键交互有 UI 测试或快照测试（导入、建库、检索、对话、PDF 高亮各至少一个） |
| 页面不接触实现 | CI 检查通过，并证明它能发现违规 | 同左 |
| 状态码 | 文案覆盖 `status-codes.md` 第 2 节全部码 | Fake 的 `errors` 场景下，每个失败状态码在界面上都显示对应文案（附截图） |
| 流程 | — | Fake target 在模拟器上走完 v1-scope §4 的全部流程（导入含重复、加密、扫描版、文件夹 → 建库 → 不联网检索 → 联网多轮问答 → 删除文档后的历史 → 切换向量化模型），每个流程附截图或录屏 |
| CI | GitHub Actions（`xcode-27` runner）在 PR 上构建和测试通过 | 同左 |
| 防御写法 | 按 `AGENTS.md` §4 的关键词自查，PR 描述列出保留的每一处和理由 | 同左 |

## 9. 怎么交付

- 在当前分支 `feat/b1a-foundation` 上继续完成 B1a，开 PR 到 `main`；B1b 另开分支 `feat/b1b-pages`。
- PR 描述（交接说明）写：做了什么、改了哪些文件、**实际运行的命令和结果**（没运行的写“未验证”）、依赖的 core 版本、§4 两项的处理、**接口问题**（缺字段、行为不清楚的地方，按 `AGENTS.md` §2 第 3 条处理）。
- **不自己合并。** 编排者验收通过后才合并；验收的修改意见在同一个分支上继续提交。
- 提交作者用 GitHub noreply 邮箱（`AGENTS.md` §6）。仓库是公开的，推送前检查暂存区（`AGENTS.md` §7）。
