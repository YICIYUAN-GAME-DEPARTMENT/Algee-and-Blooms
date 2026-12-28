@tool
extends Node2D
## ============================================================================
## Level — 关卡场景（场景直编：Ground/Obstacles 用 TileMap 涂格，实体=子节点）
## ----------------------------------------------------------------------------
## 场景树（纯作者驱动：World / Cam 摆哪就显示哪，脚本不做任何运行时位移）：
##   Level (本脚本，只做规则逻辑)
##   ├─ World              (Node2D)  内容容器（位置随你摆；默认 (0,0)）
##   │  ├─ Ground          (TileMapLayer)  手涂地板；地图范围=涂格包围盒
##   │  ├─ Obstacles       (TileMapLayer)  涂障碍（每个被涂的格=不可走）
##   │  ├─ EntityRoot      (Node2D)   PlayerSpawn / Goal / Food ×N / Mechanism ×N
##   │  ├─ MechanismCells  (TileMapLayer)  机关生长体（运行时同步实际占格，含核心格）
##   │  ├─ PlayerCells     (TileMapLayer)  玩家管道中段 + 头/尾端点半截瓦（运行时按 trail 同步）
##   │  └─ PlayerFx        (Node2D)       Head/Tail 两个 Sprite（Head z 高于 Tail，头可叠尾上）
##   ├─ LevelHUD           (instance)
##   └─ Cam                (Camera2D)  运行时不移动、不缩放；作者自己摆放
## 规则权威：[docs/design/功能需求文档.md]；数值 = 全局 Balance 基准，可被本关 *_override 覆盖。
## ----------------------------------------------------------------------------
## 拆分说明（行为等价重构 · 组合 helper，GDScript 无 partial）：
##   · LevelBoardBuilder     盘面外接矩形/确定性贴边/相机边界/实体收集与生成关构建
##   · LevelActorView        玩家头尾/身体/机关图层与阶段同步、排序/材质/头部帧动画
##   · LevelFx               粒子/环境孢子/食物与胜利反馈
##   · LevelOverlayFlow      剧情覆盖层与解法提示覆盖层
##   · LevelTelemetryRecorder 遥测评分 attempt / 玩家路线 / 地图快照
## 本文件只保留：导出字段、生命周期（_ready/_process/_exit_tree）、输入入口（_input）、
## 流程编排（_step → _growth_sequence → _win/_fail）、输入锁与组件调度；
## 规则路径始终 Level → LevelState → C# RuleState，helper 不判定规则。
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
## 初始最大身长 L；>0 时本关覆盖全局
@export var initial_max_len_override: int = 0
## 吃到 1 个食物增长的最大身长 ΔL；>0 时本关覆盖全局
@export var food_len_gain_override: int = 0
## 机关最高阶段（0..4）；>0 时本关覆盖全局
@export var mechanism_max_level_override: int = 0
## 每累计多少有效步机关生长一次；>0 时本关覆盖全局
@export var growth_step_interval_override: int = 0
## 说明：grow_anim_sec（生长动画时长）只在全局 Balance.tres，不进关卡。

@export_group("本关剧情（留空 = 该触发点不播剧情）")
## 关卡开始剧情：进关即播，播完才可操作；重开/再次进入均重播
@export_file("*.json") var story_start: String = ""
## 胜利剧情：踏入 E 后先播，播完再弹结算面板
@export_file("*.json") var story_win: String = ""
## 失败剧情：判负后先播，播完再弹失败面板
@export_file("*.json") var story_fail: String = ""

## 纯规则状态（游戏与离线求解器共用；表现层只读 trail/steps 等派生值）
var state: LevelState = LevelState.new()
var input_locked := false
var finished := false
## 已判负：只提示横幅，不冻结输入/流程（判负后规则层本身拒绝移动）
var _failed := false
## 开场剧情播放中：锁方向键输入（R 重开始终可用）
var _story_active := false

var grid := GridSystem.new()
var _board_origin := Vector2i.ZERO
var _board_size := Vector2i.ZERO

