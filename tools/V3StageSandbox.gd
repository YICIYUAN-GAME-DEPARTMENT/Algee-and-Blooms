extends Node3D
## ============================================================================
## V3StageSandbox — V3 全 4 幕与 3 大新机关（B / A1 / C）交互验证沙盒
## ----------------------------------------------------------------------------
## 快捷键：
##   WASD / 方向键：走真实 LevelState 规则（含截断、花瓣、机关 B / A1 / C、粉花生长）
##   R：重开 | 1：Act1 密林(L1) | 2：Act2 高架+B(L8) | 3：Act3 地铁+A1(L9) | 4：Act4 档案+C(L10) | 5：16x16 高架压测
##   P：正交↔透视 | M：下沉↔高架 | Q：循环三档画质 | V：减少动效 | T：50×重建 | H：隐藏 HUD
## ============================================================================

const LEVEL_01_PATH := "res://Scenes/Levels/Level_01_move.tscn"
const LEVEL_08_PATH := "res://Scenes/Levels/Level_08_NewBloomButWilting.tscn"
const LEVEL_09_PATH := "res://Scenes/Levels/Level_09_TriggeredBloomPair.tscn"
const LEVEL_10_PATH := "res://Scenes/Levels/Level_10_Door&Keys.tscn"

@onready var _cam: Camera3D = $Cam
@onready var _sun: DirectionalLight3D = $Sun
@onready var _env: WorldEnvironment = $WorldEnvironment
@onready var _stage_root: Node3D = $StageRoot
@onready var _actor_root: Node3D = $ActorRoot
@onready var _flora_root: Node3D = $FloraRoot
@onready var _debug_hud: CanvasLayer = $DebugHUD
@onready var _metrics_label: Label = $DebugHUD/Panel/MetricsLabel

var _assembler := Board3DAssembler.new()
var _road := Road3DBuilder.new()
var _water := WaterTopology3D.new()
var _fracture := HoleFracture3D.new()
var _decals := GroundDecals3D.new()
var _props := Props3DView.new()
var _flora := Flora3DView.new()
var _mech_a1 := MechA1View3D.new()
var _mech_c := MechCView3D.new()
var _standees := Standee25DView.new()
var _state := LevelState.new()

var _preset_idx := 2
var _act_id := 2
var _perspective := "elevated"
var _use_orthographic := true
var _board_origin := Vector2i.ZERO
var _board_size := Vector2i(16, 16)
var _initial_wilting: Array[Vector2i] = []
var _active_foods: Array[Vector2i] = []
var _mech_centers: Array[Vector2i] = []
var _a1_pairs: Array = []
var _keys_data: Array = []
var _doors_data: Array = []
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
	_load_preset(2)
	if not _prewarmed:
		_prewarmed = true
		var mats: Array[Material] = []
		mats.append_array(_assembler.get_shared_materials())
		mats.append_array(_road.get_shared_materials())
		mats.append_array(_props.get_shared_materials())
		mats.append_array(_flora.get_shared_materials())
		mats.append_array(_mech_a1.get_shared_materials())
		mats.append_array(_mech_c.get_shared_materials())
		mats.append_array(_standees.get_shared_materials())
		ShaderPrewarmer.warmup(self, mats)
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_refit_camera):
		vp.size_changed.connect(_refit_camera)


