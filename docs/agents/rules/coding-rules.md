# 编码规范（GDScript / C#）

> 适用对象：所有 `Scripts/**/*.gd` 与 `Scripts/Algorithms/**/*.cs`。AI 智能体与人类成员均须遵守。
> 工程结构与命名规则见 [开发文档（权威）](../../开发文档.md)；玩法数值见 [功能需求文档（权威）](../../design/功能需求文档.md)。

## 1. 文件与类
- 脚本文件与 `class_name` 均用 **PascalCase**（`Balance.gd`、`GridSystem.gd`）；Autoload 脚本与其节点名一致（`GameManager.gd`）。
- 文件顶部用 `##` 多行注释说明**负责什么 / 不负责什么 / 对外入口**。
- 单一职责：一个脚本只管一件事；本轮起维护的现役脚本以 300–600 行为目标，超 800 行必须拆分，**任何现役文件不得超过 1000 行**（测试脚本同样按主题拆）。`docs/planning/代码归档登记.md` 登记的归档候选旧文件保持原样，不据此拆改。
- 拆文件只搬职责，不改行为：不调整初始化、RNG、节点创建和信号发射顺序。GDScript 用组合 helper（`Level` 仍是流程编排者）；C# 状态共享多的大类可用同 namespace 的 `主类名.职责.cs` partial 文件，外部签名不变。
- 表现 helper 只同步已有节点/动画，不直接调用 C# 规则对象，也不自己判定可走、截断或死局；规则路径始终是 `Level → LevelState → C# RuleState`。

## 2. 命名
| 类别 | 风格 | 示例 |
|------|------|------|
| 变量 / 函数 / 参数 | snake_case | `world_root`、`try_move()` |
| 类名 / class_name / 文件名 | PascalCase | `GridSystem`、`Balance` |
| 节点名 | PascalCase | `EntityRoot`、`Mechanisms` |
| 常量 | SCREAMING_SNAKE | `DIRS_4` |
| 枚举 | PascalCase 值 / snake_case 名 | `Dir.UP` |
| 输入动作 | snake_case | `move_up`、`restart` |
| 概念主名 | 跨语言只做大小写映射；同一概念不再造别名 | `trail/Trail`、`max_len/MaxLen`、`steps/Steps`、`mech_cells/MechCells` |
| 坐标 | 格子用 `cell: Vector2i`；像素用 `position: Vector2` | `head_cell`、`world_position` |
| 布尔 / 计数 / 单位 | 布尔用 `is_` / `has_` / `can_`；计数 `_count`；时间 `_sec` / `_ms`；像素 `_px` | `is_locked`、`step_count`、`grow_anim_sec` |

> 统一的是概念与语义：`tail` 只表示尾端，不能混指最大身长或整条身体；公式符号 `L`、`g` 只按需求文档在推导/数学注释中使用，代码接口用完整主名。C# 成员按本节第 13 条转 PascalCase，JSON 字段仍用 `snake_case`。
> **兼容外壳冻结**：已在 `.tscn` 使用的 `@export`、信号签名、存档键和 Autoload 公共接口不随改名变化；只改内部变量与私有实现名，逐文件核对，禁止全仓盲目替换。

## 3. 类型标注
- 函数参数与返回值**必须**标类型（`func add(a: int) -> int:`）。
- 成员变量尽量标类型（`var level: int = 0`）；节点引用 `@onready var x: Node2D = $Path`。
- 容器用泛型（`Array[Vector2i]`、`Dictionary` key/value 注明）。

## 4. 信号
- 声明带类型参数：`signal food_eaten(pos: Vector2i)`。
- 跨系统通信用 `EventManager.*`，**禁止** `get_node("/root/OtherSystem")` 硬引用。
- 连接在 `_ready()` 顶部集中声明；`connect` 用可调用形式 `EventManager.x.connect(_on_x)`。
- 发送用 `emit`，**禁止**字符串 `emit_signal("xxx")`。
- 新增玩法信号：追加到 `EventManager` 文件尾 `## Gameplay` 区块，勿删改既有签名（见 [架构说明](../../architecture/架构说明.md) §3）。

## 5. 节点引用
- **必须** `@onready` 缓存；**禁止**在 `_process`/`_physics_process` 里 `get_node`。
- 路径用相对（`$EntityRoot`），避免长绝对路径。

## 6. 输入
- 用 `Input.is_action_pressed("move_up")`，**禁止**裸查键码。
- 新动作先在 `project.godot` `[input]` 登记（如 `restart`=R）再使用。

## 7. 网格玩法判定
- 本作基于数据网格，**不使用物理碰撞**；障碍/机关/可走由数据判定，规则唯一权威在 C# `RuleState`（经 `LevelState` 适配）。`GridSystem` 只承载场景网格数据；其中旧 GDScript 判定方法是带说明的历史保留，不得接入现役流程。
- 关卡的 S/E/食物/机关通过**场景摆放**（Level_*.tscn 实体节点 + `cell` 导出）定义；障碍**不是实体**，由 `Obstacles` TileMapLayer 涂格定义（被涂格=不可走）。**禁止在脚本里硬编码关卡布局**。