var _mechanisms: Array = []
var _triggered_bloom_pairs: Array = []
var _keys: Array = []
var _doors: Array = []
## 关卡开局凋谢花丛格（手编关取自 WiltingBlooms 图层 / 随机关取自 LevelSpec）
var _initial_wilting_cells: Array[Vector2i] = []
var _foods: Array = []
## 关卡开局食物格（快照用；_foods 会被吃食物移除，不能当初始数据）
var _initial_food_cells: Array[Vector2i] = []
var _goal: Goal = null
var _spawn: PlayerSpawn = null
var _hint_route := ""
var _hint_cache_ready := false
var _growth_interval: int = 6
## 本关唯一 LevelSpec 适配对象（手编关由场景数据构造 / 生成关来自传入 JSON）；规则、盘面与遥测共用。
var _level_spec: LevelSpecAdapter = null
var _decorator: LevelDecorator = LevelDecorator.new()
var _stage3d: LevelStage3D = null

## Level 专属表现层 helper（组合持有；只接收节点引用/数据，不参与规则判定）
var _board: LevelBoardBuilder = LevelBoardBuilder.new()
var _actor_view: LevelActorView = LevelActorView.new()
var _fx: LevelFx = LevelFx.new()
var _overlay: LevelOverlayFlow = LevelOverlayFlow.new()
var _telemetry: LevelTelemetryRecorder = LevelTelemetryRecorder.new()

## 表现层只读别名（权威数据在 state）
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
## 以下公开常量保留原名/原值（语义不变）；权威定义随职责迁到对应 helper，避免双份字面量。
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

## 随机关卡（S7）：GameManager 注入 LevelSpec 后，运行时重建地板/实体；手编关卡恒为 false。
var generated_active := false
## v6.1 P3：生成已放行但规范路线仍在后台求解（Hint 暂不可用）。
var _generated_route_pending := false

@onready var _ground: TileMapLayer = $World/Ground
@onready var _obstacles: TileMapLayer = $World/Obstacles
@onready var _wilting_blooms_layer: TileMapLayer = get_node_or_null("World/WiltingBlooms") as TileMapLayer
@onready var _mechanism_cells_layer: TileMapLayer = $World/MechanismCells
@onready var _player_cells: TileMapLayer = $World/PlayerCells
@onready var _player_fx: Node2D = $World/PlayerFx
@onready var _head_sprite: Sprite2D = $World/PlayerFx/Head
@onready var _tail_sprite: Sprite2D = $World/PlayerFx/Tail
@onready var _hud: LevelHUD = $LevelHUD


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	_board.bind($World as Node2D, _ground, _obstacles, _mechanism_cells_layer, _player_cells,
			_actor_view.clear_preview_layers, _wilting_blooms_layer)
	generated_active = GameManager.generated_mode and not GameManager.generated_spec_json.is_empty()
	if generated_active:
		if GameManager.generated_act_id > 0:
			act_id = GameManager.generated_act_id
		_build_generated_board()
	_collect_entities()
	_bind_view_helpers()
	_compute_board_rect()
	grid.setup(_board_origin, _board_size)
	_apply_act_ground_tileset()
	_board.fill_ground_fallback(grid, _board_origin, _board_size)
	# 阻挡墙 blob47（TerrainWall.tres 就地换源为 47 blob 图集）：用实际涂格几何
	# 确定性重涂贴边，旧场景里按 4 角掩码存的瓦片坐标运行时自动换成 blob 列号
	_board.resync_obstacle_blob()
	_actor_view.ensure_mech_preview_layers()
	_setup_fx_layers_and_shaders()
	_place_player()
	_apply_decorator()
	# PlayerFx 容器在场景里可能被作者隐藏（编辑器不挡眼）；运行时必须打开，
	# 否则 Head/Tail 各自 visible=true 也不会渲染（父节点不可见）。
	_player_fx.visible = true
	# LevelHUD 同理：作者可能整层隐藏便于编辑；运行时必须显示，否则顶栏/
	# 结算面板/暂停菜单全部不可见（剧情播完后"弹不出胜利/失败界面"的根因之一）。
	_hud.visible = true
	_hud.hint_toggled.connect(toggle_hint)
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
		_fit_camera_to_board()
		_hud.set_level_title("随机关卡")
		if GameManager.generated_route_status == "pending":
			_generated_route_pending = true
			_hud.set_hint_available(false)
			_hud.set_level_title("随机关卡 · 解计算中…")
			set_process(true)
	else:
		_fit_camera_to_board()
		_hud.set_level_title("第 %d 关 · %s" % [level_id, level_name])
		_hud.set_tags([])
	_actor_view.set_head_anchor()
	_sync_player_layer(false)
	if generated_active and (BuildInfo.is_qa() or BuildInfo.is_dev()):
		var cam := get_node_or_null("Cam") as Camera2D
		var zoom_value := cam.zoom.x if cam != null else 1.0
		print("[GeneratedLevel] board=%s origin=%s floor=%d foods=%d mechs=%d L0=%d trail=%d goal=%s zoom=%.2f" % [
			_board_size, _board_origin, grid.floor_cells.size(), _foods.size(), _mechanisms.size(),
			state.max_len, state.trail.size(), state.goal_cell, zoom_value])
	EventManager.level_loaded.emit(level_id)
	# 开场剧情：单关仅首次进入自动播放，按 R 重开或二次进入自动跳过（暂停菜单可调 replay_start_story 重看）
	var start_story_key := "start:%d:%s" % [level_id, story_start]
	if not story_start.is_empty() and not SaveManager.has_seen_story(start_story_key):
		SaveManager.mark_story_seen(start_story_key)
		_story_active = true
		await _overlay.play_story(level_id, story_start, _can_restore_hint_after_story)
		_story_active = false
	if is_inside_tree():
		if state.head == state.goal_cell:
			_win()
		else:
			var msg := state.check_deadlock()
			if not msg.is_empty():
				_fail(msg)


