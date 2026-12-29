extends Node
## ============================================================================
## LevelSolver — 离线关卡可解性求解器（headless）
## ----------------------------------------------------------------------------
## 运行：
##   godot --headless --path . res://tools/LevelSolver.tscn
##   godot --headless --path . res://tools/LevelSolver.tscn -- --level 7 --astar
##   godot --headless --path . res://tools/LevelSolver.tscn -- --level 7 --audit
## 参数：
##   --level N        只跑指定关卡
##   --astar          使用 A* + incumbent（否则精确 BFS）
##   --audit          额外跑 shield_off / no_cut / short_trunc_only / gate_shift 反事实
##   --intent NAMES   跑意图监视器反例检验（all 或逗号分隔：must_cut,must_shield,...）
##   --incumbent R    指定已知上界路线（默认读取 tests/fixtures/witnesses）
## 输出：每关 SOLVABLE / UNSOLVABLE / UNKNOWN + 上界 / 下界 / gap / 路线 / 状态数
##
## 规则与搜索统一由 C# 提供（Scripts/Algorithms/RuleState + ExactBfsSolver）；
## 本工具只负责加载关卡、打印结果，并用同一 RuleState 重放校验路线。
## ============================================================================

const LEVELS_DIR := "res://Scenes/Levels"
const WITNESS_DIR := "res://tests/fixtures/witnesses"
## 搜索节点预算；超出则报 UNKNOWN（不谎报无解）
const MAX_STATES := 6_000_000
## short_trunc_only 审计的截断上限（v6 初始 K=8）
const SHORT_TRUNC_K := 8

var _only_level := -1
var _use_astar := false
var _audit := false
var _intent_arg := ""
var _incumbent := ""


func _ready() -> void:
	_parse_args()
	var paths := _list_levels()
	if _only_level > 0:
		var selected: Array[String] = []
		for path in paths:
			var ps := load(path) as PackedScene
			if ps == null:
				continue
			var probe := ps.instantiate()
			if probe == null:
				continue
			var lid := int(probe.get("level_id"))
			probe.free()
			if lid == _only_level:
				selected.append(path)
		if selected.is_empty():
			var prefix := "Level_%02d_" % _only_level
			for path in paths:
				if path.get_file().begins_with(prefix):
					selected.append(path)
		paths = selected
	if paths.is_empty():
		push_error("LevelSolver: 未找到匹配的 Level_*.tscn")
		get_tree().quit(1)
		return

	var totals := {"SOLVABLE": 0, "UNSOLVABLE": 0, "UNKNOWN": 0, "MODEL_ERROR": 0}
	for path in paths:
		var r := await _solve_one(path)
		if r.is_empty():
			totals["MODEL_ERROR"] = int(totals["MODEL_ERROR"]) + 1
			continue
		var status := str(r.get("status", "UNKNOWN"))
		totals[status] = int(totals.get(status, 0)) + 1

	print("")
	print("=== 汇总 SOLVABLE=%d UNSOLVABLE=%d UNKNOWN=%d MODEL_ERROR=%d ===" % [
		totals["SOLVABLE"], totals["UNSOLVABLE"], totals["UNKNOWN"], totals["MODEL_ERROR"]
	])
	var bad := int(totals["UNSOLVABLE"]) + int(totals["MODEL_ERROR"])
	if not _audit:
		bad += int(totals["UNKNOWN"])
	get_tree().quit(0 if bad == 0 else 2)


func _solve_one(path: String) -> Dictionary:
	var ps := load(path) as PackedScene
	if ps == null:
		push_error("LevelSolver: 无法加载 %s" % path)
		return {}
	var level := ps.instantiate()
	if level == null:
		return {}

	# 关掉剧情，避免 headless 求解时等待/播放演出
	level.set("story_start", "")
	level.set("story_win", "")
	level.set("story_fail", "")
	add_child(level)
	await get_tree().process_frame

	var st: LevelState = level.get("state")
	if st == null or st.trail.is_empty():
		push_error("LevelSolver: %s 未构建 LevelState" % path)
		level.queue_free()
		await get_tree().process_frame
		return {}

	var level_id := int(level.get("level_id"))
	print("[Level %d] %s" % [level_id, str(level.get("level_name"))])
	var incumbent := _incumbent
	if incumbent.is_empty():
		incumbent = _load_witness(level_id)

	var t0 := Time.get_ticks_msec()
	var result: Dictionary
	if _use_astar or _audit:
		result = st.solve_astar(MAX_STATES, incumbent)
	else:
		result = st.solve_exact(MAX_STATES)
	var elapsed := Time.get_ticks_msec() - t0
	_print_result(result, elapsed)

	if result.get("status", "") == "SOLVABLE":
		var ok := _verify(st, str(result.get("route", "")))
		print("  verify = %s" % ("OK" if ok else "FAILED"))
		if not ok:
			result["status"] = "MODEL_ERROR"

	if _audit:
		_run_audit(st, incumbent)

	if not _intent_arg.is_empty():
		var bad_intent := _run_intents(st)
		if bad_intent:
			result["status"] = "MODEL_ERROR"

	level.queue_free()
	await get_tree().process_frame
	return result


