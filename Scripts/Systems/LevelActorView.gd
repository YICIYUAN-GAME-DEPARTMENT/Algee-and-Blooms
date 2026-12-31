class_name LevelActorView
extends RefCounted
## ============================================================================
## LevelActorView — 玩家头尾/身体/机关图层与等级同步（纯表现层 helper）
## ----------------------------------------------------------------------------
## 职责：
##   · 机关三阶段预览层（MechRangeLayer / MechNextLayer）确保与 30 阶段着色器材质安装；
##   · 玩家身体瓦片（PlayerCells）+ 头/尾 Sprite 的位置、方向帧、帧动画与回弹；
##   · 机关占格瓦片、核心阶段/颜色/唤醒紧急度、Y-Sort 排序；
##   · 拒绝移动顶头/软管闪烁、尾部回弹、遮挡揭示所需的矩形数据。
## 不负责：
##   · 任何规则判定（由 Level 调 LevelState → C# RuleState 后把结果/派生数据传入）；
##   · 粒子/环境孢子/食物与胜利特效（LevelFx）、剧情提示（LevelOverlayFlow）；
##   · 初始化先后顺序与输入锁（Level 编排）。
## 边界：只同步已有场景节点/动画，Tween/Timer 一律挂到 Level 传入的 host 节点上（与原时序一致）。
## ============================================================================

const TILE_SOURCE := 0
## 机关生长体持续生态状态帧行（TerrainMech 3 帧行：0=最终范围 1=下次生长预警 2=已占格盛放）
const MECH_FRAME_RANGE := 0
const MECH_FRAME_NEXT := 1
const MECH_FRAME_DONE := 2
const HOSE_PULSE_SHADER := preload("res://Resources/Shaders/HosePulse.gdshader")
const CHARLIE_GLOW_SHADER := preload("res://Resources/Shaders/CharlieGlow.gdshader")
const FLORA_SWAY_SHADER := preload("res://Resources/Shaders/FloraSway.gdshader")
const TERRAIN_TRIGGERED_BLOOM := preload("res://Art/Tiles/TerrainTriggeredBloom.tres")
const WALK_TWEEN_SEC := 0.11
const BUMP_TWEEN_SEC := 0.12
## 头部动画规格（Algee-all.png 4 行方向 × 3 列帧，场景 hframes=3 / vframes=4）
## 帧列：0/1=每步内播一次的两帧序列；2=停留固定帧
const HEAD_IDLE_COL := 2
const HEAD_IDLE_SEC := 0.35
## 每步内两帧（0→1）各停留时长
const HEAD_FRAME_HOLD_SEC := 0.18

## 统一单轴 Y-Sort 排序偏移（全部 z_index=0，子Sprite反向补偿保证视觉零位移）：
## MechanismCells(-18) < PlayerCells(-6) < ObstacleProps(+34.56) < Mechanism(+36) < Tail(+37) < Head(+38)
## 跨行间隙：行 y 最大 +38 vs 行 y+1 最小 96-18=+78（40px 安全裕度，零跨行倒挂）
const MECH_SORT_Y := 36.0
const TAIL_SORT_Y := 37.0
const HEAD_SORT_Y := 38.0

var _host: Node = null
var _board: LevelBoardBuilder = null
var _world: Node2D = null
var _ground: TileMapLayer = null
var _obstacles: TileMapLayer = null
var _mechanism_cells_layer: TileMapLayer = null
var _player_cells: TileMapLayer = null
var _player_fx: Node2D = null
var _head_sprite: Sprite2D = null
var _tail_sprite: Sprite2D = null
var _mechanisms: Array = []
var _goal: Goal = null

## 花丛 3 阶段持续表现层、机关 A1 独立花层与着色器材质
var _mech_range_layer: TileMapLayer = null
var _mech_next_layer: TileMapLayer = null
var _triggered_bloom_cells_layer: TileMapLayer = null
var _mech_next_mat: ShaderMaterial = null
var _hose_pulse_mat: ShaderMaterial = null
var _charlie_glow_mat: ShaderMaterial = null
var _goal_sway_mat: ShaderMaterial = null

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


