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

### 只读命令行工具 (`skillscope`)

`Scripts/build-app.sh` 会将只读查询工具 `skillscope` 一并打包到 `dist/SkillScope.app/Contents/MacOS/skillscope`。该工具只读取技能目录和会话日志，不执行删除、移动、停用、创建或编辑操作。如果传入 `delete`、`move`、`disable`、`edit` 等写入动作，命令行会以退出码 `2` 拒绝执行，所有修改操作统一在 macOS 界面内完成。

可以直接运行应用包内的二进制，也可以软链到 `~/.local/bin/skillscope` 方便终端或 Agent 调用：

	mkdir -p ~/.local/bin
	ln -sf "$(pwd)/dist/SkillScope.app/Contents/MacOS/skillscope" ~/.local/bin/skillscope

如果已将应用复制到 `/Applications/SkillScope.app`，可将目标路径改为 `/Applications/SkillScope.app/Contents/MacOS/skillscope`。开发期也可以通过 `swift run -c release SkillScopeCLI` 直接运行。

常用参数：

| 参数 | 说明 |
|---|---|
| `--json` | 输出结构化 JSON（包含 `schemaVersion: 1`、`readOnly: true`、`filters`、`summary`、`skills` 与 `duplicates`） |
| `--scope <值>` | 按作用范围筛选，支持 `projectUser`、`projectGroup`、`allUsers`，可重复传参或用逗号分隔 |
| `--usage` | 扫描本地会话日志并附加调用统计 |
| `--unused` | 仅返回调用次数为 `0` 的技能（自动开启 `--usage`） |
| `--duplicates` | 仅返回同名多处安装的技能，并在 `duplicates` 中区分软链接与冗余独立副本 |
| `--no-builtin` | 排除工具内置的只读系统技能 |
| `--project <路径>` | 追加扫描指定项目目录（可重复传参） |
| `-h`, `--help` | 查看参数说明 |

Agent 查询示例：

	# 列出本机所有未使用的技能（JSON 格式，排除内置只读技能）
	dist/SkillScope.app/Contents/MacOS/skillscope --json --unused --no-builtin

	# 排查全局范围内的重复安装与冗余副本，并附带真实调用次数
	dist/SkillScope.app/Contents/MacOS/skillscope --json --scope allUsers --duplicates --usage

	# 找出重复安装中调用为 0 的副本，同时在 duplicates 列表中保留同组活跃副本以便对比
	dist/SkillScope.app/Contents/MacOS/skillscope --json --duplicates --unused

	# 仅查询指定仓库内的项目用户与项目组技能
	dist/SkillScope.app/Contents/MacOS/skillscope --json --scope projectUser,projectGroup --project /path/to/your/repo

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

- `Sources/SkillScopeCore/`：领域模型、YAML frontmatter 解析、`.gitignore`/worktree 规则匹配、技能发现、日志增量索引、只读查询引擎与安全变更引擎（零 UI 依赖）。
- `Sources/SkillScopeApp/`：SwiftUI + AppKit 原生三栏界面与弹窗。
- `Sources/SkillScopeCLI/`：只读结构化查询命令行入口（打包为 `SkillScope.app/Contents/MacOS/skillscope`）。
- `Sources/SkillScopeTests/`：不依赖 XCTest 的行为测试套件。

提交代码前请运行完整校验：

	swift run -c release SkillScopeTests
	bash Scripts/build-app.sh

如需在本地生成界面渲染图做视觉回归：

	bash Scripts/verify-ui.sh

协作流程与扩展说明请见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 许可证

本项目采用 [MIT License](LICENSE) 开源。
