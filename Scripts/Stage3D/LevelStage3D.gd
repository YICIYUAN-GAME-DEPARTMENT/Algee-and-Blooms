class_name LevelStage3D
extends Node3D
## ============================================================================
## LevelStage3D — 真实关卡 V3 3D/2.5D 立体书舞台总控（全 4 幕纯表现层）
## ----------------------------------------------------------------------------
## 职责：
##   · 承载主视口 3D 舞台（WorldEnvironment / 45° DirectionalLight3D / 48° 正交 Camera3D）；
##   · 统一装配 Board3DAssembler / Road3DBuilder / Props3DView / Flora3DView / MechA1View3D
##     / MechCView3D / Standee25DView / Hint3DView；
##   · 消费 Level.gd 转发的 StepEvent 表现调用，监听 SettingsManager.video_settings_changed 热更新画质；
##   · _exit_tree() 显式清理动态网格与信号连接，保证连续切关零泄漏。
## 不负责：
##   · 任何玩法规则判定、输入处理、HUD/剧情/存档/遥测。
## 对外入口：pack_a1_c_config / setup_stage / sync_player / sync_flora / sync_mech_cores / sync_wilting
##           sync_triggered_blooms / on_triggered_bloom / sync_doors / on_key_collected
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
var _water := WaterTopology3D.new()
var _fracture := HoleFracture3D.new()
var _decals := GroundDecals3D.new()
var _atmosphere := StageAtmosphere3D.new()
var _dual_cam := DualCameraBackdrop3D.new()
var _props := Props3DView.new()
var _flora := Flora3DView.new()
var _mech_a1 := MechA1View3D.new()
var _mech_c := MechCView3D.new()
var _standees := Standee25DView.new()
var _hint := Hint3DView.new()
var _cell_highlight := CellHighlight3D.new()

const NORMAL_PITCH_DEG := 48.0
const TACTICAL_PITCH_DEG := 80.0
const TACTICAL_TRANSITION_SEC := 0.22

var _act_id := 1
var _scene_theme := SceneTheme3D.THEME_FOREST_GLADE
var _semantic: Dictionary = {}
var _board_origin := Vector2i.ZERO
var _board_size := Vector2i(8, 8)
var _spawn_cell := Vector2i.ZERO
var _goal_cell := Vector2i.ZERO
var _active_foods: Array[Vector2i] = []
var _mech_centers: Array[Vector2i] = []
var _last_trail: Array[Vector2i] = []
var _wilting_intact_cells: Array[Vector2i] = []
var _a1_specs_cache: Array = []
var _a1_active_pads: Array[Vector2i] = []
var _keys_cache: Array = []
var _key_cells_cache: Array[Vector2i] = []
var _doors_cache: Array = []
var _door_cells_cache: Array[Vector2i] = []
var _tactical_view := false
var _tactical_blend := 0.0
var _setup_done := false
var _last_stats: Dictionary = {}


func _ready() -> void:
	name = "Stage3D"
	_ensure_scene_rig()


func _process(delta: float) -> void:
	if _setup_done:
		_standees.update_idle(delta)
		var rm := SettingsManager.reduced_motion if SettingsManager != null else false
		_flora.update_idle(delta, rm)
		_mech_c.update_idle(delta, rm)
		_water.update(delta, rm)
		_atmosphere.update(delta, rm)
		_hint.update(delta, rm)
		_cell_highlight.update(delta, rm)
		_step_tactical_transition(delta, rm)


func _exit_tree() -> void:
	dispose_stage()


## 从 Level 的实体列表与 LevelState 打包机关 A1/C 初始数据，避免主控脚本膨胀。
static func pack_a1_c_config(pairs: Array, keys: Array, doors: Array, state: LevelState) -> Dictionary:
	var a1_specs: Array = []
	var a1_previews: Array = []
	for i in range(pairs.size()):
		var tb: Variant = pairs[i]
		a1_specs.append(tb if tb is Dictionary else tb.to_spec_dict())
		a1_previews.append(state.get_triggered_preview_cells(i))
	var key_specs: Array = []
	for k: Variant in keys:
		key_specs.append(k if k is Dictionary else k.to_spec_dict())
	var door_specs: Array = []
	var door_reqs: Array[int] = []
	for i in range(doors.size()):
		var d: Variant = doors[i]
		var ds: Dictionary = d if d is Dictionary else d.to_spec_dict()
		door_specs.append(ds)
		var req := state.get_door_required_count(i)
		door_reqs.append(req if req > 0 else maxi(int(ds.get("required_count", 1)), 1))
	return {
		"triggered_blooms": a1_specs,
		"triggered_previews": a1_previews,
		"keys_data": key_specs,
		"doors_data": door_specs,
		"door_required_counts": door_reqs,
	}


