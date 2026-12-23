# 协作与提交规范

> 配套 [开发文档.md](../../开发文档.md) §7。涵盖 **AI 智能体 Git 权限边界**、分支、提交、PR、Git LFS、`.tscn` 冲突处理。

## 0. AI 智能体 Git 权限边界（强制，2026-12-23）

> 适用范围：项目内所有 AGENT / 子代理 / 自动化代理。用户本人不受本节限制。完整约定以本节为准；下方其他章节中的通用流程，由用户执行的部分不得由 AGENT 代做。

### 0.1 核心原则
- AGENT 的自主 Git 权限只有两类：**只读检查**；**在用户为本任务指定的分支上暂存并提交自己的改动**。
- 除此以外（包括看起来“安全”的 fast-forward 合并）一律不主动执行：只向用户说明需要做什么并给出建议命令，由用户手动完成。
- `main` 只接用户发起的 PR；AGENT 不得提交到 `main`，不得切到或合并进 `main`。
- “本分支”指用户为当前任务指定或确认的分支；`main`、其他任务的分支、detached HEAD 都不算。子代理与主代理同样适用，任务分派必须写明目标分支。

### 0.2 AGENT 可自主执行
- 只读检查：`git status`、`git diff`、`git log`、`git show`、`git branch --show-current`、`git rev-parse`、`git ls-remote`、`git lfs ls-files` 等不改变工作区、暂存区、refs、远端或 PR 状态的命令。
- 在本任务指定分支上修改自己的任务文件、运行验证，并用 `git add -- <files...>` 暂存本次自己的改动。禁止 `git add -A`、`git add .` 式整仓暂存，禁止夹带用户的未提交改动或无关文件。
- 按 §2 写提交信息并执行本地 `git commit`，可按职责拆多个提交。不使用 `--no-verify` 绕过钩子，不空提交，不提交临时日志、构建缓存或 `.godot/`。
- 开始编辑前和提交前都检查 `git branch --show-current`；必须是本任务指定分支。
- 提交后报告分支、commit hash、提交信息和验证结果；到此为止，**不 push、不创建 PR、不合并、不切分支**。

### 0.3 仅提醒用户、AGENT 不执行
- **分支 / 标签 / worktree**：不创建、不切换、不重命名、不删除任何本地或远端分支；不删 tag；不 `git worktree add/remove/move`。当前分支不是指定分支时，先停下报告当前分支与 HEAD，并给出建议（如由用户执行 `git switch -c feat/<topic>` 或 `git switch <branch>`），等用户切好后再继续。
- **同步 / 合并 / 历史**：不执行 `git merge`、`git pull`、`git rebase`、`git cherry-pick`、`git revert`、`git reset`、`git commit --amend`、强制 push 或任何改写历史的命令；不得把任何分支合并进 `main` 或其他分支，**包括 fast-forward**。不执行 `git stash` / `drop` / `clear`、`git clean`、`git gc --prune`、`git reflog expire` 等藏起或删除工作区或历史内容的命令。
- **冲突**：合并和冲突解决由用户主导。AGENT 只报告冲突状态并给建议，不执行 `git checkout --ours/--theirs`，不提交冲突解决结果。`.tscn` 冲突仍禁止手工文本合并，必须由用户用 Godot 编辑器 GUI 解决（见 §5）。
- **推送 / PR / 远端**：不执行 `git push`（含 `--force`、`--force-with-lease`、删远端分支或推 tag）。不创建、编辑、评论、审核、关闭、批准或合并 PR；不使用 `gh pr create/merge`、GitHub API、网页或浏览器代操作。**PR 必须由用户本人手动创建并合并。** 用户需要时，AGENT 只可提供 PR 标题或正文草稿、测试摘要与审阅提示。
- **配置 / LFS**：不修改 git 配置、hooks、远端地址、忽略规则或 LFS 配置；不代执行 `git lfs install`、`git lfs pull`、`git lfs track/untrack`、`git lfs migrate`（只读的 `git lfs ls-files` 可做）。

### 0.4 异常处理与交付提醒
- 发现当前分支不对、工作区有用户未提交或已暂存改动、验证失败，或自己误做了 Git 操作：**立即停止提交**，不擅自 reset/revert/amend/stash/删除来修复；报告当前分支、HEAD、`git status` 与建议命令，交用户决定。
- 一般性话术（“继续”“完成它”“做到能提交”）不等于授权分支切换、push、PR、合并、删除或回退；这些操作只能由用户亲自执行。
- 交付提示模板：**“已在指定分支 `<branch>` 提交：`<hash>` `<message>`。验证结果：……。请你推送本分支并发起或合并 PR；我不执行 `git push`、PR 或合并。下一步建议：`git push -u origin <branch>` → 在 GitHub 手动创建 PR。”**

