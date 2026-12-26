extends Node3D
## ============================================================================
## V3StageSandbox — V3 Phase 0/1 可交互验证沙盒与第 2 幕高架垂直切片入口
## ----------------------------------------------------------------------------
## 快捷键：
##   WASD / 方向键：走真实 LevelState 规则（含截断、吃花瓣、机关 B 惊散、粉花生长）
##   R：重开 | 1：L1 密林 | 2：L8 高架+机关 B | 3：16x16 密林 | 4：16x16 第 2 幕高架全切片
##   P：正交↔透视 | M：下沉↔高架 | Q：循环三档画质 | V：减少动效 | T：50×重建 | H：隐藏 HUD
## ============================================================================

const LEVEL_01_PATH := "res://Scenes/Levels/Level_01_move.tscn"
const LEVEL_08_PATH := "res://Scenes/Levels/Level_08_NewBloomButWilting.tscn"

@onready var _cam: Camera3D = $Cam
@onready var _sun: DirectionalLight3D = $Sun
@onready var _stage_root: Node3D = $StageRoot
@onready var _actor_root: Node3D = $ActorRoot
@onready var _flora_root: Node3D = $FloraRoot
@onready var _debug_hud: CanvasLayer = $DebugHUD
@onready var _metrics_label: Label = $DebugHUD/Panel/MetricsLabel

var _assembler := Board3DAssembler.new()
var _road := Road3DBuilder.new()
var _props := Props3DView.new()
var _flora := Flora3DView.new()
var _standees := Standee25DView.new()
var _state := LevelState.new()

var _preset_idx := 4
var _perspective := "elevated"
var _use_orthographic := true
var _board_origin := Vector2i.ZERO
var _board_size := Vector2i(16, 16)
var _initial_wilting: Array[Vector2i] = []
var _active_foods: Array[Vector2i] = []
var _mech_centers: Array[Vector2i] = []
var _goal_cell := Vector2i.ZERO
var _last_build_stats: Dictionary = {}
var _last_rebuild_report := ""
var _hud_accum := 0.0
var _prewarmed := false


func _ready() -> void:
	_flora.attach(self, _flora_root, Color("#1F2D3A"))
	_standees.attach(self, _actor_root, Color("#1F2D3A"))
	if _sun != null:
		_standees.set_light_direction(-_sun.global_transform.basis.z)
	_apply_quality()
	_load_preset(4)
	if not _prewarmed:
		_prewarmed = true
		var mats: Array[Material] = []
		mats.append_array(_assembler.get_shared_materials())
		mats.append_array(_road.get_shared_materials())
		mats.append_array(_props.get_shared_materials())
		mats.append_array(_flora.get_shared_materials())
		mats.append_array(_standees.get_shared_materials())
		ShaderPrewarmer.warmup(self, mats)
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_refit_camera):
		vp.size_changed.connect(_refit_camera)


func _process(delta: float) -> void:
	_standees.update_idle(delta)
	_hud_accum += delta
	if _hud_accum >= 0.25:
		_hud_accum = 0.0
		_refresh_metrics()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var kev := event as InputEventKey
	if not kev.pressed or kev.echo:
		return
	match kev.keycode:
		KEY_1:
			_load_preset(1)
		KEY_2:
			_load_preset(2)
		KEY_3:
			_load_preset(3)
		KEY_4:
			_load_preset(4)
		KEY_R:
			_load_preset(_preset_idx)
		KEY_P:
			_use_orthographic = not _use_orthographic
			_refit_camera()
			_refresh_metrics()
		KEY_M:
			_perspective = "elevated" if _perspective == "recessed" else "recessed"
			_load_preset(_preset_idx, true)
		KEY_Q:
			var next_q := (SettingsManager.quality_preset + 1) % 3
			SettingsManager.set_quality_preset(next_q)
			_apply_quality()
			_refresh_metrics()
		KEY_V:
			SettingsManager.set_reduced_motion(not SettingsManager.reduced_motion)
			_apply_reduced_motion()
			_refresh_metrics()
		KEY_H:
			_debug_hud.visible = not _debug_hud.visible
		KEY_T:
			_run_rebuild_stress_test()
		KEY_UP, KEY_W:
			_do_step(Vector2i.UP)
		KEY_DOWN, KEY_S:
			_do_step(Vector2i.DOWN)
		KEY_LEFT, KEY_A:
			_do_step(Vector2i.LEFT)
		KEY_RIGHT, KEY_D:
			_do_step(Vector2i.RIGHT)