## v6.1 P3：生成只保证存在性时，后台求解路线；pending 期间每帧轮询一次。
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


# ── 实体收集（递归，任意层级都行）────────────────────────────────
func _collect_entities() -> void:
	var found: Dictionary = _board.collect_entities(self)
	_foods = found["foods"]
	_goal = found["goal"]
	_spawn = found["spawn"]
	_mechanisms = found["mechanisms"]
	_triggered_bloom_pairs = found["triggered_blooms"]
	_keys = found["keys"]
	_doors = found["doors"]


## 把已缓存的节点引用交给各表现层 helper（实体收集后调用；不改变节点树与初始化次序）。
func _bind_view_helpers() -> void:
	var world := $World as Node2D
	_actor_view.bind(self, _board, world, _ground, _obstacles, _mechanism_cells_layer, _player_cells,
			_player_fx, _head_sprite, _tail_sprite, _mechanisms, _goal)
	_fx.bind(self, world, _player_cells, _mechanism_cells_layer)
	_overlay.bind(self, world, _hud, _player_cells)


## 随机关卡（S7）：先由唯一适配入口校验 LevelSpec，再重建图层与实体；同一份适配数据供规则初始化与遥测。
func _build_generated_board() -> void:
	var spec := LevelSpecAdapter.from_generated_json(GameManager.generated_spec_json)
	if not spec.is_valid():
		push_error("Level: 随机关卡 LevelSpec 无效，退回模板布局：%s" % spec.error)
		generated_active = false
		return
	if not _board.build_generated_board($World/EntityRoot as Node2D, spec):
		generated_active = false
		return
	_level_spec = spec
	_telemetry.cache_generated_spec(spec)
	level_id = 0
	level_name = "随机关卡"
	map_size = Vector2i(spec.width(), spec.height())
	initial_max_len_override = spec.initial_max_len()
	food_len_gain_override = spec.food_len_gain()
	mechanism_max_level_override = spec.mechanism_cap()
	growth_step_interval_override = spec.growth_interval()
	story_start = ""
	story_win = ""
	story_fail = ""


## 自动地图范围 = Ground/Obstacles/WiltingBlooms 涂格 + 实体格（Spawn/Goal/Food/Mechanism 核心）的外接矩形。
## 完全空白时退回 map_size 默认区（0,0 起）。
## 机关生长体只在"已涂地板范围"内生长；越界格由 LevelState 的覆盖时刻表跳过（不铺新地板）。
func _compute_board_rect() -> void:
	var rect: Array[Vector2i] = _board.compute_board_rect(_spawn, _goal, _foods, _mechanisms, map_size,
			_triggered_bloom_pairs, _keys, _doors)
	_board_origin = rect[0]
	_board_size = rect[1]


## 相机自适应构图：按棋盘包围盒居中缩放并避开顶栏 HUD，背景同步覆盖视口。
func _fit_camera_to_board() -> void:
	if _use_v3_stage():
		return
	_board.fit_camera_to_board(self, _board_origin, _board_size)


## override 为 0 时沿用全局 Balance 数值
func _resolve(override_val: int, global_val: int) -> int:
	return global_val if override_val <= 0 else override_val


