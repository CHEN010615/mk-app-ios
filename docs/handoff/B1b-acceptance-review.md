# B1b 验收复验报告（交给编排者评估）

**日期**：2026 年 12 月 8 日
**对象**：PR #2（`feat/b1b-pages`，提交 `137a38a`，依赖 `MKCoreFake v0.2.0-rc.1`）
**依据**：`docs/handoff/B1b-acceptance.md`（开发 agent 的交接说明）、整合仓 `docs/plans/2026-12-01-v1-remaining-work.md` §B1、`docs/plans/tasks/B1-ios-app.md` §6 完成标准
**复验者结论**：**建议合并**。有 2 个合并前要处理的文档和仓库问题，2 个需要编排者或用户决定的事项。

## 1. 复验结果

### 1.1 我在本机亲自运行的项目

| 项目 | 结果 |
| --- | --- |
| 模拟器完整测试：iPhone 17 / iOS 27.0，干净的 DerivedData，PR 说明里的 ad hoc 签名命令 | 通过 51/51，失败 0，跳过 0，编译警告 0。结果取自 `xcresulttool` 的汇总，与交接说明的 51 项一致 |
| `scripts/check-page-boundary.py` | 通过，退出码 0 |
| 边界检查的反例：临时在 `MKPages/LaunchPage.swift` 末尾加一行 `openCore(` | 脚本报 `LaunchPage.swift:86: openCore`，退出码 1。改动已还原，`git status` 与开始时一致 |
| 状态码文案覆盖：把 `status-codes.md` §2 的 52 个码逐个到 xcstrings 和 `StatusMessage.swift` 里查找 | 无缺失 |
| 防御写法关键词扫描（`App/`、`AppModules/Sources/`） | 见 §1.3 |
| PR #2 的 CI | `fake-ios` 两次、`fake-ios-full` 一次，均为 SUCCESS，对应 `137a38a` |

### 1.2 对照 B1 完成标准（任务说明 §6）

| 标准 | 判断 | 依据 |
| --- | --- | --- |
| 构建 0 警告 | 满足 | 我的重跑日志中 `warning:` 为 0 |
| 页面的关键交互有 UI 测试（导入、建库、检索、对话、PDF 高亮各至少一个） | 满足 | 51 项里 19 项 UI，另有单元与集成测试。具体用例名我没有逐一核对 |
| 页面不接触实现的 CI 检查，并证明能发现违规 | 满足 | 上表的反例 |
| 文案覆盖 status-codes.md §2 全部码 | 满足 | 52/52 |
| `errors` 场景下每个失败状态码在界面上显示对应文案（附截图） | 基本满足 | README 索引声称覆盖 43 个码，我核对了索引与文件目录一致（58 个文件）。其中一部分是「XCTest 快照」，不是真实页面，见 §3 |
| Fake target 走完 v1-scope §4 全部流程且每个流程附截图 | 基本满足 | 导入、建库、检索、多轮问答、删除文档后的历史、模型切换都有截图。我没有逐张查看画面内容 |
| GitHub Actions 在 PR 上通过 | 满足 | 见上表 |
| 防御写法自查，PR 描述列出保留的每一处和理由 | 部分满足 | PR 描述的「边界与错误处理审查」一节按类别说明，没有逐处列出 `??` 和 `catch` |

### 1.3 防御写法扫描细节

- 没有命中：`try?`、`localizedDescription`、`@unchecked`、`fallback`、`legacy`、`as!`。
- `??` 共 15 处。我只看了位置，判断都属于可选值的显示文案或编辑表单初值，例如 `SettingsProviderEditors.swift:26-32`、`SettingsProviders.swift:85,167,182`、`LibrariesPage.swift:167`、`SettingsEmbedding.swift:222-223`、`CollectionComponents.swift:122`。
- 适配器 `PickerSources.swift:57` 的 `existingHandle ?? FileHandle(...)` 是复用已打开的句柄。`:60` 的 `?? Data()`：`FileHandle.read` 在文件末尾返回 nil，这里是正常的读完，不是吞错。
- 我没有逐条审阅每个 `catch`。PR 描述说明各页面的 `catch` 都落到 `pageError` 显示。这一项建议编排者按 AGENTS.md §3.6 抽查。

### 1.4 前后台与隐私等行为（抽查）