## 注入 Level 节点引用/数据（mechanisms 为 Level 收集后的同一数组引用）。
func bind(host: Node, board: LevelBoardBuilder, world: Node2D, ground: TileMapLayer,
		obstacles: TileMapLayer, mechanism_cells_layer: TileMapLayer, player_cells: TileMapLayer,
		player_fx: Node2D, head_sprite: Sprite2D, tail_sprite: Sprite2D,
		mechanisms: Array, goal: Goal) -> void:
	_host = host
	_board = board
	_world = world
	_ground = ground
	_obstacles = obstacles
	_mechanism_cells_layer = mechanism_cells_layer
	_player_cells = player_cells
	_player_fx = player_fx
	_head_sprite = head_sprite
	_tail_sprite = tail_sprite
	_mechanisms = mechanisms
	_goal = goal


func triggered_bloom_cells_layer() -> TileMapLayer:
	return _triggered_bloom_cells_layer


## 生成关重建时清空机关预览层与 A1 独立花层（层尚未创建时为空操作）。
func clear_preview_layers() -> void:
	if _mech_range_layer != null:
		_mech_range_layer.clear()
	if _mech_next_layer != null:
		_mech_next_layer.clear()
	if _triggered_bloom_cells_layer != null:
		_triggered_bloom_cells_layer.clear()


func ensure_mech_preview_layers() -> void:
	var world := _world
	if _mech_range_layer == null:
		_mech_range_layer = world.get_node_or_null("MechRangeLayer") as TileMapLayer
	if _mech_range_layer == null:
		_mech_range_layer = TileMapLayer.new()
		_mech_range_layer.name = "MechRangeLayer"
		_mech_range_layer.tile_set = _mechanism_cells_layer.tile_set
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
		_mech_next_layer.tile_set = _mechanism_cells_layer.tile_set
		world.add_child(_mech_next_layer)
		world.move_child(_mech_next_layer, _mech_range_layer.get_index() + 1)
	_mech_next_layer.modulate = Color(1.0, 1.0, 1.0, 0.80)
	_mech_next_layer.z_index = -1
	if _triggered_bloom_cells_layer == null:
		_triggered_bloom_cells_layer = world.get_node_or_null("TriggeredBloomCells") as TileMapLayer
	if _triggered_bloom_cells_layer != null and _triggered_bloom_cells_layer.tile_set == null:
		_triggered_bloom_cells_layer.tile_set = TERRAIN_TRIGGERED_BLOOM


## 按需懒创建机关 A1 独立花层（不含 A1 的关卡不添加多余节点，保持 L1–L7 场景结构与快照一致）。
func ensure_triggered_bloom_layer() -> void:
	var world := _world
	if _triggered_bloom_cells_layer == null:
		_triggered_bloom_cells_layer = world.get_node_or_null("TriggeredBloomCells") as TileMapLayer
	if _triggered_bloom_cells_layer == null:
		_triggered_bloom_cells_layer = TileMapLayer.new()
		_triggered_bloom_cells_layer.name = "TriggeredBloomCells"
		_triggered_bloom_cells_layer.tile_set = TERRAIN_TRIGGERED_BLOOM
		world.add_child(_triggered_bloom_cells_layer)
		world.move_child(_triggered_bloom_cells_layer, _mechanism_cells_layer.get_index() + 1)
	if _triggered_bloom_cells_layer.tile_set == null:
		_triggered_bloom_cells_layer.tile_set = TERRAIN_TRIGGERED_BLOOM
	_triggered_bloom_cells_layer.z_index = 0
	_triggered_bloom_cells_layer.modulate = Color(1.0, 0.74, 0.52, 0.94)
	_triggered_bloom_cells_layer.y_sort_enabled = true
	_triggered_bloom_cells_layer.y_sort_origin = -18