func _load_preset(idx: int, keep_perspective: bool = false) -> void:
	_preset_idx = idx
	var data: Dictionary
	match idx:
		1:
			data = _extract_level_scene_data(LEVEL_01_PATH, "recessed")
		2:
			data = _extract_level_scene_data(LEVEL_08_PATH, "elevated")
		3:
			data = _build_stress_16x16_data("recessed")
		_:
			data = _build_stress_16x16_data("elevated")
	if not keep_perspective:
		_perspective = str(data["perspective"])

	var grid := GridSystem.new()
	var floor_cells: Array[Vector2i] = []
	floor_cells.assign(data["floor_cells"])
	var obstacle_cells: Array[Vector2i] = []
	obstacle_cells.assign(data["obstacle_cells"])
	var food_cells: Array[Vector2i] = []
	food_cells.assign(data["food_cells"])
	var mech_centers: Array[Vector2i] = []
	mech_centers.assign(data["mech_centers"])
	var mech_levels: Array[int] = []
	mech_levels.assign(data["mech_levels"])
	var wilting_cells: Array[Vector2i] = []
	wilting_cells.assign(data.get("wilting_cells", []))
	var origin: Vector2i = data["origin"]
	var board_size: Vector2i = data["size"]
	_board_origin = origin
	_board_size = board_size
	_initial_wilting = wilting_cells.duplicate()
	_active_foods = food_cells.duplicate()
	_mech_centers = mech_centers.duplicate()
	_goal_cell = data["goal"]

	grid.setup(origin, board_size)
	grid.set_floor_cells(floor_cells)
	for oc: Vector2i in obstacle_cells:
		grid.add_obstacle(oc)

	var spec := LevelSpecAdapter.from_handmade(
		idx,
		str(data["name"]),
		grid,
		data["spawn"],
		data["goal"],
		food_cells,
		mech_centers,
		mech_levels,
		int(data["max_len"]),
		int(data["growth_interval"]),
		int(data["food_len_gain"]),
		int(data["mech_cap"]),
		wilting_cells
	)
	_state = LevelState.new()
	_state.setup_from_spec(spec)
	_state.start()

	var is_elevated := (_perspective == "elevated")
	var shadow_tint := Color("#1F2D3A") if is_elevated else Color("#2A3328")
	var floor_color := Color(0.71, 0.72, 0.73) if is_elevated else Color(0.68, 0.73, 0.62)
	var wall_color := Color(0.46, 0.49, 0.52) if is_elevated else Color(0.46, 0.50, 0.40)
	var q_cfg := Stage3DQuality.get_preset_config(SettingsManager.quality_preset)

	_last_build_stats = _assembler.assemble(_stage_root, {
		"floor_cells": floor_cells,
		"obstacle_cells": obstacle_cells,
		"board_origin": origin,
		"board_size": board_size,
		"perspective": _perspective,
		"shadow_tint": shadow_tint,
		"floor_color": floor_color,
		"wall_color": wall_color,
		"reduced_motion": SettingsManager.reduced_motion,
		"enable_mist": bool(q_cfg["enable_mist_scroll"]),
		"skip_default_obstacles": is_elevated,
	})

	var surface_zones: Dictionary = {}
	if is_elevated:
		var road_stats := _road.build(_stage_root, {
			"floor_cells": floor_cells,
			"board_origin": origin,
			"board_size": board_size,
			"seed_salt": idx * 1009 + 42,
			"shadow_tint": shadow_tint,
		})
		surface_zones = road_stats.get("surface_zones", {})
		var mech_set: Dictionary = {}
		for mc: Vector2i in mech_centers:
			mech_set[mc] = true
		_props.build(_stage_root, {
			"obstacle_cells": obstacle_cells,
			"surface_zones": surface_zones,
			"mech_center_set": mech_set,
			"seed_salt": idx * 1009 + 42,
			"shadow_tint": shadow_tint,
		})
	else:
		_road.dispose(_stage_root)
		_props.dispose(_stage_root)

	_flora.attach(self, _flora_root, shadow_tint)
	_standees.set_shadow_tint(shadow_tint)
	_standees.setup_entities(data["spawn"], data["goal"], food_cells)
	_standees.sync_player(_state.trail, false, _current_urgency(), SettingsManager.reduced_motion)
	_sync_all_flora()
	_update_occlusion()
	_refit_camera()
	_refresh_metrics()