- `App/MineKnowledgeApp.swift` 里有 `enterForeground`、`enterBackground`、`beginBackgroundTask`、`suspendStreams` 和 `isIdleTimerDisabled`，与任务说明 §3.3 对应。具体时序没有验证。
- 40302 在 `ConversationExecution.swift:120` 触发联网确认。40303 在 `ConversationPages.swift:255` 让对话只读。

## 2. 合并前要处理的问题

### 问题 1：AGENTS.md §5 的测试命令跑不通

- 命令里是 `CODE_SIGNING_ALLOWED=NO`。我按它运行，失败 8 项 UI 用例，现象是 App 没进入首页，找不到 `home.settings` 按钮和标签栏。
- 这与 PR 描述里的说明一致：完全禁用签名的进程访问 Keychain 会返回 `-34018`。我没有在日志里直接看到 `-34018`，这个原因是根据 PR 说明和现象推断的。
- 改用 PR 里的命令后全部通过：

```bash
xcodebuild -project MineKnowledge.xcodeproj -scheme 'MineKnowledge Fake' \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0' \
  -derivedDataPath DerivedData -onlyUsePackageVersionsFromResolvedFile \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
  CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= test
```

- 另一个发现：在同一个 `DerivedData` 里先做无签名构建、再做 ad hoc 签名构建，会报 `MKPages.bundle: resource fork, Finder information, or similar detritus not allowed`（CodeSign 失败）。换一个干净的 DerivedData 即可。
- **建议**：把 AGENTS.md §5 的命令改为上面这条，并注明切换签名方式时要清理 DerivedData。

### 问题 2：交接文件和规范改动还没有提交

开始复验时的工作区状态：

```
 M AGENTS.md
?? CLAUDE.md
?? docs/handoff/
```

- 验收提交 `137a38a` 不含这份交接说明，也不含 `docs/handoff/B1-handoff.md`。
- `AGENTS.md` 的改动是一次大改（+88 行），引用了 `docs/handoff/B1-handoff.md`。
- **建议**：由编排者决定这些文件是否进入 PR #2，或另开提交。提交时要遵守 AGENTS.md §6.4 的 noreply 邮箱作者规则，并检查暂存区没有私密信息（§7）。

## 3. 复验的局限

- **真机测试未重跑**。真机 4 项用例的结论只来自交接说明和两张证据图（`docs/handoff/B1b-evidence/` 下的 `iphone-offline-search.png`、`iphone-pdf-highlight.png`），我只确认文件存在，没有逐项核对。
- **截图画面没有逐张审阅**，我只核对了索引与文件目录一致。
- **部分状态码的证据是「XCTest 快照」**：由测试调用 Core 取得状态码，再用 App 的文案映射渲染，不是真实页面。其中包括 42300、50003、50302、40000、40300、40400、40901、42500、49901、40902、40303、40001、40402、40302、40101、49900、40301、50001、50303、41000。这些码在正常界面上无法触发，或需要测试适配器复现，这个做法合理，但它证明的是文案映射，不是页面布局。
- 真实 Core、真实模型下载、联网问答不在 B1 范围，留到 C1。

## 4. 需要编排者或用户决定的事项

### 事项 A：49900（已取消／已停止）的重试入口——整合仓文档自相矛盾

| 位置 | 内容 |
| --- | --- |
| `api-v0.md` §5.2（约第 323 行） | 用 `cancel_job` 取消向量化后，未完成的成员记为 49900，也可以用 `retry_failed` 重新开始 |
| `api-v0.md` §7.2（约第 485 行） | `retry_last` 可用于状态码为 49900 或 4xxxx、5xxxx 的最后一轮 |
| `status-codes.md` §2.3 | 49900 的 `retryable` 为「否」 |

- App 按 AGENTS.md §2.5 只看 `Status.retryable`，所以：
  - 若失败成员全是 49900，库详情不显示「重试失败任务」。
  - 用户停止回答后，保留的部分回答不显示「重新生成」。
- App 的行为符合规范，问题在接口约定。
- **复验者建议**：把 49900 的 `retryable` 改为 `true`。理由是它属于 4xxxx，不违反 api-v0 第 93 行「只有 4xxxx、5xxxx 可能为 true」的规则，也符合 `retryable` 的定义（原样重试是否可能成功）。这样 App 不需要改。
- 需要编排者在整合仓走提案，并同步 Fake 版 core。提案通过之前，App 不应预先实现（AGENTS.md §2.3）。
- 需要评估的副作用：改动影响所有读取 49900 的调用方，包括导入结果里的 49900（取消时已处理的文件）。49901（未处理）是否也该同步评估，由编排者判断。

