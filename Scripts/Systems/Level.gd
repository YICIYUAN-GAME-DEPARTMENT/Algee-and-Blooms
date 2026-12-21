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
## ============================================================================

@export var level_id: int = 1
@export var level_name: String = "关卡"
@export var map_size: Vector2i = Vector2i(32, 32)
@export_range(1, 4) var act_id: int = 1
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
var _foods: Array = []
## 关卡开局食物格（快照用；_foods 会被吃食物移除，不能当初始数据）
var _initial_food_cells: Array[Vector2i] = []
var _goal: Goal = null
var _spawn: PlayerSpawn = null
## 剧情覆盖层（运行时懒实例化的 DialogueOverlay）
var _dialogue: DialogueOverlay = null
## 解法提示覆盖层（运行时懒实例化）
var _hint_overlay: HintOverlay = null
var _hint_route := ""
var _hint_cache_ready := false
var _growth_interval: int = 6
var _hint_used_count := 0
var _hint_first_step := -1
## 玩家实际走出的方向序列（A/D/W/S，仅 accepted 步；评分记录用）
var _player_route := ""
## 遥测 attempt：开局创建，胜负/重开/离开时落盘；提交评分只追加 rating_submitted
var _attempt_id := ""
var _rating_finalized := false
var _rating_started_ms := 0
## 生成关 spec 解析缓存（_build_generated_board 与 rating attempt 共用，避免重复 parse）
var _generated_spec_snapshot: Dictionary = {}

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

## 头部动画状态：方向行（0=E 1=W 2=S 3=N）与帧列（0/1=移动两帧序列 2=停留）
var _head_dir_row := 0
var _head_col := HEAD_IDLE_COL
var _head_tween: Tween = null
var _head_idle_seq := 0
var _head_base_offset_y := -16.0
var _head_move_tween: Tween = null
var _head_hop_tween: Tween = null
var _tail_recoil_tween: Tween = null
var _hose_warn_tween: Tween = null

## 花丛 3 阶段持续表现层与着色器材质
var _mech_range_layer: TileMapLayer = null
var _mech_next_layer: TileMapLayer = null
var _mech_next_mat: ShaderMaterial = null
var _hose_pulse_mat: ShaderMaterial = null
var _charlie_glow_mat: ShaderMaterial = null
var _goal_sway_mat: ShaderMaterial = null
var _ambient_spores: CPUParticles2D = null
var _decorator: LevelDecorator = LevelDecorator.new()

