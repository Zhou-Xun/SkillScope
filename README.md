# SkillScope

SkillScope 是一款原生 macOS（SwiftUI + Swift Charts）开发者应用，用于集中盘点本机与各项目已安装的 AI Coding Agent 技能（`SKILL.md`），统计真实使用频率，按作用范围分类，并安全执行管理与清理。

## 核心功能

- **三层作用范围清晰区分**：「项目用户」「项目组」「全体用户」独立筛选与统计，支持在三类范围之间直接移动或复制技能。
- **真实使用频率分析**：直接解析 Cursor、Codex、Antigravity 与 Claude Code 的本地会话日志，统计累计调用、近 30 天每日趋势、周频、活跃会话数与最近调用记录，内置增量缓存。
- **安全管理与清理**：删除真实技能目录时调用 macOS `FileManager.trashItem` 移至废纸篓（可恢复）；删除软链接仅移除链接本身；系统内置技能受只读保护；支持 `SKILL.md` 与 `SKILL.md.disabled` 一键停用与启用、内置编辑保存（`⌘S`）以及从模板新建或导入本地技能。
- **原生轻量体验**：纯 Swift Package 构建，不依赖 Electron 或完整 Xcode，编译产物约 2.6 MB。

## 快速上手

### 环境要求

- macOS 14.0（Sonoma）或更高版本
- Apple Command Line Tools（Swift 5.9+，无需安装完整 Xcode；如未安装可运行 `xcode-select --install`）

### 构建并启动应用

	git clone https://github.com/Zhou-Xun/SkillScope.git
	cd SkillScope
	bash Scripts/build-app.sh
	open dist/SkillScope.app

你也可以在应用内使用以下快捷键：

- `⌘N`：从模板新建技能，或导入本地技能文件夹到指定作用范围。
- `⌘⇧O`：添加需要监控的本地项目目录（同时会自动发现最近活跃的 Codex 项目目录）。
- `⌘R`：重新扫描全部技能与会话日志。
- `⌘⌫`：将选中技能移到废纸篓（弹出路径确认框）。

### 命令行探针

不打开界面即可在终端查看扫描结果与使用频率排名：

	swift run -c release SkillScopeCLI --usage
	swift run -c release SkillScopeCLI --usage --project /path/to/your/repo

## 三种作用范围规则

| 作用范围 | 面向对象 | 默认扫描与写入位置 |
|---|---|---|
| **项目用户** | 当前开发者在单个项目内独享 | `.{agent}/skills.local/`；Git 仓库内位于 `.{agent}/skills/` 且被 `.git/info/exclude` 或 `.gitignore` 排除的技能（支持 git worktree）；`~/.claude/projects/*/skills` 与 `~/.cursor/projects/*/skills` |
| **项目组** | 整个项目团队共享（可提交仓库） | 项目内未被 git 排除的 `.{agent}/skills/`、`.github/skills/`，以及项目内共享 `skills/` 目录树 |
| **全体用户** | 跨所有项目全局或本机生效 | `~/.agents/skills`、`~/.claude/skills`、`~/.cursor/skills`、`~/.codex/skills`、`~/.gemini/antigravity/skills`、`~/.config/opencode/skills`、`~/.kiro/skills`、`~/.codeium/windsurf/skills`、各工具插件缓存与只读内置技能，以及 `/Library/Application Support/ClaudeCode/skills`、`/etc/claude-code/skills`、`/etc/codex/skills` |

在 Git 仓库内将技能切换为「项目用户」时，SkillScope 会自动把该路径加入 `.git/info/exclude`（worktree 会自动解析至 `commondir/info/exclude`），避免污染团队 `git status`；提升为「项目组」时会自动移除对应排除项。

## 使用频率统计说明

- **数据来源**：只读扫描 `~/.cursor/projects/*/agent-transcripts/`、`~/.codex/sessions/`、`~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl` 和 `~/.claude/projects/`。
- **统计口径**：仅统计真实工具调用（读取 `SKILL.md`、调用 `Skill` 工具或显式斜杠命令），忽略系统提示词中的技能列表与覆盖写入命令；同一会话 5 分钟内的分段读取去重为 1 次。
- **增量缓存**：解析结果按 `(fileSize, mtime)` 缓存在 `~/Library/Application Support/SkillScope/usage-cache-v1.json`。如需强制全量重算，删除该缓存文件后按 `⌘R` 即可。

## 开发与验证

项目按核心库与界面壳解耦组织：

- `Sources/SkillScopeCore/`：领域模型、YAML frontmatter 解析、`.gitignore`/worktree 规则匹配、技能发现、日志增量索引与安全变更引擎（零 UI 依赖）。
- `Sources/SkillScopeApp/`：SwiftUI + AppKit 原生三栏界面与弹窗。
- `Sources/SkillScopeCLI/`：用于调试与基准测试的命令行入口。
- `Sources/SkillScopeTests/`：不依赖 XCTest 的行为测试套件。

提交代码前请运行完整校验：

	swift run -c release SkillScopeTests
	bash Scripts/build-app.sh

如需在本地生成界面渲染图做视觉回归：

	bash Scripts/verify-ui.sh

协作流程与扩展说明请见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 许可证

本项目采用 [MIT License](LICENSE) 开源。
