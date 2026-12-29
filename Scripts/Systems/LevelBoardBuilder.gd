class_name LevelBoardBuilder
extends RefCounted
## ============================================================================
## LevelBoardBuilder — Level 专属盘面/瓦片/相机边界/实体构建 helper（纯表现层）
## ----------------------------------------------------------------------------
## 职责：
##   · 实体扫描收集（Food / Goal / PlayerSpawn / Mechanism）与随机关 spec 重建盘面；
##   · 棋盘外接矩形（origin/size）计算、Ground/Obstacles 确定性贴边重涂；
##   · blob47（corners+sides）与 4 角掩码两套贴边公式；
##   · 生成关相机自适应构图与背景铺满。
## 不负责：
##   · 玩法规则/可走判定/胜负（规则路径始终 Level → LevelState → C# RuleState）；
##   · 玩家/机关表现同步、粒子特效、剧情提示、遥测评分（各自 helper）。
## 边界：只接收 Level 传入的节点引用与格集数据，无规则判定、无状态机。
## ============================================================================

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
const TILE_SOURCE := 0

## 地形层（都在 Art/Tiles/）：运行期 paint_auto 按层瓦片集模式自适应贴边
## （corners+sides blob47 走 8 邻接规范 _paint_blob_auto，其余 4 角掩码 _paint_auto），
## 确定性直写只写给定格、绝不外扩。每套只有 1 个 terrain（terrain_set=0, terrain=0）：
##   · Ground          TerrainGrassBlob47.tres  地板（47 列草）
##   · Obstacles       TerrainWall.tres         阻挡墙（47 列，TILE_Wall_Blob47__01.png）
##   · MechanismCells  TerrainMech.tres         机关生长体·花（47 列 × 3 帧行 0=冒出/1=生长中/2=完成，
##                                               TILE_Flower_Blob47_Animated_01.png）
##   · TerrainFloor.tres（4 角 16 列旧地板）仅保留给未迁移旧关，运行期走 4 角掩码。

const PLAYER_SPAWN_SCENE := preload("res://Scenes/Entities/PlayerSpawn.tscn")
const GOAL_SCENE := preload("res://Scenes/Entities/Goal.tscn")
const FOOD_SCENE := preload("res://Scenes/Entities/Food.tscn")
const MECH_SCENE := preload("res://Scenes/Entities/Mechanism.tscn")
const TRIGGERED_BLOOM_PAIR_SCENE := preload("res://Scenes/Entities/TriggeredBloomPair.tscn")
const KEY_SCENE := preload("res://Scenes/Entities/Key.tscn")
const DOOR_SCENE := preload("res://Scenes/Entities/Door.tscn")
const TERRAIN_WILTING := preload("res://Art/Tiles/TerrainWilting.tres")

var _world: Node2D = null
var _ground: TileMapLayer = null
var _obstacles: TileMapLayer = null
var _wilting_blooms_layer: TileMapLayer = null
var _wilting_wilted_layer: TileMapLayer = null
var _mechanism_cells_layer: TileMapLayer = null
var _player_cells: TileMapLayer = null
var _preview_clearer: Callable = Callable()


## 注入 Level 已缓存的场景节点引用（不新建节点）；preview_clearer 用于生成关重建时清空机关预览层。
func bind(world: Node2D, ground: TileMapLayer, obstacles: TileMapLayer, mechanism_cells_layer: TileMapLayer,
		player_cells: TileMapLayer, preview_clearer: Callable, wilting_blooms_layer: TileMapLayer = null) -> void:
	_world = world
	_ground = ground
	_obstacles = obstacles
	_wilting_blooms_layer = wilting_blooms_layer
	_wilting_wilted_layer = world.get_node_or_null("WiltingWiltedLayer") as TileMapLayer if world != null else null
	_mechanism_cells_layer = mechanism_cells_layer
	_player_cells = player_cells
	_preview_clearer = preview_clearer


# ── 实体收集（递归，任意层级都行）────────────────────────────────
func collect_entities(root: Node) -> Dictionary:
	var found: Dictionary = {
		"foods": [],
		"goal": null,
		"spawn": null,
		"mechanisms": [],
		"triggered_blooms": [],
		"keys": [],
		"doors": [],
	}
	_scan(root, found)
	return found


func _scan(node: Node, found: Dictionary) -> void:
	for child in node.get_children():
		if child is Food:
			(found["foods"] as Array).append(child as Food)
		elif child is Goal:
			found["goal"] = child as Goal
		elif child is PlayerSpawn:
			found["spawn"] = child as PlayerSpawn
		elif child is Mechanism:
			(found["mechanisms"] as Array).append(child as Mechanism)
		elif child is TriggeredBloomPair:
			(found["triggered_blooms"] as Array).append(child as TriggeredBloomPair)
		elif child is KeyEntity:
			(found["keys"] as Array).append(child as KeyEntity)
		elif child is DoorEntity:
			(found["doors"] as Array).append(child as DoorEntity)
		else:
			_scan(child, found)