const DIRS := [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
## 4 个对角邻格（列号掩码位：bit0=TL bit1=TR bit2=BL bit3=BR，与 Terrain* 瓦片集一致）
const CORNER_OFFS := [
	Vector2i(-1, -1), Vector2i(1, -1),
	Vector2i(-1, 1), Vector2i(1, 1),
]
## blob47 地板（TerrainGrassBlob47.tres，corners+sides 模式）的 8 邻接：
## 每个元素 = [格子偏移, TileData.get_terrain_peering_bit 的方向常量]。
## 位序与下面 BLOB_CORNER_GATES 一致：0=TL 1=T 2=TR 3=L 4=R 5=BL 6=B 7=BR。
const BLOB_DIRS := [
	[Vector2i(-1, -1), TileSet.CELL_NEIGHBOR_TOP_LEFT_CORNER],
	[Vector2i(0, -1), TileSet.CELL_NEIGHBOR_TOP_SIDE],
	[Vector2i(1, -1), TileSet.CELL_NEIGHBOR_TOP_RIGHT_CORNER],
	[Vector2i(-1, 0), TileSet.CELL_NEIGHBOR_LEFT_SIDE],
	[Vector2i(1, 0), TileSet.CELL_NEIGHBOR_RIGHT_SIDE],
	[Vector2i(-1, 1), TileSet.CELL_NEIGHBOR_BOTTOM_LEFT_CORNER],
	[Vector2i(0, 1), TileSet.CELL_NEIGHBOR_BOTTOM_SIDE],
	[Vector2i(1, 1), TileSet.CELL_NEIGHBOR_BOTTOM_RIGHT_CORNER],
]
## blob 规范规则：角位只有在其相邻两侧位都涂时才有意义（Godot 引擎同规则）。
## 每项 = [角位, 相邻侧位1, 相邻侧位2]。
const BLOB_CORNER_GATES := [
	[0, 1, 3],   # TL 需要 T+L
	[2, 1, 4],   # TR 需要 T+R
	[5, 3, 6],   # BL 需要 L+B
	[7, 4, 6],   # BR 需要 R+B
]

## 地形层（都在 Art/Tiles/）：运行期 _paint_auto 按层瓦片集模式自适应贴边
## （corners+sides blob47 走 8 邻接规范 _paint_blob_auto，其余 4 角掩码 _paint_auto），
## 确定性直写只写给定格、绝不外扩。每套只有 1 个 terrain（terrain_set=0, terrain=0）：
##   · Ground          TerrainGrassBlob47.tres  地板（47 列草）
##   · Obstacles       TerrainWall.tres         阻挡墙（47 列，TILE_Wall_Blob47__01.png）
##   · MechanismCells  TerrainMech.tres         机关生长体·花（47 列 × 3 帧行 0=冒出/1=生长中/2=完成，
##                                               TILE_Flower_Blob47_Animated_01.png）
##   · TerrainFloor.tres（4 角 16 列旧地板）仅保留给未迁移旧关，运行期走 4 角掩码。
## 玩家视觉：
##   · PlayerCells 画身体"管道"（PlayerSnek.tres = Art/Tiles/path.png row0）：
##     · 中间格（前后都有格）用连接件 0=横直 1=竖直 2=弯NE 3=弯NW 4=弯SW 5=弯SE，
##       每格连接前格与后格，相邻瓦片拼成连续管道；
##     · 头格/尾格垫"端点"半截瓦 6=E 7=W 8=S 9=N（中心→边），把管道接进头/尾底下。
##   · 头/尾是独立 Sprite 贴图（非瓦片，画布可大于单格）：头位于 head 格，方向用
##     贴图行选片（Algee-all.png = 4 行方向 × 3 列帧精灵表，E/W/S/N 各画各的、
##     不旋转），每有效步播放一次 帧0→帧1 两帧序列，停下 HEAD_IDLE_SEC 秒后
##     固定停留帧 2；尾固定在出生点 S 格（起步即显示），朝身体延伸方向旋转。
##     Head 在场景里 z_index=1，起步/回到起点（n=1）时"头叠放在尾之上"。
##     二者挂在 World/PlayerFx 下，贴图与 hframes/vframes 由场景直接绑定。
## 统一单轴 Y-Sort 排序偏移（全部 z_index=0，子Sprite反向补偿保证视觉零位移）：
## MechanismCells(-18) < PlayerCells(-6) < ObstacleProps(+34.56) < Mechanism(+36) < Tail(+37) < Head(+38)
## 跨行间隙：行 y 最大 +38 vs 行 y+1 最小 96-18=+78（40px 安全裕度，零跨行倒挂）
const MECH_SORT_Y := 36.0
const TAIL_SORT_Y := 37.0
const HEAD_SORT_Y := 38.0
const TILE_SOURCE := 0
## 机关生长体持续生态状态帧行（TerrainMech 3 帧行：0=最终范围 1=下次生长预警 2=已占格盛放）
const MECH_FRAME_RANGE := 0
const MECH_FRAME_NEXT := 1
const MECH_FRAME_DONE := 2
const HOSE_PULSE_SHADER := preload("res://Resources/Shaders/HosePulse.gdshader")
const CHARLIE_GLOW_SHADER := preload("res://Resources/Shaders/CharlieGlow.gdshader")
const FLORA_SWAY_SHADER := preload("res://Resources/Shaders/FloraSway.gdshader")
const WALK_TWEEN_SEC := 0.11
const BUMP_TWEEN_SEC := 0.12
## 头部动画规格（Algee-all.png 4 行方向 × 3 列帧，场景 hframes=3 / vframes=4）
## 帧列：0/1=每步内播一次的两帧序列；2=停留固定帧
const HEAD_IDLE_COL := 2
const HEAD_IDLE_SEC := 0.35
## 每步内两帧（0→1）各停留时长
const HEAD_FRAME_HOLD_SEC := 0.18
## 剧情覆盖层场景（运行时按需实例，场景树见 Scenes/Dialogue/DialogueOverlay.tscn）
const DIALOGUE_SCENE_PATH := "res://Scenes/Dialogue/DialogueOverlay.tscn"
const HINT_OVERLAY_SCENE := preload("res://Scenes/UI/HintOverlay.tscn")

const PLAYER_SPAWN_SCENE := preload("res://Scenes/Entities/PlayerSpawn.tscn")
const GOAL_SCENE := preload("res://Scenes/Entities/Goal.tscn")
const FOOD_SCENE := preload("res://Scenes/Entities/Food.tscn")
const MECH_SCENE := preload("res://Scenes/Entities/Mechanism.tscn")

## 随机关卡（S7）：GameManager 注入 LevelSpec 后，运行时重建地板/实体；手编关卡恒为 false。
var generated_active := false
## v6.1 P3：生成已放行但规范路线仍在后台求解（Hint 暂不可用）。
var _generated_route_pending := false

@onready var _ground: TileMapLayer = $World/Ground
@onready var _obstacles: TileMapLayer = $World/Obstacles
@onready var _mech_cells: TileMapLayer = $World/MechanismCells
@onready var _player_cells: TileMapLayer = $World/PlayerCells
@onready var _player_fx: Node2D = $World/PlayerFx
@onready var _head_sprite: Sprite2D = $World/PlayerFx/Head
@onready var _tail_sprite: Sprite2D = $World/PlayerFx/Tail
@onready var _hud: LevelHUD = $LevelHUD


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	generated_active = GameManager.generated_mode and not GameManager.generated_spec_json.is_empty()
	if generated_active:
		_build_generated_board()
	_collect_entities()
	_compute_board_rect()
	grid.setup(_board_origin, _board_size)
	_fill_ground_fallback()
	# 阻挡墙 blob47（TerrainWall.tres 就地换源为 47 blob 图集）：用实际涂格几何
	# 确定性重涂贴边，旧场景里按 4 角掩码存的瓦片坐标运行时自动换成 blob 列号
	_resync_obstacle_blob()
	_ensure_mech_preview_layers()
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
	_set_head_anchor()
	_sync_player_layer(false)
	if generated_active and (BuildInfo.is_qa() or BuildInfo.is_dev()):
		var cam := get_node_or_null("Cam") as Camera2D
		var zoom_value := cam.zoom.x if cam != null else 1.0
		print("[GeneratedLevel] board=%s origin=%s floor=%d foods=%d mechs=%d L0=%d trail=%d goal=%s zoom=%.2f" % [
			_board_size, _board_origin, grid.floor_cells.size(), _foods.size(), _mechanisms.size(),
			state.max_len, state.trail.size(), state.goal_cell, zoom_value])
	EventManager.level_loaded.emit(level_id)
	# 开场剧情：先播完再解锁操作（await 期间场景可能被 R 重开，需判存活）
	if not story_start.is_empty():
		_story_active = true
		await _play_story(story_start)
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
		Telemetry.route_resolved(_attempt_id, "found", GameManager.generated_route)
	elif status == "unknown":
		_generated_route_pending = false
		set_process(false)
		_hud.set_level_title("随机关卡 · 解算失败")
		_hud.set_hint_available(false)
		Telemetry.route_resolved(_attempt_id, "unknown", "")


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
	_scan(self)


func _scan(node: Node) -> void:
	for child in node.get_children():
		if child is Food:
			_foods.append(child as Food)
		elif child is Goal:
			_goal = child as Goal
		elif child is PlayerSpawn:
			_spawn = child as PlayerSpawn
		elif child is Mechanism:
			_mechanisms.append(child as Mechanism)
		else:
			_scan(child)


## 随机关卡（S7）：按 LevelSpec 重建图层与实体；场景里预置的模板内容全部清掉。
func _build_generated_board() -> void:
	var parsed: Variant = JSON.parse_string(GameManager.generated_spec_json)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Level: 随机关卡 spec 解析失败，退回模板布局")
		generated_active = false
		return
	var spec: Dictionary = parsed
	_generated_spec_snapshot = spec
	level_id = 0
	level_name = "随机关卡"
	map_size = Vector2i(int(spec.get("width", 12)), int(spec.get("height", 12)))

	_ground.clear()
	_obstacles.clear()
	_mech_cells.clear()
	if _mech_range_layer != null:
		_mech_range_layer.clear()
	if _mech_next_layer != null:
		_mech_next_layer.clear()
	_player_cells.clear()
	var entity_root: Node2D = $World/EntityRoot
	for child in entity_root.get_children():
		entity_root.remove_child(child)
		child.queue_free()

	var floor_cells: Array = []
	for raw in spec.get("floor", []):
		floor_cells.append(_cell_from_array(raw))
	if not floor_cells.is_empty():
		_paint_auto(_ground, floor_cells, -1, true)
	var obstacle_cells: Array = []
	for raw in spec.get("obstacles", []):
		obstacle_cells.append(_cell_from_array(raw))
	if not obstacle_cells.is_empty():
		_paint_auto(_obstacles, obstacle_cells)

	_instance_generated_entity(PLAYER_SPAWN_SCENE, _cell_from_array(spec.get("spawn", [0, 0])), entity_root)
	_instance_generated_entity(GOAL_SCENE, _cell_from_array(spec.get("goal", [0, 0])), entity_root)
	for raw in spec.get("foods", []):
		_instance_generated_entity(FOOD_SCENE, _cell_from_array(raw), entity_root)
	var mech_levels: Array = spec.get("mech_initial_levels", [])
	var mech_index := 0
	for raw in spec.get("mech_centers", []):
		var mech: Node2D = _instance_generated_entity(MECH_SCENE, _cell_from_array(raw), entity_root)
		var level := int(mech_levels[mech_index]) if mech_index < mech_levels.size() else 0
		mech.set("initial_level", level)
		mech_index += 1

	initial_max_len_override = int(spec.get("initial_max_len", 0))
	food_len_gain_override = int(spec.get("food_len_gain", 0))
	mechanism_max_level_override = int(spec.get("mechanism_cap", 0))
	growth_step_interval_override = int(spec.get("growth_interval", 0))
	act_id = clampi(int(spec.get("act_id", act_id)), 1, 4)
	story_start = ""
	story_win = ""
	story_fail = ""


func _instance_generated_entity(scene: PackedScene, cell: Vector2i, parent: Node) -> Node2D:
	var node: Node2D = scene.instantiate()
	node.set("cell", cell)  # add_child 之前设置，_ready 会按格中心摆放
	parent.add_child(node)
	return node


static func _cell_from_array(raw: Variant) -> Vector2i:
	if typeof(raw) == TYPE_ARRAY and raw.size() >= 2:
		return Vector2i(int(raw[0]), int(raw[1]))
	return Vector2i.ZERO


## 相机自适应构图：按棋盘包围盒居中缩放并避开顶栏 HUD，背景同步覆盖视口。
func _fit_camera_to_board() -> void:
	var cam := get_node_or_null("Cam") as Camera2D
	var world := get_node_or_null("World") as Node2D
	if cam == null or world == null:
		return
	var world_scale := world.scale.x
	var board_px := Vector2(_board_size) * GridMetrics.CELL_PX * world_scale
	if board_px.x <= 0.0 or board_px.y <= 0.0:
		return
	var view := Vector2(1920, 1080)
	var vp := get_viewport()
	if vp != null:
		view = vp.get_visible_rect().size
	var top_pad := 132.0
	var bottom_pad := 84.0
	var side_pad := 110.0
	var avail_w := maxf(view.x - side_pad * 2.0, 320.0)
	var avail_h := maxf(view.y - top_pad - bottom_pad, 240.0)
	var raw_fit := minf(avail_w / board_px.x, avail_h / board_px.y)
	var fit := clampf(raw_fit, 0.25, 1.5)
	cam.zoom = Vector2(fit, fit)
	var board_local := Vector2(_board_size) * GridMetrics.CELL_PX
	var local_center := Vector2(_board_origin) * GridMetrics.CELL_PX + board_local * 0.5
	var world_center := world.to_global(local_center)
	# 将棋盘视觉中心略向下移至顶栏与底栏之间的净空中央
	var y_bias := (top_pad - bottom_pad) * 0.5
	cam.position = world_center - Vector2(0.0, y_bias / maxf(fit, 0.01))
	cam.make_current()

	var bg := get_node_or_null("World/Bg") as Sprite2D
	if bg != null and bg.texture != null:
		var visible_local := (view / maxf(fit * world_scale, 0.01)) * 1.08
		var uniform := maxf(visible_local.x / bg.texture.get_width(),
				visible_local.y / bg.texture.get_height())
		bg.scale = Vector2(uniform, uniform)
		bg.position = world.to_local(cam.position)


## 自动地图范围 = Ground/Obstacles 涂格 + 实体格（Spawn/Goal/Food/Mechanism 核心）的外接矩形。
## 完全空白时退回 map_size 默认区（0,0 起）。
## 机关生长体只在"已涂地板范围"内生长；越界格由 LevelState 的覆盖时刻表跳过（不铺新地板）。
func _compute_board_rect() -> void:
	var cells: Array[Vector2i] = []
	for c in _ground.get_used_cells():
		cells.append(c)
	for c in _obstacles.get_used_cells():
		cells.append(c)
	if _spawn:
		cells.append(_spawn.cell)
	if _goal:
		cells.append(_goal.cell)
	for f in _foods:
		cells.append(f.cell)
	for m in _mechanisms:
		cells.append(m.cell)
	if cells.is_empty():
		_board_origin = Vector2i.ZERO
		_board_size = map_size
		return
	var min_c := cells[0]
	var max_c := cells[0]
	for c in cells:
		min_c = Vector2i(mini(min_c.x, c.x), mini(min_c.y, c.y))
		max_c = Vector2i(maxi(max_c.x, c.x), maxi(max_c.y, c.y))
	_board_origin = min_c
	_board_size = max_c - min_c + Vector2i.ONE


## 确定性贴边：给整层清空后，按"格集"几何写瓦片。
## - blob47（corners+sides 图集：草/墙/机关花）：按 8 邻接规范掩码在瓦片集里找对应瓦
##   （_paint_blob_auto；表中同列多行时取最后一行=机关完成帧行）。
## - 旧 TerrainFloor 等 4 角掩码图集：列号 = 4 角掩码，行号 = frame（floor 单行 frame 恒 0）。
func _paint_auto(layer: TileMapLayer, cells: Array, frame: int = -1, randomize_interior_transforms: bool = false) -> void:
	if _is_corners_and_sides(layer):
		_paint_blob_auto(layer, cells, frame, randomize_interior_transforms)
		return
	var legacy_row := maxi(frame, 0)
	layer.clear()
	var cell_set := {}
	for c: Vector2i in cells:
		cell_set[c] = true
	for c: Vector2i in cells:
		var mask := 0
		for b in 4:
			if cell_set.has(c + CORNER_OFFS[b]):
				mask |= 1 << b
		layer.set_cell(c, TILE_SOURCE, Vector2i(mask, legacy_row))


## 判断层瓦片集是否为 corners+sides（blob47）模式
func _is_corners_and_sides(layer: TileMapLayer) -> bool:
	var ts := layer.tile_set
	if ts == null or ts.get_terrain_sets_count() <= 0:
		return false
	return ts.get_terrain_set_mode(0) == TileSet.TERRAIN_MODE_MATCH_CORNERS_AND_SIDES


## blob47 地板确定性贴边：按 8 邻接规范掩码（角位需两侧都涂）匹配瓦片集里的瓦，
## 列号直接从图集读出（支持 col>=47 同掩码多变体坐标确定性哈希），只写给定格、绝不外扩。
func _paint_blob_auto(layer: TileMapLayer, cells: Array, frame: int = -1, randomize_interior_transforms: bool = false) -> void:
	layer.clear()
	var ts := layer.tile_set
	var src := ts.get_source(TILE_SOURCE) as TileSetAtlasSource
	if src == null:
		return
	# 建 mask→图集坐标数组 表：按 target_row 扫描每个瓦，读取其 terrain peering bit
	@warning_ignore("integer_division")
	var grid_w := (src.texture.get_width() + src.texture_region_size.x - 1) / src.texture_region_size.x
	@warning_ignore("integer_division")
	var grid_h := (src.texture.get_height() + src.texture_region_size.y - 1) / src.texture_region_size.y
	var target_row := frame if (frame >= 0 and frame < grid_h) else (grid_h - 1)
	var table := {}
	for gx in grid_w:
		var anchor := src.get_tile_at_coords(Vector2i(gx, target_row))
		if anchor.x < 0:
			continue
		var td := src.get_tile_data(anchor, 0)
		if td == null or td.terrain_set < 0:
			continue
		var mask := 0
		for b in 8:
			if td.get_terrain_peering_bit(BLOB_DIRS[b][1]) >= 0:
				mask |= 1 << b
		if not table.has(mask):
			table[mask] = []
		table[mask].append(anchor)
	var cell_set := {}
	for c: Vector2i in cells:
		cell_set[c] = true
	for c: Vector2i in cells:
		var raw := 0
		for i in 8:
			if cell_set.has(c + BLOB_DIRS[i][0]):
				raw |= 1 << i
		var mask := _canonical_blob_mask(raw)
		if table.has(mask):
			var variants: Array = table[mask]
			var idx := 0
			if variants.size() > 1:
				var h: int = (c.x * 73856093) ^ (c.y * 19349663)
				idx = posmod(h, variants.size())
			var alt := 0
			if randomize_interior_transforms and mask == 255:
				var th: int = posmod((c.x * 73856093) ^ (c.y * 19349663) ^ 0x517cc1b7, 8)
				if th & 1:
					alt |= TileSetAtlasSource.TRANSFORM_FLIP_H
				if th & 2:
					alt |= TileSetAtlasSource.TRANSFORM_FLIP_V
				if th & 4:
					alt |= TileSetAtlasSource.TRANSFORM_TRANSPOSE
			layer.set_cell(c, TILE_SOURCE, variants[idx], alt)
		else:
			push_warning("blob47: mask=%d 无对应瓦片 @ %s" % [mask, c])


## blob 规范规则（与 Godot 引擎一致）：角位只有在其相邻两侧位都涂时才保留
func _canonical_blob_mask(raw: int) -> int:
	var mask := raw
	for gate: Array in BLOB_CORNER_GATES:
		var corner_bit: int = 1 << (gate[0] as int)
		var side_a: int = gate[1] as int
		var side_b: int = gate[2] as int
		if mask & corner_bit:
			if (mask & (1 << side_a)) == 0 or (mask & (1 << side_b)) == 0:
				mask &= ~corner_bit
	return mask


## 地板同步 + 地板（可走区）集合灌入 GridSystem：
## - **blob47 地板（corners+sides）= 可走区即实际涂格**：运行时只重涂画师涂的格子，
##   不再把包围盒内空格外扩成矩形（异形岛/房间自由形状）。
## - **旧 16 列地板（TerrainFloor 4 角）保持旧语义**：包围盒内空格兜底补地板（矩形房间），
##   地板集合=整块矩形（等价不限地板），保证已有关卡运行时行为不变。
## - 完全没涂格时兜底铺整块地图矩形（空地图保底，避免误判全不可走）。
## - 贴边=确定性直写 _paint_auto（blob 走 8 邻接、其余 4 角掩码），只写给定格、绝不外扩。
func _fill_ground_fallback() -> void:
	var blob := _is_corners_and_sides(_ground)
	var cells: Array = []
	for c: Vector2i in _ground.get_used_cells():
		cells.append(c)
	if not blob or cells.is_empty():
		# 旧地板语义 / 空白兜底：矩形区域整涂
		for y in _board_size.y:
			for x in _board_size.x:
				var cell := _board_origin + Vector2i(x, y)
				if not cells.has(cell):
					cells.append(cell)
	if cells.is_empty():
		return
	_paint_auto(_ground, cells, -1, true)
	# 地板=可走区集合：blob 地板取实际涂格；旧地板取整块矩形（等价不限）
	grid.set_floor_cells(_ground.get_used_cells())


## 阻挡墙 blob47（TerrainWall.tres 就地换源为 47 blob 图集）：用"实际涂格"几何
## 确定性重涂贴边——旧场景按 4 角掩码存的瓦片坐标，运行时自动换成本集 blob 列；
## 仍是 4 角旧墙集（未迁移旧关）则跳过，保持原样。只写给定格、绝不外扩。
func _resync_obstacle_blob() -> void:
	if not _is_corners_and_sides(_obstacles):
		return
	var cells: Array = []
	for c: Vector2i in _obstacles.get_used_cells():
		cells.append(c)
	if cells.is_empty():
		return
	_paint_auto(_obstacles, cells)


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

	var cap := _resolve(mechanism_max_level_override, GameManager.balance.mechanism_max_level)
	var l0 := _resolve(initial_max_len_override, GameManager.balance.initial_max_len)
	var interval := _resolve(growth_step_interval_override, GameManager.balance.growth_step_interval)
	_growth_interval = interval
	var gain := _resolve(food_len_gain_override, GameManager.balance.food_len_gain)
	state.setup(grid, _spawn.cell, _goal.cell, foods, centers, initial_levels, l0, interval, gain, cap)
	_player_route = ""
	var added := state.start()
	if not GameManager.automation_run:
		_begin_rating_attempt()
	_hud.set_growth_visible(state.has_mechanisms())
	_update_hud()
	_sync_all_mech_layers()
	_sync_mech_levels()
	_pop_mech_cells(added)  # 范围初建同样播一次盛放粒子/弹出
	_start_food_idle_fx()


func _is_reduced_motion() -> bool:
	var val: Variant = SettingsManager.get("reduced_motion")
	return bool(val) if val != null else false


func _ensure_mech_preview_layers() -> void:
	var world := $World
	if _mech_range_layer == null:
		_mech_range_layer = world.get_node_or_null("MechRangeLayer") as TileMapLayer
	if _mech_range_layer == null:
		_mech_range_layer = TileMapLayer.new()
		_mech_range_layer.name = "MechRangeLayer"
		_mech_range_layer.tile_set = _mech_cells.tile_set
		_mech_range_layer.modulate = Color(1.0, 1.0, 1.0, 0.60)
		world.add_child(_mech_range_layer)
		world.move_child(_mech_range_layer, _ground.get_index() + 1)
	_mech_range_layer.modulate = Color(1.0, 1.0, 1.0, 0.60)
	_mech_range_layer.z_index = -1
	if _mech_next_layer == null:
		_mech_next_layer = world.get_node_or_null("MechNextLayer") as TileMapLayer
	if _mech_next_layer == null:
		_mech_next_layer = TileMapLayer.new()
		_mech_next_layer.name = "MechNextLayer"
		_mech_next_layer.tile_set = _mech_cells.tile_set
		world.add_child(_mech_next_layer)
		world.move_child(_mech_next_layer, _mech_range_layer.get_index() + 1)
	_mech_next_layer.modulate = Color(1.0, 1.0, 1.0, 0.80)
	_mech_next_layer.z_index = -1


func _setup_fx_layers_and_shaders() -> void:
	var red_motion := 1.0 if _is_reduced_motion() else 0.0
	# 统一 2.5D 接地 Y-Sort：平铺底层 z_index=-1，主体/障碍/外围树统一 z_index=0 按接地点排序；
	# 机关核心作为核心玩法信标保持 z_index=1，始终清晰浮于障碍与花丛之上
	var world := $World as Node2D
	world.y_sort_enabled = true
	_ground.z_index = -1
	_obstacles.z_index = -1
	_mech_cells.z_index = 0
	_mech_cells.modulate = Color(1.0, 1.0, 1.0, 0.90)
	_mech_cells.y_sort_enabled = true
	_mech_cells.y_sort_origin = -18
	_player_cells.z_index = 0
	_player_cells.y_sort_enabled = true
	_player_cells.y_sort_origin = -6
	var entity_root := world.get_node_or_null("EntityRoot") as Node2D
	if entity_root != null:
		entity_root.z_index = 0
		entity_root.y_sort_enabled = true
	for m in _mechanisms:
		if m != null:
			# 统一单轴 Y-Sort：排序锚点置于格中心 +MECH_SORT_Y(+36)，稳压同格 1x1 低障碍(+34.56) 且低于查理(+37)/阿吉(+38)
			m.z_index = 0
			m.position = GridMetrics.cell_center(m.cell) + Vector2(0.0, MECH_SORT_Y)
			var core_sp := m.get_node_or_null("Core") as Sprite2D
			if core_sp != null:
				core_sp.position = Vector2(0.0, -MECH_SORT_Y)
	_player_fx.z_index = 0
	_player_fx.y_sort_enabled = true
	_tail_sprite.z_index = 0
	_head_sprite.z_index = 0
	_tail_sprite.rotation = 0.0
	_tail_sprite.offset.y = -TAIL_SORT_Y

	if _mech_next_layer != null and _mech_next_mat == null:
		_mech_next_mat = ShaderMaterial.new()
		_mech_next_mat.shader = FLORA_SWAY_SHADER
		_mech_next_mat.set_shader_parameter("sway_amp", 0.9)
		_mech_next_mat.set_shader_parameter("sway_speed", 1.8)
		_mech_next_mat.set_shader_parameter("pulse_amp", 0.16)
		_mech_next_mat.set_shader_parameter("pulse_speed", 2.6)
		_mech_next_mat.set_shader_parameter("pulse_tint", Color(0.95, 0.50, 0.58, 1.0))
		_mech_next_mat.set_shader_parameter("tint_strength", 0.22)
		_mech_next_mat.set_shader_parameter("reduced_motion", red_motion)
		_mech_next_layer.material = _mech_next_mat

	if _hose_pulse_mat == null:
		_hose_pulse_mat = ShaderMaterial.new()
		_hose_pulse_mat.shader = HOSE_PULSE_SHADER
		_hose_pulse_mat.set_shader_parameter("reduced_motion", red_motion)
		_player_cells.material = _hose_pulse_mat

	if _charlie_glow_mat == null:
		_charlie_glow_mat = ShaderMaterial.new()
		_charlie_glow_mat.shader = CHARLIE_GLOW_SHADER
		_charlie_glow_mat.set_shader_parameter("reduced_motion", red_motion)
		_tail_sprite.material = _charlie_glow_mat

	if _goal != null and _goal_sway_mat == null:
		var goal_sp := _goal.get_node_or_null("Sprite2D") as Sprite2D
		if goal_sp != null:
			_goal_sway_mat = ShaderMaterial.new()
			_goal_sway_mat.shader = FLORA_SWAY_SHADER
			_goal_sway_mat.set_shader_parameter("sway_amp", 2.0)
			_goal_sway_mat.set_shader_parameter("sway_speed", 1.5)
			_goal_sway_mat.set_shader_parameter("pulse_amp", 0.12)
			_goal_sway_mat.set_shader_parameter("pulse_speed", 2.0)
			_goal_sway_mat.set_shader_parameter("pulse_tint", Color(0.38, 0.92, 0.98, 1.0))
			_goal_sway_mat.set_shader_parameter("tint_strength", 0.20)
			_goal_sway_mat.set_shader_parameter("use_uv_anchor", 1.0)
			_goal_sway_mat.set_shader_parameter("reduced_motion", red_motion)
			goal_sp.material = _goal_sway_mat

	_setup_ambient_spores()


func _setup_ambient_spores() -> void:
	if _is_reduced_motion():
		return
	var world := $World
	if _ambient_spores == null:
		_ambient_spores = world.get_node_or_null("AmbientSpores") as CPUParticles2D
	if _ambient_spores == null:
		_ambient_spores = CPUParticles2D.new()
		_ambient_spores.name = "AmbientSpores"
		_ambient_spores.z_index = 3
		world.add_child(_ambient_spores)
	var board_px := Vector2(_board_size) * GridMetrics.CELL_PX
	var origin_px := Vector2(_board_origin) * GridMetrics.CELL_PX
	_ambient_spores.position = origin_px + board_px * 0.5
	_ambient_spores.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	_ambient_spores.emission_rect_extents = Vector2(maxf(board_px.x * 0.65, 160.0), maxf(board_px.y * 0.65, 160.0))
	_ambient_spores.amount = clampi(int(_board_size.x * _board_size.y * 0.25), 14, 42)
	_ambient_spores.lifetime = 5.5
	_ambient_spores.preprocess = 2.0
	_ambient_spores.gravity = Vector2(4.0, -7.0)
	_ambient_spores.direction = Vector2(0.3, -1.0)
	_ambient_spores.spread = 55.0
	_ambient_spores.initial_velocity_min = 4.0
	_ambient_spores.initial_velocity_max = 12.0
	_ambient_spores.scale_amount_min = 2.0
	_ambient_spores.scale_amount_max = 4.5
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.25, 0.75, 1.0])
	grad.colors = PackedColorArray([
		Color(0.74, 0.92, 0.88, 0.0),
		Color(0.74, 0.92, 0.88, 0.28),
		Color(0.84, 0.94, 0.82, 0.22),
		Color(0.84, 0.94, 0.82, 0.0),
	])
	_ambient_spores.color_ramp = grad
	_ambient_spores.emitting = true