static func find_key_id(keys: Array, cell: Vector2i) -> int:
	for k: Variant in keys:
		var kc: Vector2i = k.get("cell", Vector2i(-999, -999)) if k is Dictionary else k.cell
		if kc == cell:
			return int(k.get("key_id", 0)) if k is Dictionary else k.key_id
	return 0


static func find_triggered_pair_index(pairs: Array, event_cell: Vector2i, head: Vector2i) -> int:
	for i in range(pairs.size()):
		var pair: Variant = pairs[i]
		var pad: Vector2i = pair.get("trigger", Vector2i(-999, -999)) if pair is Dictionary else pair.pad_cell
		var target: Vector2i = pair.get("center", Vector2i(-999, -999)) if pair is Dictionary else pair.target_cell
		if pad == event_cell or pad == head or target == event_cell:
			return i
	return 0


static func act_visual_preset(act_id: int) -> Dictionary:
	return SceneTheme3D.get_theme(SceneTheme3D.default_theme_for_act(act_id), act_id)


func get_scene_theme() -> String:
	return _scene_theme


func get_semantic_report() -> Dictionary:
	return _semantic


func setup_stage(config: Dictionary) -> Dictionary:
	_ensure_scene_rig()
	if not _dual_cam.is_attached():
		_dual_cam.attach(self, _cam, _env_node)
	_act_id = clampi(int(config.get("act_id", 1)), 1, 4)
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
	var explicit_theme: String = str(config.get("scene_theme", ""))
	var topology_kind: String = str(config.get("topology_kind", ""))
	var tier: String = str(config.get("tier", ""))
	var is_generated: bool = bool(config.get("is_generated", false))

	_scene_theme = SceneTheme3D.resolve_theme_id(_act_id, explicit_theme, topology_kind, seed_salt, tier, is_generated)
	var theme := SceneTheme3D.get_theme(_scene_theme, _act_id)
	_semantic = BoardSemanticAnalyzer3D.analyze(config, theme)
	var render_floor_cells: Array[Vector2i] = _semantic["render_floor_cells"]
	var active_obstacles: Array[Vector2i] = _semantic["active_prop_obstacles"]
	var massing_cells: Dictionary = _semantic["massing_cells"]
	var excluded_flora: Dictionary = _semantic["excluded_flora_set"]
	var facing_yaws: Dictionary = _semantic["facing_yaws"]

	var perspective: String = str(theme["perspective"])
	var shadow_tint: Color = theme["shadow_tint"]
	_dual_cam.set_backdrop_color(theme["bg_color"])
	_sun.light_color = theme["sun_color"]

	var q_cfg := Stage3DQuality.get_preset_config(SettingsManager.quality_preset)
	var board_stats := _assembler.assemble(_board_root, {
		"act_id": _act_id,
		"theme": theme,
		"massing_cells": massing_cells,
		"seed_salt": seed_salt,
		"floor_cells": render_floor_cells,
		"obstacle_cells": active_obstacles,
		"board_origin": _board_origin,
		"board_size": _board_size,
		"perspective": perspective,
		"shadow_tint": shadow_tint,
		"floor_color": theme["floor_color"],
		"wall_color": theme["wall_color"],
		"reduced_motion": reduced_motion,
		"enable_mist": bool(q_cfg["enable_mist_scroll"]),
		"skip_default_obstacles": true,
	})

	var surface_zones: Dictionary = {}
	var road_stats: Dictionary = {}
	if bool(theme.get("has_road", false)):
		road_stats = _road.build(_road_root, {
			"theme": theme,
			"floor_cells": render_floor_cells,
			"board_origin": _board_origin,
			"board_size": _board_size,
			"seed_salt": seed_salt,
			"special_rules": special_rules,
			"shadow_tint": shadow_tint,
		})
		surface_zones = road_stats.get("surface_zones", {})
	else:
		_road.dispose(_road_root)

	var water_stats: Dictionary = {}
	if bool(theme.get("has_water", false)):
		water_stats = _water.build(_board_root, {
			"theme": theme,
			"floor_cells": render_floor_cells,
			"obstacle_cells": active_obstacles,
			"board_origin": _board_origin,
			"board_size": _board_size,
			"spawn_cell": _spawn_cell,
			"goal_cell": _goal_cell,
			"seed_salt": seed_salt,
			"reduced_motion": reduced_motion,
		})
	else:
		_water.dispose(_board_root)

	var fracture_stats := _fracture.build(_board_root, {
		"act_id": _act_id,
		"theme": theme,
		"perspective": perspective,
		"floor_cells": render_floor_cells,
		"shadow_tint": shadow_tint,
		"seed_salt": seed_salt,
	})
	_decals.build(_board_root, {
		"act_id": _act_id,
		"floor_cells": render_floor_cells,
		"obstacle_cells": active_obstacles,
		"spawn_cell": _spawn_cell,
		"goal_cell": _goal_cell,
		"seed_salt": seed_salt,
		"shadow_tint": shadow_tint,
	})
	_atmosphere.build(self, _board_root, {
		"act_id": _act_id,
		"theme": theme,
		"board_origin": _board_origin,
		"board_size": _board_size,
		"seed_salt": seed_salt,
		"reduced_motion": reduced_motion,
		"enable_shafts": bool(q_cfg["enable_mist_scroll"]),
	})

	var mech_center_set: Dictionary = {}
	for mc: Vector2i in _mech_centers:
		mech_center_set[mc] = true

	var prop_stats := _props.build(_props_root, {
		"act_id": _act_id,
		"theme": theme,
		"floor_cells": render_floor_cells,
		"obstacle_cells": active_obstacles,
		"surface_zones": surface_zones,
		"mech_center_set": mech_center_set,
		"facing_yaws": facing_yaws,
		"massing_cells": massing_cells,
		"seed_salt": seed_salt,
		"shadow_tint": shadow_tint,
		"low_props_only": bool(special_rules.get("low_props_only", false)),
	})

	_tactical_view = false
	_tactical_blend = 0.0
	_last_trail.clear()
	_wilting_intact_cells.clear()
	_wilting_intact_cells.assign(config.get("wilting_cells", []))
	_a1_specs_cache = (config.get("triggered_blooms", []) as Array).duplicate(true)
	_a1_active_pads.clear()
	for tb: Variant in _a1_specs_cache:
		if tb is Dictionary:
			_a1_active_pads.append(tb.get("trigger", Vector2i.ZERO))
	_keys_cache = (config.get("keys_data", []) as Array).duplicate(true)
	_key_cells_cache.clear()
	for k: Variant in _keys_cache:
		if k is Dictionary:
			_key_cells_cache.append(k.get("cell", Vector2i.ZERO))
	_doors_cache = (config.get("doors_data", []) as Array).duplicate(true)
	_door_cells_cache.clear()
	for d: Variant in _doors_cache:
		if d is Dictionary:
			_door_cells_cache.append(d.get("cell", Vector2i.ZERO))

	var all_obs_excluded: Dictionary = excluded_flora.duplicate()
	for oc: Vector2i in obstacle_cells:
		all_obs_excluded[oc] = true
	_flora.attach(self, _flora_root, shadow_tint)
	_flora.set_excluded_cells(all_obs_excluded)
	_flora.set_mech_centers(_mech_centers)
	_flora.set_obstacle_heights(_props.get_obstacle_top_heights())
	_mech_a1.attach(self, _flora_root, shadow_tint)
	_mech_a1.setup_pairs(config.get("triggered_blooms", []), config.get("triggered_previews", []))

	_mech_c.attach(self, _flora_root, shadow_tint)
	var door_reqs: Array[int] = []
	door_reqs.assign(config.get("door_required_counts", []))
	_mech_c.setup_entities(config.get("keys_data", []), config.get("doors_data", []), door_reqs)

	_standees.attach(self, _actor_root, shadow_tint)
	_standees.set_light_direction(-_sun.global_transform.basis.z)
	_standees.setup_entities(_spawn_cell, _goal_cell, _active_foods)
	_hint.attach(_actor_root)
	_cell_highlight.attach(_actor_root)

	_apply_video_settings()
	_standees.set_tactical_blend(0.0)
	_refit_camera()
	_connect_signals()

	var warmup_mats: Array[Material] = []
	warmup_mats.append_array(_assembler.get_shared_materials())
	warmup_mats.append_array(_road.get_shared_materials())
	warmup_mats.append_array(_water.get_shared_materials())
	warmup_mats.append_array(_fracture.get_shared_materials())
	warmup_mats.append_array(_atmosphere.get_shared_materials())
	warmup_mats.append_array(_props.get_shared_materials())
	warmup_mats.append_array(_flora.get_shared_materials())
	warmup_mats.append_array(_mech_a1.get_shared_materials())
	warmup_mats.append_array(_mech_c.get_shared_materials())
	warmup_mats.append_array(_standees.get_shared_materials())
	warmup_mats.append_array(_hint.get_shared_materials())
	ShaderPrewarmer.warmup(self, warmup_mats)

	_setup_done = true
	_last_stats = {
		"act_id": _act_id,
		"scene_theme": _scene_theme,
		"edge_eroded": (_semantic.get("edge_eroded_cells", []) as Array).size(),
		"void_carved": (_semantic.get("void_carved_cells", []) as Array).size(),
		"massing_cells": (_semantic.get("massing_cells", {}) as Dictionary).size(),
		"edge_portals": (_semantic.get("edge_portals", []) as Array).size(),
		"board": board_stats,
		"road": road_stats,
		"water": water_stats,
		"fracture": fracture_stats,
		"props": prop_stats,
	}
	return _last_stats