## 确保凋谢花丛双层存在：完好层 WiltingBlooms（作者手涂或生成关自动补建）+ 紧贴其下的枯萎底痕层 WiltingWiltedLayer。
func ensure_wilting_layers() -> void:
	if _world == null:
		return
	if _wilting_blooms_layer == null:
		_wilting_blooms_layer = _world.get_node_or_null("WiltingBlooms") as TileMapLayer
	if _wilting_blooms_layer == null:
		_wilting_blooms_layer = TileMapLayer.new()
		_wilting_blooms_layer.name = "WiltingBlooms"
		_wilting_blooms_layer.tile_set = TERRAIN_WILTING
		_world.add_child(_wilting_blooms_layer)
		if _obstacles != null:
			_world.move_child(_wilting_blooms_layer, _obstacles.get_index() + 1)
	if _wilting_blooms_layer.tile_set == null:
		_wilting_blooms_layer.tile_set = TERRAIN_WILTING
	_wilting_blooms_layer.z_index = -1
	if _wilting_wilted_layer == null:
		_wilting_wilted_layer = _world.get_node_or_null("WiltingWiltedLayer") as TileMapLayer
	if _wilting_wilted_layer == null:
		_wilting_wilted_layer = TileMapLayer.new()
		_wilting_wilted_layer.name = "WiltingWiltedLayer"
		_world.add_child(_wilting_wilted_layer)
	_wilting_wilted_layer.tile_set = _wilting_blooms_layer.tile_set
	_wilting_wilted_layer.z_index = -1
	var mech_next := _world.get_node_or_null("MechNextLayer")
	var target_idx := mech_next.get_index() if mech_next != null else _wilting_blooms_layer.get_index()
	if _wilting_wilted_layer.get_index() < target_idx:
		target_idx -= 1
	if _wilting_wilted_layer.get_index() != target_idx:
		_world.move_child(_wilting_wilted_layer, target_idx)


## 同步凋谢花丛双层表现：完好格画在 WiltingBlooms（row 0），已凋谢格画在 WiltingWiltedLayer（row 1）。
## 兼容 1×2 占位瓦片与未来 47×2 blob47 图集（blob47 下踩掉一格时周围完好边缘会自动收口）。
func paint_wilting_layers(initial_cells: Array[Vector2i], wilted_cells: Array[Vector2i]) -> void:
	if initial_cells.is_empty():
		if _wilting_blooms_layer != null:
			_wilting_blooms_layer.clear()
		if _wilting_wilted_layer != null:
			_wilting_wilted_layer.clear()
		return
	ensure_wilting_layers()
	var wilted_set := {}
	for c: Vector2i in wilted_cells:
		wilted_set[c] = true
	var intact: Array[Vector2i] = []
	var wilted: Array[Vector2i] = []
	for c: Vector2i in initial_cells:
		if wilted_set.has(c):
			wilted.append(c)
		else:
			intact.append(c)
	paint_state_layer(_wilting_blooms_layer, intact, 0)
	paint_state_layer(_wilting_wilted_layer, wilted, 1)


## 状态瓦片层绘制：blob47 图集走 8 邻接自动贴边（指定 frame 行），单格占位图集直接写 (0, frame_row)。
func paint_state_layer(layer: TileMapLayer, cells: Array, frame_row: int) -> void:
	if layer == null:
		return
	if cells.is_empty():
		layer.clear()
		return
	if _is_corners_and_sides(layer):
		_paint_blob_auto(layer, cells, frame_row, false)
		return
	layer.clear()
	for c: Vector2i in cells:
		layer.set_cell(c, TILE_SOURCE, Vector2i(0, frame_row))


