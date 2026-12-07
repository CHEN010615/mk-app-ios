# B1b 验收截图

截图来自 iPhone 17／iOS 27.0 模拟器，使用公开的 MKCoreFake v0.2.0-rc.1 夹具。系统选取器、阅读器和 App 页面由 XCTest 操作。PDF 的三个几何样例是 PDFKit 渲染的命中页。完整分辨率附件保存在完整 UI 工作流的 XCTest 结果包中。

## 主要流程

| 操作 | 截图 |
| --- | --- |
| 导入 | [选择目标分组](import-target-group.jpg) · [系统文件选择器](import-system-picker.jpg) · [首次导入](import-pdf-20000.jpg) · [再次导入](import-duplicate-20800.jpg) · [递归导入](import-nested-folder.jpg) · [加密、损坏、扫描版等六种导入结果](import-errors-41500-42200-42201-42202-50000-50700.jpg) |
| 建库和重试 | [选择文档建库](library-created.jpg) · [向量化失败](embedding-failed-50002.jpg) · [重试后就绪](embedding-retry-ready.jpg) |
| 不联网检索与 PDF | [不联网检索](offline-search.jpg) · [检索结果打开 PDF](reader.jpg) · [跨行](pdf-multiline.jpg) · [旋转 90°](pdf-rotated-90.jpg) · [裁剪框有偏移](pdf-offset-crop.jpg) |
| 多轮问答与引用 | [第一轮问答](chat-first-turn.jpg) · [第二轮追问](chat-second-turn.jpg) · [对话引用](chat-citation-before-tap.jpg) · [引用对应的 PDF](chat-citation-pdf.jpg) |
| 历史记录 | [混排历史](history-mixed.jpg) · [已保存的检索](history-saved-search.jpg) · [删除文档后的占位](history-deleted-document.jpg) |
| 设置与模型切换 | [测试连接及延迟](settings-connection-latency.jpg) · [向量化模型切换前估算](settings-model-switch-estimate.jpg) · [切换任务完成](settings-model-switch-completed.jpg) |

## 状态码

产品截图来自文件导入、向量库、问答与设置。连接测试同时断言成功时有延迟、失败时清除上次延迟。

| 操作 | 状态码 | App 页面 |
| --- | --- | --- |
| 导入文件 | 41500, 42200, 42201, 42202, 50000, 50700 | [查看](import-errors-41500-42200-42201-42202-50000-50700.jpg) |
| 创建同名分组 | 40900 | [查看](group-conflict-40900.jpg) |
| 向量化失败 | 50002 | [查看](embedding-failed-50002.jpg) |
| 尚未下载模型 | 40403 | [查看](model-error-40403.jpg) |
| 模型下载失败 | 50201 | [查看](model-error-50201.jpg) |
| 模型校验失败 | 50004 | [查看](model-error-50004.jpg) |
| 向量化内存不足 | 50701 | [查看](model-error-50701.jpg) |
| 模型上下文过短 | 40002 | [查看](chat-error-40002.jpg) |
| 密钥无效 | 40100 | [查看](chat-error-40100.jpg) · [设置中的连接测试](settings-connection-40100.jpg) |
| 远端模型不存在 | 40401 | [查看](chat-error-40401.jpg) · [设置中的连接测试](settings-connection-40401.jpg) |
| 请求过于频繁 | 42900 | [查看](chat-error-42900.jpg) · [设置中的连接测试](settings-connection-42900.jpg) |
| 内容被拒绝 | 45100 | [查看](chat-error-45100.jpg) · [设置中的连接测试](settings-connection-45100.jpg) |
| 厂商返回错误 | 50200 | [查看](chat-error-50200.jpg) · [设置中的连接测试](settings-connection-50200.jpg) |
| 厂商暂不可用 | 50300 | [查看](chat-error-50300.jpg) · [设置中的连接测试](settings-connection-50300.jpg) |
| 无法连接网络 | 50301 | [查看](chat-error-50301.jpg) · [设置中的连接测试](settings-connection-50301.jpg) |
| 网络超时 | 50400 | [查看](chat-error-50400.jpg) · [设置中的连接测试](settings-connection-50400.jpg) |
| 连接中断 | 50401 | [查看](chat-error-50401.jpg) · [设置中的连接测试](settings-connection-50401.jpg) |
| 证书验证失败 | 52600 | [查看](chat-error-52600.jpg) · [设置中的连接测试](settings-connection-52600.jpg) |

以下诊断测试调用公开 Core 接口，检查返回码，并用 App 的中文状态码映射渲染快照。其中包含正常界面会阻止的操作，例如删除默认分组；文件权限和安全存储不可用通过测试适配器复现。

| 诊断场景 | 状态码 | XCTest 快照 |
| --- | --- | --- |
| 打开资料和安全存储 | 42300, 50003, 50302 | [查看](fake-diagnostic-open.jpg) |
| 分组输入与已删除对象 | 40000, 40300, 40400 | [查看](fake-diagnostic-group-operations.jpg) |
| 并发和未完成任务、取消排队导入 | 40901, 42500, 49901 | [查看](fake-diagnostic-job-state.jpg) |
| 并发提问、删除库后的只读对话 | 40902, 40303 | [查看](fake-diagnostic-chat-preconditions.jpg) |
| 空库、模型和联网前置条件、用户停止生成 | 40001, 40402, 40302, 40101, 49900 | [查看](fake-diagnostic-search-and-first-chat.jpg) |
| 失效权限、读取失败、云端文件未就绪 | 40301, 50001, 50303 | [查看](fake-diagnostic-file-boundaries.jpg) |
| 持久化导入重开时源文件丢失 | 41000 | [查看](fake-diagnostic-lost-source.jpg) |