func sync_player(trail: Array[Vector2i], animate: bool, urgency: float, reduced_motion: bool) -> void:
	if not _setup_done:
		return
	_last_trail = trail.duplicate()
	_standees.sync_player(trail, animate, urgency, reduced_motion)
	if not trail.is_empty() and animate:
		_water.on_actor_step(trail[trail.size() - 1], reduced_motion)
	_refresh_prop_occlusion()


func _refresh_prop_occlusion() -> void:
	# 障碍遮挡虚化已停用，保留空钩子以兼容既有调用点。
	pass


func set_tactical_view(enabled: bool) -> void:
	_tactical_view = enabled
	var rm := SettingsManager.reduced_motion if SettingsManager != null else false
	if rm:
		_tactical_blend = 1.0 if enabled else 0.0
		_standees.set_tactical_blend(_tactical_blend)
		_refit_camera()


func toggle_tactical_view() -> bool:
	set_tactical_view(not _tactical_view)
	return _tactical_view


func is_tactical_view() -> bool:
	return _tactical_view


func get_camera_pitch_deg() -> float:
	var eased := 1.0 - pow(1.0 - clampf(_tactical_blend, 0.0, 1.0), 3.0)
	return lerpf(NORMAL_PITCH_DEG, TACTICAL_PITCH_DEG, eased)