## 随机关卡（S7）：按 LevelSpecAdapter（同一份 C# LevelSpec）重建图层与实体；场景里预置的模板内容全部清掉。
## 成功返回 true；spec 无效返回 false（调用方退回模板布局）。
func build_generated_board(entity_root: Node2D, spec: LevelSpecAdapter) -> bool:
	if spec == null or not spec.is_valid():
		push_error("Level: 随机关卡 spec 解析失败，退回模板布局")
		return false

	_ground.clear()
	_obstacles.clear()
	if _wilting_blooms_layer != null:
		_wilting_blooms_layer.clear()
	if _wilting_wilted_layer != null:
		_wilting_wilted_layer.clear()
	_mechanism_cells_layer.clear()
	if _preview_clearer.is_valid():
		_preview_clearer.call()
	_player_cells.clear()
	for child in entity_root.get_children():
		entity_root.remove_child(child)
		child.queue_free()

	var floor_cells: Array[Vector2i] = spec.floor_cells()
	if not floor_cells.is_empty():
		paint_auto(_ground, floor_cells, -1, true)
	var obstacle_cells: Array[Vector2i] = spec.obstacle_cells()
	if not obstacle_cells.is_empty():
		paint_auto(_obstacles, obstacle_cells)
	var wilting_cells: Array[Vector2i] = spec.wilting_cells()
	if not wilting_cells.is_empty():
		ensure_wilting_layers()
		paint_state_layer(_wilting_blooms_layer, wilting_cells, 0)

	_instance_generated_entity(PLAYER_SPAWN_SCENE, spec.spawn_cell(), entity_root)
	_instance_generated_entity(GOAL_SCENE, spec.goal_cell(), entity_root)
	for cell: Vector2i in spec.food_cells():
		_instance_generated_entity(FOOD_SCENE, cell, entity_root)
	var mech_levels: Array[int] = spec.mech_initial_levels()
	var mech_index := 0
	for cell: Vector2i in spec.mech_centers():
		var mech: Node2D = _instance_generated_entity(MECH_SCENE, cell, entity_root)
		var level := mech_levels[mech_index] if mech_index < mech_levels.size() else 0
		mech.set("initial_level", level)
		mech_index += 1
	for item in spec.triggered_blooms():
		if item is Dictionary:
			var pair := TRIGGERED_BLOOM_PAIR_SCENE.instantiate() as TriggeredBloomPair
			pair.pad_cell = item.get("trigger", Vector2i.ZERO)
			pair.target_cell = item.get("center", Vector2i.ZERO)
			pair.bloom_level = int(item.get("level", 1))
			entity_root.add_child(pair)
	for item in spec.keys():
		if item is Dictionary:
			var key_node := KEY_SCENE.instantiate() as KeyEntity
			key_node.cell = item.get("cell", Vector2i.ZERO)
			key_node.key_id = int(item.get("key_id", 0))
			entity_root.add_child(key_node)
	for item in spec.doors():
		if item is Dictionary:
			var door_node := DOOR_SCENE.instantiate() as DoorEntity
			door_node.cell = item.get("cell", Vector2i.ZERO)
			door_node.key_id = int(item.get("key_id", 0))
			door_node.required_count = int(item.get("required_count", 1))
			entity_root.add_child(door_node)
	return true


func _instance_generated_entity(scene: PackedScene, cell: Vector2i, parent: Node) -> Node2D:
	var node: Node2D = scene.instantiate()
	node.set("cell", cell)  # add_child 之前设置，_ready 会按格中心摆放
	parent.add_child(node)
	return node


## 相机自适应构图：按棋盘包围盒居中缩放并避开顶栏 HUD，背景同步覆盖视口。
func fit_camera_to_board(level_root: Node, board_origin: Vector2i, board_size: Vector2i) -> void:
	var cam := level_root.get_node_or_null("Cam") as Camera2D
	var world := level_root.get_node_or_null("World") as Node2D
	if cam == null or world == null:
		return
	var world_scale := world.scale.x
	var board_px := Vector2(board_size) * GridMetrics.CELL_PX * world_scale
	if board_px.x <= 0.0 or board_px.y <= 0.0:
		return
	var view := Vector2(1920, 1080)
	var vp := level_root.get_viewport()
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
	var board_local := Vector2(board_size) * GridMetrics.CELL_PX
	var local_center := Vector2(board_origin) * GridMetrics.CELL_PX + board_local * 0.5
	var world_center := world.to_global(local_center)
	# 将棋盘视觉中心略向下移至顶栏与底栏之间的净空中央
	var y_bias := (top_pad - bottom_pad) * 0.5
	cam.position = world_center - Vector2(0.0, y_bias / maxf(fit, 0.01))
	cam.make_current()

	var bg := level_root.get_node_or_null("World/Bg") as Sprite2D
	if bg != null and bg.texture != null:
		var visible_local := (view / maxf(fit * world_scale, 0.01)) * 1.08
		var uniform := maxf(visible_local.x / bg.texture.get_width(),
				visible_local.y / bg.texture.get_height())
		bg.scale = Vector2(uniform, uniform)
		bg.position = world.to_local(cam.position)


