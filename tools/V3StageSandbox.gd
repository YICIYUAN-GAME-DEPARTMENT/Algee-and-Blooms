extends Node3D
## ============================================================================
## V3StageSandbox — V3 Phase 0 可交互灰模验证沙盒与轻薄本核显基准入口
## ----------------------------------------------------------------------------
## 用法（实测三种渲染后端）：
##   Godot_console.exe --path . --rendering-method forward_plus res://tools/V3StageSandbox.tscn
##   Godot_console.exe --path . --rendering-method mobile res://tools/V3StageSandbox.tscn
##   Godot_console.exe --path . --rendering-method gl_compatibility res://tools/V3StageSandbox.tscn
## 快捷键：
##   WASD / 方向键：走真实 LevelState 规则（含截断、吃花瓣、机关生长）
##   R：重开当前预设 | 1/2/3/4：切图 | P：正交↔窄FOV | M：下沉↔高架
##   Q：循环三档画质 | V：切换 reduced_motion | T：50次连续重建压测
## ============================================================================

const FLORA_SHADER := preload("res://Resources/Shaders/V3/MToonFlora.gdshader")
const LEVEL_01_PATH := "res://Scenes/Levels/Level_01_move.tscn"
const LEVEL_05_PATH := "res://Scenes/Levels/Level_05_CounterIt.tscn"

@onready var _cam: Camera3D = $Cam
@onready var _sun: DirectionalLight3D = $Sun
@onready var _stage_root: Node3D = $StageRoot
@onready var _actor_root: Node3D = $ActorRoot
@onready var _flora_root: Node3D = $FloraRoot
@onready var _debug_hud: CanvasLayer = $DebugHUD
@onready var _metrics_label: Label = $DebugHUD/Panel/MetricsLabel

var _assembler := Board3DAssembler.new()
var _standees := Standee25DView.new()
var _state := LevelState.new()

var _preset_idx := 1
var _perspective := "recessed"
var _use_orthographic := true
var _board_origin := Vector2i.ZERO
var _board_size := Vector2i(12, 8)
var _last_build_stats: Dictionary = {}
var _last_rebuild_report := ""
var _hud_accum := 0.0
var _prewarmed := false

var _flora_range_mat: ShaderMaterial = null
var _flora_next_mat: ShaderMaterial = null
var _flora_claimed_mat: ShaderMaterial = null
var _flora_range_mmi: MultiMeshInstance3D = null
var _flora_next_mmi: MultiMeshInstance3D = null
var _flora_claimed_mmi: MultiMeshInstance3D = null


