class_name LevelStage3D
extends Node3D
## ============================================================================
## LevelStage3D — 真实关卡 V3 3D/2.5D 立体书舞台总控（纯表现层）
## ----------------------------------------------------------------------------
## 职责：
##   · 承载主视口 3D 舞台（WorldEnvironment / 45° DirectionalLight3D / 48° 正交 Camera3D）；
##   · 统一装配 Board3DAssembler / Road3DBuilder / Props3DView / Flora3DView / Standee25DView / Hint3DView；
##   · 消费 Level.gd 转发的 StepEvent 表现调用，监听 SettingsManager.video_settings_changed 热更新画质；
##   · _exit_tree() 显式清理动态网格与信号连接，保证连续切关零泄漏。
## 不负责：
##   · 任何玩法规则判定、输入处理、HUD/剧情/存档/遥测。
## 对外入口：setup_stage / sync_player / sync_flora / sync_mech_cores / sync_wilting
##           on_truncated / on_food_eaten / on_wilted / pop_mech_cells / show_hint / hide_hint / dispose_stage
## ============================================================================

var _env_node: WorldEnvironment = null
var _sun: DirectionalLight3D = null
var _cam: Camera3D = null
var _board_root: Node3D = null
var _road_root: Node3D = null
var _props_root: Node3D = null
var _flora_root: Node3D = null
var _actor_root: Node3D = null

var _assembler := Board3DAssembler.new()
var _road := Road3DBuilder.new()
var _props := Props3DView.new()
var _flora := Flora3DView.new()
var _standees := Standee25DView.new()
var _hint := Hint3DView.new()

var _act_id := 2
var _board_origin := Vector2i.ZERO
var _board_size := Vector2i(8, 8)
var _spawn_cell := Vector2i.ZERO
var _goal_cell := Vector2i.ZERO
var _active_foods: Array[Vector2i] = []
var _mech_centers: Array[Vector2i] = []
var _setup_done := false
var _last_stats: Dictionary = {}


func _ready() -> void:
	name = "Stage3D"
	_ensure_scene_rig()


func _process(delta: float) -> void:
	if _setup_done:
		_standees.update_idle(delta)


func _exit_tree() -> void:
	dispose_stage()