## 统一 2.5D 接地 Y-Sort + 各层着色器材质安装（环境孢子由 LevelFx 随后装配）。
func setup_layers_and_shaders(reduced_motion: bool) -> void:
	var red_motion := 1.0 if reduced_motion else 0.0
	# 统一 2.5D 接地 Y-Sort：平铺底层 z_index=-1，主体/障碍/外围树统一 z_index=0 按接地点排序；
	# 机关核心作为核心玩法信标保持 z_index=1，始终清晰浮于障碍与花丛之上
	var world := _world
	world.y_sort_enabled = true
	_ground.z_index = -1
	_obstacles.z_index = -1
	_mechanism_cells_layer.z_index = 0
	_mechanism_cells_layer.modulate = Color(1.0, 1.0, 1.0, 0.90)
	_mechanism_cells_layer.y_sort_enabled = true
	_mechanism_cells_layer.y_sort_origin = -18
	if _triggered_bloom_cells_layer != null:
		_triggered_bloom_cells_layer.z_index = 0
		_triggered_bloom_cells_layer.modulate = Color(1.0, 0.74, 0.52, 0.94)
		_triggered_bloom_cells_layer.y_sort_enabled = true
		_triggered_bloom_cells_layer.y_sort_origin = -18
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


## 同步花丛 3 阶段持续表现层：
##   · row 0 (MechRangeLayer) = 最终覆盖范围（始终微弱常显）
##   · row 1 (MechNextLayer)  = 下次生长预警（含 vacated shielded 格）
##   · row 2 (MechanismCells)      = 常规周期花已占格盛放
##   · TriggeredBloomCells         = 机关 A1 独立纹理绽放花层
func _filter_out_obstacles(cells: Array[Vector2i]) -> Array[Vector2i]:
	if _obstacles == null:
		return cells
	var obs_cells := _obstacles.get_used_cells()
	if obs_cells.is_empty():
		return cells
	var obs_set: Dictionary = {}
	for oc: Vector2i in obs_cells:
		obs_set[oc] = true
	var out: Array[Vector2i] = []
	for c: Vector2i in cells:
		if not obs_set.has(c):
			out.append(c)
	return out


func sync_all_mech_layers(future_cells: Array[Vector2i], next_cells: Array[Vector2i],
		claimed_cells: Array[Vector2i], is_urgent: bool, reduced_motion: bool,
		triggered_claimed_cells: Array[Vector2i] = []) -> void:
	var f_future := _filter_out_obstacles(future_cells)
	var f_next := _filter_out_obstacles(next_cells)
	var f_claimed := _filter_out_obstacles(claimed_cells)
	if _mech_range_layer != null:
		if f_future.is_empty():
			_mech_range_layer.clear()
		else:
			_board.paint_auto(_mech_range_layer, f_future, MECH_FRAME_RANGE)
	if _mech_next_layer != null:
		if f_next.is_empty():
			_mech_next_layer.clear()
		else:
			_board.paint_auto(_mech_next_layer, f_next, MECH_FRAME_NEXT)
		sync_mech_urgency(is_urgent, reduced_motion)
	_sync_mech_layer(f_claimed)
	if not triggered_claimed_cells.is_empty() and _triggered_bloom_cells_layer == null:
		ensure_triggered_bloom_layer()
	if _triggered_bloom_cells_layer != null:
		if triggered_claimed_cells.is_empty():
			_triggered_bloom_cells_layer.clear()
		else:
			_board.paint_auto(_triggered_bloom_cells_layer, triggered_claimed_cells, MECH_FRAME_DONE)


## 仅刷新预告层倒计时脉冲与休眠花核临醒动效参数，不清空或重绘未发生生长的花丛瓦片动画。
func sync_mech_urgency(is_urgent: bool, reduced_motion: bool) -> void:
	var next_urgent_bool := is_urgent
	var red_motion := reduced_motion
	if _mech_next_mat != null:
		_mech_next_mat.set_shader_parameter("urgency", 1.0 if next_urgent_bool else 0.0)
		_mech_next_mat.set_shader_parameter("reduced_motion", 1.0 if red_motion else 0.0)
	for m in _mechanisms:
		if m != null and is_instance_valid(m):
			m.set_wake_urgency(next_urgent_bool, red_motion)