func _process(delta: float) -> void:
	_standees.update_idle(delta)
	_mech_c.update_idle(delta, SettingsManager.reduced_motion)
	_water.update(delta, SettingsManager.reduced_motion)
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
		KEY_5:
			_load_preset(5)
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
			data = _extract_level_scene_data(LEVEL_01_PATH, 1)
		2:
			data = _extract_level_scene_data(LEVEL_08_PATH, 2)
		3:
			data = _extract_level_scene_data(LEVEL_09_PATH, 3)
		4:
			data = _extract_level_scene_data(LEVEL_10_PATH, 4)
		_:
			data = _build_stress_16x16_data()
	_act_id = clampi(int(data.get("act_id", 2)), 1, 4)
	var preset := LevelStage3D.act_visual_preset(_act_id)
	if not keep_perspective:
		_perspective = str(preset["perspective"])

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
	_a1_pairs = data.get("triggered_blooms", []).duplicate()
	_keys_data = data.get("keys_data", []).duplicate()
	_doors_data = data.get("doors_data", []).duplicate()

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
		idx, str(data["name"]), grid, data["spawn"], data["goal"],
		food_cells, mech_centers, mech_levels,
		int(data["max_len"]), int(data["growth_interval"]),
		int(data["food_len_gain"]), int(data["mech_cap"]),
		wilting_cells, _a1_pairs, _keys_data, _doors_data
	)
	_state = LevelState.new()
	_state.setup_from_spec(spec)
	_state.start()

	var shadow_tint: Color = preset["shadow_tint"]
	if _env != null and _env.environment != null:
		_env.environment.background_color = preset["bg_color"]
	if _sun != null:
		_sun.light_color = preset["sun_color"]
	var q_cfg := Stage3DQuality.get_preset_config(SettingsManager.quality_preset)
	var seed_salt := idx * 1009 + _act_id * 97

	_last_build_stats = _assembler.assemble(_stage_root, {
		"act_id": _act_id,
		"seed_salt": seed_salt,
		"floor_cells": floor_cells,
		"obstacle_cells": obstacle_cells,
		"board_origin": origin,
		"board_size": board_size,
		"perspective": _perspective,
		"shadow_tint": shadow_tint,
		"floor_color": preset["floor_color"],
		"wall_color": preset["wall_color"],
		"reduced_motion": SettingsManager.reduced_motion,
		"enable_mist": bool(q_cfg["enable_mist_scroll"]),
		"skip_default_obstacles": true,
	})

	var surface_zones: Dictionary = {}
	if _act_id == 2:
		var road_stats := _road.build(_stage_root, {
			"floor_cells": floor_cells,
			"board_origin": origin,
			"board_size": board_size,
			"seed_salt": seed_salt,
			"shadow_tint": shadow_tint,
		})
		surface_zones = road_stats.get("surface_zones", {})
	else:
		_road.dispose(_stage_root)

	if _act_id == 3:
		_water.build(_stage_root, {
			"floor_cells": floor_cells,
			"obstacle_cells": obstacle_cells,
			"board_origin": origin,
			"board_size": board_size,
			"spawn_cell": data["spawn"],
			"goal_cell": data["goal"],
			"seed_salt": seed_salt,
			"reduced_motion": SettingsManager.reduced_motion,
		})
	else:
		_water.dispose(_stage_root)

	_fracture.build(_stage_root, {
		"act_id": _act_id,
		"perspective": _perspective,
		"floor_cells": floor_cells,
		"shadow_tint": shadow_tint,
		"seed_salt": seed_salt,
	})
	_decals.build(_stage_root, {
		"act_id": _act_id,
		"floor_cells": floor_cells,
		"obstacle_cells": obstacle_cells,
		"spawn_cell": data["spawn"],
		"goal_cell": data["goal"],
		"seed_salt": seed_salt,
		"shadow_tint": shadow_tint,
	})

	var mech_set: Dictionary = {}
	for mc: Vector2i in mech_centers:
		mech_set[mc] = true
	_props.build(_stage_root, {
		"act_id": _act_id,
		"obstacle_cells": obstacle_cells,
		"surface_zones": surface_zones,
		"mech_center_set": mech_set,
		"seed_salt": seed_salt,
		"shadow_tint": shadow_tint,
	})

	_flora.attach(self, _flora_root, shadow_tint)
	_mech_a1.attach(self, _flora_root, shadow_tint)
	var previews: Array = []
	for i in range(_a1_pairs.size()):
		previews.append(_state.get_triggered_preview_cells(i))
	_mech_a1.setup_pairs(_a1_pairs, previews)

	_mech_c.attach(self, _flora_root, shadow_tint)
	var door_reqs: Array[int] = []
	for i in range(_doors_data.size()):
		var req := _state.get_door_required_count(i)
		door_reqs.append(req if req > 0 else 1)
	_mech_c.setup_entities(_keys_data, _doors_data, door_reqs)

	_standees.set_shadow_tint(shadow_tint)
	_standees.setup_entities(data["spawn"], data["goal"], food_cells)
	_standees.sync_player(_state.trail, false, _current_urgency(), SettingsManager.reduced_motion)
	_sync_all_flora_and_mechs()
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
			LevelState.StepEvent.Kind.TRIGGERED_BLOOM:
				var pi := 0
				for i in range(_a1_pairs.size()):
					if _a1_pairs[i].get("trigger") == ev.cell or _a1_pairs[i].get("trigger") == _state.head:
						pi = i
						break
				_mech_a1.play_trigger_fx(pi, ev.added_mech_cells, SettingsManager.reduced_motion)
			LevelState.StepEvent.Kind.KEY_COLLECTED:
				var kid := 0
				for k: Dictionary in _keys_data:
					if k.get("cell") == ev.cell:
						kid = int(k.get("key_id", 0))
						break
				_mech_c.on_key_collected(ev.cell, kid, ev.unlocked_doors, SettingsManager.reduced_motion)
			LevelState.StepEvent.Kind.GREW:
				_flora.pop_mech_cells(ev.added_mech_cells, GameManager.balance.grow_anim_sec, SettingsManager.reduced_motion)
	_standees.sync_player(_state.trail, true, _current_urgency(), SettingsManager.reduced_motion)
	if not _state.trail.is_empty():
		_water.on_actor_step(_state.trail[_state.trail.size() - 1], SettingsManager.reduced_motion)
	_sync_all_flora_and_mechs()
	_update_occlusion()
	_refresh_metrics()