## 盛放反馈：MechanismCells 直接停在 frame=2，为新增占格错峰播放弹出缩放与珊瑚粉孢子粒子。
func _pop_mech_cells(cells: Array) -> void:
	if cells.is_empty():
		return
	var dur: float = maxf(GameManager.balance.grow_anim_sec, 0.01)
	var src := _mech_cells.tile_set.get_source(TILE_SOURCE) as TileSetAtlasSource
	var reduced := _is_reduced_motion()
	for i in cells.size():
		var c: Vector2i = cells[i]
		var delay := minf(float(i) * 0.02, 0.14)
		var center := GridMetrics.cell_center(c)
		_spawn_particle_burst(center, Color(0.93, 0.48, 0.56, 0.92), Color(0.98, 0.78, 0.84, 0.0), 7, 0.42, delay)
		if reduced or src == null or src.texture == null:
			continue
		var atlas_coords := _mech_cells.get_cell_atlas_coords(c)
		if atlas_coords.x < 0:
			continue
		var pop := Sprite2D.new()
		pop.texture = src.texture
		pop.region_enabled = true
		pop.region_rect = Rect2(src.get_tile_texture_region(atlas_coords))
		pop.position = center
		pop.scale = Vector2(0.35, 0.35)
		pop.modulate = Color(1.25, 0.95, 1.0, 0.0)
		$World.add_child(pop)
		$World.move_child(pop, _mech_cells.get_index() + 1)
		var tw := pop.create_tween()
		if delay > 0.0:
			tw.tween_interval(delay)
		tw.tween_property(pop, "modulate:a", 0.92, 0.03)
		tw.parallel().tween_property(pop, "scale", Vector2(1.16, 1.16), dur * 0.42).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_property(pop, "scale", Vector2.ONE, dur * 0.38).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(pop, "modulate:a", 0.0, dur * 0.38)
		tw.tween_callback(pop.queue_free)