func _place_player() -> void:
	# 障碍集：来自 Obstacles 层的每个被涂格子
	grid.obstacles.clear()
	for c in _obstacles.get_used_cells():
		grid.add_obstacle(c)

	if _spawn == null or _goal == null:
		push_error("Level %d: 需要 PlayerSpawn 与 Goal" % level_id)
		return
	grid.goal_cell = _goal.cell
	_spawn.visible = false  # 出生点标识由玩家身体覆盖
	finished = false
	_failed = false
	input_locked = false

	var foods: Array[Vector2i] = []
	for f in _foods:
		foods.append(f.cell)
	_initial_food_cells = foods.duplicate()
	var centers: Array[Vector2i] = []
	var initial_levels: Array[int] = []
	for m in _mechanisms:
		centers.append(m.cell)
		initial_levels.append(m.initial_level)

	var mechanism_cap := _resolve(mechanism_max_level_override, GameManager.balance.mechanism_max_level)
	var initial_max_len := _resolve(initial_max_len_override, GameManager.balance.initial_max_len)
	var growth_interval := _resolve(growth_step_interval_override, GameManager.balance.growth_step_interval)
	_growth_interval = growth_interval
	var food_len_gain := _resolve(food_len_gain_override, GameManager.balance.food_len_gain)
	var wilting_cells: Array[Vector2i] = []
	var triggered_blooms: Array = []
	var keys_data: Array = []
	var doors_data: Array = []
	if not generated_active:
		if _wilting_blooms_layer != null:
			for c: Vector2i in _wilting_blooms_layer.get_used_cells():
				wilting_cells.append(c)
		_initial_wilting_cells = wilting_cells.duplicate()
		for tb: TriggeredBloomPair in _triggered_bloom_pairs:
			triggered_blooms.append(tb.to_spec_dict())
		for k: KeyEntity in _keys:
			keys_data.append(k.to_spec_dict())
		for d: DoorEntity in _doors:
			doors_data.append(d.to_spec_dict())
		_level_spec = LevelSpecAdapter.from_handmade(level_id, level_name, grid, _spawn.cell, _goal.cell,
				foods, centers, initial_levels, initial_max_len, growth_interval, food_len_gain, mechanism_cap,
				wilting_cells, triggered_blooms, keys_data, doors_data)
	else:
		_initial_wilting_cells = _level_spec.wilting_cells() if _level_spec != null else []
	if _level_spec == null or not _level_spec.is_valid():
		push_error("Level: 关卡 LevelSpec 校验失败：%s" % ("未构建" if _level_spec == null else _level_spec.error))
		return
	state.setup_from_spec(_level_spec)
	_telemetry.reset_route()
	var added := state.start()
	_sync_wilting_blooms()
	_sync_triggered_blooms(true)
	_sync_doors()
	if not GameManager.automation_run:
		_telemetry.begin_attempt(level_id, level_name, generated_active)
	_hud.set_growth_visible(state.has_mechanisms())
	_update_hud()
	_sync_all_mech_layers()
	_sync_mech_levels()
	_pop_mech_cells(added)  # 范围初建同样播一次盛放粒子/弹出
	_start_food_idle_fx()


func _use_v3_stage() -> bool:
	return true


func _is_reduced_motion() -> bool:
	var val: Variant = SettingsManager.get("reduced_motion")
	return bool(val) if val != null else false


func _is_mech_urgent() -> bool:
	return state.has_mechanisms() and state.get_growth_countdown() == 1


## 花丛三阶段图层与机关 A1 独立花层同步入口：Level 读 LevelState 派生格集 → LevelActorView 只负责贴边表现。
func _sync_all_mech_layers() -> void:
	_actor_view.sync_all_mech_layers(state.get_future_range_cells(), state.get_next_growth_cells(),
			state.get_regular_claimed_cells(), _is_mech_urgent(), _is_reduced_motion(),
			state.get_triggered_claimed_cells())
	if _stage3d != null:
		_stage3d.sync_flora(state.get_future_range_cells(), state.get_next_growth_cells(),
				state.get_regular_claimed_cells(), _is_mech_urgent(), _is_reduced_motion())


func _sync_mech_urgency() -> void:
	_actor_view.sync_mech_urgency(_is_mech_urgent(), _is_reduced_motion())
	if _stage3d != null:
		_stage3d.sync_urgency(_is_mech_urgent(), _is_reduced_motion())