### 事项 B：iCloud 备份范围——需要用户决定

- `api-v0.md` §2（约第 173 行）把 iOS 的 `Application Support/MineKnowledge` 列为「设置排除 iCloud 备份」。
- B1 任务说明 §1 第 2 项要求决定之前不设置排除，App 目前沿用系统默认备份行为。
- 这个目录同时含有不能重建的元数据和约 0.6 GB 的可重新下载模型。

| 选项 | 影响 |
| --- | --- |
| 保持默认 | 备份占用户 iCloud 空间，但元数据和模型都能随备份恢复 |
| 排除整个目录 | 与 api-v0 §2 一致，iCloud 占用小。换机或恢复备份后，不能重建的元数据丢失 |
| 只排除模型文件 | 元数据保留，空间也省下。需要 core 公开模型文件的位置，属于接口变更，由编排者协调 core，再由 iOS 设置备份属性 |

- **复验者倾向**：只排除模型文件。要等 core 增加接口，所以 B1 保持默认策略是可以接受的。

## 5. 建议的处理顺序

1. 编排者决定问题 2 里的文件如何提交，并修正 AGENTS.md §5 的测试命令（问题 1）。
2. 合并 PR #2。
3. 编排者处理事项 A 的提案，用户决定事项 B。
4. C1 阶段切换真实 Core 后，补充真机复测和真实环境下的截图。

---

# 编排者评估结论（2026-12-08）

**结论：B1b 验收通过，修改下面 §E.2 的四项后可以合并 PR #2。** 复验者的“建议合并”成立；我对事项 A 的处理建议和复验者不同（不改状态表，改 App），事项 B 用户已决定排除整个 `data_dir`（见 §E.3），也和复验者的倾向不同。

## E.1 我的独立复验

| 项目 | 结果 |
| --- | --- |
| PR #2 提交 `137a38a`，状态 | 开放，可合并；CI `fake-ios` 两次、`fake-ios-full` 一次都通过 |
| `scripts/check-page-boundary.py` | 通过 |
| 模拟器完整测试（iPhone 17 / iOS 27.0，ad hoc 签名，干净的 DerivedData） | **第一次完整运行 50/51 通过，1 项失败**：`CollectionUITests.testImportsFileAndSkipsDuplicate`，失败在 `Tests/CollectionUITests.swift:221`（“Failed to swipe up 'Browse View'”，找不到系统文件选择器里的列表）。**单独重跑这一项 3 次都通过。** 编译警告 0。这和复验者和 CI 的 51/51 不矛盾，说明这是一项**不稳定的测试**，见 §E.2 第 3 项 |
| 复验者报告的 `CODE_SIGNING_ALLOWED=NO` 失败 | 属实：`AGENTS.md` §5 的命令我写错了，已改（§E.2 第 1 项） |
| CodeSign 报 `resource fork, Finder information, or similar detritus not allowed` | **我在 `~/Documents` 下的新 worktree 里用工程内的 `DerivedData` 就复现了**，不只是“同一个 DerivedData 先后切换签名方式”。原因是 `~/Documents` 在开启 iCloud 同步时，文件会被加上扩展属性。把 `-derivedDataPath` 放到 `$TMPDIR` 后没有这个问题。CI 的 runner 上没有，不受影响 |
| 代码扫描（`App/`、`AppModules/Sources/`） | 没有 `try?`（扫描里唯一的命中是 `Entry?` 类型）、`localizedDescription`、`.description`、`fallback`、`legacy`；没有 `findString`、`PDFSelection` 之类（不用 PDFKit 提取的文字去匹配）；没有读写 core 的 `data_dir`（只有传给 `openCore` 的路径）；没有 SQLite 访问。`catch` 87 处：绝大多数落到 `pageError(error)`（把状态码交给界面显示）；`PickerSources.swift` 里 3 处 `catch` 返回 `nil`，分别对应接口约定允许为空的“文件大小未知”和“持久令牌做不到”，另一处映射成 40301，我认可 |
| 适配器错误码 | 只用 api-v0 §13 的 6 个状态码 |
| 页面里自己构造 `Status(...)` | `ImportPage.swift:181`（50001，`retryable: true`）、`PDFReaderPage.swift:36/40`（42200、42201）、`SettingsProviderEditors.swift:147/287`（40000）、`StatusMessage.swift:12`（50000）。这些是 App 自己的失败（选择文件失败、PDFKit 打不开、表单校验、未知错误），用同一套状态码词汇显示文案，可以接受；但 `retryable` 的值是 App 自己填的，**建议统一成一个构造函数，并让取值和 `status-codes.md` 的“可重试”列一致**（不阻塞合并） |

