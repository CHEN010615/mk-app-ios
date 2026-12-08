# B1b 验收交接说明

**2026 年 12 月 8 日**，`MineKnowledge Fake` 在 iPhone 14 Pro 上通过 4 项 UI 测试，同一验收版本在模拟器上通过全部 51 项测试。B1b 基于 B1a 提交 `6376645`，下方「真机验证」和「模拟器验收与截图」两节记录首次验收提交 `137a38a`，依赖 `MKCoreFake v0.2.0-rc.1`。编排者已验收该版本并列出四项合并前修改，见[复验报告 §E.2](B1b-acceptance-review.md)。[验收提交](https://github.com/CHEN010615/mk-app-ios/commit/137a38a39f397c2607dd9fdeffb6216edaa2682e) · [PR #2](https://github.com/CHEN010615/mk-app-ios/pull/2)

## 真机验证

设备为 **iPhone 14 Pro，iOS 27.0**。四项测试均通过，零失败、零跳过。测试使用独立的 Fake 资料。结束后已用正常环境重新启动手机上的 App。

| 操作 | 真机观察结果 | 真机截图 |
| --- | --- | --- |
| 启动后从齿轮进入设置 | 设置页显示 Core 返回的版本 `0.2.0` | — |
| 打开混排历史，点入一条检索记录 | 列表中同时有对话和检索记录，选中后打开已保存的查询 | — |
| 在「笔记库」检索 `PDF`，点第一条命中 | 列表显示文档名、页码和关键词高亮。阅读器打开《机器学习实战》，第 1 页的两行原文出现黄色标记 | [检索命中](B1b-evidence/iphone-offline-search.png) · [打开后的 PDF](B1b-evidence/iphone-pdf-highlight.png) |
| 把检索词从 `PDF` 改为 `other`，提交后回到历史 | 第二次提交前旧命中已消失。历史里仍能打开原来的 `PDF` 查询 | — |

表中两张图片取自真机 XCTest 附件，保留原始画面并移除了图片元数据。第 9 页首次定位、旋转和裁剪的几何断言在模拟器执行。Xcode 无法在真机上运行该组无宿主的 Foundation 测试。真机四项用例可在工程中复查。[启动](../../Tests/LaunchSmokeTests.swift) · [历史](../../Tests/ConversationUITests.swift) · [检索与阅读](../../Tests/SearchPageUITests.swift)

## 模拟器验收与截图

iPhone 17／iOS 27.0 本地和完整 CI 各通过 **51/51**（19 项 UI、32 项单元或集成测试），零编译警告。push 与 PR 的快速 CI 各通过 34/34。完整 CI 保留含原始截图的 `.xcresult` 附件。[完整 CI](https://github.com/CHEN010615/mk-app-ios/actions/runs/47877489935) · [push 快速 CI](https://github.com/CHEN010615/mk-app-ios/actions/runs/47877400860) · [PR 快速 CI](https://github.com/CHEN010615/mk-app-ios/actions/runs/47877464207)

| 验收流程 | 代表截图 |
| --- | --- |
| 从系统文件选择器导入 PDF、跳过重复、递归导入文件夹，按原因展示失败项 | [重复跳过](../verification/b1b/import-duplicate-20800.jpg) · [递归文件夹](../verification/b1b/import-nested-folder.jpg) · [加密、损坏及扫描版等六种失败](../verification/b1b/import-errors-41500-42200-42201-42202-50000-50700.jpg) |
| 选文档建库，向量化失败后重试至就绪 | [建库](../verification/b1b/library-created.jpg) · [失败](../verification/b1b/embedding-failed-50002.jpg) · [重试后就绪](../verification/b1b/embedding-retry-ready.jpg) |
| 检索命中跳转至 PDF，按 Core 给出的矩形标记原文 | [模拟器阅读器截图](../verification/b1b/reader.jpg) · PDFKit 渲染的[跨行](../verification/b1b/pdf-multiline.jpg)、[旋转 90°](../verification/b1b/pdf-rotated-90.jpg)、[裁剪框偏移](../verification/b1b/pdf-offset-crop.jpg) |
| 同一对话继续追问，从回答引用打开原文 | [第二轮回答](../verification/b1b/chat-second-turn.jpg) · [引用卡片](../verification/b1b/chat-citation-before-tap.jpg) · [引用对应的 PDF](../verification/b1b/chat-citation-pdf.jpg) |
| 回看混排历史，删除来源文档后再次打开检索快照 | [混排列表](../verification/b1b/history-mixed.jpg) · [「文档已删除」占位](../verification/b1b/history-deleted-document.jpg) |
| 测试厂商连接，核对预计下载量、额外空间及需重新向量化的文档数，再切换模型 | [连接延迟](../verification/b1b/settings-connection-latency.jpg) · [切换前估算](../verification/b1b/settings-model-switch-estimate.jpg) · [切换完成](../verification/b1b/settings-model-switch-completed.jpg) |

模拟器索引共 **57 张图**，覆盖 **43 个失败状态码**。标为「App 页面」的是实际界面。标为「XCTest 快照」的由测试触发 Core 操作后，用 App 的文案映射渲染。文件权限、安全存储不可用等边界由测试适配器复现。真实 Core、实际模型下载和外部厂商联网问答留到 C1 验证。[全部截图及状态码索引](../verification/b1b/README.md)

## 复验决定（2026 年 12 月 8 日）

| 场景 | 编排者与用户确认的行为 |
| --- | --- |
| 用户停止最后一轮回答 | 保留已生成的文字。可写对话的最后一轮状态为 `49900`、4xxxx 或 5xxxx 时，用户可点「重新生成」调用 `retryLast`。 |
| 取消向量化后仍有未完成成员 | 库状态为 `20600` 时显示「重试失败任务」，调用 `retryFailed`。即使失败成员全为 `49900`，也能由用户重新排队。 |
| 通用错误提示和未处理的导入 | 通用「重试」仍取决于 `Status.retryable`。用户取消的 `49900` 保持 false。导入中未处理的 `49901` 可由用户重新选择文件。 |
| iCloud 备份 | 排除整个 `Application Support/MineKnowledge`。从备份恢复后需从原文件重新导入 PDF、重新向量化，对话和检索历史不会恢复。 |

这两项决定沿用现有 Core 接口。具体依据见整合仓 `docs/status-codes.md` §1 第 3 条及 `docs/api-v0.md` §2、§5.2、§7.2。[编排者评估与决定](B1b-acceptance-review.md)

## 合并前修订的验收记录

**停止与重新生成。** iPhone 14 Pro 上停止流式回答后，已生成的文字保留，「重新生成」出现在回答下方。点入后，同一个问题重新开始生成。[真机截图](B1b-evidence/iphone-stopped-regenerate.jpg) · [UI 回归](../../Tests/ConversationUITests.swift)

**系统文件选择器。** 模拟器用例点击本轮 UUID 对应的目录。若 Files 已显示它，就直接进入；否则经「浏览 → 我的 iPhone → MineKnowledge Fake」定位。远端日志曾记录 Files 用约 27 秒初始化，测试在首次打开时等待系统发布可操作控件。每次收尾只删除本轮目录。冷重装和同一安装上重跑各通过 2 项，两轮均保留 150 个旧目录和 1 个模拟用户文件，新增残留为零。一次故意触发的断言失败也完成了清理。[导入用例](../../Tests/CollectionUITests.swift)

**备份排除。** 在 iPhone 模拟器验证了新建目录、已有目录连续两次启动、资料目录被同名文件占用三个场景。前两种均读回 `isExcludedFromBackup == true`，已有文件仍在。第三种返回 `50001`，正式启动流程显示「无法启动／读取文件失败」。[启动失败页（模拟器）](B1b-evidence/simulator-launch-50001.jpg) · [目录回归测试](../../Tests/CoreDirectoriesTests.swift)

**待 Core 维护者核对。** `MKCoreFake v0.2.0-rc.1` 的向量化取消结果与 api-v0 §5.2 不一致。复现时只用公开接口：导入一份 PDF，创建仅含该文档的库，对其向量化任务调用 `cancelJob`，再用 `getLibrary` 查询并调用 `retryFailed`。

| 取消时机 | 接口约定 | rc.1 实测 |
| --- | --- | --- |
| 任务在后台队列中等待 | 库为 `20600`，未完成成员为 `49900`，用户可以重新排队 | 库为 `20000`，成员为 `10000`，重试返回的 `embedJob` 为空 |
| 前台收到运行状态 `10200` 后取消，并等待任务流结束 | 同上 | 同上 |

App 按库状态 `20600` 显示「重试失败任务」。取消后 rc.1 返回 `20000`，因此在这个场景中用户看不到该按钮。App 的入口条件以含两个已取消成员的公开类型快照验证。实际点击同一入口并重新向量化至就绪的覆盖使用 Fake 的 50002 失败夹具。请 Core 维护者核对取消时成员状态与库汇总的更新，并在修正后的发布版重跑这两个场景。[入口条件测试](../../Tests/FakeBoundaryPresentationTests.swift) · [50002 重试流程](../../Tests/CollectionUITests.swift)