## 同步机关核心颜色与多角度纯花纹理（空机关时保持原早退，不额外读状态）。
func _sync_mech_levels() -> void:
	if _mechanisms.is_empty():
		return
	_actor_view.sync_mech_levels(state.get_mech_levels(), state.get_regular_claimed_cells())
	if _stage3d != null:
		_stage3d.sync_mech_cores(state.get_mech_levels(), state.get_regular_claimed_cells())


## 同步凋谢花丛双层瓦片表现（完好层 + 枯萎底痕层）。
func _sync_wilting_blooms() -> void:
	if _initial_wilting_cells.is_empty():
		return
	_board.paint_wilting_layers(_initial_wilting_cells, state.get_wilted_cells())
	if _stage3d != null:
		_stage3d.sync_wilting(_initial_wilting_cells, state.get_wilted_cells())


## 响应单格凋谢事件（重涂双层瓦片、刷新机关预警层并播放枯叶粒子反馈，不判定规则）。
func _apply_wilted_fx(cell: Vector2i) -> void:
	_sync_wilting_blooms()
	_sync_all_mech_layers()
	if _stage3d != null:
		_stage3d.on_wilted(cell, _initial_wilting_cells, state.get_wilted_cells(), _is_reduced_motion())
	else:
		_fx.play_wilt_fx(cell, _is_reduced_motion())


## 同步一次性触发绽放花（机关 A1）的已触发态与运行时范围预览。
func _sync_triggered_blooms(update_previews: bool = false) -> void:
	if _triggered_bloom_pairs.is_empty():
		return
	_actor_view.ensure_triggered_bloom_layer()
	var flags: Array[bool] = []
	for i in _triggered_bloom_pairs.size():
		var pair: TriggeredBloomPair = _triggered_bloom_pairs[i]
		if update_previews:
			pair.set_runtime_preview_cells(state.get_triggered_preview_cells(i))
		var trig := state.is_triggered_index(i)
		pair.set_triggered(trig)
		flags.append(trig)
	if _stage3d != null:
		_stage3d.sync_triggered_blooms(flags, state.get_triggered_claimed_cells())


## 同步钥匙与门（机关 C）的锁定/解锁态与多钥匙进度显示。
func _sync_doors() -> void:
	if _doors.is_empty():
		return
	var locked_set := {}
	for c: Vector2i in state.get_locked_door_cells():
		locked_set[c] = true
	var states_3d: Array[Dictionary] = []
	for i in _doors.size():
		var door: DoorEntity = _doors[i]
		var collected := state.get_collected_key_count(door.key_id)
		var req := state.get_door_required_count(i)
		if req <= 0:
			req = maxi(door.required_count, 1)
		var unlocked := not locked_set.has(door.cell)
		door.set_door_state(collected, req, unlocked)
		states_3d.append({"collected": collected, "required": req, "unlocked": unlocked})
	if _stage3d != null:
		_stage3d.sync_doors(states_3d)


## 同步玩家视觉（身体瓦片/头尾 Sprite）后刷新遮挡揭示。
func _sync_player_layer(animate_head: bool = true) -> void:
	_actor_view.sync_player_layer(trail, animate_head, _is_reduced_motion())
	if _stage3d != null:
		var rem_urgent := 1.0 if state.get_remaining_steps() <= 2 else 0.0
		_stage3d.sync_player(trail, animate_head, rem_urgent, _is_reduced_motion())
	else:
		_update_prop_occlusion()


func _setup_fx_layers_and_shaders() -> void:
	var reduced := _is_reduced_motion()
	_actor_view.setup_layers_and_shaders(reduced)
	if not _use_v3_stage():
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


func _advance_head_walk() -> void:
	_actor_view.advance_head_walk()


func _play_rejected_move_fx(dir: Vector2i) -> void:
	_actor_view.play_rejected_move_fx(dir, state.head, _is_reduced_motion())


func _play_tail_recoil(out_dir: Vector2i) -> void:
	_actor_view.play_tail_recoil(out_dir, _is_reduced_motion())


func _spawn_hose_extend_fx(prev_head: Vector2i, new_head: Vector2i, dir: Vector2i) -> void:
	_fx.spawn_hose_extend_fx(prev_head, new_head, dir, _is_reduced_motion())


func _spawn_truncation_fx(prev_trail: Array[Vector2i]) -> void:
	if _stage3d != null:
		_stage3d.on_truncated(prev_trail, trail.size())
	else:
		_fx.spawn_truncation_fx(prev_trail, trail.size(), state.head)


