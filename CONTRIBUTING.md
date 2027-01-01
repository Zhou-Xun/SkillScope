# 协作与开发指南

欢迎一起使用和维护 SkillScope。提交改动前请先阅读以下约定。

## 目录结构

- `Sources/SkillScopeCore/Domain/`：核心值类型与枚举（`SkillScope`、`SkillLifecycle`、`MutabilityPolicy`、`SkillUsageStats`）。
- `Sources/SkillScopeCore/Parsing/`：YAML frontmatter 解析器与 Git 排除规则检查器。
- `Sources/SkillScopeCore/Discovery/`：技能目录扫描器与监控项目注册表。
- `Sources/SkillScopeCore/Usage/`：各 Agent 日志解析器与增量缓存引擎。
- `Sources/SkillScopeCore/Management/`：删除、停用、跨范围迁移、新建、导入与编辑保存。
- `Sources/SkillScopeApp/`：薄 SwiftUI 界面层，不包含文件系统变更逻辑。
- `Sources/SkillScopeTests/`：纯行为测试，所有文件操作必须在 `withTempDirectory` 隔离临时目录中进行。

## 提交 PR 前的检查

1. 从 `main` 切出特性分支开发，避免直接向 `main` 强推。
2. 所有新解析规则、范围判定或管理操作均需在 `Sources/SkillScopeTests/SkillScopeTestRunner.swift` 补充行为测试。
3. 运行以下两条命令并确认全部通过：

	swift run -c release SkillScopeTests
	bash Scripts/build-app.sh

4. 若修改了界面布局，运行 `bash Scripts/verify-ui.sh` 检查生成的预览图，确认深色与浅色模式下可读性正常。

## 扩展新的 Agent 支持

1. 在 `SkillAgent` 中新增枚举项与对应隐藏目录名。
2. 在 `SkillScanner.scan` 中注册全局、插件或项目目录扫描规则。
3. 若该 Agent 有本地会话日志，在 `UsageSourceKind`、`TranscriptParsers` 与 `UsageIndexEngine` 中增加只读解析路径，并在 `SkillScopeTestRunner.swift` 补充样本测试。
4. 若日志提取格式有不兼容变化，递增 `UsageIndexEngine.cacheFormatVersion` 以自动失效旧缓存。