func _step_tactical_transition(delta: float, reduced_motion: bool) -> void:
	var target := 1.0 if _tactical_view else 0.0
	if is_equal_approx(_tactical_blend, target):
		return
	if reduced_motion:
		_tactical_blend = target
	else:
		_tactical_blend = move_toward(_tactical_blend, target, delta / TACTICAL_TRANSITION_SEC)
	var eased := 1.0 - pow(1.0 - clampf(_tactical_blend, 0.0, 1.0), 3.0)
	_standees.set_tactical_blend(eased)
	_refit_camera()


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
	var wilted_set: Dictionary = {}
	for wc: Vector2i in wilted_cells:
		wilted_set[wc] = true
	_wilting_intact_cells.clear()
	for ic: Vector2i in initial_cells:
		if not wilted_set.has(ic):
			_wilting_intact_cells.append(ic)
	_flora.sync_wilting(initial_cells, wilted_cells)
	_refresh_prop_occlusion()


func sync_triggered_blooms(triggered_flags: Array[bool], claimed_cells: Array[Vector2i]) -> void:
	if not _setup_done:
		return
	_a1_active_pads.clear()
	for i in range(mini(_a1_specs_cache.size(), triggered_flags.size())):
		if not triggered_flags[i] and _a1_specs_cache[i] is Dictionary:
			_a1_active_pads.append(_a1_specs_cache[i].get("trigger", Vector2i.ZERO))
	_mech_a1.sync_state(triggered_flags, claimed_cells)
	_refresh_prop_occlusion()


func on_triggered_bloom(pair_index: int, added_cells: Array, reduced_motion: bool) -> void:
	if not _setup_done:
		return
	_mech_a1.play_trigger_fx(pair_index, added_cells, reduced_motion)


func sync_doors(door_states: Array[Dictionary]) -> void:
	if not _setup_done:
		return
	_door_cells_cache.clear()
	for i in range(mini(_doors_cache.size(), door_states.size())):
		var st: Dictionary = door_states[i]
		if not bool(st.get("unlocked", false)) and _doors_cache[i] is Dictionary:
			_door_cells_cache.append(_doors_cache[i].get("cell", Vector2i.ZERO))
	_mech_c.sync_doors(door_states)
	_refresh_prop_occlusion()