func _do_step(dir: Vector2i) -> void:
	var prev_trail: Array[Vector2i] = _state.trail.duplicate()
	var res := _state.step(dir)
	if res.events.is_empty():
		return
	for ev: LevelState.StepEvent in res.events:
		match ev.kind:
			LevelState.StepEvent.Kind.TRUNCATED:
				_standees.spawn_truncation_dissolve(prev_trail, _state.trail.size())
			LevelState.StepEvent.Kind.FOOD_EATEN:
				_active_foods.erase(ev.cell)
				_standees.remove_food(ev.cell, SettingsManager.reduced_motion)
			LevelState.StepEvent.Kind.WILTED:
				_flora.sync_wilting(_initial_wilting, _state.get_wilted_cells())
				_flora.play_wilt_fx(ev.cell, SettingsManager.reduced_motion)
			LevelState.StepEvent.Kind.GREW:
				_flora.pop_mech_cells(ev.added_mech_cells, GameManager.balance.grow_anim_sec, SettingsManager.reduced_motion)
	_standees.sync_player(_state.trail, true, _current_urgency(), SettingsManager.reduced_motion)
	_sync_all_flora()
	_update_occlusion()
	_refresh_metrics()


func _sync_all_flora() -> void:
	var urgent := _state.has_mechanisms() and _state.get_growth_countdown() == 1
	_flora.sync_mechanisms(_state.get_future_range_cells(), _state.get_next_growth_cells(),
			_state.get_regular_claimed_cells(), urgent, SettingsManager.reduced_motion)
	_flora.sync_mech_cores(_mech_centers, _state.get_mech_levels(), _state.get_regular_claimed_cells())
	_flora.sync_wilting(_initial_wilting, _state.get_wilted_cells())


func _update_occlusion() -> void:
	var active: Array[Vector2i] = []
	if not _state.trail.is_empty():
		active.append(_state.trail[_state.trail.size() - 1])
		active.append(_state.trail[0])
	active.append(_goal_cell)
	for fc: Vector2i in _active_foods:
		active.append(fc)
	_props.update_occlusion(active)


func _current_urgency() -> float:
	if not _state.has_mechanisms():
		return 0.0
	return 1.0 if _state.get_growth_countdown() == 1 else 0.0


func _apply_quality() -> void:
	var p := SettingsManager.quality_preset
	Stage3DQuality.apply_sun_quality(_sun, p)
	_standees.set_quality_preset(p)
	var cfg := Stage3DQuality.get_preset_config(p)
	_assembler.update_atmosphere(SettingsManager.reduced_motion, bool(cfg["enable_mist_scroll"]), _stage_root)


func _apply_reduced_motion() -> void:
	var rm := SettingsManager.reduced_motion
	_standees.set_reduced_motion(rm)
	_flora.set_reduced_motion(rm)
	var cfg := Stage3DQuality.get_preset_config(SettingsManager.quality_preset)
	_assembler.update_atmosphere(rm, bool(cfg["enable_mist_scroll"]), _stage_root)


func _refit_camera() -> void:
	var vp := get_viewport()
	var size := vp.get_visible_rect().size if vp != null else Vector2(1280, 720)
	Board3DAssembler.fit_camera(_cam, _board_origin, _board_size, size, _use_orthographic, 48.0, 24.0)
	Board3DAssembler.fit_sun_shadow(_sun, _board_origin, _board_size, _cam)