func _print_result(result: Dictionary, elapsed: int) -> void:
	print("  status = %s" % str(result.get("status", "?")))
	print("  states = %d" % int(result.get("states", 0)))
	print("  expanded = %d" % int(result.get("expanded", 0)))
	print("  time   = %d ms" % elapsed)
	print("  best_upper=%d lower_bound=%d gap=%d exhaustive=%s incumbent=%s" % [
		int(result.get("best_upper", -1)),
		int(result.get("lower_bound", -1)),
		int(result.get("gap", -1)),
		str(result.get("exhaustive", false)),
		str(result.get("incumbent_used", false)),
	])
	if str(result.get("status", "")) == "SOLVABLE":
		print("  steps  = %d" % int(result.get("steps", 0)))
		print("  route  = %s" % str(result.get("route", "")))
	else:
		print("  reason = %s" % str(result.get("reason", "")))


func _run_audit(st: LevelState, incumbent: String) -> void:
	print("  --- audit ---")
	var r := st.run_counterfactual("shield_off", MAX_STATES, 0, incumbent)
	_print_audit("shield_off", r)
	r = st.run_counterfactual("no_cut", MAX_STATES, 0, "")
	_print_audit("no_cut", r)
	r = st.run_counterfactual("short_trunc_only", MAX_STATES, SHORT_TRUNC_K, incumbent)
	_print_audit("short_trunc_only(K=%d)" % SHORT_TRUNC_K, r)
	for delta in [-1, 1]:
		r = st.run_counterfactual("gate_shift", MAX_STATES, delta, incumbent)
		_print_audit("gate_shift(%+d)" % delta, r)


func _run_intents(st: LevelState) -> bool:
	print("  --- intent ---")
	var targets: Array[String] = []
	if _intent_arg.to_lower() == "all":
		targets = st.list_applicable_intents()
	else:
		for raw in _intent_arg.split(",", false):
			var name := raw.strip_edges().to_lower()
			if not name.is_empty():
				targets.append(name)
	var saw_model_error := false
	for intent_name in targets:
		var r := st.check_intent(intent_name, MAX_STATES)
		var status := str(r.get("status", "UNKNOWN"))
		print("  [intent:%s] status=%s steps=%d exhaustive=%s states=%d ms=%d route=%s reason=%s" % [
			intent_name,
			status,
			int(r.get("counterexample_steps", -1)),
			str(r.get("exhaustive", false)),
			int(r.get("states", 0)),
			int(r.get("elapsed_ms", 0)),
			str(r.get("counterexample_route", "")),
			str(r.get("reason", "")),
		])
		if status == "MODEL_ERROR":
			saw_model_error = true
	return saw_model_error


func _print_audit(name: String, result: Dictionary) -> void:
	var route_str := str(result.get("route", ""))
	var route_suffix := (" route=%s" % route_str) if (name == "no_cut" and not route_str.is_empty()) else ""
	print("  [%s] status=%s best_upper=%d lower_bound=%d gap=%d exhaustive=%s%s reason=%s" % [
		name,
		str(result.get("status", "?")),
		int(result.get("best_upper", -1)),
		int(result.get("lower_bound", -1)),
		int(result.get("gap", -1)),
		str(result.get("exhaustive", false)),
		route_suffix,
		str(result.get("reason", "")),
	])


func _load_witness(level_id: int) -> String:
	var path := WITNESS_DIR.path_join("level_%02d.json" % level_id)
	if not FileAccess.file_exists(path):
		return ""
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		return str(parsed.get("route", ""))
	return ""


## 用同一份 RuleState 重放路线；每步都检查 accepted / 死局 / 最终到 E
func _verify(st: LevelState, route: String) -> bool:
	if route.is_empty():
		return false
	st.start()
	for ch in route:
		var d := _dir_for_char(ch)
		if d == Vector2i.ZERO:
			return false
		var res := st.step(d)
		if not res.accepted:
			return false
		if not res.deadlock_msg.is_empty() and not res.won:
			return false
	return st.head == st.goal_cell


func _dir_for_char(ch: String) -> Vector2i:
	match ch:
		"A": return Vector2i.LEFT
		"D": return Vector2i.RIGHT
		"W": return Vector2i.UP
		"S": return Vector2i.DOWN
	return Vector2i.ZERO


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		var arg := args[i]
		if arg == "--level":
			i += 1
			if i < args.size():
				_only_level = int(args[i])
		elif arg == "--astar":
			_use_astar = true
		elif arg == "--audit":
			_audit = true
		elif arg == "--intent":
			i += 1
			if i < args.size():
				_intent_arg = str(args[i])
		elif arg.begins_with("--intent="):
			_intent_arg = arg.substr("--intent=".length())
		elif arg == "--incumbent":
			i += 1
			if i < args.size():
				_incumbent = str(args[i])
		i += 1


func _list_levels() -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(LEVELS_DIR)
	if dir == null:
		return out
	dir.list_dir_begin()
	var fname := dir.get_next()
	while fname != "":
		if not dir.current_is_dir():
			var scene_name := fname.trim_suffix(".remap")
			if scene_name.begins_with("Level_") and scene_name.ends_with(".tscn") \
					and scene_name != "LevelTemplate.tscn":
				out.append(LEVELS_DIR.path_join(scene_name))
		fname = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out
