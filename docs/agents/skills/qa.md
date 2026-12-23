# Skill: 测试与质量（qa）

**描述：** 按权威验收标准回归、性能检查、规范符合性审查、导出验证。PR 前 / 里程碑前 / 疑难 bug 时使用。

## 使用场景
- PR 提交前自检
- 里程碑 / 发布前回归
- 出现疑难 bug 需运行时证据
- 导出前验证

## 指令
1. **规范符合性：** 对照 [coding-rules.md](../rules/coding-rules.md) 与 [开发文档.md](../../开发文档.md) 检查：
   - 场景/资源是否显式 `load()` 且**未在热路径反复 `load()`**；是否有裸 `get_node("/root/...")` / 裸键码
   - 是否在 `_process` 里 `get_node`、是否轮询替代事件驱动
   - 跨系统信号是否走 `EventManager`
   - 是否在脚本里硬编码了玩法数值（应来自 `Balance.tres` 或关卡根节点 `*_override`）
2. **运行验证：**
   - 项目能 F5 启动到 `MainMenu.tscn` 无报错
   - 9 个 Autoload（BuildInfo / UserData / GameManager / EventManager / SaveManager / SettingsManager / Telemetry / ButtonAudio / SfxManager）加载成功
   - 自动化回归：先跑 `powershell -ExecutionPolicy Bypass -File tools/RunRegression.ps1 -Suite fast`；改动规则 / 求解器 / 生成链 / 场景表现或提交前跑 `-Suite full`。通过标准是脚本退出码 0（唯一既有 Lambda 退出噪声由脚本精确豁免），细则见 [开发文档 §5.7](../../开发文档.md#57-自动化回归与-headless-入口2026-12-23)。
   - **Git 边界（强制）：** QA 只做只读检查与测试报告；修复只可在本任务指定分支提交。发现回归或环境问题只提醒用户处理，不自行切/建/删分支、pull/merge/rebase/reset/revert、push、创建或合并 PR（见 [collaboration-rules §0](../rules/collaboration-rules.md)）。
   - 改动的场景能正常打开（无 `.tscn` 解析错误）
3. **功能回归：** 逐条对照 [功能需求文档.md](../../design/功能需求文档.md) §8 验收标准（C-01..C-19 + C-Lnn，含剧情 C-15..C-19）跑关卡；数值对照 §7。
4. **死局/BFS 专项：** 构造死局场景（无通路）确认自动判负；构造占格冲突场景确认"跳过但 lv+1、后续再占"（C-08）；确认动画锁输入（C-09）；可用 `tools/LevelSolver.tscn` 对关卡做可解性 / 最短路线交叉验证。
5. **错误流：** `push_warning/push_error` 不得被业务代码静默吞掉；Output 面板 warning/error 数应为 0。
6. **性能：** 32×32 下 BFS 单次 < 1ms；机关动画不卡帧；场景切换/大资源加载不阻塞主流程（`load()` 放非热路径或预缓存）。
7. **LFS 完整性：** `git lfs ls-files` 列出的大资源与 `.gitattributes` 一致；`git status` 不应包含 `.godot/` 残留。
8. **存档：** 测试期全开、不锁关（无解锁判定）；每关最优步数经 `SaveManager.record_result` 写入 `user://growth_save.cfg`，重开项目仍在（`best_steps_for` 读回展示）。
9. **导出（发布前）：** 按目标平台导出，验证资源路径无 `res://` 失效。
10. **外部素材 / 依赖：** 核对来源与许可证，确认已在开发文档 §3.9 登记（A-xx）；第三方插件 / NuGet 包未经人类确认不得出现；C# 仅限 `Scripts/Algorithms/` 算法层（2026-11-24 已确认），表现层不得新增 C#。

## 输出格式
- 检查清单结果（通过 / 警告 / 失败，含对应 C-xx / Lnn 编号）
- 失败项：定位文件:行号 + 复现步骤 + 建议
- 性能热点（若测）
