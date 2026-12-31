@tool
extends Node2D
## ============================================================================
## Level — 关卡场景编排（纯表现层，规则唯一权威在 C# RuleState）
## ----------------------------------------------------------------------------
## 轻量蓝图场景树（编辑期仅用于摆关与读数据；V3 运行期直接驱动 LevelStage3D）：
##   Level (本脚本)
##   ├─ World              (Node2D)  纯编辑数据容器，运行期 visible=false
##   │  ├─ Ground          (TileMapLayer)  1×1 蓝图可走格（所涂即所走）
##   │  ├─ Obstacles       (TileMapLayer)  1×1 蓝图障碍格
##   │  ├─ WiltingBlooms   (TileMapLayer)  1×1 蓝图机关 B（凋谢花丛）
##   │  └─ EntityRoot      (Node2D)  PlayerSpawn / Goal / Food / Mechanism / A1 / C
##   └─ LevelHUD           (instance)
## ============================================================================

@export var level_id: int = 1
@export var level_name: String = "关卡"
@export var map_size: Vector2i = Vector2i(32, 32)
@export_range(1, 4) var act_id: int = 1
## V3 Phase 4 子场景主题（auto = 手工关走 act_id 默认子场景；随机关按拓扑与种子智能匹配）
@export_enum("auto", "forest_glade", "forest_creek", "overpass_deck", "city_street", "sunken_metro", "glass_conservatory", "archive_hall", "core_sanctuary") var scene_theme: String = "auto"
## 花枝树状选关节点角色：main_tutorial（线性主干）/ branch（自由支线）/ finale（章末收束）
@export_enum("main_tutorial", "branch", "finale") var node_role: String = "branch"
## 同章前置关卡 level_id 列表（留空 = 本章开放即玩）
@export var prereq_level_ids: Array[int] = []
## 装饰种子辨认码：支持纯数字、英文辨认码（FNV-1a 跨平台固定哈希）或特殊种子预设（留空沿用默认公式）
@export var decor_seed_code: String = ""

@export_group("本关数值（0 = 沿用全局 Balance.tres）")
@export var initial_max_len_override: int = 0
@export var food_len_gain_override: int = 0
@export var mechanism_max_level_override: int = 0
@export var growth_step_interval_override: int = 0

@export_group("本关剧情（留空 = 该触发点不播剧情）")
@export_file("*.json") var story_start: String = ""
@export_file("*.json") var story_win: String = ""
@export_file("*.json") var story_fail: String = ""

## 编辑器试玩注入（非空时完全走纯内存 LevelSpec，不写存档/遥测、不改全局 GameManager）
var playtest_spec: LevelSpecAdapter = null
signal playtest_restart_requested()
signal playtest_exit_requested()

var state: LevelState = LevelState.new()
var input_locked := false
var finished := false
var _failed := false
var _story_active := false

var grid := GridSystem.new()
var _board_origin := Vector2i.ZERO
var _board_size := Vector2i.ZERO

var _mechanisms: Array = []
var _triggered_bloom_pairs: Array = []
var _keys: Array = []
var _doors: Array = []
var _collected_key_cells: Dictionary = {}
var _initial_wilting_cells: Array[Vector2i] = []
var _foods: Array = []
var _initial_food_cells: Array[Vector2i] = []
var _mech_centers: Array[Vector2i] = []
var _spawn_cell := Vector2i.ZERO
var _goal_cell := Vector2i.ZERO
var _goal: Goal = null
var _spawn: PlayerSpawn = null
var _growth_interval: int = 6
var _level_spec: LevelSpecAdapter = null
var _decorator: LevelDecorator = LevelDecorator.new()
var _stage3d: LevelStage3D = null

var _board: LevelBoardBuilder = LevelBoardBuilder.new()
var _actor_view: LevelActorView = LevelActorView.new()
var _fx: LevelFx = LevelFx.new()
var _overlay: LevelOverlayFlow = LevelOverlayFlow.new()
var _hint_ctrl: LevelHintController = LevelHintController.new()
var _telemetry: LevelTelemetryRecorder = LevelTelemetryRecorder.new()

var trail: Array[Vector2i]:
	get:
		return state.trail
var max_len: int:
	get:
		return state.max_len
var steps: int:
	get:
		return state.steps