## 8. 错误处理
- 边界（外部输入、资源获取失败）用 `push_warning/push_error` + 早返回。
- **禁止**静默吞 warning/error。
- 内部信任代码不冗余判空校验。

## 9. `_process` 纪律
- 回合制游戏尽量少轮询；移动/生长/胜负全部事件驱动。
- 不在 `_process` 做重分配、`load`、`get_node`。

## 10. 资源 / 场景
- 场景与资源经显式 `load()` 获取（可缓存引用复用），**禁止**在热路径反复 `load()`；路径统一写在常量/调用处。
- 切场景走 `GameManager.change_scene()`（选关进关卡用 `GameManager.start_level`），禁止裸 `change_scene`。
- 数值一律来自 `Balance.tres`（全局基准）或关卡根节点导出 `*_override`（0=沿用全局）；**禁止在代码里硬编码玩法数值**（如 6 步、+2、1/5/9/13/21 只可出现在集中常量定义并注释权威出处）。

## 11. 注释
- 只在"为什么"非显而易见处注释，**禁止**复述代码。
- TODO 格式：`# TODO(角色): 描述`，如 `# TODO(qa): 补 C-07 回归用例`。

## 12. 禁止
- ❌ 在 `Scripts/Algorithms/` 之外混入 C#；C# 仅限算法层（规则 / 搜索 / 生成 / 评分唯一权威）
- ❌ 第三方插件 / NuGet 包（除非人类明确同意并登记开发文档 §3.9）
- ❌ `print()` 进生产代码（用 `push_warning/push_error`）
- ❌ 在 Autoload 公共接口上擅自改签名
- ❌ 未经人类确认擅自修改已冻结玩法规则（改需走功能需求文档）
- ❌ 关卡布局 / 机关形状硬编码进脚本

## 13. C#（算法层）

> 适用范围：`Scripts/Algorithms/**/*.cs`。玩法规则唯一实现为 `RuleState`；生成 / 搜索 / 评分不得访问节点、场景、信号。

- **命名空间**：`Growth.Algorithms`（子目录追加 `Generation` / `Search` / `Scoring`）；类用 `sealed class`，数据契约用 public 属性。
- **命名**：类 / 方法 / 公共成员 PascalCase，私有字段 `_camelCase`；文件与主类同名。
- **热路径**：只用纯 C# 类型（`Cell` / `List<Cell>` / `Span`），结束才转 `Godot.Collections`；禁止在生成 / 求解热路径 `new Dictionary`。
- **数据契约**：统一 `System.Text.Json` + `SnakeCaseLower`，`Cell` 用 `[x, y]`；新增字段必须保证旧 JSON 可反序列化。
- **规则结果（2026-12-23）**：`RuleState.StepOutcome.Events` 是单步规范结果，顺序固定为 `Moved/Truncated → FoodEaten → Grew → Won/Deadlocked`；旧 `Accepted/...` 字段只能从事件列表派生，不得另设一套赋值真相。新增规则结果须同步 `RuleStepEvent.cs`、`RuleState.Step` 字典的 `events`、`LevelState._parse_step_event` 与 `Level._step` 消费者，并补契约测试；表现层按事件顺序编排，不在 GDScript 重新推理规则。
- **关卡规格（2026-12-23）**：`LevelSpec` 字段变更必须同步 `LevelSpecOps.Clone/Normalize/Validate` 与 `LevelSpecOpsDocument`；现役 GDScript 关卡链路只经 `LevelSpecAdapter.gd` 读取/构造，禁止在各调用点手写字段克隆或默认值（归档旧模块除外）。`RuleState.SetupFromSpec` 是权威入口，旧 13 参 `Setup` 只作兼容包装。
- **生成门面与诊断（2026-12-23）**：`GenerationJob` 是公开门面；演化主线走 `EvolutionGenerationJob`，旧模型兼容走 `LegacyGenerationJob`，不要在现役调用点直接拼装旧任务或直接调 `FlowerEvolutionGenerator.Generate` 绕过门面。V6 / Interaction 诊断只能经 `GenerationDiagnostics` / `GenerationService` 开关附加（默认仅 QA/editor），不得参与玩家可见分值；改诊断时保证关闭路径的 `spec` / `route` / 玩法指标不变。
- **降级**：算法异常 / 超预算必须降级（返回存档最优 / `UNKNOWN`），不得崩溃游戏；生成路线必须经 `RuleState` 重放校验。
- **依赖**：不引入 NuGet 包；C# 提交根 `.csproj`，`bin/obj` 不入库。
- **拆分**：状态共享多的大类用 `主类名.职责.cs` 的同 namespace partial 文件承载；不得借 partial 新增全局可变状态或改变调用顺序。