func _run_rebuild_stress_test() -> void:
	var t0 := Time.get_ticks_usec()
	var vram_before := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)
	var data := _build_stress_16x16_data(_perspective)
	var cfg := {
		"floor_cells": data["floor_cells"],
		"obstacle_cells": data["obstacle_cells"],
		"board_origin": data["origin"],
		"board_size": data["size"],
		"perspective": _perspective,
		"shadow_tint": Color("#1F2D3A") if _perspective == "elevated" else Color("#2A3328"),
		"reduced_motion": SettingsManager.reduced_motion,
		"enable_mist": true,
		"skip_default_obstacles": _perspective == "elevated",
	}
	for _i in range(50):
		_assembler.assemble(_stage_root, cfg)
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var vram_after := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)
	_last_rebuild_report = "50x rebuild %.1fms (avg %.2fms) | VRAM delta %.2fMB" % [
		elapsed_ms,
		elapsed_ms / 50.0,
		(vram_after - vram_before) / (1024.0 * 1024.0),
	]
	_load_preset(_preset_idx, true)


func _refresh_metrics() -> void:
	if _metrics_label == null:
		return
	var fps := Engine.get_frames_per_second()
	var dc := int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var objs := int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
	var prims := int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	var vp := get_viewport()
	var vp_size := vp.get_visible_rect().size if vp != null else Vector2.ZERO
	var scale_3d := vp.scaling_3d_scale if vp != null else 1.0
	var method := RenderingServer.get_current_rendering_method()
	var q_name := str(Stage3DQuality.get_preset_config(SettingsManager.quality_preset)["name"])
	var cam_mode := "正交" if _use_orthographic else "透视"
	var text := (
		"V3 %s | %s | %s | %s | FPS %d | DC %d (Obj %d) | Tri %d | %dx%d (%.2fx)\n"
		+ "Floor %dR/%dT | Shell %dT | Obs %d | %.2fms | Step %d/%d | [1]L1 [2]L8 [3]16林 [4]16高架 [P/M/Q/V/T/H]"
	) % [
		method, q_name, cam_mode, _perspective,
		fps, dc, objs, prims, int(vp_size.x), int(vp_size.y), scale_3d,
		int(_last_build_stats.get("floor_rect_count", 0)),
		int(_last_build_stats.get("floor_tri_count", 0)),
		int(_last_build_stats.get("shell_tri_count", 0)),
		int(_last_build_stats.get("obstacle_count", 0)),
		float(_last_build_stats.get("build_ms", 0.0)),
		_state.steps, _state.max_len,
	]
	if not _last_rebuild_report.is_empty():
		text += "\n" + _last_rebuild_report
	_metrics_label.text = text


