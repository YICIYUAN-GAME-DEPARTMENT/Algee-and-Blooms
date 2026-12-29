extends Node
## 永久关卡整流程冒烟（headless）：经由真实 Level 场景的 _step 驱动 L1–L5 黄金路线，
## 确认事件流重构后的表现编排仍会锁/解锁、推进步数、记录路线并最终通关。
## 不是规则求解对拍（规则/事件契约在 StepEventContractTests 与 RuleKernelParityTests）；
## 这里只验证 Level 场景 + LevelState + 规则 + 输入锁 + 结算能协同工作。
## 运行：godot --headless --fixed-fps 60 --path . res://tests/core/LevelFlowTests.tscn
## 建议用 tools/RunRegression.ps1（会隔离 APPDATA，避免测试通关写真实存档）。

const FIXTURE_PATH := "res://tests/fixtures/levels_expected.json"
const LEVEL_SCENES := [
	"",
	"res://Scenes/Levels/Level_01_move.tscn",
	"res://Scenes/Levels/Level_02_petals.tscn",
	"res://Scenes/Levels/Level_03_obstacles.tscn",
	"res://Scenes/Levels/Level_04_GrowingFlowers.tscn",
	"res://Scenes/Levels/Level_05_CounterIt.tscn",
]
const DIRS := {
	"A": Vector2i.LEFT,
	"D": Vector2i.RIGHT,
	"W": Vector2i.UP,
	"S": Vector2i.DOWN,
}
const MAX_FRAMES_PER_STEP := 600

var _passed := 0
var _failed := 0
var _finished := false


func _ready() -> void:
	# 任何 await 中断时也必须退出，避免 headless 回归悬挂。
	get_tree().create_timer(30.0).timeout.connect(_on_watchdog)
	var gm: Node = get_node("/root/GameManager")
	gm.set("automation_run", true)
	_check_telemetry_isolation()
	_disconnect_game_audio_for_test()
	var raw := FileAccess.get_file_as_string(FIXTURE_PATH)
	var parsed: Variant = JSON.parse_string(raw)
	if not parsed is Dictionary:
		_fail("read %s" % FIXTURE_PATH)
		_finish()
		return
	var levels: Array = (parsed as Dictionary).get("levels", [])
	for entry: Variant in levels:
		var data := entry as Dictionary
		var level_id := int(data.get("level_id", 0))
		if level_id < 1 or level_id >= LEVEL_SCENES.size():
			continue
		await _run_level(level_id, str(data.get("route", "")), int(data.get("steps", -1)))
	_finish()


func _run_level(level_id: int, route: String, expected_steps: int) -> void:
	var packed := load(LEVEL_SCENES[level_id]) as PackedScene
	if packed == null:
		_fail("L%d: load scene" % level_id)
		return
	var level: Variant = packed.instantiate()
	level.set("story_start", "")
	level.set("story_win", "")
	level.set("story_fail", "")
	level.set("decor_seed_code", "FLOW_SNAPSHOT")  # 固定装饰种子，避免环境差异
	add_child(level)
	await get_tree().process_frame
	_check(level._level_spec != null and level._level_spec.is_valid(), "L%d: LevelSpec 有效" % level_id)
	_check(level.trail.size() == 1 and level.steps == 0, "L%d: 初始步数/轨迹就绪" % level_id)
	_check(not level.finished and not level.input_locked, "L%d: 初始可操作" % level_id)

	var grew_steps := 0
	var accepted_all := true
	for i: int in range(route.length()):
		var ch := route.substr(i, 1)
		if not DIRS.has(ch):
			accepted_all = false
			break
		var before_steps := int(level.steps)
		level._step(DIRS[ch])
		var lock_seen := bool(level.input_locked)
		var guard := 0
		while bool(level.input_locked) and guard < MAX_FRAMES_PER_STEP:
			await get_tree().process_frame
			guard += 1
		if guard >= MAX_FRAMES_PER_STEP:
			_fail("L%d step %d: 输入锁等待超时" % [level_id, i])
			break
		# 无生长的 _step 同步完成；生长时等计时器恢复后再给一帧让 _step 的后续事件跑完。
		await get_tree().process_frame
		if int(level.steps) != before_steps + 1:
			accepted_all = false
			break
		if lock_seen:
			grew_steps += 1
			if bool(level.input_locked):
				_fail("L%d step %d: 生长后输入锁未释放" % [level_id, i])
	# 任何异常协程都不能被当成通关：逐条断言最终状态。
	_check(accepted_all, "L%d: 黄金路线经 Level._step 全部有效（路线 %s）" % [level_id, route])
	_check(int(level.steps) == expected_steps, "L%d: 步数=%d" % [level_id, int(level.steps)])
	_check(bool(level.finished), "L%d: 到达终点后 finished=true" % level_id)
	_check(not bool(level._failed), "L%d: 胜利后未误判死局" % level_id)
	_check(level.state.head == level.state.goal_cell, "L%d: 头部在终点格" % level_id)
	_check(str(level._telemetry._player_route) == route, "L%d: 遥测路线与黄金路线逐字一致" % level_id)
	var rendered_ok: bool = (level._stage3d != null and level.trail.size() > 0) or (level._player_cells != null and level._player_cells.get_used_cells().size() > 0)
	_check(rendered_ok, "L%d: 玩家表现层已渲染" % level_id)
	if level_id == 4 or level_id == 5:
		_check(grew_steps > 0, "L%d: 至少触发一次生长输入锁并解锁" % level_id)
	remove_child(level)
	# 测试中的全部生长 await 已结束；立即 free 可释放场景资源与 Tween，避免退出期泄漏噪声。
	level.free()
	await get_tree().process_frame


