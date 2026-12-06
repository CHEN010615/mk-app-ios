# AGENTS.md（mk-app-ios）

遵守 MineKnowledge 整合仓库的 `AGENTS.md`、接口契约 `docs/api-v0.md` 和任务 `docs/plans/tasks/B1-ios-app.md`。

- 本机签名配置使用被忽略的 `*.local.xcconfig`。签名团队 ID 与其他私密记录留在 `docs/private/` 或 `.local/`，令牌使用系统钥匙串或 GitHub Actions secrets。推送前检查暂存区。
- 模拟器 CI 不使用开发者签名。发布前的 Fake XCFramework 由 `mk-core` 构建，本地产物和构建目录不提交。