func _start_food_idle_fx() -> void:
	if not _use_v3_stage():
		_fx.start_food_idle_fx(_foods, _is_reduced_motion())


func _remove_food_node(cell: Vector2i) -> void:
	_fx.remove_food_node(_foods, cell, _is_reduced_motion())
	if _stage3d != null:
		_stage3d.on_food_eaten(cell, _is_reduced_motion())


# ── 输入（回合制单步）──────────────────────────────────────────
## 用 _input 而不是 _unhandled_input：方向键同时是 ui_up/down/left/right，
## 若留到 GUI 之后，按钮获得焦点时方向键会被"按钮间切换焦点"吃掉，玩家就无法移动。
func _input(event: InputEvent) -> void:
	# 节点已脱离场景树（切场景瞬间）时不再处理输入，避免空 Viewport
	var vp := get_viewport()
	if vp == null or vp.is_input_handled():
		return
	if event.is_action_pressed("restart") and not event.is_echo():
		# 结算 / 暂停 / 设置弹窗打开时忽略 R，避免误触重开。
		if _hud.is_modal_open():
			vp.set_input_as_handled()
			return
		_telemetry.finalize("restart", state.steps, _overlay.hint_used_count())
		GameManager.restart_level()
		vp.set_input_as_handled()
		return
	if finished or input_locked or _story_active:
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


## 方向 → 路线字符（与求解器路线一致：A 左 / D 右 / W 上 / S 下）
func _dir_char(d: Vector2i) -> String:
	match d:
		Vector2i.LEFT: return "A"
		Vector2i.RIGHT: return "D"
		Vector2i.UP: return "W"
		Vector2i.DOWN: return "S"
	return ""


## 一次走格：规则交给 LevelState；按规则事件因果顺序消费并同步表现/结算。
## 2026-12-23 StepResult 事件流重构：旧实现读取 StepResult 的 ate_food / truncated / grew 布尔并各自分支
## （吃食先移除/发信号 → 截断或延伸特效 → player_moved → HUD → 生长动画 → 胜负），同一事实被拆成多段 if
## 且顺序与规则因果相反。现改为单一事件循环；HUD 更新在首个终结/生长事件前或循环末尾恰好一次，
## 保留旧表现次序；生长 await 解锁后，事件流中的 Won/Deadlocked 才执行结算。
func _step(dir: Vector2i) -> void:
	var prev_trail: Array[Vector2i] = state.trail.duplicate()
	var prev_head := state.head
	var res := state.step(dir)
	if res.events.is_empty():
		if _stage3d != null:
			_stage3d.on_rejected_move(dir, _is_reduced_motion())
		_play_rejected_move_fx(dir)
		return
	_telemetry.record_move(_dir_char(dir))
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
				var picked_key_id := LevelStage3D.find_key_id(_keys, event.cell)
				var key_col := _fx.remove_key_node(_keys, event.cell, _is_reduced_motion())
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


## 移动事件的即时表现：截断 / 软管延伸特效、头部移动、玩家信号、玩家层、尾回弹。
func _present_move_event(event: LevelState.StepEvent, prev_trail: Array[Vector2i], prev_head: Vector2i, dir: Vector2i) -> void:
	if event.kind == LevelState.StepEvent.Kind.TRUNCATED:
		_spawn_truncation_fx(prev_trail)
	elif trail.size() > prev_trail.size():
		_spawn_hose_extend_fx(prev_head, state.head, dir)
	_advance_head_walk()  # 头部移动两帧循环 + 停留计时
	EventManager.player_moved.emit(state.head)
	EventManager.move_count_changed.emit(state.steps)
	_sync_player_layer(true)
	_play_tail_recoil(trail[1] - trail[0] if trail.size() > 1 else Vector2i.ZERO)