## 把机关实际占格（含核心格）画到 MechanismCells 层（确定性贴边）。
## 统一铺在完成帧（MECH_FRAME_DONE）——新增格由 LevelFx.pop_mech_cells 覆盖播放
## 出场动画。核心格同样铺瓦：贴边掩码天然把核心算作生长体的一部分，核心与
## 生长体相邻角点不缺瓦；核心外观由 Core Sprite（z_index=1）浮在瓦片上层绘制。
func _sync_mech_layer(claimed_cells: Array[Vector2i]) -> void:
	if claimed_cells.is_empty():
		_mechanism_cells_layer.clear()
		return
	_board.paint_auto(_mechanism_cells_layer, claimed_cells, MECH_FRAME_DONE)


## 同步机关核心颜色与多角度纯花纹理：负阶段染蓝（越负越深），≥0 保持原色；按当前格是否占格切换未长/盛放。
func sync_mech_levels(levels: Array, claimed_cells: Array[Vector2i]) -> void:
	if _mechanisms.is_empty():
		return
	var claimed_set: Dictionary = {}
	for c: Vector2i in claimed_cells:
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
func sync_player_layer(trail: Array[Vector2i], animate_head: bool, reduced_motion: bool) -> void:
	_player_cells.clear()
	var n := trail.size()
	for i in range(1, n - 1):
		_player_cells.set_cell(trail[i], TILE_SOURCE, _body_connector(trail, i))
	if n > 1:
		# 尾格（起点 S）：半截瓦从中心连向 trail[1] 所在邻边
		_player_cells.set_cell(trail[0], TILE_SOURCE, _endpoint_col(trail[0] - trail[1]))
		# 头格：半截瓦指向"身后那格"（进入该格的方向）
		_player_cells.set_cell(trail[n - 1], TILE_SOURCE, _endpoint_col(trail[n - 1] - trail[n - 2]))
	_update_end_sprites(trail, n, animate_head, reduced_motion)


## 中间身体格连接件：由进入方向 a、离开方向 b 决定 直/弯 列号（row0）
func _body_connector(trail: Array[Vector2i], i: int) -> Vector2i:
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


func _update_end_sprites(trail: Array[Vector2i], n: int, animate_head: bool, reduced_motion: bool) -> void:
	# 头：位于 head 格；方向用贴图行选片（E/W/S/N 各画各的，不旋转），
	# 帧列由 _head_col 决定（移动循环/停留帧，advance_head_walk 推进）。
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
	if animate_head and not reduced_motion:
		_head_move_tween = _host.create_tween()
		_head_move_tween.tween_property(_head_sprite, "position", target_pos, WALK_TWEEN_SEC).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_head_hop_tween = _host.create_tween().set_parallel(true)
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
func set_head_anchor() -> void:
	var tex: Texture2D = _head_sprite.texture
	if tex == null:
		return
	var frame_h := float(tex.get_height()) / float(maxi(_head_sprite.vframes, 1))
	_head_base_offset_y = -frame_h * 0.25 - HEAD_SORT_Y
	_head_sprite.offset = Vector2(_head_sprite.offset.x, _head_base_offset_y)


## 每次有效步"播放一次两帧序列"：先显示帧 0，HEAD_FRAME_HOLD_SEC 后切到帧 1，
## 并重置停留计时——HEAD_IDLE_SEC 秒内无新步 -> 固定到停留帧（列 2）。
func advance_head_walk() -> void:
	if _head_tween != null and _head_tween.is_valid():
		_head_tween.kill()
	_head_tween = _host.create_tween()
	_set_head_col(0)
	_head_tween.tween_interval(HEAD_FRAME_HOLD_SEC)
	_head_tween.tween_callback(_set_head_col.bind(1))
	_head_idle_seq += 1
	_host.get_tree().create_timer(HEAD_IDLE_SEC).timeout.connect(_on_head_idle.bind(_head_idle_seq))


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


## HUD 剩余步数紧迫度联动软管/查理微光（原 _update_hud 中 rem_urgent 段）。
func set_hud_urgency(remaining_steps: int, reduced_motion: bool) -> void:
	var rem_urgent := 1.0 if remaining_steps <= 2 else 0.0
	var red_motion := 1.0 if reduced_motion else 0.0
	if _hose_pulse_mat != null:
		_hose_pulse_mat.set_shader_parameter("urgency", rem_urgent)
		_hose_pulse_mat.set_shader_parameter("reduced_motion", red_motion)
	if _charlie_glow_mat != null:
		_charlie_glow_mat.set_shader_parameter("urgency", rem_urgent)
		_charlie_glow_mat.set_shader_parameter("reduced_motion", red_motion)