func _check_telemetry_isolation() -> void:
	_check(TelemetryStore.resolve_dir("release", false) == "user://telemetry", "Telemetry: release 写入 user://telemetry")
	_check(TelemetryStore.resolve_dir("dev", false) == "res://data/telemetry", "Telemetry: dev 写入 res://data/telemetry")
	_check(TelemetryStore.resolve_dir("qa", false) == "user://telemetry_qa", "Telemetry: qa 写入 user://telemetry_qa")
	_check(TelemetryStore.resolve_dir("dev", true) == "user://telemetry_test", "Telemetry: dev 测试态写入 user://telemetry_test")
	_check(TelemetryStore.resolve_dir("release", true) == "user://telemetry_test", "Telemetry: release 测试态写入 user://telemetry_test")
	_check(TelemetryStore.resolve_dir("unknown", false) == "user://telemetry_test", "Telemetry: unknown 兜底写入 user://telemetry_test")
	var telemetry: Node = get_node("/root/Telemetry")
	var active_dir := str(telemetry.call("storage_dir"))
	_check(active_dir == "user://telemetry_test", "Telemetry: 当前 headless 运行指向 user://telemetry_test")
	_check(not bool(telemetry.call("can_collect")), "Telemetry: 当前 headless 运行不开启采集")
	var dev_files_before := TelemetryStore.list_files("res://data/telemetry")
	var prod_files_before := TelemetryStore.list_files("user://telemetry")
	var ok := TelemetryStore.append({"event": "isolation_probe"}, active_dir)
	_check(ok, "TelemetryStore: 测试目录 append 成功")
	_check(TelemetryStore.list_files(active_dir).size() == 1, "TelemetryStore: 测试目录 list_files 可见 Probe 文件")
	TelemetryStore.delete_all(active_dir)
	_check(TelemetryStore.list_files(active_dir).is_empty(), "TelemetryStore: 测试目录 delete_all 已清空")
	_check(TelemetryStore.list_files("res://data/telemetry") == dev_files_before, "TelemetryStore: 未写入 res://data/telemetry")
	_check(TelemetryStore.list_files("user://telemetry") == prod_files_before, "TelemetryStore: 未写入 user://telemetry")


func _check(condition: bool, name: String) -> void:
	if condition:
		_passed += 1
	else:
		_fail(name)


func _fail(name: String) -> void:
	_failed += 1
	printerr("FAIL " + name)


func _disconnect_game_audio_for_test() -> void:
	# 本测试不验证音频，但约 0.1 秒就通关五关；headless 的音频播放来不及在退出期回收。
	# 仅在本测试进程断开 SfxManager 的事件订阅（不删节点、不改生产代码），避免真实音效的
	# AudioStreamPlayback 残留成退出期资源占用；其他信号（遥测、结算、断言依赖）保持连接。
	var sfx: Node = get_node_or_null("/root/SfxManager")
	var em: Node = get_node_or_null("/root/EventManager")
	if sfx == null or em == null:
		return
	for info: Dictionary in em.get_signal_list():
		var sig: Signal = em.get(info["name"])
		for connection: Dictionary in sig.get_connections():
			var callback: Callable = connection["callable"]
			if callback.get_object() == sfx:
				sig.disconnect(callback)


func _on_watchdog() -> void:
	if _finished:
		return
	printerr("FAIL LevelFlowTests watchdog timeout")
	get_tree().quit(2)


func _finish() -> void:
	_finished = true
	print("=== LevelFlowTests: %d checks passed, %d failed ===" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)
