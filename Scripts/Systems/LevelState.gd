class_name LevelState
extends RefCounted
## ============================================================================
## LevelState — 规则适配层（GDScript 侧唯一入口）
## ----------------------------------------------------------------------------
## 玩法规则唯一实现在 C# `Scripts/Algorithms/RuleState.cs`；本文件只做：
##   · 把关卡静态数据转发给 C# RuleState
##   · 每步后同步 trail / max_len / steps / finished 等字段
##   · 把 C# 返回的字典转换为原有 StepResult，保持 Level.gd 调用不变
## 权威规则：[docs/design/功能需求文档.md] §4.1–4.5
## ============================================================================

const RULE_STATE_SCRIPT := "res://Scripts/Algorithms/RuleState.cs"
const EXACT_SOLVER_SCRIPT := "res://Scripts/Algorithms/Search/ExactBfsSolver.cs"
const COUNTERFACTUAL_SCRIPT := "res://Scripts/Algorithms/Audit/CounterfactualRunner.cs"
const ROUTE_TIMELINE_SCRIPT := "res://Scripts/Algorithms/Search/RouteTimeline.cs"


## 一次有效行动中的规则事件；kind 决定读取哪个载荷（cell / added_mech_cells / message）。
class StepEvent:
	enum Kind {
		MOVED,
		TRUNCATED,
		FOOD_EATEN,
		GREW,
		WON,
		DEADLOCKED,
		WILTED,
		TRIGGERED_BLOOM,
		KEY_COLLECTED,
	}

	var kind: Kind
	var cell := Vector2i.ZERO
	var added_mech_cells: Array[Vector2i] = []
	var unlocked_doors: Array[Vector2i] = []
	var message := ""


## 一次有效行动的规则结果；表现层按 events 的因果顺序消费，旧字段保持兼容并由同一事件流派生
class StepResult:
	## 规范结果：Moved/Truncated → 可选 FoodEaten/Wilted/TriggeredBloom → 可选 Grew → 至多一个 Won/Deadlocked。
	var events: Array[StepEvent] = []
	## 兼容字段（由 events 填充；旧 C#/GDScript 调用方继续可用）。
	var accepted := false
	var truncated := false
	var ate_food := false
	var food_cell := Vector2i.ZERO
	var grew := false
	var won := false
	var deadlock_msg := ""
	var added_mech_cells: Array[Vector2i] = []


var spawn_cell := Vector2i.ZERO
var goal_cell := Vector2i.ZERO
var trail: Array[Vector2i] = []
var max_len := 3
var steps := 0
var food_len_gain := 2
var finished := false

var _core: RefCounted = null
var _solver: RefCounted = null
var _audit_runner: RefCounted = null
var _timeline_builder: RefCounted = null


func _ensure_core() -> void:
	if _core == null:
		_core = load(RULE_STATE_SCRIPT).new()
		# 表现层：判负只提示、不锁死后续移动（求解/生成/测试仍用默认的"死局即终结"）
		_core.call("SetEndOnDeadlock", false)


## 用唯一一份 LevelSpec 初始化规则（Level 在 _place_player 构造/取得后传入；生成 / 手编同路径）
func setup_from_spec(p_spec: LevelSpecAdapter) -> void:
	_ensure_core()
	if p_spec == null or not p_spec.is_valid():
		push_error("LevelState: LevelSpec 无效，无法初始化规则状态")
		return
	spawn_cell = p_spec.spawn_cell()
	goal_cell = p_spec.goal_cell()
	if not bool(_core.call("SetupFromSpec", p_spec.document())):
		push_error("LevelState: RuleState.SetupFromSpec 失败")
		return
	food_len_gain = int(_core.call("GetFoodLenGain"))


## 兼容旧签名（已无现役调用）：转发到同一个 LevelSpec 适配入口，不再直接搬运 10 个位置参数。
func setup(p_grid: GridSystem, p_spawn: Vector2i, p_goal: Vector2i,
		foods: Array[Vector2i], mech_centers: Array[Vector2i], mech_initial_levels: Array[int],
		p_max_len: int, p_growth_interval: int, p_food_len_gain: int, p_mech_cap: int) -> void:
	var spec := LevelSpecAdapter.from_handmade(0, "", p_grid, p_spawn, p_goal,
			foods, mech_centers, mech_initial_levels, p_max_len, p_growth_interval,
			p_food_len_gain, p_mech_cap)
	setup_from_spec(spec)


## 重置到关卡开局（可重复调用）；返回初始占格（供表现层播"范围初建"动画）
func start() -> Array[Vector2i]:
	_ensure_core()
	var claimed: Array = _core.call("Start")
	_sync_from_core()
	var out: Array[Vector2i] = []
	out.assign(claimed)
	return out


var head: Vector2i:
	get:
		return trail[-1] if not trail.is_empty() else spawn_cell