func _sync_all_flora_and_mechs() -> void:
	var urgent := _state.has_mechanisms() and _state.get_growth_countdown() == 1
	_flora.sync_mechanisms(_state.get_future_range_cells(), _state.get_next_growth_cells(),
			_state.get_regular_claimed_cells(), urgent, SettingsManager.reduced_motion)
	_flora.sync_mech_cores(_mech_centers, _state.get_mech_levels(), _state.get_regular_claimed_cells())
	_flora.sync_wilting(_initial_wilting, _state.get_wilted_cells())

	var flags: Array[bool] = []
	for i in range(_a1_pairs.size()):
		flags.append(_state.is_triggered_index(i))
	_mech_a1.sync_state(flags, _state.get_triggered_claimed_cells())

	var locked_set := {}
	for c: Vector2i in _state.get_locked_door_cells():
		locked_set[c] = true
	var d_states: Array[Dictionary] = []
	for i in range(_doors_data.size()):
		var d: Dictionary = _doors_data[i]
		var kid := int(d.get("key_id", 0))
		var req := _state.get_door_required_count(i)
		d_states.append({
			"collected": _state.get_collected_key_count(kid),
			"required": req if req > 0 else 1,
			"unlocked": not locked_set.has(d.get("cell")),
		})
	_mech_c.sync_doors(d_states)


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
	_mech_a1.set_reduced_motion(rm)
	_mech_c.set_reduced_motion(rm)
	_water.set_reduced_motion(rm)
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
	var data := _build_stress_16x16_data()
	var cfg := {
		"act_id": _act_id,
		"floor_cells": data["floor_cells"],
		"obstacle_cells": data["obstacle_cells"],
		"board_origin": data["origin"],
		"board_size": data["size"],
		"perspective": _perspective,
		"reduced_motion": SettingsManager.reduced_motion,
		"enable_mist": true,
		"skip_default_obstacles": true,
	}
	for _i in range(50):
		_assembler.assemble(_stage_root, cfg)
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var vram_after := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)
	_last_rebuild_report = "50x rebuild %.1fms (avg %.2fms) | VRAM delta %.2fMB" % [
		elapsed_ms, elapsed_ms / 50.0, (vram_after - vram_before) / (1024.0 * 1024.0),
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
		"V3 Act%d | %s | %s | %s | %s | FPS %d | DC %d (Obj %d) | Tri %d | %dx%d (%.2fx)\n"
		+ "Floor %dR/%dT | Shell %dT | Obs %d | %.2fms | Step %d/%d | [1]L1 [2]L8 [3]L9 [4]L10 [5]16高架 [P/M/Q/V/T/H]"
	) % [
		_act_id, method, q_name, cam_mode, _perspective,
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


## 纯离线提取现役关卡场景数据（含 B / A1 / C 全部实体），不触发 Level._ready()。
func _extract_level_scene_data(scene_path: String, fallback_act: int) -> Dictionary:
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
	var a1_pairs: Array = []
	var keys_data: Array = []
	var doors_data: Array = []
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
			elif ch is TriggeredBloomPair:
				a1_pairs.append((ch as TriggeredBloomPair).to_spec_dict())
			elif ch is KeyEntity:
				keys_data.append((ch as KeyEntity).to_spec_dict())
			elif ch is DoorEntity:
				doors_data.append((ch as DoorEntity).to_spec_dict())
	var min_c := floor_cells[0] if not floor_cells.is_empty() else Vector2i.ZERO
	var max_c := min_c
	for c: Vector2i in floor_cells:
		min_c = Vector2i(mini(min_c.x, c.x), mini(min_c.y, c.y))
		max_c = Vector2i(maxi(max_c.x, c.x), maxi(max_c.y, c.y))
	var bal := GameManager.balance
	var raw_act := int(inst.get("act_id"))
	var out := {
		"name": str(inst.get("level_name")),
		"act_id": raw_act if raw_act > 0 else fallback_act,
		"floor_cells": floor_cells,
		"obstacle_cells": obstacle_cells,
		"wilting_cells": wilting_cells,
		"triggered_blooms": a1_pairs,
		"keys_data": keys_data,
		"doors_data": doors_data,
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


func _build_stress_16x16_data() -> Dictionary:
	var floor_cells: Array[Vector2i] = []
	var holes: Dictionary = {}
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
	return {
		"name": "16x16 第2幕高架切片",
		"act_id": 2,
		"floor_cells": floor_cells,
		"obstacle_cells": [
			Vector2i(3, 2), Vector2i(4, 2), Vector2i(9, 1), Vector2i(10, 4),
			Vector2i(2, 6), Vector2i(2, 7), Vector2i(13, 2), Vector2i(14, 2),
			Vector2i(13, 3), Vector2i(14, 3), Vector2i(6, 11), Vector2i(7, 11),
			Vector2i(8, 12), Vector2i(3, 13), Vector2i(13, 12), Vector2i(14, 13),
			Vector2i(9, 9), Vector2i(1, 10),
		],
		"wilting_cells": [
			Vector2i(9, 5), Vector2i(9, 6), Vector2i(9, 7),
			Vector2i(10, 5), Vector2i(10, 6), Vector2i(10, 7),
		],
		"triggered_blooms": [],
		"keys_data": [],
		"doors_data": [],
		"spawn": Vector2i(1, 1),
		"goal": Vector2i(14, 14),
		"food_cells": [Vector2i(4, 4), Vector2i(11, 2), Vector2i(8, 10), Vector2i(12, 14)],
		"mech_centers": [Vector2i(11, 6), Vector2i(4, 10)],
		"mech_levels": [0, -2],
		"origin": Vector2i.ZERO,
		"size": Vector2i(16, 16),
		"max_len": 26,
		"growth_interval": 4,
		"food_len_gain": 3,
		"mech_cap": 3,
	}