我没有重跑真机测试，也没有逐张看截图，沿用复验者的结论：真机 4 项用例的证据是 PR 里的两张图和交接说明。**这些真机测试对着的是 Fake core**，只证明 App 在真机上能启动、导航和叠加高亮，不证明真实 core 的行为。

## E.2 合并前要做的四项

在 `feat/b1b-pages` 上追加提交（作者用 noreply 邮箱，推送前检查暂存区）：

1. **提交规范和交接文件，并修正 `AGENTS.md` 的命令**（复验者的问题 1、2）：
   - 提交 `AGENTS.md`、`CLAUDE.md`、`docs/handoff/B1-handoff.md`、`docs/handoff/B1b-acceptance-review.md`（含本评估）。`AGENTS.md` 的两处修改我已经改好：§5 的测试命令改为 ad hoc 签名，并注明 `-derivedDataPath` 要放在 `~/Documents` 之外；§2 第 5 条写明重试入口的规则（见 E.3）。
   - README 里的命令同样检查一遍，保持和 CI、`AGENTS.md` 一致。
2. **修复两处重试入口**（复验者的事项 A，处理方式见 E.3）：
   - `AppModules/Sources/MKPages/ConversationPages.swift:288`：重新生成（`retryLast`）的显示条件改为“最后一轮的状态码是 49900，或者是 4xxxx、5xxxx”，**不再看 `retryable`**（api-v0 §7.2）。用户停止回答后，保留的部分回答下面要有“重新生成”。
   - `AppModules/Sources/MKPages/LibrariesPage.swift:144`：“重试失败任务”（`retryFailed`）的显示条件改为“向量库状态是 20600（部分失败）”，**不再看成员的 `retryable`**；失败成员里包括被取消的 49900（api-v0 §5.2）。
   - 加测试：停止回答后能重新生成；全部失败成员都是 49900 的向量库能重试；`retryable` 为 false 的真正错误（例如 40000）不显示通用的“重试”按钮。
3. **让不稳定的 UI 测试稳定**：`testImportsFileAndSkipsDuplicate` 靠系统文件选择器（`UIDocumentPicker`）里的 `Browse View` 列表滚动去找每次运行新建的 `B1B Fixtures-<uuid>` 文件夹。这些文件夹留在模拟器的 `MineKnowledge Fake` 目录里不断累积（我的完整运行里就因此需要滚动并失败了一次），要在测试的收尾里删除自己建的文件夹，并去掉“靠滚动碰运气”的写法（先定位已有的文件夹或固定名字）。CI 用全新模拟器不受影响，所以这项不阻塞合并，但要在这个 PR 里一起做，不留给以后。
4. **设置 iCloud 备份排除**（复验者的事项 B，用户 2026-12-08 已决定：排除整个 `data_dir`，见 E.3）：
   - 在 `CoreDirectories` 里（或组合根创建 `data_dir` 的那一处，只放在一处）：目录创建之后，对 `data_dir` 的 URL 设置 `URLResourceValues.isExcludedFromBackup = true`（`try url.setResourceValues(values)`）。**目录已经存在的情况（重新启动、已有安装）也要设置**，属性设在目录本身上，目录里的文件自动继承。`cache_dir` 在 `Caches` 下，系统本来就不备份，不用处理。
   - 设置失败是启动失败：按边界处理，让启动页显示 50001（`FileUnreadable`）的文案，不吞掉、不忽略（AGENTS.md §4）。
   - 加测试：创建目录后读取 `resourceValues(forKeys: [.isExcludedFromBackupKey])` 为 `true`；对已经存在的目录再次执行仍为 `true`。UI 测试用的独立目录不受影响。
   - 更新 `README.md` 里“iCloud 备份策略待确认”这一句，改成“整个 `data_dir` 已设置排除 iCloud 备份（api-v0 §2，用户 2026-12-08 确认）”。
   - 这不改 core 的接口，Fake 和真实版都一样。