## 机关生长表现：锁输入、同步各层与核心 tween、占格弹跳、mechanism_grew；动画结束解锁。
## 终结事件（Won/Deadlocked）由 _step 的同一事件循环在本 await 返回后继续消费。
func _growth_sequence(added_mech_cells: Array[Vector2i]) -> void:
	input_locked = true
	EventManager.input_locked.emit(true)
	var dur := GameManager.balance.grow_anim_sec
	_sync_all_mech_layers()
	_sync_mech_levels()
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
	_fx.play_win_fx(_goal, _is_reduced_motion())
	_telemetry.finalize("win", state.steps, _overlay.hint_used_count())
	if not generated_active:
		SaveManager.record_handmade_clear(level_id, act_id, steps,
				GameManager.handmade_level_ids_in_chapter(act_id))
	elif GameManager.generated_act_id > 0:
		SaveManager.record_random_clear(GameManager.generated_act_id, GameManager.generated_seed,
				GameManager.handmade_level_ids_in_chapter(GameManager.generated_act_id))
	EventManager.level_cleared.emit(level_id, steps)
	# 胜利剧情：先播完（含跳过）再弹结算面板；await 期间 R 重开则不再显示
	if not story_win.is_empty():
		await _overlay.play_story(level_id, story_win, _can_restore_hint_after_story)
	if is_instance_valid(_hud) and _hud.is_inside_tree():
		_hide_hint()
		_hud.set_hint_available(false)
		var best := -1 if generated_active else SaveManager.best_steps_for("level_%d" % level_id)
		_hud.show_result("胜利！ 步数 %d" % steps, true, steps, best)


## 判负：只显示底部横幅，不冻结输入/流程（_msg 仅作诊断保留）
func _fail(_msg: String = "无路可走… 重开吧") -> void:
	if finished or _failed:
		return
	_failed = true
	_telemetry.finalize("deadlock", state.steps, _overlay.hint_used_count())
	EventManager.level_failed.emit(level_id)
	# 失败剧情：单关仅首次失败触发，避免反复卡关弹窗打扰
	var fail_story_key := "fail:%d:%s" % [level_id, story_fail]
	if not story_fail.is_empty() and not SaveManager.has_seen_story(fail_story_key):
		SaveManager.mark_story_seen(fail_story_key)
		await _overlay.play_story(level_id, story_fail, _can_restore_hint_after_story)
	if is_instance_valid(_hud) and _hud.is_inside_tree():
		_hide_hint()
		if _stage3d != null:
			_stage3d.on_fail()
		else:
			var world := get_node_or_null("World") as Node2D
			if world != null:
				create_tween().tween_property(world, "modulate", Color(0.84, 0.78, 0.80, 1.0), 0.25)
		_hud.show_fail_banner()


## 供暂停菜单调用：主动重看本关开场剧情。
func replay_start_story() -> void:
	if story_start.is_empty() or _story_active:
		return
	_story_active = true
	await _overlay.play_story(level_id, story_start, _can_restore_hint_after_story)
	_story_active = false


## 剧情播完后是否恢复提示可用（原 _on_story_done 内的条件，由 Level 提供）。
func _can_restore_hint_after_story() -> bool:
	return not finished and not _generated_route_pending


## 显示 / 隐藏解法提示；路线只做视觉引导，不移动玩家、不改变规则（覆盖层细节在 LevelOverlayFlow / LevelStage3D）。
func toggle_hint() -> void:
	if _stage3d != null:
		if finished or _story_active:
			return
		if _stage3d.is_hint_visible():
			_stage3d.hide_hint()
			_hud.set_hint_active(false)
			return
		var route := _route_for_hint()
		if route.is_empty():
			_hud.set_hint_available(false)
			return
		_stage3d.show_hint(route, state.spawn_cell, state.head)
		_hud.set_hint_active(true)
		return
	_overlay.toggle_hint(finished, _story_active, _route_for_hint, state.spawn_cell, state.head, state.steps)


func _hide_hint() -> void:
	if _stage3d != null:
		_stage3d.hide_hint()
	_overlay.hide_hint()


## 随机关卡直接用生成时的规范解；手编关卡首次点击时求解并缓存
func _route_for_hint() -> String:
	if generated_active:
		return GameManager.generated_route
	if _hint_cache_ready:
		return _hint_route
	_hint_cache_ready = true
	var solved: Dictionary = state.solve_astar(6_000_000)
	var status := str(solved.get("status", ""))
	if status == "SOLVABLE":
		_hint_route = str(solved.get("route", ""))
	else:
		_hint_route = ""
	return _hint_route


## 当前关卡 LevelSpec 地图快照（评分训练集用；手编 / 生成共用同一份适配数据，schema 由 C# LevelSpec 发布）
func build_spec_snapshot() -> Dictionary:
	if _level_spec == null or not _level_spec.is_valid():
		push_error("Level: LevelSpec 尚未构建，无法生成地图快照")
		return {}
	return _telemetry.build_spec_snapshot(_level_spec)