## 纯离线提取现役关卡场景数据（含 WiltingBlooms 机关 B），不触发 Level._ready()。
func _extract_level_scene_data(scene_path: String, perspective: String) -> Dictionary:
	var packed := load(scene_path) as PackedScene
	var inst := packed.instantiate()
	var ground := inst.get_node_or_null("World/Ground") as TileMapLayer
	var obstacles := inst.get_node_or_null("World/Obstacles") as TileMapLayer
	var wilting := inst.get_node_or_null("World/WiltingBlooms") as TileMapLayer
	var floor_cells: Array[Vector2i] = []
	if ground != null:
		floor_cells.assign(ground.get_used_cells())
	var obstacle_cells: Array[Vector2i] = []
	if obstacles != null:
		obstacle_cells.assign(obstacles.get_used_cells())
	var wilting_cells: Array[Vector2i] = []
	if wilting != null:
		wilting_cells.assign(wilting.get_used_cells())
	var foods: Array[Vector2i] = []
	var mechs: Array[Vector2i] = []
	var mech_levels: Array[int] = []
	var spawn := Vector2i.ZERO
	var goal := Vector2i.ZERO
	var entity_root := inst.get_node_or_null("World/EntityRoot")
	if entity_root != null:
		for ch in entity_root.get_children():
			if ch is PlayerSpawn:
				spawn = (ch as PlayerSpawn).cell
			elif ch is Goal:
				goal = (ch as Goal).cell
			elif ch is Food:
				foods.append((ch as Food).cell)
			elif ch is Mechanism:
				mechs.append((ch as Mechanism).cell)
				mech_levels.append((ch as Mechanism).initial_level)
	var min_c := floor_cells[0] if not floor_cells.is_empty() else Vector2i.ZERO
	var max_c := min_c
	for c: Vector2i in floor_cells:
		min_c = Vector2i(mini(min_c.x, c.x), mini(min_c.y, c.y))
		max_c = Vector2i(maxi(max_c.x, c.x), maxi(max_c.y, c.y))
	var bal := GameManager.balance
	var out := {
		"name": str(inst.get("level_name")),
		"perspective": perspective,
		"floor_cells": floor_cells,
		"obstacle_cells": obstacle_cells,
		"wilting_cells": wilting_cells,
		"spawn": spawn,
		"goal": goal,
		"food_cells": foods,
		"mech_centers": mechs,
		"mech_levels": mech_levels,
		"origin": min_c,
		"size": max_c - min_c + Vector2i.ONE,
		"max_len": int(inst.get("initial_max_len_override")) if int(inst.get("initial_max_len_override")) > 0 else bal.initial_max_len,
		"growth_interval": int(inst.get("growth_step_interval_override")) if int(inst.get("growth_step_interval_override")) > 0 else bal.growth_step_interval,
		"food_len_gain": int(inst.get("food_len_gain_override")) if int(inst.get("food_len_gain_override")) > 0 else bal.food_len_gain,
		"mech_cap": int(inst.get("mechanism_max_level_override")) if int(inst.get("mechanism_max_level_override")) > 0 else bal.mechanism_max_level,
	}
	inst.free()
	return out


func _build_stress_16x16_data(perspective: String) -> Dictionary:
	var floor_cells: Array[Vector2i] = []
	var holes: Dictionary = {}
	if perspective == "elevated":
		for hy in range(5, 8):
			for hx in range(5, 8):
				holes[Vector2i(hx, hy)] = true
		for hy in range(9, 12):
			for hx in range(11, 13):
				holes[Vector2i(hx, hy)] = true
	for y in range(16):
		for x in range(16):
			var c := Vector2i(x, y)
			if not holes.has(c):
				floor_cells.append(c)
	var obs_cells: Array[Vector2i] = [
		Vector2i(3, 2), Vector2i(4, 2), Vector2i(9, 1), Vector2i(10, 4),
		Vector2i(2, 6), Vector2i(2, 7), Vector2i(13, 2), Vector2i(14, 2),
		Vector2i(13, 3), Vector2i(14, 3), Vector2i(6, 11), Vector2i(7, 11),
		Vector2i(8, 12), Vector2i(3, 13), Vector2i(13, 12), Vector2i(14, 13),
		Vector2i(9, 9), Vector2i(1, 10),
	]
	var foods: Array[Vector2i] = [Vector2i(4, 4), Vector2i(11, 2), Vector2i(8, 10), Vector2i(12, 14)]
	var mechs: Array[Vector2i] = [Vector2i(11, 6), Vector2i(4, 10)]
	var mech_levels: Array[int] = [0, -2]
	var wilting_cells: Array[Vector2i] = []
	if perspective == "elevated":
		wilting_cells.assign([
			Vector2i(9, 5), Vector2i(9, 6), Vector2i(9, 7),
			Vector2i(10, 5), Vector2i(10, 6), Vector2i(10, 7),
		])
	return {
		"name": "16x16 第2幕高架切片" if perspective == "elevated" else "16x16 密林压测图",
		"perspective": perspective,
		"floor_cells": floor_cells,
		"obstacle_cells": obs_cells,
		"wilting_cells": wilting_cells,
		"spawn": Vector2i(1, 1),
		"goal": Vector2i(14, 14),
		"food_cells": foods,
		"mech_centers": mechs,
		"mech_levels": mech_levels,
		"origin": Vector2i.ZERO,
		"size": Vector2i(16, 16),
		"max_len": 26,
		"growth_interval": 4,
		"food_len_gain": 3,
		"mech_cap": 3,
	}