func setup_stage(config: Dictionary) -> Dictionary:
	_ensure_scene_rig()
	_act_id = clampi(int(config.get("act_id", 2)), 1, 4)
	_board_origin = config.get("board_origin", Vector2i.ZERO)
	_board_size = config.get("board_size", Vector2i(8, 8))
	_spawn_cell = config.get("spawn_cell", Vector2i.ZERO)
	_goal_cell = config.get("goal_cell", Vector2i.ZERO)
	_active_foods.clear()
	_active_foods.assign(config.get("food_cells", []))
	_mech_centers.clear()
	_mech_centers.assign(config.get("mech_centers", []))

	var floor_cells: Array[Vector2i] = []
	floor_cells.assign(config.get("floor_cells", []))
	var obstacle_cells: Array[Vector2i] = []
	obstacle_cells.assign(config.get("obstacle_cells", []))
	var seed_salt: int = int(config.get("seed_salt", 1))
	var special_rules: Dictionary = config.get("special_rules", {})
	var reduced_motion: bool = bool(config.get("reduced_motion", SettingsManager.reduced_motion))

	var is_act2 := (_act_id == 2)
	var perspective := "elevated" if is_act2 else "recessed"
	var shadow_tint := Color("#1F2D3A") if is_act2 else Color("#2A3328")
	var floor_color := Color(0.71, 0.72, 0.73) if is_act2 else Color(0.68, 0.73, 0.62)
	var wall_color := Color(0.47, 0.50, 0.53) if is_act2 else Color(0.46, 0.50, 0.40)
	var bg_color := Color(0.11, 0.145, 0.175) if is_act2 else Color(0.10, 0.14, 0.12)
	_env_node.environment.background_color = bg_color
	_sun.light_color = Color(1.0, 0.95, 0.84) if is_act2 else Color(1.0, 0.96, 0.88)

	var q_cfg := Stage3DQuality.get_preset_config(SettingsManager.quality_preset)
	var board_stats := _assembler.assemble(_board_root, {
		"floor_cells": floor_cells,
		"obstacle_cells": obstacle_cells,
		"board_origin": _board_origin,
		"board_size": _board_size,
		"perspective": perspective,
		"shadow_tint": shadow_tint,
		"floor_color": floor_color,
		"wall_color": wall_color,
		"reduced_motion": reduced_motion,
		"enable_mist": bool(q_cfg["enable_mist_scroll"]),
		"skip_default_obstacles": is_act2,
	})

	var surface_zones: Dictionary = {}
	var road_stats: Dictionary = {}
	if is_act2:
		road_stats = _road.build(_road_root, {
			"floor_cells": floor_cells,
			"board_origin": _board_origin,
			"board_size": _board_size,
			"seed_salt": seed_salt,
			"special_rules": special_rules,
			"shadow_tint": shadow_tint,
		})
		surface_zones = road_stats.get("surface_zones", {})
	else:
		_road.dispose(_road_root)

	var mech_center_set: Dictionary = {}
	for mc: Vector2i in _mech_centers:
		mech_center_set[mc] = true

	var prop_stats: Dictionary = {}
	if is_act2:
		prop_stats = _props.build(_props_root, {
			"obstacle_cells": obstacle_cells,
			"surface_zones": surface_zones,
			"mech_center_set": mech_center_set,
			"seed_salt": seed_salt,
			"shadow_tint": shadow_tint,
			"low_props_only": bool(special_rules.get("low_props_only", false)),
		})
	else:
		_props.dispose(_props_root)

	_flora.attach(self, _flora_root, shadow_tint)
	_standees.attach(self, _actor_root, shadow_tint)
	_standees.set_light_direction(-_sun.global_transform.basis.z)
	_standees.setup_entities(_spawn_cell, _goal_cell, _active_foods)
	_hint.attach(_actor_root)

	_apply_video_settings()
	_refit_camera()
	_connect_signals()

	var warmup_mats: Array[Material] = []
	warmup_mats.append_array(_assembler.get_shared_materials())
	warmup_mats.append_array(_road.get_shared_materials())
	warmup_mats.append_array(_props.get_shared_materials())
	warmup_mats.append_array(_flora.get_shared_materials())
	warmup_mats.append_array(_standees.get_shared_materials())
	ShaderPrewarmer.warmup(self, warmup_mats)

	_setup_done = true
	_last_stats = {
		"board": board_stats,
		"road": road_stats,
		"props": prop_stats,
	}
	return _last_stats


func sync_player(trail: Array[Vector2i], animate: bool, urgency: float, reduced_motion: bool) -> void:
	if not _setup_done:
		return
	_standees.sync_player(trail, animate, urgency, reduced_motion)
	var active: Array[Vector2i] = []
	if not trail.is_empty():
		active.append(trail[trail.size() - 1])
		active.append(trail[0])
	active.append(_goal_cell)
	for fc: Vector2i in _active_foods:
		active.append(fc)
	_props.update_occlusion(active)


func sync_flora(
	future_cells: Array[Vector2i],
	next_cells: Array[Vector2i],
	claimed_cells: Array[Vector2i],
	is_urgent: bool,
	reduced_motion: bool
) -> void:
	if not _setup_done:
		return
	_flora.sync_mechanisms(future_cells, next_cells, claimed_cells, is_urgent, reduced_motion)


func sync_urgency(is_urgent: bool, reduced_motion: bool) -> void:
	if not _setup_done:
		return
	_flora.sync_urgency(is_urgent, reduced_motion)


func sync_mech_cores(levels: Array, claimed_cells: Array[Vector2i]) -> void:
	if not _setup_done:
		return
	_flora.sync_mech_cores(_mech_centers, levels, claimed_cells)


func sync_wilting(initial_cells: Array[Vector2i], wilted_cells: Array[Vector2i]) -> void:
	if not _setup_done:
		return
	_flora.sync_wilting(initial_cells, wilted_cells)


func on_truncated(prev_trail: Array[Vector2i], new_len: int) -> void:
	if _setup_done:
		_standees.spawn_truncation_dissolve(prev_trail, new_len)


func on_food_eaten(cell: Vector2i, reduced_motion: bool) -> void:
	_active_foods.erase(cell)
	if _setup_done:
		_standees.remove_food(cell, reduced_motion)