func _exit_tree() -> void:
	if _stage3d != null and is_instance_valid(_stage3d):
		_stage3d.dispose_stage()
	# 编辑器导入 / 场景预览时 Autoload 可能是占位实例，不能访问。
	if Engine.is_editor_hint() or GameManager.automation_run:
		return
	var intent := GameManager.consume_exit_result()
	if not _telemetry.can_finalize():
		return
	# 没有导航意图时，工具 / 测试临时实例化的关卡不能当作玩家中途退出。
	if intent.is_empty():
		var tree := get_tree()
		if GameManager.state != GameManager.State.PLAYING and (tree == null or tree.current_scene != self):
			return
	var result := intent if intent in ["restart", "next", "exit"] else "abandoned"
	_telemetry.finalize(result, state.steps, _overlay.hint_used_count())


func _on_rating_submitted(score: int, confidence: String, notes: String) -> void:
	var result := "win" if finished else ("deadlock" if _failed else "abandoned")
	if _telemetry.submit_rating(score, confidence, notes, result, state.steps, _overlay.hint_used_count()):
		if is_instance_valid(_hud):
			_hud.set_rating_recorded(score)


func _apply_act_ground_tileset() -> void:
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
	var mech_centers: Array[Vector2i] = []
	for m in _mechanisms:
		mech_centers.append(m.cell)
	var fallback_seed: int = GameManager.generated_seed if generated_active else (level_id * 1009 + act_id * 97)
	var seed_info: Dictionary = LevelDecorator.resolve_decor_seed(
			GameManager.generated_decor_code if generated_active else decor_seed_code, fallback_seed)
	var seed_salt: int = int(seed_info["seed"])
	var special_rules: Dictionary = seed_info["rules"]
	for m in _mechanisms:
		if m != null:
			var on_obs: bool = grid.obstacles.has(m.cell)
			var v_idx: int = LevelDecorator.pick_mech_variant(m.cell, seed_salt)
			var flip_h: bool = LevelDecorator.pick_mech_flip_h(m.cell, seed_salt)
			m.configure_visual(on_obs, v_idx, Vector2(0.0, -MECH_SORT_Y), flip_h)
	_sync_mech_levels()
	_sync_mech_urgency()
	var trail_dir: Vector2i = (state.trail[1] - state.trail[0]) if state.trail.size() > 1 else Vector2i.ZERO
	_decorator.apply(self, {
		"world": $World,
		"ground": _ground,
		"obstacles": _obstacles,
		"floor_cells": floor_cells,
		"obstacle_cells": obstacle_cells,
		"board_origin": _board_origin,
		"board_size": _board_size,
		"spawn_cell": _spawn.cell if _spawn != null else Vector2i.ZERO,
		"goal_cell": _goal.cell if _goal != null else Vector2i.ZERO,
		"trail_dir": trail_dir,
		"food_cells": _initial_food_cells,
		"mech_centers": mech_centers,
		"head_sprite": _head_sprite,
		"tail_sprite": _tail_sprite,
		"goal_node": _goal,
		"foods": _foods,
		"mechanisms": _mechanisms,
		"goal_sway_mat": _actor_view.goal_sway_material(),
		"mech_next_mat": _actor_view.mech_next_material(),
		"act_id": act_id,
		"seed_salt": seed_salt,
		"special_rules": special_rules,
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
	var mech_centers: Array[Vector2i] = []
	for m in _mechanisms:
		mech_centers.append(m.cell)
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
		"spawn_cell": _spawn.cell if _spawn != null else Vector2i.ZERO,
		"goal_cell": _goal.cell if _goal != null else Vector2i.ZERO,
		"food_cells": _initial_food_cells,
		"mech_centers": mech_centers,
		"seed_salt": int(seed_info["seed"]),
		"special_rules": seed_info["rules"],
		"reduced_motion": _is_reduced_motion(),
	}
	stage_cfg.merge(LevelStage3D.pack_a1_c_config(_triggered_bloom_pairs, _keys, _doors, state), true)
	_stage3d.setup_stage(stage_cfg)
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
	var red_motion := _is_reduced_motion()
	_actor_view.set_hud_urgency(state.get_remaining_steps(), red_motion)
	if _decorator != null:
		_decorator.set_reduced_motion(red_motion)