const DIRS := [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
const CORNER_OFFS := LevelBoardBuilder.CORNER_OFFS
const BLOB_DIRS := LevelBoardBuilder.BLOB_DIRS
const BLOB_CORNER_GATES := LevelBoardBuilder.BLOB_CORNER_GATES
const TILE_SOURCE := LevelBoardBuilder.TILE_SOURCE
const MECH_SORT_Y := LevelActorView.MECH_SORT_Y
const TAIL_SORT_Y := LevelActorView.TAIL_SORT_Y
const HEAD_SORT_Y := LevelActorView.HEAD_SORT_Y
const MECH_FRAME_RANGE := LevelActorView.MECH_FRAME_RANGE
const MECH_FRAME_NEXT := LevelActorView.MECH_FRAME_NEXT
const MECH_FRAME_DONE := LevelActorView.MECH_FRAME_DONE
const HOSE_PULSE_SHADER := LevelActorView.HOSE_PULSE_SHADER
const CHARLIE_GLOW_SHADER := LevelActorView.CHARLIE_GLOW_SHADER
const FLORA_SWAY_SHADER := LevelActorView.FLORA_SWAY_SHADER
const WALK_TWEEN_SEC := LevelActorView.WALK_TWEEN_SEC
const BUMP_TWEEN_SEC := LevelActorView.BUMP_TWEEN_SEC
const HEAD_IDLE_COL := LevelActorView.HEAD_IDLE_COL
const HEAD_IDLE_SEC := LevelActorView.HEAD_IDLE_SEC
const HEAD_FRAME_HOLD_SEC := LevelActorView.HEAD_FRAME_HOLD_SEC
const DIALOGUE_SCENE_PATH := LevelOverlayFlow.DIALOGUE_SCENE_PATH
const HINT_OVERLAY_SCENE := LevelOverlayFlow.HINT_OVERLAY_SCENE
const PLAYER_SPAWN_SCENE := LevelBoardBuilder.PLAYER_SPAWN_SCENE
const GOAL_SCENE := LevelBoardBuilder.GOAL_SCENE
const FOOD_SCENE := LevelBoardBuilder.FOOD_SCENE
const MECH_SCENE := LevelBoardBuilder.MECH_SCENE

var generated_active := false
var _generated_route_pending := false
var _pure_spec_mode := false
var _active_mech_highlight := ""

@onready var _ground: TileMapLayer = get_node_or_null("World/Ground") as TileMapLayer
@onready var _obstacles: TileMapLayer = get_node_or_null("World/Obstacles") as TileMapLayer
@onready var _wilting_blooms_layer: TileMapLayer = get_node_or_null("World/WiltingBlooms") as TileMapLayer
@onready var _mechanism_cells_layer: TileMapLayer = get_node_or_null("World/MechanismCells") as TileMapLayer
@onready var _player_cells: TileMapLayer = get_node_or_null("World/PlayerCells") as TileMapLayer
@onready var _player_fx: Node2D = get_node_or_null("World/PlayerFx") as Node2D
@onready var _head_sprite: Sprite2D = get_node_or_null("World/PlayerFx/Head") as Sprite2D
@onready var _tail_sprite: Sprite2D = get_node_or_null("World/PlayerFx/Tail") as Sprite2D
@onready var _hud: LevelHUD = $LevelHUD


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	var v3 := _use_v3_stage()
	_board.bind($World as Node2D, _ground, _obstacles, _mechanism_cells_layer, _player_cells,
			_actor_view.clear_preview_layers, _wilting_blooms_layer)

	if playtest_spec != null and playtest_spec.is_valid():
		_pure_spec_mode = true
		_apply_spec_metadata(playtest_spec, false)
	else:
		generated_active = GameManager.generated_mode and not GameManager.generated_spec_json.is_empty()
		if generated_active:
			if GameManager.generated_act_id > 0:
				act_id = GameManager.generated_act_id
			var g_spec := LevelSpecAdapter.from_generated_json(GameManager.generated_spec_json)
			if not g_spec.is_valid():
				push_error("Level: 随机关卡 LevelSpec 无效：%s" % g_spec.error)
				generated_active = false
			elif v3:
				_pure_spec_mode = true
				_apply_spec_metadata(g_spec, true)
			else:
				if _board.build_generated_board($World/EntityRoot as Node2D, g_spec):
					_apply_spec_metadata(g_spec, true)
				else:
					generated_active = false

	if not _pure_spec_mode:
		_collect_entities()
		_compute_board_rect()
		grid.setup(_board_origin, _board_size)
		if v3:
			_board.fill_ground_fallback(grid, _board_origin, _board_size, true)
		else:
			_apply_act_ground_tileset()
			_board.fill_ground_fallback(grid, _board_origin, _board_size, false)
			_board.resync_obstacle_blob()
	_bind_view_helpers()

	if not v3:
		_actor_view.ensure_mech_preview_layers()
		_setup_fx_layers_and_shaders()
		if _player_fx != null:
			_player_fx.visible = true
		_actor_view.set_head_anchor()

	_place_player()
	_apply_decorator()

	_hud.visible = true
	if playtest_spec != null:
		_hud.playtest_mode = true
		_hud.playtest_restart_requested.connect(func(): playtest_restart_requested.emit())
		_hud.playtest_exit_requested.connect(func(): playtest_exit_requested.emit())
	_hud.hint_toggled.connect(toggle_hint)
	_hud.top_view_toggled.connect(_toggle_top_view)
	_hud.minimap_toggled.connect(_toggle_minimap)
	_hud.mech_highlight_changed.connect(_on_mech_highlight_changed)
	_hud.set_top_view_available(v3)
	_hud.rating_submitted.connect(_on_rating_submitted)
	_hud.set_hint_available(true)
	if generated_active:
		_hud.set_generated_seed(GameManager.generated_seed)
		if BuildInfo.is_qa() or BuildInfo.is_dev():
			_hud.set_difficulty(GameManager.generated_score, GameManager.generated_steps,
					GameManager.generated_model_label(), GameManager.generated_generator_label(),
					GameManager.generated_score_tier_label(), GameManager.generated_generation_mode,
					GameManager.generated_tier)
			_hud.set_tags(GameManager.generated_tags)
		else:
			_hud.set_player_difficulty(GameManager.generated_score_tier_label())
		_hud.set_level_title("随机关卡")
		if GameManager.generated_route_status == "pending":
			_generated_route_pending = true
			_hud.set_hint_available(false)
			_hud.set_level_title("随机关卡 · 解计算中…")
			set_process(true)
	else:
		_hud.set_level_title("第 %d 关 · %s" % [level_id, level_name])
		_hud.set_tags([])
	if not v3:
		_board.fit_camera_to_board(self, _board_origin, _board_size)
	_sync_player_layer(false)
	EventManager.level_loaded.emit(level_id)

	var start_story_key := "start:%d:%s" % [level_id, story_start]
	if playtest_spec == null and not story_start.is_empty():
		if not SaveManager.has_seen_story(start_story_key):
			SaveManager.mark_story_seen(start_story_key)
			_overlay.start_story(level_id, story_start)
		else:
			_overlay.register_level_story(level_id, story_start)
	if is_inside_tree():
		if state.head == state.goal_cell:
			_win()
		else:
			var msg := state.check_deadlock()
			if not msg.is_empty():
				_fail(msg)


func _process(_delta: float) -> void:
	if not _generated_route_pending:
		set_process(false)
		return
	var update: Dictionary = GameManager.poll_generated_route()
	if update.is_empty():
		return
	var status := str(update.get("status", ""))
	if status == "found":
		_generated_route_pending = false
		set_process(false)
		_hud.set_level_title("随机关卡")
		_hud.set_hint_available(true)
		_refresh_generated_difficulty()
		_telemetry.route_resolved("found", GameManager.generated_route)
	elif status == "unknown":
		_generated_route_pending = false
		set_process(false)
		_hud.set_level_title("随机关卡 · 解算失败")
		_hud.set_hint_available(false)
		_telemetry.route_resolved("unknown", "")


func _refresh_generated_difficulty() -> void:
	if not generated_active:
		return
	if BuildInfo.is_qa() or BuildInfo.is_dev():
		_hud.set_difficulty(GameManager.generated_score, GameManager.generated_steps,
				GameManager.generated_model_label(), GameManager.generated_generator_label(),
				GameManager.generated_score_tier_label(), GameManager.generated_generation_mode,
				GameManager.generated_tier)
	else:
		_hud.set_player_difficulty(GameManager.generated_score_tier_label())


func _apply_spec_metadata(spec: LevelSpecAdapter, is_generated: bool) -> void:
	_level_spec = spec
	if is_generated:
		_telemetry.cache_generated_spec(spec)
		level_id = 0
		level_name = "随机关卡"
		story_start = ""
		story_win = ""
		story_fail = ""
	else:
		level_id = spec.level_id()
		level_name = spec.level_name()
	map_size = Vector2i(spec.width(), spec.height())
	initial_max_len_override = spec.initial_max_len()
	food_len_gain_override = spec.food_len_gain()
	mechanism_max_level_override = spec.mechanism_cap()
	growth_step_interval_override = spec.growth_interval()

	if _pure_spec_mode:
		var floors: Array[Vector2i] = spec.floor_cells()
		var obs: Array[Vector2i] = spec.obstacle_cells()
		var min_c := spec.spawn_cell()
		var max_c := spec.spawn_cell()
		for list: Array in [floors, obs, [spec.goal_cell()], spec.food_cells(), spec.mech_centers(), spec.wilting_cells()]:
			for c: Vector2i in list:
				min_c = Vector2i(mini(min_c.x, c.x), mini(min_c.y, c.y))
				max_c = Vector2i(maxi(max_c.x, c.x), maxi(max_c.y, c.y))
		_board_origin = min_c
		_board_size = max_c - min_c + Vector2i.ONE
		grid.setup(_board_origin, _board_size)
		grid.set_floor_cells(floors)
		grid.obstacles.clear()
		for c: Vector2i in obs:
			grid.add_obstacle(c)
		_spawn_cell = spec.spawn_cell()
		_goal_cell = spec.goal_cell()
		grid.goal_cell = _goal_cell
		_initial_food_cells = spec.food_cells()
		_mech_centers = spec.mech_centers()
		_initial_wilting_cells = spec.wilting_cells()
		_triggered_bloom_pairs = spec.triggered_blooms()
		_keys = spec.keys()
		_doors = spec.doors()


func _collect_entities() -> void:
	var found: Dictionary = _board.collect_entities(self)
	_foods = found["foods"]
	_goal = found["goal"]
	_spawn = found["spawn"]
	_mechanisms = found["mechanisms"]
	_triggered_bloom_pairs = found["triggered_blooms"]
	_keys = found["keys"]
	_doors = found["doors"]


func _bind_view_helpers() -> void:
	var world := $World as Node2D
	_actor_view.bind(self, _board, world, _ground, _obstacles, _mechanism_cells_layer, _player_cells,
			_player_fx, _head_sprite, _tail_sprite, _mechanisms, _goal)
	_fx.bind(self, world, _player_cells, _mechanism_cells_layer)
	_overlay.bind(self, world, _hud, _player_cells)
	_hint_ctrl.bind(state, _hud, _stage3d, _overlay)


func _compute_board_rect() -> void:
	var rect: Array[Vector2i] = _board.compute_board_rect(_spawn, _goal, _foods, _mechanisms, map_size,
			_triggered_bloom_pairs, _keys, _doors)
	_board_origin = rect[0]
	_board_size = rect[1]


func _resolve(override_val: int, global_val: int) -> int:
	return global_val if override_val <= 0 else override_val


func _place_player() -> void:
	finished = false
	_failed = false
	input_locked = false
	_collected_key_cells.clear()
	if not _pure_spec_mode:
		grid.obstacles.clear()
		if _obstacles != null:
			for c in _obstacles.get_used_cells():
				grid.add_obstacle(c)
		if _spawn == null or _goal == null:
			push_error("Level %d: 需要 PlayerSpawn 与 Goal" % level_id)
			return
		_spawn_cell = _spawn.cell
		_goal_cell = _goal.cell
		grid.goal_cell = _goal_cell
		_spawn.visible = false
		_initial_food_cells.clear()
		for f in _foods:
			_initial_food_cells.append(f.cell)
		_mech_centers.clear()
		var initial_levels: Array[int] = []
		for m in _mechanisms:
			_mech_centers.append(m.cell)
			initial_levels.append(m.initial_level)
		var wilting_cells: Array[Vector2i] = []
		if _wilting_blooms_layer != null:
			for c: Vector2i in _wilting_blooms_layer.get_used_cells():
				wilting_cells.append(c)
		_initial_wilting_cells = wilting_cells.duplicate()
		var triggered_blooms: Array = []
		for tb: TriggeredBloomPair in _triggered_bloom_pairs:
			triggered_blooms.append(tb.to_spec_dict())
		var keys_data: Array = []
		for k: KeyEntity in _keys:
			keys_data.append(k.to_spec_dict())
		var doors_data: Array = []
		for d: DoorEntity in _doors:
			doors_data.append(d.to_spec_dict())
		var mechanism_cap := _resolve(mechanism_max_level_override, GameManager.balance.mechanism_max_level)
		var initial_max_len := _resolve(initial_max_len_override, GameManager.balance.initial_max_len)
		_growth_interval = _resolve(growth_step_interval_override, GameManager.balance.growth_step_interval)
		var food_len_gain := _resolve(food_len_gain_override, GameManager.balance.food_len_gain)
		_level_spec = LevelSpecAdapter.from_handmade(level_id, level_name, grid, _spawn_cell, _goal_cell,
				_initial_food_cells, _mech_centers, initial_levels, initial_max_len, _growth_interval,
				food_len_gain, mechanism_cap, wilting_cells, triggered_blooms, keys_data, doors_data)
	else:
		_growth_interval = _level_spec.growth_interval()
		_foods.clear()
		for fc: Vector2i in _initial_food_cells:
			_foods.append(fc)

	if _level_spec == null or not _level_spec.is_valid():
		push_error("Level: 关卡 LevelSpec 校验失败：%s" % ("未构建" if _level_spec == null else _level_spec.error))
		return
	state.setup_from_spec(_level_spec)
	_telemetry.reset_route()
	var added := state.start()
	if not GameManager.automation_run and playtest_spec == null:
		_telemetry.begin_attempt(level_id, level_name, generated_active)
	_hud.set_growth_visible(state.has_mechanisms())
	_update_hud()
	if not _use_v3_stage():
		_sync_wilting_blooms()
		_sync_triggered_blooms(true)
		_sync_doors()
		_sync_all_mech_layers()
		_sync_mech_levels()
		_pop_mech_cells(added)
		_start_food_idle_fx()


func _use_v3_stage() -> bool:
	return true


func _is_reduced_motion() -> bool:
	var val: Variant = SettingsManager.get("reduced_motion")
	return bool(val) if val != null else false


func _is_mech_urgent() -> bool:
	return state.has_mechanisms() and state.get_growth_countdown() == 1


func _sync_all_mech_layers() -> void:
	if _stage3d != null:
		_stage3d.sync_flora(state.get_future_range_cells(), state.get_next_growth_cells(),
				state.get_regular_claimed_cells(), _is_mech_urgent(), _is_reduced_motion())
		return
	_actor_view.sync_all_mech_layers(state.get_future_range_cells(), state.get_next_growth_cells(),
			state.get_regular_claimed_cells(), _is_mech_urgent(), _is_reduced_motion(),
			state.get_triggered_claimed_cells())


func _sync_mech_urgency() -> void:
	if _stage3d != null:
		_stage3d.sync_urgency(_is_mech_urgent(), _is_reduced_motion())
		return
	_actor_view.sync_mech_urgency(_is_mech_urgent(), _is_reduced_motion())


func _sync_mech_levels() -> void:
	if _mech_centers.is_empty():
		return
	if _stage3d != null:
		_stage3d.sync_mech_cores(state.get_mech_levels(), state.get_regular_claimed_cells())
		return
	_actor_view.sync_mech_levels(state.get_mech_levels(), state.get_regular_claimed_cells())


func _sync_wilting_blooms() -> void:
	if _initial_wilting_cells.is_empty():
		return
	if _stage3d != null:
		_stage3d.sync_wilting(_initial_wilting_cells, state.get_wilted_cells())
		return
	_board.paint_wilting_layers(_initial_wilting_cells, state.get_wilted_cells())


func _apply_wilted_fx(cell: Vector2i) -> void:
	_sync_wilting_blooms()
	_sync_all_mech_layers()
	if _stage3d != null:
		_stage3d.on_wilted(cell, _initial_wilting_cells, state.get_wilted_cells(), _is_reduced_motion())
	else:
		_fx.play_wilt_fx(cell, _is_reduced_motion())


func _sync_triggered_blooms(update_previews: bool = false) -> void:
	if _triggered_bloom_pairs.is_empty():
		return
	var flags: Array[bool] = []
	for i in _triggered_bloom_pairs.size():
		var trig := state.is_triggered_index(i)
		flags.append(trig)
		if _stage3d == null and _triggered_bloom_pairs[i] is TriggeredBloomPair:
			var pair: TriggeredBloomPair = _triggered_bloom_pairs[i]
			if update_previews:
				pair.set_runtime_preview_cells(state.get_triggered_preview_cells(i))
			pair.set_triggered(trig)
	if _stage3d != null:
		_stage3d.sync_triggered_blooms(flags, state.get_triggered_claimed_cells())
	else:
		_actor_view.ensure_triggered_bloom_layer()


func _sync_doors() -> void:
	if _doors.is_empty():
		return
	var locked_set := {}
	for c: Vector2i in state.get_locked_door_cells():
		locked_set[c] = true
	var states_3d: Array[Dictionary] = []
	for i in _doors.size():
		var d: Variant = _doors[i]
		var key_id: int = int(d.get("key_id", 0)) if d is Dictionary else d.key_id
		var req_cfg: int = int(d.get("required_count", 1)) if d is Dictionary else d.required_count
		var door_cell: Vector2i = d.get("cell", Vector2i.ZERO) if d is Dictionary else d.cell
		var collected := state.get_collected_key_count(key_id)
		var req := state.get_door_required_count(i)
		if req <= 0:
			req = maxi(req_cfg, 1)
		var unlocked := not locked_set.has(door_cell)
		if _stage3d == null and d is DoorEntity:
			(d as DoorEntity).set_door_state(collected, req, unlocked)
		states_3d.append({"collected": collected, "required": req, "unlocked": unlocked})
	if _stage3d != null:
		_stage3d.sync_doors(states_3d)


func _sync_player_layer(animate_head: bool = true) -> void:
	if _stage3d != null:
		var rem_urgent := 1.0 if state.get_remaining_steps() <= 2 else 0.0
		_stage3d.sync_player(trail, animate_head, rem_urgent, _is_reduced_motion())
		_refresh_minimap(not animate_head)
		return
	_actor_view.sync_player_layer(trail, animate_head, _is_reduced_motion())
	_update_prop_occlusion()


func _setup_fx_layers_and_shaders() -> void:
	var reduced := _is_reduced_motion()
	_actor_view.setup_layers_and_shaders(reduced)
	_fx.setup_ambient_spores(_board_origin, _board_size, reduced)


func _pop_mech_cells(cells: Array) -> void:
	if _stage3d != null:
		_stage3d.pop_mech_cells(cells, GameManager.balance.grow_anim_sec, _is_reduced_motion())
	else:
		_fx.pop_mech_cells(cells, GameManager.balance.grow_anim_sec, _is_reduced_motion())


func _pop_triggered_cells(cells: Array) -> void:
	if _stage3d != null:
		return
	_fx.pop_mech_cells(cells, GameManager.balance.grow_anim_sec, _is_reduced_motion(),
			_actor_view.triggered_bloom_cells_layer(),
			Color(0.98, 0.60, 0.34, 0.94), Color(1.0, 0.85, 0.64, 0.0), Color(1.25, 0.92, 0.74, 0.0))


func _spawn_truncation_fx(prev_trail: Array[Vector2i]) -> void:
	if _stage3d != null:
		_stage3d.on_truncated(prev_trail, trail.size())
	else:
		_fx.spawn_truncation_fx(prev_trail, trail.size(), state.head)


func _start_food_idle_fx() -> void:
	if not _use_v3_stage():
		_fx.start_food_idle_fx(_foods, _is_reduced_motion())


func _remove_food_node(cell: Vector2i) -> void:
	if _pure_spec_mode:
		_foods.erase(cell)
	else:
		_fx.remove_food_node(_foods, cell, _is_reduced_motion())
	if _stage3d != null:
		_stage3d.on_food_eaten(cell, _is_reduced_motion())


func _input(event: InputEvent) -> void:
	var vp := get_viewport()
	if vp == null or vp.is_input_handled():
		return
	if event.is_action_pressed("restart") and not event.is_echo():
		if _hud.is_modal_open():
			vp.set_input_as_handled()
			return
		if playtest_spec != null:
			playtest_restart_requested.emit()
			vp.set_input_as_handled()
			return
		_telemetry.finalize("restart", state.steps, _hint_used_count())
		GameManager.restart_level()
		vp.set_input_as_handled()
		return
	if finished or input_locked or _story_active or _overlay.is_history_open():
		return
	if event is InputEventKey and event.pressed and not event.is_echo() and not event.ctrl_pressed and not event.alt_pressed and not event.meta_pressed:
		if not _hud.is_modal_open():
			if event.keycode == KEY_V and _stage3d != null:
				_toggle_top_view()
				vp.set_input_as_handled()
				return
			if event.keycode == KEY_M:
				_toggle_minimap()
				vp.set_input_as_handled()
				return
	for dir in DIRS:
		if event.is_action_pressed(_action_for(dir)) and not event.is_echo():
			_step(dir)
			vp.set_input_as_handled()
			return


func _action_for(d: Vector2i) -> String:
	match d:
		Vector2i.UP: return "move_up"
		Vector2i.DOWN: return "move_down"
		Vector2i.LEFT: return "move_left"
		Vector2i.RIGHT: return "move_right"
	return ""


func _dir_char(d: Vector2i) -> String:
	match d:
		Vector2i.LEFT: return "A"
		Vector2i.RIGHT: return "D"
		Vector2i.UP: return "W"
		Vector2i.DOWN: return "S"
	return ""


func _step(dir: Vector2i) -> void:
	var prev_trail: Array[Vector2i] = state.trail.duplicate()
	var prev_head := state.head
	var res := state.step(dir)
	if res.events.is_empty():
		if _stage3d != null:
			_stage3d.on_rejected_move(dir, _is_reduced_motion())
		else:
			_actor_view.play_rejected_move_fx(dir, state.head, _is_reduced_motion())
		return
	_telemetry.record_move(_dir_char(dir))
	_hud.clear_mech_highlight_lock()
	_overlay.notify_player_step(state.steps)
	var saw_growth := false
	var hud_updated := false
	var urgency_synced := false
	for event in res.events:
		match event.kind:
			LevelState.StepEvent.Kind.MOVED, LevelState.StepEvent.Kind.TRUNCATED:
				_present_move_event(event, prev_trail, prev_head, dir)
			LevelState.StepEvent.Kind.FOOD_EATEN:
				_remove_food_node(event.cell)
				EventManager.max_length_changed.emit(state.max_len)
				EventManager.food_eaten.emit(event.cell)
				_update_hud()
				hud_updated = true
				_hud.pulse_length_gain()
			LevelState.StepEvent.Kind.KEY_COLLECTED:
				_collected_key_cells[event.cell] = true
				var picked_key_id := LevelStage3D.find_key_id(_keys, event.cell)
				var key_col := Color.WHITE
				if not _pure_spec_mode:
					key_col = _fx.remove_key_node(_keys, event.cell, _is_reduced_motion())
				if _stage3d != null:
					_stage3d.on_key_collected(event.cell, picked_key_id, event.unlocked_doors, _is_reduced_motion())
				_sync_doors()
				if not event.unlocked_doors.is_empty():
					_sync_all_mech_layers()
					if _stage3d == null:
						_fx.play_door_unlock_fx(event.unlocked_doors, key_col, _is_reduced_motion())
			LevelState.StepEvent.Kind.WILTED:
				_apply_wilted_fx(event.cell)
			LevelState.StepEvent.Kind.TRIGGERED_BLOOM:
				_sync_triggered_blooms()
				_sync_all_mech_layers()
				if _stage3d != null:
					var pi := LevelStage3D.find_triggered_pair_index(_triggered_bloom_pairs, event.cell, state.head)
					_stage3d.on_triggered_bloom(pi, event.added_mech_cells, _is_reduced_motion())
				_pop_triggered_cells(event.added_mech_cells)
			LevelState.StepEvent.Kind.GREW:
				if not hud_updated:
					_update_hud()
					hud_updated = true
				saw_growth = true
				await _growth_sequence(event.added_mech_cells)
				if not is_inside_tree():
					return
			LevelState.StepEvent.Kind.WON:
				if not hud_updated:
					_update_hud()
					hud_updated = true
				if not saw_growth and not urgency_synced:
					_sync_mech_urgency()
					urgency_synced = true
				_win()
			LevelState.StepEvent.Kind.DEADLOCKED:
				if not hud_updated:
					_update_hud()
					hud_updated = true
				if not saw_growth and not urgency_synced:
					_sync_mech_urgency()
					urgency_synced = true
				_fail(event.message)
	if not hud_updated:
		_update_hud()
	if not saw_growth and not urgency_synced:
		_sync_mech_urgency()
	_refresh_minimap()
	if not finished and not _failed:
		_hint_ctrl.on_player_moved(_dir_char(dir), finished, _failed)


func _toggle_top_view() -> void:
	if _stage3d != null:
		_hud.set_top_view_active(_stage3d.toggle_tactical_view())


func _toggle_minimap() -> void:
	var next := not _hud.is_minimap_visible()
	_hud.set_minimap_visible(next)
	if next:
		_refresh_minimap()


func _refresh_minimap(reset_history: bool = false) -> void:
	if not is_instance_valid(_hud):
		return
	var want_update := _hud.is_minimap_visible() or BuildInfo.is_dev() or BuildInfo.is_qa()
	if want_update:
		_hud.update_minimap(TacticalMinimapView.build_snapshot(
			grid, state, _initial_wilting_cells, _triggered_bloom_pairs, _keys, _doors,
			_collected_key_cells, _foods, _mech_centers), reset_history)


func _refresh_mech_bar() -> void:
	var items: Array[Dictionary] = []
	if not _mech_centers.is_empty():
		items.append({"kind": "pink_core", "count": _mech_centers.size(), "present": true})
	if not _initial_wilting_cells.is_empty():
		var wilted_set: Dictionary = {}
		for wc: Vector2i in state.get_wilted_cells():
			wilted_set[wc] = true
		var rem_b := 0
		for bc: Vector2i in _initial_wilting_cells:
			if not wilted_set.has(bc):
				rem_b += 1
		items.append({"kind": "mech_b", "count": rem_b, "present": true})
	if not _triggered_bloom_pairs.is_empty():
		var rem_a1 := 0
		for i in range(_triggered_bloom_pairs.size()):
			if not state.is_triggered_index(i):
				rem_a1 += 1
		items.append({"kind": "mech_a1", "count": rem_a1, "present": true})
	if not _keys.is_empty():
		var rem_k := 0
		for k: Variant in _keys:
			var kc: Vector2i = k.get("cell", Vector2i(-999, -999)) if k is Dictionary else k.cell
			if not _collected_key_cells.has(kc):
				rem_k += 1
		items.append({"kind": "mech_c_key", "count": rem_k, "present": true})
	if not _doors.is_empty():
		items.append({"kind": "mech_c_door", "count": state.get_locked_door_cells().size(), "present": true})
	_hud.set_mech_summary(items)


func _on_mech_highlight_changed(kind: String) -> void:
	_active_mech_highlight = kind
	_apply_mech_highlight(kind)


func _apply_mech_highlight(kind: String) -> void:
	var entries: Array[Dictionary] = []
	var map_cells: Array[Vector2i] = []
	match kind:
		"pink_core":
			for mc: Vector2i in _mech_centers:
				entries.append({"cell": mc, "color": Color("#F06E7B")})
				map_cells.append(mc)
		"mech_b":
			var wilted_set: Dictionary = {}
			for wc: Vector2i in state.get_wilted_cells():
				wilted_set[wc] = true
			for bc: Vector2i in _initial_wilting_cells:
				if not wilted_set.has(bc):
					entries.append({"cell": bc, "color": Color("#F5DC93")})
					map_cells.append(bc)
		"mech_a1":
			for i in range(_triggered_bloom_pairs.size()):
				if state.is_triggered_index(i):
					continue
				var pair: Variant = _triggered_bloom_pairs[i]
				var pad: Vector2i = pair.get("trigger", Vector2i.ZERO) if pair is Dictionary else pair.pad_cell
				var tgt: Vector2i = pair.get("center", Vector2i.ZERO) if pair is Dictionary else pair.target_cell
				var col := MechA1View3D.color_for_pair(i)
				entries.append({"cell": pad, "color": col})
				entries.append({"cell": tgt, "color": col})
				map_cells.append(pad)
				map_cells.append(tgt)
		"mech_c_key":
			for k: Variant in _keys:
				var kc: Vector2i = k.get("cell", Vector2i(-999, -999)) if k is Dictionary else k.cell
				if _collected_key_cells.has(kc):
					continue
				var kid: int = int(k.get("key_id", 0)) if k is Dictionary else k.key_id
				entries.append({"cell": kc, "color": MechCView3D.color_for_key_id(kid)})
				map_cells.append(kc)
		"mech_c_door":
			var locked_set: Dictionary = {}
			for lc: Vector2i in state.get_locked_door_cells():
				locked_set[lc] = true
			for d: Variant in _doors:
				var dc: Vector2i = d.get("cell", Vector2i(-999, -999)) if d is Dictionary else d.cell
				if not locked_set.has(dc):
					continue
				var kid: int = int(d.get("key_id", 0)) if d is Dictionary else d.key_id
				entries.append({"cell": dc, "color": MechCView3D.color_for_key_id(kid)})
				map_cells.append(dc)
	if _stage3d != null:
		if entries.is_empty():
			_stage3d.clear_cell_highlights()
		else:
			_stage3d.set_cell_highlights(entries, _is_reduced_motion())
	_hud.set_minimap_highlights(map_cells)


func _present_move_event(event: LevelState.StepEvent, prev_trail: Array[Vector2i], prev_head: Vector2i, dir: Vector2i) -> void:
	if event.kind == LevelState.StepEvent.Kind.TRUNCATED:
		_spawn_truncation_fx(prev_trail)
	elif _stage3d == null and trail.size() > prev_trail.size():
		_fx.spawn_hose_extend_fx(prev_head, state.head, dir, _is_reduced_motion())
	if _stage3d == null:
		_actor_view.advance_head_walk()
	EventManager.player_moved.emit(state.head)
	EventManager.move_count_changed.emit(state.steps)
	_sync_player_layer(true)
	if _stage3d == null:
		_actor_view.play_tail_recoil(trail[1] - trail[0] if trail.size() > 1 else Vector2i.ZERO, _is_reduced_motion())


func _growth_sequence(added_mech_cells: Array[Vector2i]) -> void:
	input_locked = true
	EventManager.input_locked.emit(true)
	var dur := GameManager.balance.grow_anim_sec
	_sync_all_mech_layers()
	_sync_mech_levels()
	if _stage3d == null:
		for m in _mechanisms:
			var core_sp := m.get_node_or_null("Core") as Sprite2D
			var target_node: Node2D = core_sp if core_sp != null else m
			var base_s: Vector2 = m.get_core_base_scale() if core_sp != null else Vector2.ONE
			var t := create_tween()
			target_node.scale = base_s
			t.tween_property(target_node, "scale", base_s * 1.18, dur * 0.4)
			t.tween_property(target_node, "scale", base_s, dur * 0.6)
	_pop_mech_cells(added_mech_cells)
	if is_instance_valid(_hud):
		_hud.pulse_growth_trigger()
	EventManager.mechanism_grew.emit(state.get_max_mech_level())
	await get_tree().create_timer(dur).timeout
	if not is_inside_tree():
		return
	input_locked = false
	EventManager.input_locked.emit(false)


func _win() -> void:
	if finished or _failed:
		return
	finished = true
	if _stage3d != null:
		_stage3d.on_win(_is_reduced_motion())
	else:
		_fx.play_win_fx(_goal, _is_reduced_motion())
	if playtest_spec == null:
		_telemetry.finalize("win", state.steps, _hint_used_count())
		if not generated_active:
			SaveManager.record_handmade_clear(level_id, act_id, steps,
					GameManager.handmade_level_ids_in_chapter(act_id))
		elif GameManager.generated_act_id > 0:
			SaveManager.record_random_clear(GameManager.generated_act_id, GameManager.generated_seed,
					GameManager.handmade_level_ids_in_chapter(GameManager.generated_act_id))
	EventManager.level_cleared.emit(level_id, steps)
	if is_instance_valid(_hud) and _hud.is_inside_tree():
		_hide_hint()
		_hud.set_hint_available(false)
		var best := -1 if (generated_active or playtest_spec != null) else SaveManager.best_steps_for("level_%d" % level_id)
		_hud.show_result("胜利！ 步数 %d" % steps, true, steps, best)
	if playtest_spec == null and not story_win.is_empty():
		_overlay.start_story(level_id, story_win)


func _fail(_msg: String = "无路可走… 重开吧") -> void:
	if finished or _failed:
		return
	_failed = true
	if playtest_spec == null:
		_telemetry.finalize("deadlock", state.steps, _hint_used_count())
	EventManager.level_failed.emit(level_id)
	var fail_story_key := "fail:%d:%s" % [level_id, story_fail]
	if is_instance_valid(_hud) and _hud.is_inside_tree():
		_hide_hint()
		if _stage3d != null:
			_stage3d.on_fail()
		else:
			var world := get_node_or_null("World") as Node2D
			if world != null:
				create_tween().tween_property(world, "modulate", Color(0.84, 0.78, 0.80, 1.0), 0.25)
		_hud.show_fail_banner()
	if playtest_spec == null and not story_fail.is_empty() and not SaveManager.has_seen_story(fail_story_key):
		SaveManager.mark_story_seen(fail_story_key)
		_overlay.start_story(level_id, story_fail)


func replay_start_story() -> void:
	if story_start.is_empty():
		return
	_overlay.start_story(level_id, story_start)


func _can_restore_hint_after_story() -> bool:
	return not finished and not _generated_route_pending


func toggle_hint() -> void:
	_hint_ctrl.request_hint(finished, _story_active, generated_active, _is_reduced_motion())


func _hide_hint() -> void:
	_hint_ctrl.hide_hint()


func _hint_used_count() -> int:
	return maxi(_overlay.hint_used_count(), _hint_ctrl.hint_used_count())


func _route_for_hint() -> String:
	return _hint_ctrl.resolve_route_for_compat(generated_active)


func build_spec_snapshot() -> Dictionary:
	if _level_spec == null or not _level_spec.is_valid():
		push_error("Level: LevelSpec 尚未构建，无法生成地图快照")
		return {}
	return _telemetry.build_spec_snapshot(_level_spec)


func _exit_tree() -> void:
	if _stage3d != null and is_instance_valid(_stage3d):
		_stage3d.dispose_stage()
	if Engine.is_editor_hint() or GameManager.automation_run or playtest_spec != null:
		return
	var intent := GameManager.consume_exit_result()
	if not _telemetry.can_finalize():
		return
	if intent.is_empty():
		var tree := get_tree()
		if GameManager.state != GameManager.State.PLAYING and (tree == null or tree.current_scene != self):
			return
	var result := intent if intent in ["restart", "next", "exit"] else "abandoned"
	_telemetry.finalize(result, state.steps, _hint_used_count())


func _on_rating_submitted(score: int, confidence: String, notes: String) -> void:
	var result := "win" if finished else ("deadlock" if _failed else "abandoned")
	if _telemetry.submit_rating(score, confidence, notes, result, state.steps, _hint_used_count()):
		if is_instance_valid(_hud):
			_hud.set_rating_recorded(score)


func _apply_act_ground_tileset() -> void:
	if _ground == null:
		return
	var preset: Dictionary = DecorPreset.get_act_preset(act_id)
	var ts_path: String = str(preset.get("ground_tileset", ""))
	if ts_path.is_empty() or not ResourceLoader.exists(ts_path):
		return
	if _ground.tile_set != null and _ground.tile_set.resource_path == ts_path:
		return
	var ts: TileSet = load(ts_path) as TileSet
	if ts != null:
		_ground.tile_set = ts


func _apply_decorator() -> void:
	if _use_v3_stage():
		_init_v3_stage()
		return
	if _decorator == null:
		_decorator = LevelDecorator.new()
	var floor_cells: Array[Vector2i] = []
	for raw in grid.floor_cells.keys():
		floor_cells.append(raw as Vector2i)
	var obstacle_cells: Array[Vector2i] = []
	for raw in grid.obstacles.keys():
		obstacle_cells.append(raw as Vector2i)
	var fallback_seed: int = GameManager.generated_seed if generated_active else (level_id * 1009 + act_id * 97)
	var seed_info: Dictionary = LevelDecorator.resolve_decor_seed(
			GameManager.generated_decor_code if generated_active else decor_seed_code, fallback_seed)
	var seed_salt: int = int(seed_info["seed"])
	for m in _mechanisms:
		if m != null:
			var on_obs: bool = grid.obstacles.has(m.cell)
			m.configure_visual(on_obs, LevelDecorator.pick_mech_variant(m.cell, seed_salt),
					Vector2(0.0, -MECH_SORT_Y), LevelDecorator.pick_mech_flip_h(m.cell, seed_salt))
	_sync_mech_levels()
	_sync_mech_urgency()
	var trail_dir: Vector2i = (state.trail[1] - state.trail[0]) if state.trail.size() > 1 else Vector2i.ZERO
	_decorator.apply(self, {
		"world": $World, "ground": _ground, "obstacles": _obstacles,
		"floor_cells": floor_cells, "obstacle_cells": obstacle_cells,
		"board_origin": _board_origin, "board_size": _board_size,
		"spawn_cell": _spawn_cell, "goal_cell": _goal_cell,
		"trail_dir": trail_dir, "food_cells": _initial_food_cells, "mech_centers": _mech_centers,
		"head_sprite": _head_sprite, "tail_sprite": _tail_sprite, "goal_node": _goal,
		"foods": _foods, "mechanisms": _mechanisms,
		"goal_sway_mat": _actor_view.goal_sway_material(), "mech_next_mat": _actor_view.mech_next_material(),
		"act_id": act_id, "seed_salt": seed_salt, "special_rules": seed_info["rules"],
		"reduced_motion": _is_reduced_motion(),
	})
	_update_prop_occlusion()


func _init_v3_stage() -> void:
	var floor_cells: Array[Vector2i] = []
	for raw in grid.floor_cells.keys():
		floor_cells.append(raw as Vector2i)
	var obstacle_cells: Array[Vector2i] = []
	for raw in grid.obstacles.keys():
		obstacle_cells.append(raw as Vector2i)
	var fallback_seed: int = GameManager.generated_seed if generated_active else (level_id * 1009 + act_id * 97)
	var seed_info: Dictionary = LevelDecorator.resolve_decor_seed(
			GameManager.generated_decor_code if generated_active else decor_seed_code, fallback_seed)
	var world := get_node_or_null("World") as Node2D
	if world != null:
		world.visible = false
	var cam2d := get_node_or_null("Cam") as Camera2D
	if cam2d != null:
		cam2d.enabled = false
	if _stage3d == null:
		_stage3d = LevelStage3D.new()
		add_child(_stage3d)
		move_child(_stage3d, 0)
	var stage_cfg := {
		"act_id": act_id,
		"scene_theme": "" if generated_active else scene_theme,
		"is_generated": generated_active,
		"topology_kind": SceneTheme3D.extract_topology_kind(GameManager.generated_template_id, GameManager.generated_tags) if generated_active else "",
		"tier": GameManager.generated_tier if generated_active else "",
		"floor_cells": floor_cells,
		"obstacle_cells": obstacle_cells,
		"wilting_cells": _initial_wilting_cells,
		"board_origin": _board_origin,
		"board_size": _board_size,
		"spawn_cell": _spawn_cell,
		"goal_cell": _goal_cell,
		"food_cells": _initial_food_cells,
		"mech_centers": _mech_centers,
		"seed_salt": int(seed_info["seed"]),
		"special_rules": seed_info["rules"],
		"reduced_motion": _is_reduced_motion(),
	}
	stage_cfg.merge(LevelStage3D.pack_a1_c_config(_triggered_bloom_pairs, _keys, _doors, state), true)
	_stage3d.setup_stage(stage_cfg)
	_hint_ctrl.set_stage3d(_stage3d)
	_sync_all_mech_layers()
	_sync_mech_levels()
	_sync_wilting_blooms()
	_sync_triggered_blooms()
	_sync_doors()


func _update_prop_occlusion() -> void:
	if _decorator == null:
		return
	_decorator.update_occlusion_reveal(
			_actor_view.build_occlusion_items(trail, _foods, _goal, _mechanisms),
			_is_reduced_motion())


func _update_hud() -> void:
	_hud.set_length(state.trail.size(), state.max_len)
	_hud.set_growth_countdown(state.get_growth_countdown(), _growth_interval)
	_hud.set_petal_gain(state.food_len_gain)
	var has_any_petals := not _initial_food_cells.is_empty()
	_hud.set_petal_visible(has_any_petals)
	_hud.set_petal_cleared(has_any_petals and _foods.is_empty())
	_refresh_mech_bar()
	if not _active_mech_highlight.is_empty():
		_apply_mech_highlight(_active_mech_highlight)
	var red_motion := _is_reduced_motion()
	if _stage3d == null:
		_actor_view.set_hud_urgency(state.get_remaining_steps(), red_motion)
		if _decorator != null:
			_decorator.set_reduced_motion(red_motion)