func on_wilted(cell: Vector2i, initial_cells: Array[Vector2i], wilted_cells: Array[Vector2i], reduced_motion: bool) -> void:
	if not _setup_done:
		return
	_flora.sync_wilting(initial_cells, wilted_cells)
	_flora.play_wilt_fx(cell, reduced_motion)


func pop_mech_cells(cells: Array, grow_anim_sec: float, reduced_motion: bool) -> void:
	if _setup_done:
		_flora.pop_mech_cells(cells, grow_anim_sec, reduced_motion)


func show_hint(route: String, spawn: Vector2i, head: Vector2i) -> void:
	if _setup_done:
		_hint.show_route(route, spawn, head)


func hide_hint() -> void:
	if _setup_done:
		_hint.hide_route()


func is_hint_visible() -> bool:
	return _hint.is_visible()


func on_fail() -> void:
	if _env_node != null and _env_node.environment != null:
		_env_node.environment.background_color = _env_node.environment.background_color.darkened(0.25)


func get_last_stats() -> Dictionary:
	return _last_stats


func dispose_stage() -> void:
	_setup_done = false
	if SettingsManager != null and SettingsManager.video_settings_changed.is_connected(_apply_video_settings):
		SettingsManager.video_settings_changed.disconnect(_apply_video_settings)
	var vp := get_viewport()
	if vp != null and vp.size_changed.is_connected(_refit_camera):
		vp.size_changed.disconnect(_refit_camera)
	_assembler.dispose(_board_root)
	_road.dispose(_road_root)
	_props.dispose(_props_root)
	_flora.dispose()
	_standees.dispose()
	_hint.dispose()


func _ensure_scene_rig() -> void:
	if _env_node != null:
		return
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.11, 0.145, 0.175, 1.0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.76, 0.80, 0.82, 1.0)
	env.ambient_light_energy = 0.25
	_env_node = WorldEnvironment.new()
	_env_node.name = "WorldEnvironment"
	_env_node.environment = env
	add_child(_env_node)

	_sun = DirectionalLight3D.new()
	_sun.name = "Sun"
	_sun.transform = Transform3D(
		Vector3(0.766044, 0.0, -0.642788),
		Vector3(-0.454519, 0.707107, -0.541675),
		Vector3(0.454519, 0.707107, 0.541675),
		Vector3(8.0, 14.0, 8.0)
	)
	_sun.light_energy = 1.05
	add_child(_sun)

	_cam = Camera3D.new()
	_cam.name = "Cam3D"
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.current = true
	add_child(_cam)

	_board_root = Node3D.new(); _board_root.name = "BoardRoot"; add_child(_board_root)
	_road_root = Node3D.new(); _road_root.name = "RoadRoot"; add_child(_road_root)
	_props_root = Node3D.new(); _props_root.name = "PropsRoot"; add_child(_props_root)
	_flora_root = Node3D.new(); _flora_root.name = "FloraRoot"; add_child(_flora_root)
	_actor_root = Node3D.new(); _actor_root.name = "ActorRoot"; add_child(_actor_root)


func _connect_signals() -> void:
	if SettingsManager != null and not SettingsManager.video_settings_changed.is_connected(_apply_video_settings):
		SettingsManager.video_settings_changed.connect(_apply_video_settings)
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_refit_camera):
		vp.size_changed.connect(_refit_camera)


func _apply_video_settings() -> void:
	if SettingsManager == null:
		return
	var p := SettingsManager.quality_preset
	var rm := SettingsManager.reduced_motion
	Stage3DQuality.apply_sun_quality(_sun, p)
	_standees.set_quality_preset(p)
	_standees.set_reduced_motion(rm)
	_flora.set_reduced_motion(rm)
	var cfg := Stage3DQuality.get_preset_config(p)
	_assembler.update_atmosphere(rm, bool(cfg["enable_mist_scroll"]), _board_root)


func _refit_camera() -> void:
	if _cam == null:
		return
	var vp := get_viewport()
	var size := vp.get_visible_rect().size if vp != null else Vector2(1280, 720)
	Board3DAssembler.fit_camera(_cam, _board_origin, _board_size, size, true, 48.0, 24.0)
	Board3DAssembler.fit_sun_shadow(_sun, _board_origin, _board_size, _cam)