## 同步花丛 3 阶段持续表现层：
##   · row 0 (MechRangeLayer) = 最终覆盖范围（始终微弱常显）
##   · row 1 (MechNextLayer)  = 下次生长预警（含 vacated shielded 格）
##   · row 2 (MechanismCells) = 已占格盛放
func _sync_all_mech_layers() -> void:
	if _mech_range_layer != null:
		var future_cells: Array[Vector2i] = state.get_future_range_cells()
		if future_cells.is_empty():
			_mech_range_layer.clear()
		else:
			_paint_auto(_mech_range_layer, future_cells, MECH_FRAME_RANGE)
	if _mech_next_layer != null:
		var next_cells: Array[Vector2i] = state.get_next_growth_cells()
		if next_cells.is_empty():
			_mech_next_layer.clear()
		else:
			_paint_auto(_mech_next_layer, next_cells, MECH_FRAME_NEXT)
		_sync_mech_urgency()
	_sync_mech_layer()


## 仅刷新预告层倒计时脉冲与休眠花核临醒动效参数，不清空或重绘未发生生长的花丛瓦片动画。
func _sync_mech_urgency() -> void:
	var next_urgent_bool := state.has_mechanisms() and state.get_growth_countdown() == 1
	var red_motion := _is_reduced_motion()
	if _mech_next_mat != null:
		_mech_next_mat.set_shader_parameter("urgency", 1.0 if next_urgent_bool else 0.0)
		_mech_next_mat.set_shader_parameter("reduced_motion", 1.0 if red_motion else 0.0)
	for m in _mechanisms:
		if m != null and is_instance_valid(m):
			m.set_wake_urgency(next_urgent_bool, red_motion)


