# SkillScope

SkillScope is a native macOS developer application for inspecting, measuring, and managing AI coding agent skills (`SKILL.md`).

## What it does

SkillScope scans local agent skill directories and monitored project repositories, measures real invocation frequency from local session transcripts, and classifies every skill into three scopes:

- **项目用户 (Project User)**: skills scoped to a single project for the current developer only. Stored in `.{agent}/skills.local/` or in `.{agent}/skills/` when matched by `.git/info/exclude` or `.gitignore`, as well as per-project user folders under `~/.claude/projects/*/skills` and `~/.cursor/projects/*/skills`.
- **项目组 (Project Group)**: skills shared inside a project repository under `.{agent}/skills/`, `.github/skills/`, or shared `skills/` trees.
- **全体用户 (All Users)**: global skills under `~/.agents/skills`, `~/.claude/skills`, `~/.cursor/skills`, `~/.codex/skills`, `~/.gemini/antigravity/skills`, `~/.config/opencode/skills`, `~/.kiro/skills`, plugin skill directories, built-in read-only system skills, and machine-wide paths under `/Library` and `/etc`.

## Usage frequency indexing

SkillScope parses local session transcripts from Cursor, Codex, Antigravity, and Claude Code using memory-mapped byte prefiltering and an incremental cache at `~/Library/Application Support/SkillScope/usage-cache-v1.json`. Repeated chunked reads of the same `SKILL.md` within five minutes in one session count as one load. System prompt skill listings are ignored.

## Management actions

- Move mutable skills to macOS Trash (`FileManager.trashItem`) with recovery intact.
- Remove symlink installations without modifying their target directory.
- Protect built-in system skills (`skills-cursor`, `.codex/skills/.system`, `antigravity/builtin`) from accidental deletion or edits.
- Move or copy skills across **项目用户**, **项目组**, and **全体用户**, synchronizing `.git/info/exclude` automatically inside git repositories.
- Disable and re-enable mutable skills atomically by toggling `SKILL.md` and `SKILL.md.disabled`.
- Create new skills from a frontmatter template or import an existing folder into any scope.
- Edit `SKILL.md` inline and save with `⌘S`.

## Build and run

Requirements: macOS 14.0 or later and Apple Command Line Tools (`swift` 5.9+). Xcode is not required.

Build and package the native `.app` bundle:

	bash Scripts/build-app.sh
	open dist/SkillScope.app

Run the behavioral test suite:

	swift run -c release SkillScopeTests

Run the CLI inventory and usage probe:

	swift run -c release SkillScopeCLI --usage

Run the full verification script (tests, app bundle build, and live window preview capture):

	bash Scripts/verify-ui.sh