func on_key_collected(cell: Vector2i, key_id: int, unlocked_doors: Array[Vector2i], reduced_motion: bool) -> void:
	if not _setup_done:
		return
	_key_cells_cache.erase(cell)
	for dc: Vector2i in unlocked_doors:
		_door_cells_cache.erase(dc)
	_mech_c.on_key_collected(cell, key_id, unlocked_doors, reduced_motion)
	_refresh_prop_occlusion()


func on_truncated(prev_trail: Array[Vector2i], new_len: int) -> void:
	if _setup_done:
		_standees.spawn_truncation_dissolve(prev_trail, new_len)


func on_food_eaten(cell: Vector2i, reduced_motion: bool) -> void:
	_active_foods.erase(cell)
	if _setup_done:
		_standees.remove_food(cell, reduced_motion)


func on_rejected_move(dir: Vector2i, reduced_motion: bool) -> void:
	if _setup_done:
		_standees.play_rejected_move(dir, reduced_motion)


func on_win(reduced_motion: bool) -> void:
	if _setup_done:
		_standees.play_win_fx(reduced_motion)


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


func play_hint_timeline(timeline: Dictionary, reduced_motion: bool, on_finished: Callable = Callable()) -> void:
	if _setup_done:
		_hint.play_timeline(timeline, reduced_motion, on_finished)


func hide_hint() -> void:
	if _setup_done:
		_hint.hide_route()


func set_cell_highlights(entries: Array[Dictionary], reduced_motion: bool) -> void:
	if not _setup_done:
		return
	var obs_heights := _props.get_obstacle_top_heights()
	var resolved: Array[Dictionary] = []
	for e: Dictionary in entries:
		var c: Vector2i = e.get("cell", Vector2i.ZERO)
		var col: Color = e.get("color", Color("#45D8E8"))
		var h: float = float(e.get("height", CellHighlight3D.DEFAULT_HEIGHT))
		var by: float = CellHighlight3D.BASE_Y
		if obs_heights.has(c):
			var top_y := float(obs_heights[c])
			h = maxf(h, top_y + 0.72)
		resolved.append({"cell": c, "color": col, "height": h, "base_y": by})
	_cell_highlight.set_highlights(resolved, reduced_motion)


func clear_cell_highlights() -> void:
	_cell_highlight.clear()


func is_hint_visible() -> bool:
	return _hint.is_visible()


func on_fail() -> void:
	if _env_node != null and _env_node.environment != null:
		_dual_cam.set_backdrop_color(_env_node.environment.background_color.darkened(0.25))


func get_last_stats() -> Dictionary:
	return _last_stats


func dispose_stage() -> void:
	_setup_done = false
	_tactical_view = false
	_tactical_blend = 0.0
	_last_trail.clear()
	_wilting_intact_cells.clear()
	_a1_active_pads.clear()
	_key_cells_cache.clear()
	_door_cells_cache.clear()
	if SettingsManager != null and SettingsManager.video_settings_changed.is_connected(_apply_video_settings):
		SettingsManager.video_settings_changed.disconnect(_apply_video_settings)
	var vp := get_viewport()
	if vp != null and vp.size_changed.is_connected(_refit_camera):
		vp.size_changed.disconnect(_refit_camera)
	_assembler.dispose(_board_root)
	_road.dispose(_road_root)
	_water.dispose(_board_root)
	_fracture.dispose(_board_root)
	_decals.dispose(_board_root)
	_atmosphere.dispose(self, _board_root)
	_dual_cam.dispose()
	_props.dispose(_props_root)
	_flora.dispose()
	_mech_a1.dispose()
	_mech_c.dispose()
	_standees.dispose()
	_hint.dispose()
	_cell_highlight.dispose()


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
	_dual_cam.attach(self, _cam, _env_node)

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
	_mech_a1.set_reduced_motion(rm)
	_mech_c.set_reduced_motion(rm)
	_water.set_reduced_motion(rm)
	_atmosphere.apply_settings(p, rm)
	var cfg := Stage3DQuality.get_preset_config(p)
	_assembler.update_atmosphere(rm, bool(cfg["enable_mist_scroll"]), _board_root)


func _refit_camera() -> void:
	if _cam == null:
		return
	var vp := get_viewport()
	var size := vp.get_visible_rect().size if vp != null else Vector2(1280, 720)
	_dual_cam.fit(_board_origin, _board_size, size, _sun, get_camera_pitch_deg())