## 把机关实际占格（含核心格）画到 MechanismCells 层（确定性贴边）。
## 统一铺在完成帧（MECH_FRAME_DONE）——新增格由 _pop_mech_cells 覆盖播放
## 出场动画。核心格同样铺瓦：贴边掩码天然把核心算作生长体的一部分，核心与
## 生长体相邻角点不缺瓦；核心外观由 Core Sprite（z_index=1）浮在瓦片上层绘制。
func _sync_mech_layer() -> void:
	var cells: Array = state.get_claimed_cells()
	if cells.is_empty():
		_mech_cells.clear()
		return
	_paint_auto(_mech_cells, cells, MECH_FRAME_DONE)


## 同步机关核心颜色与多角度纯花纹理：负阶段染蓝（越负越深），≥0 保持原色；按当前格是否占格切换未长/盛放。
func _sync_mech_levels() -> void:
	if _mechanisms.is_empty():
		return
	var levels: Array = state.get_mech_levels()
	var claimed_set: Dictionary = {}
	for c: Vector2i in state.get_claimed_cells():
		claimed_set[c] = true
	for i in _mechanisms.size():
		if i < levels.size():
			var m = _mechanisms[i]
			if m != null:
				m.set_growth_visual(int(levels[i]), claimed_set.has(m.cell))


## 同步玩家视觉：
## 身体中段只画"前后都有格子的中间格"管道连接件（连前一个格与后一个格）；
## 头/尾格各垫一块"端点"半截瓦（中心→邻边，col6..9），把管道接进头/尾底部——
## 端点瓦先于 PlayerFx 绘制，被头/尾贴图盖住的部分形成"管道从贴图底下接入"。
## 头/尾为独立 Sprite（可大于单格），跟随 head / 出生点 S，按方向旋转，不占瓦片。
func _sync_player_layer(animate_head: bool = true) -> void:
	_player_cells.clear()
	var n := trail.size()
	for i in range(1, n - 1):
		_player_cells.set_cell(trail[i], TILE_SOURCE, _body_connector(i))
	if n > 1:
		# 尾格（起点 S）：半截瓦从中心连向 trail[1] 所在邻边
		_player_cells.set_cell(trail[0], TILE_SOURCE, _endpoint_col(trail[0] - trail[1]))
		# 头格：半截瓦指向"身后那格"（进入该格的方向）
		_player_cells.set_cell(trail[n - 1], TILE_SOURCE, _endpoint_col(trail[n - 1] - trail[n - 2]))
	_update_end_sprites(n, animate_head)
	_update_prop_occlusion()


## 中间身体格连接件：由进入方向 a、离开方向 b 决定 直/弯 列号（row0）
func _body_connector(i: int) -> Vector2i:
	var a := trail[i] - trail[i - 1]
	var b := trail[i + 1] - trail[i]
	if a == b:  # 直
		return Vector2i(0 if a.x != 0 else 1, 0)
	return Vector2i(_corner_col(a, b), 0)


## 端点半截瓦列号：6=W半截(中心连左邻边) 7=E半截(中心连右邻边) 8=N半截(中心连上邻边) 9=S半截(中心连下邻边)
func _endpoint_col(d: Vector2i) -> Vector2i:
	match d:
		Vector2i.RIGHT: return Vector2i(6, 0)
		Vector2i.LEFT: return Vector2i(7, 0)
		Vector2i.DOWN: return Vector2i(8, 0)
	return Vector2i(9, 0)   # UP