func _ready() -> void:
	_setup_flora_materials()
	_standees.attach(self, _actor_root, Color("#2A3328"))
	if _sun != null:
		_standees.set_light_direction(-_sun.global_transform.basis.z)
	_apply_quality()
	_load_preset(1)
	if not _prewarmed:
		_prewarmed = true
		var mats: Array[Material] = []
		mats.append_array(_assembler.get_shared_materials())
		mats.append_array(_standees.get_shared_materials())
		mats.append_array([_flora_range_mat, _flora_next_mat, _flora_claimed_mat])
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
			data = _extract_level_scene_data(LEVEL_05_PATH, "recessed")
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
	var origin: Vector2i = data["origin"]
	var board_size: Vector2i = data["size"]
	_board_origin = origin
	_board_size = board_size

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
		int(data["mech_cap"])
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
	})

	_standees.set_shadow_tint(shadow_tint)
	_standees.setup_entities(data["spawn"], data["goal"], food_cells)
	_standees.sync_player(_state.trail, false, _current_urgency(), SettingsManager.reduced_motion)
	_sync_flora_placeholders()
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
				_standees.remove_food(ev.cell, SettingsManager.reduced_motion)
			LevelState.StepEvent.Kind.GREW:
				_sync_flora_placeholders()
	_standees.sync_player(_state.trail, true, _current_urgency(), SettingsManager.reduced_motion)
	_sync_flora_placeholders()
	_refresh_metrics()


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
	var cfg := Stage3DQuality.get_preset_config(SettingsManager.quality_preset)
	_assembler.update_atmosphere(rm, bool(cfg["enable_mist_scroll"]), _stage_root)
	for mat: ShaderMaterial in [_flora_range_mat, _flora_next_mat, _flora_claimed_mat]:
		if mat != null:
			mat.set_shader_parameter("reduced_motion", 1.0 if rm else 0.0)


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
	}
	for _i in range(50):
		_assembler.assemble(_stage_root, cfg)
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var vram_after := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)
	_last_rebuild_report = "50×重建耗时 %.1f ms (均 %.2f ms) | VRAM Δ %.2f MB" % [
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
		+ "Floor %dR/%dT | Shell %dT | Obs %d | %.2fms | Step %d/%d | [1-4] [R] [P] [M] [Q] [V] [T] [H]HUD"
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


func _setup_flora_materials() -> void:
	_flora_range_mat = ShaderMaterial.new()
	_flora_range_mat.shader = FLORA_SHADER
	_flora_range_mat.set_shader_parameter("base_color", Color(0.56, 0.44, 0.46))
	_flora_range_mat.set_shader_parameter("sway_amp", 0.0)
	_flora_range_mat.set_shader_parameter("use_vertex_color", false)

	_flora_next_mat = ShaderMaterial.new()
	_flora_next_mat.shader = FLORA_SHADER
	_flora_next_mat.set_shader_parameter("base_color", Color(0.92, 0.56, 0.60))
	_flora_next_mat.set_shader_parameter("sway_amp", 0.02)
	_flora_next_mat.set_shader_parameter("use_vertex_color", false)

	_flora_claimed_mat = ShaderMaterial.new()
	_flora_claimed_mat.shader = FLORA_SHADER
	_flora_claimed_mat.set_shader_parameter("base_color", Color(0.941, 0.573, 0.557))
	_flora_claimed_mat.set_shader_parameter("sss_color", Color(1.0, 0.78, 0.74))
	_flora_claimed_mat.set_shader_parameter("sway_amp", 0.03)
	_flora_claimed_mat.set_shader_parameter("use_vertex_color", false)

	var disc := CylinderMesh.new()
	disc.top_radius = 0.28
	disc.bottom_radius = 0.30
	disc.height = 0.03
	disc.radial_segments = 10
	_flora_range_mmi = _create_flora_mmi("FloraRangeMMI", disc, _flora_range_mat, false)

	var bud := SphereMesh.new()
	bud.radius = 0.20
	bud.height = 0.32
	bud.radial_segments = 10
	bud.rings = 5
	_flora_next_mmi = _create_flora_mmi("FloraNextMMI", bud, _flora_next_mat, true)

	var bush := SphereMesh.new()
	bush.radius = 0.44
	bush.height = 0.66
	bush.radial_segments = 12
	bush.rings = 6
	_flora_claimed_mmi = _create_flora_mmi("FloraClaimedMMI", bush, _flora_claimed_mat, true)


func _create_flora_mmi(node_name: String, mesh: Mesh, mat: Material, cast_shadow: bool) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = 0
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_flora_root.add_child(mmi)
	return mmi


func _sync_flora_placeholders() -> void:
	_fill_mmi(_flora_range_mmi, _state.get_future_range_cells(), 0.015)
	_fill_mmi(_flora_next_mmi, _state.get_next_growth_cells(), 0.14)
	_fill_mmi(_flora_claimed_mmi, _state.get_regular_claimed_cells(), 0.26)


func _fill_mmi(mmi: MultiMeshInstance3D, cells: Array[Vector2i], y_pos: float) -> void:
	if mmi == null or mmi.multimesh == null:
		return
	var mm := mmi.multimesh
	mm.instance_count = cells.size()
	for i in range(cells.size()):
		var c := cells[i]
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Board3DAssembler.cell_to_world(c, y_pos)))


## 纯离线提取现役关卡场景数据，不触发 Level._ready() 的 HUD/剧情/遥测。
func _extract_level_scene_data(scene_path: String, perspective: String) -> Dictionary:
	var packed := load(scene_path) as PackedScene
	var inst := packed.instantiate()
	var ground := inst.get_node_or_null("World/Ground") as TileMapLayer
	var obstacles := inst.get_node_or_null("World/Obstacles") as TileMapLayer
	var floor_cells: Array[Vector2i] = []
	if ground != null:
		floor_cells.assign(ground.get_used_cells())
	var obstacle_cells: Array[Vector2i] = []
	if obstacles != null:
		obstacle_cells.assign(obstacles.get_used_cells())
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
		# 两个内部镂空洞口，验证高架桥侧与洞口内壁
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
		Vector2i(2, 6), Vector2i(2, 7), Vector2i(13, 3), Vector2i(14, 3),
		Vector2i(6, 11), Vector2i(7, 11), Vector2i(8, 12), Vector2i(3, 13),
		Vector2i(13, 12), Vector2i(14, 13), Vector2i(9, 9), Vector2i(1, 10),
	]
	var foods: Array[Vector2i] = [Vector2i(4, 4), Vector2i(11, 2), Vector2i(8, 10), Vector2i(12, 14)]
	var mechs: Array[Vector2i] = [Vector2i(11, 6), Vector2i(4, 10)]
	var mech_levels: Array[int] = [0, 0]
	return {
		"name": "16x16 压测图",
		"perspective": perspective,
		"floor_cells": floor_cells,
		"obstacle_cells": obs_cells,
		"spawn": Vector2i(1, 1),
		"goal": Vector2i(14, 14),
		"food_cells": foods,
		"mech_centers": mechs,
		"mech_levels": mech_levels,
		"origin": Vector2i.ZERO,
		"size": Vector2i(16, 16),
		"max_len": 24,
		"growth_interval": 4,
		"food_len_gain": 3,
		"mech_cap": 3,
	}