## 1. 分支策略
- `main`：受保护，只接 PR；始终可运行（F5 无报错）。
- `feat/<topic>`：新功能 / 机制
- `fix/<topic>`：修 bug
- `art/<topic>`：纯资源入库（贴图/音频）
- `docs/<topic>`：仅文档

> 分支名小写、连字符、简短（`feat/grid-system`）。
> 分支的创建、切换、删除由用户操作；AGENT 只在用户指定的本任务分支提交（§0）。

## 2. 提交信息
前缀 + 简述（祈使句，单行 ≤ 72）：
```
feat(level): 接入 GridSystem 走格子判定
fix(mech): 修正机关占格冲突重试
feat(level-3): 直编教程关 3 场景
art: 入库主角占位贴图 A-02
asset: 入库机关 Core 占位贴图 (A-03)
docs: 权威文档 v1.0 重写
refactor(level): 机关生长重涂逻辑抽出
chore: 升级 .gitignore
```
| 前缀 | 用途 |
|------|------|
| `feat` | 新功能 |
| `fix` | 修 bug |
| `art` | 美术资源 |
| `asset` | 任意 LFS 大资源入库 |
| `docs` | 仅文档 |
| `refactor` | 重构（不改行为） |
| `chore` | 杂项配置 |

`asset`/`art` 提交**必须**在描述注明 A-xx 资产编号（见 [开发文档.md](../../开发文档.md) §3.9）。

## 3. PR 流程（由用户本人操作）
> 以下 1–5 全部由用户执行；AGENT 不创建、不编辑、不合并 PR，只可在用户需要时提供标题或正文草稿与测试摘要（§0）。
1. 用户先从 `main` 同步最新（如 `git pull origin main`）。
2. 在特性分支完成改动，**自检**（见 [qa.md](../skills/qa.md)）。
3. PR 标题 = 主题，描述含：改动摘要 / 测试清单 / 影响范围 / 资产编号。
4. 同一 `.tscn` 的并行 PR：在描述互相 `@` 声明，**串行合并**。
5. 合并前 QA 通过；由用户在 GitHub 手动合并，squash 合并保留线性历史。

## 4. 资源入库（Git LFS）
1. 确认 `.gitattributes` 已追踪该扩展名（见 [开发文档.md](../../开发文档.md) §3.8）。
2. 放入对应目录（`Art/` / `Audio/`；关卡是 `Scenes/Levels/Level_*.tscn` 文本，不入 LFS）。
3. 在指定任务分支上由用户或 AGENT `git add -- <file>`（LFS 自动接管）→ 提交信息 `asset: ... (A-xx)`；AGENT 只在本任务分支提交，不 push。
4. 在 [开发文档.md](../../开发文档.md) §3.9 资产清单加行。
5. 推送前由用户确认 `git lfs ls-files` 已追踪（AGENT 可只读核对）；推送及 `git lfs install/pull/track/migrate` 由用户执行（§0）。

> `.gd/.tscn/.tres/.cfg/.import` **永不入 LFS**。

## 5. `.tscn` 冲突处理（强制）
- `.tscn` 为 Godot 文本格式，**禁止**手动文本合并解决冲突。
- 冲突与合并由用户主导；AGENT 只报告冲突文件并给建议，**不执行** `git checkout --theirs/--ours`、merge/rebase/reset 等命令，也不代提交冲突解决结果（§0）。
- 用户用 Godot 编辑器重新搭出合并后结构；解决后由用户继续合并或提交。
- 预防：改动同一场景前在交付说明或 PR 描述中声明，串行处理。

## 6. 不该提交的内容
- `.godot/`（已在 `.gitignore`）
- `export_presets.cfg`
- 个人 `.vscode/*`（保留 `settings.json/extensions.json/launch.json/tasks.json`）
- 临时占位资源未登记编号的

## 7. AI 智能体协作接力
- 脚本侧需要新信号 → 先在 `EventManager` 加好（PR1）→ 玩法接（PR2）；PR 编号仅用于拆分规划，实际由用户创建和合并。
- 制作关卡场景（`Level_*.tscn` 直编）或调整 `Balance.tres` 前，先核对 [功能需求文档](../../design/功能需求文档.md) §6–7 与 [开发文档](../../开发文档.md) §5.2/§5.5，并在交付说明或给用户的 PR 草稿中附数值出处。
- **涉及玩法/数值变更需求，AI 智能体必须先停下来问人类**，人类确认后同步更新权威文档，禁止代码里擅自改规则。
- **单次工作提交规范（2026-12-23 修订）**：AGENT 完成一次工作并完成必要自检/清理临时文件后，确认当前分支确为用户指定的本任务分支，才按 §2 规范编写提交信息并执行本地 `git commit`；只暂存自己的改动。若分支不符，先停下报告并提示用户如何创建或切换。提交完成后只作交付提醒：**不 push、不创建 PR、不合并、不删除或回退分支、不自行同步 `main`**；由用户推送并手动创建、合并 PR。完整权限见 §0。