func _update_end_sprites(n: int, animate_head: bool = false) -> void:
	# 头：位于 head 格；方向用贴图行选片（E/W/S/N 各画各的，不旋转），
	# 帧列由 _head_col 决定（移动循环/停留帧，_advance_head_walk 推进）。
	_head_sprite.visible = n > 0
	var face := trail[n - 1] - trail[n - 2] if n > 1 else Vector2i.RIGHT
	_head_dir_row = _head_row_for(face)
	_head_sprite.rotation = 0.0
	_head_sprite.z_index = 0
	_apply_head_frame()
	# 脚底排序基准下偏 +HEAD_SORT_Y(+38)（由 _head_base_offset_y 反向补偿，视觉零偏移），稳压管道/障碍/花核/查理
	var target_pos := GridMetrics.cell_center(trail[n - 1]) + Vector2(0.0, HEAD_SORT_Y)
	if _head_move_tween != null and _head_move_tween.is_valid():
		_head_move_tween.kill()
	if _head_hop_tween != null and _head_hop_tween.is_valid():
		_head_hop_tween.kill()
	_head_sprite.offset.y = _head_base_offset_y
	_head_sprite.scale = Vector2.ONE
	if animate_head and not _is_reduced_motion():
		_head_move_tween = create_tween()
		_head_move_tween.tween_property(_head_sprite, "position", target_pos, WALK_TWEEN_SEC).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_head_hop_tween = create_tween().set_parallel(true)
		_head_hop_tween.tween_property(_head_sprite, "offset:y", _head_base_offset_y - 6.0, WALK_TWEEN_SEC * 0.5).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_head_hop_tween.tween_property(_head_sprite, "offset:y", _head_base_offset_y, WALK_TWEEN_SEC * 0.5).set_delay(WALK_TWEEN_SEC * 0.5).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		_head_hop_tween.tween_property(_head_sprite, "scale", Vector2(0.94, 1.07), WALK_TWEEN_SEC * 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_head_hop_tween.tween_property(_head_sprite, "scale", Vector2(1.06, 0.94), WALK_TWEEN_SEC * 0.30).set_delay(WALK_TWEEN_SEC * 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
		_head_hop_tween.tween_property(_head_sprite, "scale", Vector2.ONE, WALK_TWEEN_SEC * 0.25).set_delay(WALK_TWEEN_SEC * 0.75).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	else:
		_head_sprite.position = target_pos
	# 尾（查理）：固定在出生点 S，不旋转，CRT/罐体微光与轻震由着色器及回弹动画表现。
	_tail_sprite.visible = n > 0
	_tail_sprite.position = GridMetrics.cell_center(trail[0]) + Vector2(0.0, TAIL_SORT_Y)
	_tail_sprite.offset.y = -TAIL_SORT_Y
	_tail_sprite.rotation = 0.0
	_tail_sprite.z_index = 0


## 方向 -> 头贴图行（Algee-all.png 4 行：0=E右 1=W左 2=S下 3=N上）
func _head_row_for(face: Vector2i) -> int:
	match face:
		Vector2i.LEFT: return 1
		Vector2i.DOWN: return 2
		Vector2i.UP: return 3
	return 0  # E 右


## 头帧号 = 方向行 × 3 + 帧列（hframes=3 由场景绑定）
func _apply_head_frame() -> void:
	_head_sprite.frame = _head_dir_row * 3 + _head_col


## 头锚点=贴图垂直 3/4 处（贴图下半部分中间），而非默认帧中心 1/2：
## 把"帧中心=格中心"上移 帧高/4，使格中心对齐贴图 3/4 高度的水平中点。
## 帧高 = 贴图高 / vframes（Algee-all.png = 256/4 = 64 → offset.y = -16）。
func _set_head_anchor() -> void:
	var tex: Texture2D = _head_sprite.texture
	if tex == null:
		return
	var frame_h := float(tex.get_height()) / float(maxi(_head_sprite.vframes, 1))
	_head_base_offset_y = -frame_h * 0.25 - HEAD_SORT_Y
	_head_sprite.offset = Vector2(_head_sprite.offset.x, _head_base_offset_y)


## 每次有效步"播放一次两帧序列"：先显示帧 0，HEAD_FRAME_HOLD_SEC 后切到帧 1，
## 并重置停留计时——HEAD_IDLE_SEC 秒内无新步 -> 固定到停留帧（列 2）。
func _advance_head_walk() -> void:
	if _head_tween != null and _head_tween.is_valid():
		_head_tween.kill()
	_head_tween = create_tween()
	_set_head_col(0)
	_head_tween.tween_interval(HEAD_FRAME_HOLD_SEC)
	_head_tween.tween_callback(_set_head_col.bind(1))
	_head_idle_seq += 1
	get_tree().create_timer(HEAD_IDLE_SEC).timeout.connect(_on_head_idle.bind(_head_idle_seq))


func _set_head_col(col: int) -> void:
	_head_col = col
	_apply_head_frame()


func _on_head_idle(seq: int) -> void:
	if seq != _head_idle_seq:
		return  # 期间又有新步，该计时器已过期
	_head_col = HEAD_IDLE_COL
	_apply_head_frame()


## 弯角瓦片列号：按入口边与出口边围出的外侧拐角（b - a）定 4 种朝向
func _corner_col(a: Vector2i, b: Vector2i) -> int:
	var s := b - a
	if s == Vector2i(1, -1):
		return 2  # NE
	if s == Vector2i(-1, -1):
		return 3  # NW
	if s == Vector2i(-1, 1):
		return 4  # SW
	return 5      # SE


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
		_finalize_rating_attempt("restart")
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


## 一次走格：规则交给 LevelState；表现层据此同步玩家/机关/HUD/结算。
func _step(dir: Vector2i) -> void:
	var prev_trail: Array[Vector2i] = state.trail.duplicate()
	var prev_head := state.head
	var res := state.step(dir)
	if not res.accepted:
		_play_rejected_move_fx(dir)
		return
	_player_route += _dir_char(dir)
	if res.ate_food:
		_remove_food_node(res.food_cell)
		EventManager.max_length_changed.emit(state.max_len)
		EventManager.food_eaten.emit(res.food_cell)
	if res.truncated:
		_spawn_truncation_fx(prev_trail)
	elif trail.size() > prev_trail.size():
		_spawn_hose_extend_fx(prev_head, state.head, dir)
	_advance_head_walk()  # 头部移动两帧循环 + 停留计时
	EventManager.player_moved.emit(state.head)
	EventManager.move_count_changed.emit(state.steps)
	_sync_player_layer(true)
	_play_tail_recoil(trail[1] - trail[0] if trail.size() > 1 else Vector2i.ZERO)
	_update_hud()
	if res.ate_food:
		_hud.pulse_length_gain()
	if res.grew:
		_growth_sequence(res)
	else:
		_sync_mech_urgency()
	if res.won:
		_win()
	elif not res.grew and not res.deadlock_msg.is_empty():
		_fail(res.deadlock_msg)


func _play_rejected_move_fx(dir: Vector2i) -> void:
	var base_pos := GridMetrics.cell_center(state.head) + Vector2(0.0, HEAD_SORT_Y)
	if _head_move_tween != null and _head_move_tween.is_valid():
		_head_move_tween.kill()
	if _head_hop_tween != null and _head_hop_tween.is_valid():
		_head_hop_tween.kill()
	_head_sprite.position = base_pos
	_head_sprite.offset.y = _head_base_offset_y
	_head_sprite.scale = Vector2.ONE
	if not _is_reduced_motion():
		_head_move_tween = create_tween()
		_head_move_tween.tween_property(_head_sprite, "position", base_pos + Vector2(dir) * 12.0, BUMP_TWEEN_SEC * 0.42).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_head_move_tween.tween_property(_head_sprite, "position", base_pos, BUMP_TWEEN_SEC * 0.58).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	if _hose_warn_tween != null and _hose_warn_tween.is_valid():
		_hose_warn_tween.kill()
	_player_cells.modulate = Color.WHITE
	_hose_warn_tween = create_tween()
	_hose_warn_tween.tween_property(_player_cells, "modulate", Color(1.25, 0.72, 0.65, 1.0), 0.04)
	_hose_warn_tween.tween_property(_player_cells, "modulate", Color.WHITE, 0.09)


func _play_tail_recoil(out_dir: Vector2i) -> void:
	if _is_reduced_motion():
		return
	if _tail_recoil_tween != null and _tail_recoil_tween.is_valid():
		_tail_recoil_tween.kill()
	var base_off := Vector2(0.0, -TAIL_SORT_Y)
	_tail_sprite.offset = base_off
	var push := Vector2(out_dir) * -2.5 if out_dir != Vector2i.ZERO else Vector2(0.0, 2.5)
	_tail_recoil_tween = create_tween()
	_tail_recoil_tween.tween_property(_tail_sprite, "offset", base_off + push, 0.04).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_tail_recoil_tween.tween_property(_tail_sprite, "offset", base_off, 0.10).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func _spawn_hose_extend_fx(prev_head: Vector2i, _new_head: Vector2i, dir: Vector2i) -> void:
	if _is_reduced_motion() or _player_cells.tile_set == null:
		return
	var src := _player_cells.tile_set.get_source(TILE_SOURCE) as TileSetAtlasSource
	if src == null or src.texture == null:
		return
	var sp := Sprite2D.new()
	sp.texture = src.texture
	sp.region_enabled = true
	sp.region_rect = Rect2(src.get_tile_texture_region(_endpoint_col(dir)))
	sp.position = GridMetrics.cell_center(prev_head) + Vector2(dir) * (GridMetrics.CELL_PX * 0.5)
	sp.offset = Vector2(dir) * (GridMetrics.CELL_PX * 0.5)
	sp.scale = Vector2(0.08 if dir.x != 0 else 1.0, 0.08 if dir.y != 0 else 1.0)
	sp.modulate = Color(1.35, 1.65, 1.75, 0.95)
	$World.add_child(sp)
	$World.move_child(sp, _player_cells.get_index() + 1)
	var tw := sp.create_tween().set_parallel(true)
	tw.tween_property(sp, "scale", Vector2.ONE, WALK_TWEEN_SEC).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(sp, "modulate", Color(1.0, 1.0, 1.0, 0.0), WALK_TWEEN_SEC).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.chain().tween_callback(sp.queue_free)


func _spawn_truncation_fx(prev_trail: Array[Vector2i]) -> void:
	var new_len := trail.size()
	if prev_trail.size() <= new_len:
		return
	var dropped := prev_trail.slice(new_len)
	var src := _player_cells.tile_set.get_source(TILE_SOURCE) as TileSetAtlasSource
	if src != null and src.texture != null:
		var fx_root := Node2D.new()
		fx_root.z_index = 1
		$World.add_child(fx_root)
		$World.move_child(fx_root, _player_cells.get_index() + 1)
		for c: Vector2i in dropped:
			var atlas_coords := _player_cells.get_cell_atlas_coords(c)
			if atlas_coords.x < 0:
				continue
			var seg := Sprite2D.new()
			seg.texture = src.texture
			seg.region_enabled = true
			seg.region_rect = Rect2(src.get_tile_texture_region(atlas_coords))
			seg.position = GridMetrics.cell_center(c)
			fx_root.add_child(seg)
		var tw := fx_root.create_tween()
		tw.tween_property(fx_root, "modulate", Color(1.65, 2.2, 2.4, 1.0), 0.05)
		tw.tween_property(fx_root, "modulate", Color(0.75, 1.25, 1.4, 0.0), 0.18).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_callback(fx_root.queue_free)
	_spawn_particle_burst(GridMetrics.cell_center(state.head), Color(0.40, 0.94, 1.0, 1.0), Color(0.75, 0.98, 1.0, 0.0), 12, 0.28, 0.0)


func _spawn_particle_burst(world_pos: Vector2, start_col: Color, end_col: Color, count: int, life: float, delay: float) -> void:
	var p := CPUParticles2D.new()
	p.position = world_pos
	p.z_index = 3
	p.one_shot = true
	p.explosiveness = 0.88
	p.amount = count
	p.lifetime = life
	p.direction = Vector2.UP
	p.spread = 180.0
	p.gravity = Vector2(0.0, 28.0)
	p.initial_velocity_min = 38.0
	p.initial_velocity_max = 95.0
	p.scale_amount_min = 2.5
	p.scale_amount_max = 5.5
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 1.0])
	grad.colors = PackedColorArray([start_col, end_col])
	p.color_ramp = grad
	$World.add_child(p)
	if delay <= 0.0:
		p.emitting = true
	var tw := p.create_tween()
	if delay > 0.0:
		tw.tween_interval(delay)
		tw.tween_callback(func() -> void: p.emitting = true)
	tw.tween_interval(life + 0.12)
	tw.tween_callback(p.queue_free)