## 自动地图范围 = Ground/Obstacles/WiltingBlooms 涂格 + 实体格（Spawn/Goal/Food/Mechanism/TriggeredBloomPair）的外接矩形。
## 完全空白时退回 map_size 默认区（0,0 起）。返回 [origin, size] 由 Level 持有。
## 机关生长体只在"已涂地板范围"内生长；越界格由 LevelState 的覆盖时刻表跳过（不铺新地板）。
func compute_board_rect(spawn: PlayerSpawn, goal: Goal, foods: Array, mechanisms: Array,
		map_size: Vector2i, triggered_blooms: Array = [],
		keys: Array = [], doors: Array = []) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	if _ground != null:
		for c in _ground.get_used_cells():
			cells.append(c)
	if _obstacles != null:
		for c in _obstacles.get_used_cells():
			cells.append(c)
	if _wilting_blooms_layer != null:
		for c in _wilting_blooms_layer.get_used_cells():
			cells.append(c)
	if spawn:
		cells.append(spawn.cell)
	if goal:
		cells.append(goal.cell)
	for f: Food in foods:
		cells.append(f.cell)
	for m: Mechanism in mechanisms:
		cells.append(m.cell)
	for tb: TriggeredBloomPair in triggered_blooms:
		cells.append(tb.pad_cell)
		cells.append(tb.target_cell)
	for k: KeyEntity in keys:
		cells.append(k.cell)
	for d: DoorEntity in doors:
		cells.append(d.cell)
	if cells.is_empty():
		return [Vector2i.ZERO, map_size]
	var min_c := cells[0]
	var max_c := cells[0]
	for c in cells:
		min_c = Vector2i(mini(min_c.x, c.x), mini(min_c.y, c.y))
		max_c = Vector2i(maxi(max_c.x, c.x), maxi(max_c.y, c.y))
	var result: Array[Vector2i] = [min_c, max_c - min_c + Vector2i.ONE]
	return result


## 确定性贴边：给整层清空后，按"格集"几何写瓦片。
## - blob47（corners+sides 图集：草/墙/机关花）：按 8 邻接规范掩码在瓦片集里找对应瓦
##   （_paint_blob_auto；表中同列多行时取最后一行=机关完成帧行）。
## - 旧 TerrainFloor 等 4 角掩码图集：列号 = 4 角掩码，行号 = frame（floor 单行 frame 恒 0）。
func paint_auto(layer: TileMapLayer, cells: Array, frame: int = -1, randomize_interior_transforms: bool = false) -> void:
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
## - 蓝图地板（EditorGround.tres）与 blob47 地板 = 可走区即实际涂格（所涂即所走）；
## - 旧 16 列地板（TerrainFloor.tres 4 角）保持旧语义：包围盒内空格兜底补矩形地板；
## - 完全没涂格时兜底铺整块地图矩形；
## - skip_2d_paint=true 时（V3 运行期）直接灌入 GridSystem，跳过 2D 瓦片重涂。
func fill_ground_fallback(grid: GridSystem, board_origin: Vector2i, board_size: Vector2i, skip_2d_paint: bool = false) -> void:
	if _ground == null:
		return
	var ts_path: String = _ground.tile_set.resource_path if _ground.tile_set != null else ""
	var legacy_4corner := ts_path.ends_with("TerrainFloor.tres")
	var cells: Array = []
	var cell_set := {}
	for c: Vector2i in _ground.get_used_cells():
		if not cell_set.has(c):
			cell_set[c] = true
			cells.append(c)
	if _obstacles != null:
		for oc: Vector2i in _obstacles.get_used_cells():
			if not cell_set.has(oc):
				cell_set[oc] = true
				cells.append(oc)
	if legacy_4corner or cells.is_empty():
		for y in board_size.y:
			for x in board_size.x:
				var cell := board_origin + Vector2i(x, y)
				if not cell_set.has(cell):
					cell_set[cell] = true
					cells.append(cell)
	if cells.is_empty():
		return
	if skip_2d_paint:
		grid.set_floor_cells(cells)
		return
	paint_auto(_ground, cells, -1, true)
	grid.set_floor_cells(_ground.get_used_cells())


## 阻挡墙 blob47（TerrainWall.tres 就地换源为 47 blob 图集）：用"实际涂格"几何
## 确定性重涂贴边——旧场景按 4 角掩码存的瓦片坐标，运行时自动换成本集 blob 列；
## 仍是 4 角旧墙集（未迁移旧关）则跳过，保持原样。只写给定格、绝不外扩。
func resync_obstacle_blob() -> void:
	if not _is_corners_and_sides(_obstacles):
		return
	var cells: Array = []
	for c: Vector2i in _obstacles.get_used_cells():
		cells.append(c)
	if cells.is_empty():
		return
	paint_auto(_obstacles, cells)