## 一次方向输入；无效移动/已结束返回空 events（accepted=false）且不计步
func step(dir: Vector2i) -> StepResult:
	_ensure_core()
	var res := StepResult.new()
	var raw: Dictionary = _core.call("Step", dir)
	_sync_from_core()
	# 这里是 snake_case kind → 具名 Kind 的唯一映射点；Level.gd 只按事件枚举消费。
	var raw_events: Array = raw.get("events", [])
	for raw_event: Dictionary in raw_events:
		var event := _parse_step_event(raw_event)
		if event == null:
			continue
		res.events.append(event)
		match event.kind:
			StepEvent.Kind.MOVED:
				res.accepted = true
			StepEvent.Kind.TRUNCATED:
				res.accepted = true
				res.truncated = true
			StepEvent.Kind.FOOD_EATEN:
				res.ate_food = true
				res.food_cell = event.cell
			StepEvent.Kind.GREW:
				res.grew = true
				res.added_mech_cells.assign(event.added_mech_cells)
			StepEvent.Kind.WON:
				res.won = true
			StepEvent.Kind.DEADLOCKED:
				res.deadlock_msg = event.message
	return res


func _parse_step_event(raw: Dictionary) -> StepEvent:
	var kind_name := str(raw.get("kind", ""))
	var event := StepEvent.new()
	match kind_name:
		"moved":
			event.kind = StepEvent.Kind.MOVED
		"truncated":
			event.kind = StepEvent.Kind.TRUNCATED
		"food_eaten":
			event.kind = StepEvent.Kind.FOOD_EATEN
		"key_collected":
			event.kind = StepEvent.Kind.KEY_COLLECTED
		"wilted":
			event.kind = StepEvent.Kind.WILTED
		"triggered_bloom":
			event.kind = StepEvent.Kind.TRIGGERED_BLOOM
		"grew":
			event.kind = StepEvent.Kind.GREW
		"won":
			event.kind = StepEvent.Kind.WON
		"deadlocked":
			event.kind = StepEvent.Kind.DEADLOCKED
		_:
			push_warning("LevelState: 未知规则事件 kind=%s" % kind_name)
			return null
	event.cell = raw.get("cell", Vector2i.ZERO)
	var added: Array = raw.get("added_mech_cells", [])
	event.added_mech_cells.assign(added)
	var unlocked: Array = raw.get("unlocked_doors", [])
	event.unlocked_doors.assign(unlocked)
	event.message = str(raw.get("message", ""))
	return event


## 当前机关实际占格（= 常规周期生长花占格 ∪ 已触发 A1 占格）
func get_claimed_cells() -> Array[Vector2i]:
	_ensure_core()
	var claimed: Array = _core.call("GetClaimedCells")
	var out: Array[Vector2i] = []
	out.assign(claimed)
	return out


## 当前常规周期生长花的实际占格（供 MechanismCells 层独立绘制）
func get_regular_claimed_cells() -> Array[Vector2i]:
	_ensure_core()
	var claimed: Array = _core.call("GetRegularClaimedCells")
	var out: Array[Vector2i] = []
	out.assign(claimed)
	return out


## 当前已触发的机关 A1 实际占格（供 TriggeredBloomCells 层独立绘制）
func get_triggered_claimed_cells() -> Array[Vector2i]:
	_ensure_core()
	var claimed: Array = _core.call("GetTriggeredClaimedCells")
	var out: Array[Vector2i] = []
	out.assign(claimed)
	return out


## 未来最终覆盖但暂未轮到下次生长的地板格（coverStep > g + 1）
func get_future_range_cells() -> Array[Vector2i]:
	_ensure_core()
	var cells: Array = _core.call("GetFutureRangeCells")
	var out: Array[Vector2i] = []
	out.assign(cells)
	return out


## 下次生长即将覆盖的地板格（coverStep == g + 1 与已腾空的被遮挡格）
func get_next_growth_cells() -> Array[Vector2i]:
	_ensure_core()
	var cells: Array = _core.call("GetNextGrowthCells")
	var out: Array[Vector2i] = []
	out.assign(cells)
	return out


## 当前已凋谢的 B 格（供表现层开局同步 / 测试核对）
func get_wilted_cells() -> Array[Vector2i]:
	_ensure_core()
	var cells: Array = _core.call("GetWiltedCells")
	var out: Array[Vector2i] = []
	out.assign(cells)
	return out


## 已触发的 A1 组位掩码（bit i = 第 i 组已触发；超过 31 组时请用 is_triggered_index）
func get_triggered_mask() -> int:
	_ensure_core()
	return int(_core.call("GetTriggeredMask"))


## 第 index 组 A1 是否已触发（无数量上限）
func is_triggered_index(index: int) -> bool:
	_ensure_core()
	return bool(_core.call("IsTriggeredIndex", index))


## 第 index 组 A1 的有效绽放预览格（地板内且非障碍/S/E）
func get_triggered_preview_cells(index: int) -> Array[Vector2i]:
	_ensure_core()
	var cells: Array = _core.call("GetTriggeredPreviewCells", index)
	var out: Array[Vector2i] = []
	out.assign(cells)
	return out