func _start_food_idle_fx() -> void:
	if _is_reduced_motion():
		return
	for i in _foods.size():
		var f: Food = _foods[i]
		var sp := f.get_node_or_null("Sprite2D") as Sprite2D
		if sp == null:
			continue
		sp.position = Vector2.ZERO
		var delay := fmod(float(i) * 0.27, 0.9)
		get_tree().create_timer(delay).timeout.connect(func() -> void:
			if not is_instance_valid(sp) or not sp.is_inside_tree():
				return
			var tw: Tween = sp.create_tween().set_loops()
			tw.tween_property(sp, "position:y", -3.5, 0.75).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
			tw.tween_property(sp, "position:y", 0.0, 0.75).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		)


func _remove_food_node(cell: Vector2i) -> void:
	for f: Food in _foods:
		if f.cell == cell:
			_foods.erase(f)
			_spawn_particle_burst(GridMetrics.cell_center(cell), Color(0.42, 0.94, 1.0, 1.0), Color(0.85, 0.98, 1.0, 0.0), 10, 0.36, 0.0)
			if _is_reduced_motion():
				f.queue_free()
				return
			var tw: Tween = f.create_tween()
			tw.tween_property(f, "scale", Vector2(1.35, 1.35), 0.07).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
			tw.parallel().tween_property(f, "position:y", f.position.y - 18.0, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			tw.tween_property(f, "scale", Vector2.ZERO, 0.15).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
			tw.parallel().tween_property(f, "modulate:a", 0.0, 0.15)
			tw.tween_callback(f.queue_free)
			return


func _growth_sequence(res: LevelState.StepResult) -> void:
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
	_pop_mech_cells(res.added_mech_cells)
	if is_instance_valid(_hud):
		_hud.pulse_growth_trigger()
	EventManager.mechanism_grew.emit(state.get_max_mech_level())
	await get_tree().create_timer(dur).timeout
	input_locked = false
	EventManager.input_locked.emit(false)
	if not finished and not _failed and not res.deadlock_msg.is_empty():
		_fail(res.deadlock_msg)


func _win() -> void:
	if finished or _failed:
		return
	finished = true
	if _goal != null:
		_spawn_particle_burst(GridMetrics.cell_center(_goal.cell), Color(0.45, 0.94, 1.0, 1.0), Color(0.88, 0.98, 1.0, 0.0), 18, 0.55, 0.0)
		if not _is_reduced_motion():
			var goal_sp := _goal.get_node_or_null("Sprite2D") as Sprite2D
			if goal_sp != null:
				var tw := goal_sp.create_tween().set_parallel(true)
				tw.tween_property(goal_sp, "scale", Vector2(1.26, 1.26), 0.16).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
				tw.tween_property(goal_sp, "modulate", Color(1.45, 1.65, 1.75, 1.0), 0.16)
				tw.chain().tween_property(goal_sp, "scale", Vector2(1.06, 1.06), 0.24).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
				tw.parallel().tween_property(goal_sp, "modulate", Color.WHITE, 0.24)
	_finalize_rating_attempt("win")
	if not generated_active:
		SaveManager.record_result("level_%d" % level_id, steps)
	EventManager.level_cleared.emit(level_id, steps)
	# 胜利剧情：先播完（含跳过）再弹结算面板；await 期间 R 重开则不再显示
	if not story_win.is_empty():
		await _play_story(story_win)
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
	_finalize_rating_attempt("deadlock")
	EventManager.level_failed.emit(level_id)
	# 失败剧情：先播完（含跳过）再提示；await 期间 R 重开则不再显示
	if not story_fail.is_empty():
		await _play_story(story_fail)
	if is_instance_valid(_hud) and _hud.is_inside_tree():
		_hide_hint()
		var world := get_node_or_null("World") as Node2D
		if world != null:
			create_tween().tween_property(world, "modulate", Color(0.84, 0.78, 0.80, 1.0), 0.25)
		_hud.show_fail_banner()


## 播剧情统一入口：实例覆盖层 → 抑制 HUD 暂停 → 播放 → 等 finished（跳过同样结束）
func _play_story(story_path: String) -> void:
	var overlay := _ensure_dialogue()
	if overlay == null:
		return
	if is_instance_valid(_hud):
		_hud.set_hint_available(false)
		_hud.set_dialogue_active(true)
	overlay.finished.connect(_on_story_done, CONNECT_ONE_SHOT)
	overlay.play(story_path)
	await overlay.finished


func _on_story_done(_completed: bool) -> void:
	if is_instance_valid(_hud):
		_hud.set_dialogue_active(false)
		if not finished and not _generated_route_pending:
			_hud.set_hint_available(true)


func _ensure_dialogue() -> DialogueOverlay:
	if _dialogue == null:
		var scene := load(DIALOGUE_SCENE_PATH) as PackedScene
		if scene == null:
			push_error("Level %d: 无法加载剧情覆盖层 %s" % [level_id, DIALOGUE_SCENE_PATH])
			return null
		_dialogue = scene.instantiate() as DialogueOverlay
		add_child(_dialogue)
	return _dialogue


func _ensure_hint_overlay() -> void:
	if _hint_overlay != null:
		return
	_hint_overlay = HINT_OVERLAY_SCENE.instantiate() as HintOverlay
	$World.add_child(_hint_overlay)
	if _player_cells != null:
		$World.move_child(_hint_overlay, _player_cells.get_index())
	_hint_overlay.visible = false


## 显示 / 隐藏解法提示；路线只做视觉引导，不移动玩家、不改变规则
func toggle_hint() -> void:
	if finished or _story_active:
		return
	_ensure_hint_overlay()
	if _hint_overlay.visible:
		_hint_overlay.hide_route()
		_hud.set_hint_active(false)
		return
	var route := _route_for_hint()
	if route.is_empty():
		_hud.set_hint_available(false)
		return
	_hint_used_count += 1
	if _hint_first_step < 0:
		_hint_first_step = state.steps
	_hint_overlay.show_route(route, state.spawn_cell, state.head)
	_hud.set_hint_active(true)


func _hide_hint() -> void:
	if _hint_overlay != null and is_instance_valid(_hint_overlay):
		_hint_overlay.hide_route()
	if is_instance_valid(_hud):
		_hud.set_hint_active(false)


## 随机关卡直接用生成时的规范解；手编关卡首次点击时求解并缓存
func _route_for_hint() -> String:
	if generated_active:
		return GameManager.generated_route
	if _hint_cache_ready:
		return _hint_route
	_hint_cache_ready = true
	var solved: Dictionary = state.solve_exact(6_000_000)
	var status := str(solved.get("status", ""))
	if status == "SOLVABLE":
		_hint_route = str(solved.get("route", ""))
	else:
		_hint_route = ""
	return _hint_route


func _begin_rating_attempt() -> void:
	_rating_finalized = false
	_rating_started_ms = Time.get_ticks_msec()
	_attempt_id = ""
	var started: Dictionary = Telemetry.begin_attempt(_rating_attempt_key(), _build_attempt_context())
	if not started.is_empty():
		_attempt_id = str(started.get("id", ""))


func _build_attempt_context() -> Dictionary:
	var spec: Dictionary = {}
	var canonical_route := ""
	var route_status := "none"
	var target_steps := 0
	var algorithm_score := 0
	var generation_mode := "handmade"
	var template_id := ""
	var seed_value := 0
	var tier := "handmade"
	var requested_mode := "handmade"
	var features: Dictionary = {}
	var certificate: Dictionary = {}
	var scoring_version := 0
	if generated_active:
		if not _generated_spec_snapshot.is_empty():
			spec = _generated_spec_snapshot
		else:
			var parsed: Variant = JSON.parse_string(GameManager.generated_spec_json)
			if typeof(parsed) == TYPE_DICTIONARY:
				spec = parsed
				_generated_spec_snapshot = spec
		target_steps = int(spec.get("target_steps", 0))
		canonical_route = GameManager.generated_route
		route_status = GameManager.generated_route_status
		algorithm_score = GameManager.generated_score
		generation_mode = GameManager.generated_generation_mode
		template_id = GameManager.generated_template_id
		seed_value = GameManager.generated_seed
		tier = GameManager.generated_tier
		requested_mode = GameManager.generated_requested_mode
		features = GameManager.generated_features
		certificate = GameManager.generated_certificate
		scoring_version = GameManager.generated_scoring_version
	return {
		"mode": "generated" if generated_active else "handmade",
		"level_id": level_id,
		"level_name": level_name,
		"seed": seed_value,
		"tier": tier,
		"generation_mode": generation_mode,
		"template_id": template_id,
		"requested_mode": requested_mode,
		"scoring_version": scoring_version,
		"spec_hash": ("sha256:" + JSON.stringify(spec).sha256_text()) if not spec.is_empty() else "",
		"spec": spec,
		"route": canonical_route,
		"route_status": route_status,
		"target_steps": target_steps,
		"algorithm_score": algorithm_score,
		"algorithm_features": features,
		"certificate": certificate,
	}


func _rating_attempt_key() -> String:
	if generated_active:
		return "generated:%d:%s:%d" % [
			GameManager.generated_seed,
			GameManager.generated_tier,
			level_id,
		]
	return "handmade:%d" % level_id


## 在胜利 / 判负 / 重开 / 离开场景时落盘；重复调用只写一次。
func _finalize_rating_attempt(result: String) -> void:
	if _rating_finalized or _attempt_id.is_empty():
		return
	_rating_finalized = true
	Telemetry.end_attempt(_attempt_id, {
		"result": result,
		"completed": result == "win",
		"steps": state.steps,
		"player_route": _player_route,
		"hint_used": _hint_used_count > 0,
		"hint_count": _hint_used_count,
		"time_sec": int(round(float(Time.get_ticks_msec() - _rating_started_ms) / 1000.0)),
		"finished_at": Time.get_datetime_string_from_system(true) + "Z",
	})


func _exit_tree() -> void:
	# 编辑器导入 / 场景预览时 Autoload 可能是占位实例，不能访问。
	if Engine.is_editor_hint() or GameManager.automation_run:
		return
	var intent := GameManager.consume_exit_result()
	if _rating_finalized or _attempt_id.is_empty():
		return
	# 没有导航意图时，工具 / 测试临时实例化的关卡不能当作玩家中途退出。
	if intent.is_empty():
		var tree := get_tree()
		if GameManager.state != GameManager.State.PLAYING and (tree == null or tree.current_scene != self):
			return
	var result := intent if intent in ["restart", "next", "exit"] else "abandoned"
	_finalize_rating_attempt(result)


func _on_rating_submitted(score: int, confidence: String, notes: String) -> void:
	if _attempt_id.is_empty():
		return
	if not _rating_finalized:
		var result := "win" if finished else ("deadlock" if _failed else "abandoned")
		_finalize_rating_attempt(result)
	var safe_notes := notes if (BuildInfo.is_qa() or BuildInfo.is_dev()) else ""
	Telemetry.submit_rating(_attempt_id, score, confidence, safe_notes)
	if is_instance_valid(_hud):
		_hud.set_rating_recorded(score)


## 手编关卡的地图快照（评分训练集用；与生成器 LevelSpec 字段对齐）
func build_spec_snapshot() -> Dictionary:
	var floor_cells: Array = []
	for raw in grid.floor_cells.keys():
		var c: Vector2i = raw
		floor_cells.append([c.x, c.y])
	var obstacle_cells: Array = []
	for raw in grid.obstacles.keys():
		var c: Vector2i = raw
		obstacle_cells.append([c.x, c.y])
	var foods: Array = []
	for c: Vector2i in _initial_food_cells:
		foods.append([c.x, c.y])
	var centers: Array = []
	var levels: Array = []
	for m in _mechanisms:
		centers.append([m.cell.x, m.cell.y])
		levels.append(m.initial_level)
	var cap := _resolve(mechanism_max_level_override, GameManager.balance.mechanism_max_level)
	var l0 := _resolve(initial_max_len_override, GameManager.balance.initial_max_len)
	var interval := _resolve(growth_step_interval_override, GameManager.balance.growth_step_interval)
	_growth_interval = interval
	var gain := _resolve(food_len_gain_override, GameManager.balance.food_len_gain)
	return {
		"schema_version": 2,
		"generator_version": 0,
		"seed": 0,
		"level_id": level_id,
		"name": level_name,
		"tier": "handmade",
		"origin": [grid.origin.x, grid.origin.y],
		"width": grid.size.x,
		"height": grid.size.y,
		"floor": floor_cells,
		"obstacles": obstacle_cells,
		"spawn": [_spawn.cell.x, _spawn.cell.y] if _spawn != null else [0, 0],
		"goal": [_goal.cell.x, _goal.cell.y] if _goal != null else [0, 0],
		"foods": foods,
		"mech_centers": centers,
		"mech_initial_levels": levels,
		"initial_max_len": l0,
		"food_len_gain": gain,
		"growth_interval": interval,
		"mechanism_cap": cap,
		"target_steps": 0,
		"param_signature": "",
	}


func _apply_decorator() -> void:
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
		"goal_sway_mat": _goal_sway_mat,
		"mech_next_mat": _mech_next_mat,
		"act_id": act_id,
		"seed_salt": seed_salt,
		"special_rules": special_rules,
		"reduced_motion": _is_reduced_motion(),
	})
	_update_prop_occlusion()