## 拒绝移动反馈：头部向输入方向顶一下 + 软管红光闪一下（reduced_motion 跳过头部位移）。
func play_rejected_move_fx(dir: Vector2i, head_cell: Vector2i, reduced_motion: bool) -> void:
	var base_pos := GridMetrics.cell_center(head_cell) + Vector2(0.0, HEAD_SORT_Y)
	if _head_move_tween != null and _head_move_tween.is_valid():
		_head_move_tween.kill()
	if _head_hop_tween != null and _head_hop_tween.is_valid():
		_head_hop_tween.kill()
	_head_sprite.position = base_pos
	_head_sprite.offset.y = _head_base_offset_y
	_head_sprite.scale = Vector2.ONE
	if not reduced_motion:
		_head_move_tween = _host.create_tween()
		_head_move_tween.tween_property(_head_sprite, "position", base_pos + Vector2(dir) * 12.0, BUMP_TWEEN_SEC * 0.42).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_head_move_tween.tween_property(_head_sprite, "position", base_pos, BUMP_TWEEN_SEC * 0.58).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	if _hose_warn_tween != null and _hose_warn_tween.is_valid():
		_hose_warn_tween.kill()
	_player_cells.modulate = Color.WHITE
	_hose_warn_tween = _host.create_tween()
	_hose_warn_tween.tween_property(_player_cells, "modulate", Color(1.25, 0.72, 0.65, 1.0), 0.04)
	_hose_warn_tween.tween_property(_player_cells, "modulate", Color.WHITE, 0.09)


## 尾部轻微回弹（顺着玩家离开起点身体的方向被挤一下）。
func play_tail_recoil(out_dir: Vector2i, reduced_motion: bool) -> void:
	if reduced_motion:
		return
	if _tail_recoil_tween != null and _tail_recoil_tween.is_valid():
		_tail_recoil_tween.kill()
	var base_off := Vector2(0.0, -TAIL_SORT_Y)
	_tail_sprite.offset = base_off
	var push := Vector2(out_dir) * -2.5 if out_dir != Vector2i.ZERO else Vector2(0.0, 2.5)
	_tail_recoil_tween = _host.create_tween()
	_tail_recoil_tween.tween_property(_tail_sprite, "offset", base_off + push, 0.04).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_tail_recoil_tween.tween_property(_tail_sprite, "offset", base_off, 0.10).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


## 遮挡揭示所需的活跃矩形（头/尾/身体/食物/终点/机关）；由 Level 交给 LevelDecorator。
func build_occlusion_items(trail: Array[Vector2i], foods: Array, goal: Goal, mechanisms: Array) -> Array:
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
	for f in foods:
		if f != null and is_instance_valid(f) and f.visible:
			var fc: Vector2 = GridMetrics.cell_center(f.cell)
			active_items.append({
				"rect": Rect2(fc.x - 36.0, fc.y - 36.0, 72.0, 72.0),
				"sort_y": fc.y,
			})
	if goal != null:
		var gc: Vector2 = GridMetrics.cell_center(goal.cell)
		active_items.append({
			"rect": Rect2(gc.x - 48.0, gc.y - 98.0, 96.0, 124.0),
			"sort_y": gc.y,
		})
	for m in mechanisms:
		if m != null and is_instance_valid(m):
			var mc: Vector2 = GridMetrics.cell_center(m.cell)
			active_items.append({
				"rect": Rect2(mc.x - 42.0, mc.y - 42.0, 84.0, 84.0),
				"sort_y": mc.y + MECH_SORT_Y,
			})
	return active_items


## 装饰装配需要复用同一批材质引用（原 Level._apply_decorator 直接读字段）。
func mech_next_material() -> ShaderMaterial:
	return _mech_next_mat


func goal_sway_material() -> ShaderMaterial:
	return _goal_sway_mat