另外：**PR #1（B1a）和 PR #2 重复**：PR #2 的分支已经包含 B1a 的全部提交（`feat/b1b-pages` 基于 `feat/b1a-foundation`）。合并 #2 之后关闭 #1，不要先合并 #1。

## E.3 对两个事项的决定

### 事项 A：49900 的重试入口 —— 不改状态表，修 App，澄清约定

复验者建议把 49900 的 `retryable` 改成 `true`。**我不采纳。**

- `retryable` 的用途是“出错后要不要显示通用的‘重试’按钮”，以及 core 里“只对可重试的错误做有上限的重试”（AGENTS.md §3.4）。49900 是用户自己取消或停止，不是错误：如果它的 `retryable` 为 `true`，任何按 `retryable` 决定自动重试的代码都会**把用户取消的操作又自动执行一遍**。
- 重新开始已被取消的工作有专门的、由用户发起的操作：`retry_last`（api-v0 §7.2）和 `retry_failed`（api-v0 §5.2），它们的前置条件在各自的接口里写明了，和 `retryable` 无关。
- 问题在于**我给 App 写的规则过宽**：`AGENTS.md` §2 第 5 条写的是“是否显示‘重试’只看 `Status.retryable`”，App 照着做，结果把这两个有明确前置条件的入口也砍掉了。App 的行为没有错，错在我写的规则。
- 处理：
  - `status-codes.md` 第 1 节第 3 条和 api-v0 §1.6 已经补充（2026-12-08）：`retryable` 只管通用的“重试”按钮，用户取消不算出错；`retry_last` 和 `retry_failed` 的入口按接口规定的前置条件显示，不看 `retryable`。
  - iOS 的 `AGENTS.md` 已同步（§2 第 5 条）。
  - App 按 §E.2 第 2 项修改。
  - core 和 Fake 都不用改，不需要提案。
- 49901（取消时还没处理的导入文件）同理：没有重试入口，用户重新选择文件。

### 事项 B：iCloud 备份 —— **用户已决定（2026-12-08）：排除整个 `data_dir`，按 api-v0 §2 执行**

- api-v0 §2（已冻结）写的就是 iOS 的 `Application Support/MineKnowledge` “设置排除 iCloud 备份”，Android 也是同样的做法（备份规则里排除）。我之前让 App 先不设置，是因为不能确定这个目录里不能重建的数据是否值得备份；评估后我的结论是**应该按已冻结的接口排除**：
  - 目录里最大的东西不是元数据：默认模型约 0.6 GB，加上索引（20 万分块约 1.4 GB）和 PDF 副本，轻松超过 2 GB，普通用户的免费 iCloud 只有 5 GB，一个 App 吃掉一半不合理；
  - 只排除模型文件的方案（复验者的倾向）省不下多少：索引和 PDF 副本同样很大，而且它要求 core 公开 `data_dir` 下的内部布局，属于接口变更；
  - 排除之后丢失的是什么：换机或从备份恢复后，要重新导入 PDF、重新向量化，对话和检索历史丢失。用户自己的原始 PDF 还在原来的位置（“文件”App、iCloud Drive），所以丢的是“整理结果”，不是资料；v1 是自用和 TestFlight 分发，可接受；跨设备保留数据的正式办法是以后的同步功能（architecture.md §6.3），不是靠系统备份；
  - 和 Android 一致，也不用再增加一条接口说明。
- 实现：App 在创建 `data_dir` 之后设置 `URLResourceValues.isExcludedFromBackup = true`（在 `CoreDirectories` 里，一处），并加一个测试检查属性已设置。这不改 core 接口，不改变 Fake。
- **决定**：用户同意排除整个 `data_dir`。这一项现在是 §E.2 第 4 项，随 PR #2 一起做，不另开 PR；B1 任务说明和交接文档里“决定之前不要设置排除”的话已经作废。

## E.4 合并之后

1. 合并 PR #2，关闭 PR #1。
2. 页面里自己构造的 `Status(...)`（§E.1 最后一行）统一成一个构造函数，另开小 PR，不急。
3. C1 阶段切换真实 core 后：补真机复测（真机上跑真实 core 的导入、检索、对话、模型下载，C1 里同时实测 Metal 向量化的向量一致性）和真实环境下的截图。第一版没有 Android App，所以 C1 只涉及 iOS。
4. 工程里没有真实版 target；真实版 core 发布（B3f）后，由编排者安排加 `MineKnowledge`（依赖 `MKCore`）target。