func _update_prop_occlusion() -> void:
	if _decorator == null:
		return
	var active_items: Array = []
	var n := trail.size()
	if n > 0:
		var hc: Vector2 = GridMetrics.cell_center(trail[n - 1])
		active_items.append({
			"rect": Rect2(hc.x - 50.0, hc.y - 118.0, 100.0, 148.0),
			"sort_y": hc.y + HEAD_SORT_Y,
		})
		var tc: Vector2 = GridMetrics.cell_center(trail[0])
		active_items.append({
			"rect": Rect2(tc.x - 46.0, tc.y - 46.0, 92.0, 92.0),
			"sort_y": tc.y + TAIL_SORT_Y,
		})
		for i in range(1, n - 1):
			var pc: Vector2 = GridMetrics.cell_center(trail[i])
			active_items.append({
				"rect": Rect2(pc.x - 36.0, pc.y - 36.0, 72.0, 72.0),
				"sort_y": pc.y - 6.0,
			})
	for f in _foods:
		if f != null and is_instance_valid(f) and f.visible:
			var fc: Vector2 = GridMetrics.cell_center(f.cell)
			active_items.append({
				"rect": Rect2(fc.x - 36.0, fc.y - 36.0, 72.0, 72.0),
				"sort_y": fc.y,
			})
	if _goal != null:
		var gc: Vector2 = GridMetrics.cell_center(_goal.cell)
		active_items.append({
			"rect": Rect2(gc.x - 48.0, gc.y - 98.0, 96.0, 124.0),
			"sort_y": gc.y,
		})
	for m in _mechanisms:
		if m != null and is_instance_valid(m):
			var mc: Vector2 = GridMetrics.cell_center(m.cell)
			active_items.append({
				"rect": Rect2(mc.x - 42.0, mc.y - 42.0, 84.0, 84.0),
				"sort_y": mc.y + MECH_SORT_Y,
			})
	_decorator.update_occlusion_reveal(active_items, _is_reduced_motion())


func _update_hud() -> void:
	_hud.set_length(state.trail.size(), state.max_len)
	_hud.set_growth_countdown(state.get_growth_countdown(), _growth_interval)
	_hud.set_petal_gain(state.food_len_gain)
	var has_any_petals := not _initial_food_cells.is_empty()
	_hud.set_petal_visible(has_any_petals)
	_hud.set_petal_cleared(has_any_petals and _foods.is_empty())
	var rem_urgent := 1.0 if state.get_remaining_steps() <= 2 else 0.0
	var red_motion := 1.0 if _is_reduced_motion() else 0.0
	if _hose_pulse_mat != null:
		_hose_pulse_mat.set_shader_parameter("urgency", rem_urgent)
		_hose_pulse_mat.set_shader_parameter("reduced_motion", red_motion)
	if _charlie_glow_mat != null:
		_charlie_glow_mat.set_shader_parameter("urgency", rem_urgent)
		_charlie_glow_mat.set_shader_parameter("reduced_motion", red_motion)
	if _decorator != null:
		_decorator.set_reduced_motion(_is_reduced_motion())