## 指定 key_id 当前已拾取的钥匙数量
func get_collected_key_count(key_id: int) -> int:
	_ensure_core()
	return int(_core.call("GetCollectedKeyCount", key_id))


## 第 index 扇门解析后的开门所需钥匙数（0 已按同组钥匙总数解析，至少为 1）
func get_door_required_count(index: int) -> int:
	_ensure_core()
	return int(_core.call("GetDoorRequiredCount", index))


## 第 index 扇门当前是否已解锁
func is_door_unlocked(index: int) -> bool:
	_ensure_core()
	return bool(_core.call("IsDoorUnlocked", index))


## 当前仍处于锁定状态的门格
func get_locked_door_cells() -> Array[Vector2i]:
	_ensure_core()
	var cells: Array = _core.call("GetLockedDoorCells")
	var out: Array[Vector2i] = []
	out.assign(cells)
	return out


## 死局检查；返回空串表示仍可继续（胜利由调用方优先处理）
func check_deadlock() -> String:
	_ensure_core()
	return str(_core.call("CheckDeadlock"))


func get_remaining_steps() -> int:
	_ensure_core()
	return int(_core.call("GetRemainingSteps"))


func get_growth_countdown() -> int:
	_ensure_core()
	return int(_core.call("GetGrowthCountdown"))


func get_max_mech_level() -> int:
	_ensure_core()
	return int(_core.call("GetMaxMechLevel"))


## 各机关当前阶段（按中心顺序；负值表示尚未激活）
func get_mech_levels() -> Array[int]:
	_ensure_core()
	var levels: Array = _core.call("GetMechLevels")
	var out: Array[int] = []
	out.assign(levels)
	return out


func has_mechanisms() -> bool:
	_ensure_core()
	return bool(_core.call("HasMechanisms"))


## 精确 BFS（工具 / 后续提示使用）；委托给 C# ExactBfsSolver
func solve_exact(max_states: int) -> Dictionary:
	_ensure_core()
	if _solver == null:
		_solver = load(EXACT_SOLVER_SCRIPT).new()
	return _solver.call("Solve", _core, max_states)


## A* + incumbent（工具 / 审计）；返回 SearchReport 字段
func solve_astar(max_states: int, incumbent_route: String = "") -> Dictionary:
	_ensure_core()
	if _solver == null:
		_solver = load(EXACT_SOLVER_SCRIPT).new()
	return _solver.call("SolveAStar", _core, max_states, incumbent_route)


## 从当前运行态（残局）出发求剩余最优解；返回 SearchReport 字段
func solve_astar_from_current(max_states: int) -> Dictionary:
	_ensure_core()
	if _solver == null:
		_solver = load(EXACT_SOLVER_SCRIPT).new()
	return _solver.call("SolveAStarFromCurrent", _core, max_states)


## 无副作用重放路线并生成逐帧时间线（供 3D 提示与 2D 编辑器回放）
func build_route_timeline(route: String) -> Dictionary:
	_ensure_core()
	if _timeline_builder == null:
		_timeline_builder = load(ROUTE_TIMELINE_SCRIPT).new()
	return _timeline_builder.call("Build", _core, route)


## 反事实审计：shield_off / no_cut / short_trunc_only / gate_shift
func run_counterfactual(kind: String, max_states: int, param: int = 0,
		incumbent_route: String = "") -> Dictionary:
	_ensure_core()
	if _audit_runner == null:
		_audit_runner = load(COUNTERFACTUAL_SCRIPT).new()
	match kind:
		"shield_off":
			return _audit_runner.call("RunShieldOff", _core, max_states, incumbent_route)
		"no_cut":
			return _audit_runner.call("RunNoCut", _core, max_states, incumbent_route)
		"short_trunc_only":
			return _audit_runner.call("RunShortTruncOnly", _core, max_states, param, incumbent_route)
		"gate_shift":
			return _audit_runner.call("RunGateShift", _core, max_states, param, incumbent_route)
		_:
			push_error("LevelState: 未知反事实 %s" % kind)
			return {}


## 意图反例检验（无步数差上限）：CHEESE_FOUND / PROVEN_NECESSARY / UNKNOWN / MODEL_ERROR
func check_intent(intent_name: String, max_states: int) -> Dictionary:
	_ensure_core()
	if _audit_runner == null:
		_audit_runner = load(COUNTERFACTUAL_SCRIPT).new()
	return _audit_runner.call("RunIntentCheck", _core, intent_name, max_states)


## 返回当前关卡适用的意图监视器名称列表
func list_applicable_intents() -> Array[String]:
	_ensure_core()
	if _audit_runner == null:
		_audit_runner = load(COUNTERFACTUAL_SCRIPT).new()
	var raw: Array = _audit_runner.call("ListApplicableIntents", _core)
	var out: Array[String] = []
	for item in raw:
		out.append(str(item))
	return out


func _sync_from_core() -> void:
	trail.assign(_core.call("GetTrail"))
	max_len = int(_core.call("GetMaxLen"))
	steps = int(_core.call("GetSteps"))
	finished = bool(_core.call("GetFinished"))
