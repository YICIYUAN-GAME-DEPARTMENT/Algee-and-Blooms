class_name LevelFx
extends RefCounted
## ============================================================================
## LevelFx — 粒子/环境孢子/食物与胜利动画反馈（纯表现层 helper）
## ----------------------------------------------------------------------------
## 职责：
##   · AmbientSpores 环境粒子装配；
##   · 机关占格盛放弹出+孢子、软管延伸、截断消散、食物待机/吞食、胜利终点弹跳；
##   · 一次性粒子爆散与临时 Sprite 的生命周期清理。
## 不负责：
##   · 规则判定/耗时数据（由 Level 读取 LevelState 后传入格集、长度、格中心等）；
##   · 玩家头尾/机关瓦片图层同步（LevelActorView）、剧情提示、遥测评分。
## 边界：只新建临时视觉节点（挂回现有 World）与 Tween/Timer；不新增 UI 控件、不改场景树节点名。
## ============================================================================

const TILE_SOURCE := 0

var _host: Node = null
var _world: Node2D = null
var _player_cells: TileMapLayer = null
var _mechanism_cells_layer: TileMapLayer = null
var _ambient_spores: CPUParticles2D = null


## 注入 Level 节点引用（不改节点树结构；临时节点仍挂在既有 World 下）。
func bind(host: Node, world: Node2D, player_cells: TileMapLayer, mechanism_cells_layer: TileMapLayer) -> void:
	_host = host
	_world = world
	_player_cells = player_cells
	_mechanism_cells_layer = mechanism_cells_layer


func setup_ambient_spores(board_origin: Vector2i, board_size: Vector2i, reduced_motion: bool) -> void:
	if reduced_motion:
		return
	var world := _world
	if _ambient_spores == null:
		_ambient_spores = world.get_node_or_null("AmbientSpores") as CPUParticles2D
	if _ambient_spores == null:
		_ambient_spores = CPUParticles2D.new()
		_ambient_spores.name = "AmbientSpores"
		_ambient_spores.z_index = 3
		world.add_child(_ambient_spores)
	var board_px := Vector2(board_size) * GridMetrics.CELL_PX
	var origin_px := Vector2(board_origin) * GridMetrics.CELL_PX
	_ambient_spores.position = origin_px + board_px * 0.5
	_ambient_spores.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	_ambient_spores.emission_rect_extents = Vector2(maxf(board_px.x * 0.65, 160.0), maxf(board_px.y * 0.65, 160.0))
	_ambient_spores.amount = clampi(int(board_size.x * board_size.y * 0.25), 14, 42)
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


## 盛放反馈：花丛层直接停在 frame=2，为新增占格错峰播放弹出缩放与孢子粒子（支持常规层与 A1 独立层）。
func pop_mech_cells(cells: Array, grow_anim_sec: float, reduced_motion: bool,
		source_layer: TileMapLayer = null,
		particle_start: Color = Color(0.93, 0.48, 0.56, 0.92),
		particle_end: Color = Color(0.98, 0.78, 0.84, 0.0),
		pop_tint: Color = Color(1.25, 0.95, 1.0, 0.0)) -> void:
	if cells.is_empty():
		return
	var target_layer: TileMapLayer = source_layer if source_layer != null else _mechanism_cells_layer
	if target_layer == null or target_layer.tile_set == null:
		return
	var dur: float = maxf(grow_anim_sec, 0.01)
	var src := target_layer.tile_set.get_source(TILE_SOURCE) as TileSetAtlasSource
	var reduced := reduced_motion
	for i in cells.size():
		var c: Vector2i = cells[i]
		var delay := minf(float(i) * 0.02, 0.14)
		var center := GridMetrics.cell_center(c)
		spawn_particle_burst(center, particle_start, particle_end, 7, 0.42, delay)
		if reduced or src == null or src.texture == null:
			continue
		var atlas_coords := target_layer.get_cell_atlas_coords(c)
		if atlas_coords.x < 0:
			continue
		var pop := Sprite2D.new()
		pop.texture = src.texture
		pop.region_enabled = true
		pop.region_rect = Rect2(src.get_tile_texture_region(atlas_coords))
		pop.position = center
		pop.scale = Vector2(0.35, 0.35)
		pop.modulate = pop_tint
		_world.add_child(pop)
		_world.move_child(pop, target_layer.get_index() + 1)
		var tw := pop.create_tween()
		if delay > 0.0:
			tw.tween_interval(delay)
		tw.tween_property(pop, "modulate:a", 0.92, 0.03)
		tw.parallel().tween_property(pop, "scale", Vector2(1.16, 1.16), dur * 0.42).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_property(pop, "scale", Vector2.ONE, dur * 0.38).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(pop, "modulate:a", 0.0, dur * 0.38)
		tw.tween_callback(pop.queue_free)


func spawn_hose_extend_fx(prev_head: Vector2i, _new_head: Vector2i, dir: Vector2i, reduced_motion: bool) -> void:
	if reduced_motion or _player_cells.tile_set == null:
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
	_world.add_child(sp)
	_world.move_child(sp, _player_cells.get_index() + 1)
	var tw := sp.create_tween().set_parallel(true)
	tw.tween_property(sp, "scale", Vector2.ONE, 0.11).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(sp, "modulate", Color(1.0, 1.0, 1.0, 0.0), 0.11).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.chain().tween_callback(sp.queue_free)


func spawn_truncation_fx(prev_trail: Array[Vector2i], new_len: int, head_cell: Vector2i) -> void:
	if prev_trail.size() <= new_len:
		return
	var dropped := prev_trail.slice(new_len)
	var src := _player_cells.tile_set.get_source(TILE_SOURCE) as TileSetAtlasSource
	if src != null and src.texture != null:
		var fx_root := Node2D.new()
		fx_root.z_index = 1
		_world.add_child(fx_root)
		_world.move_child(fx_root, _player_cells.get_index() + 1)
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
	spawn_particle_burst(GridMetrics.cell_center(head_cell), Color(0.40, 0.94, 1.0, 1.0), Color(0.75, 0.98, 1.0, 0.0), 12, 0.28, 0.0)


func spawn_particle_burst(world_pos: Vector2, start_col: Color, end_col: Color, count: int, life: float, delay: float) -> void:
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
	_world.add_child(p)
	if delay <= 0.0:
		p.emitting = true
	var tw := p.create_tween()
	if delay > 0.0:
		tw.tween_interval(delay)
		tw.tween_callback(func() -> void: p.emitting = true)
	tw.tween_interval(life + 0.12)
	tw.tween_callback(p.queue_free)


func start_food_idle_fx(foods: Array, reduced_motion: bool) -> void:
	if reduced_motion:
		return
	for i in foods.size():
		var f: Food = foods[i]
		var sp := f.get_node_or_null("Sprite2D") as Sprite2D
		if sp == null:
			continue
		sp.position = Vector2.ZERO
		var delay := fmod(float(i) * 0.27, 0.9)
		_host.get_tree().create_timer(delay).timeout.connect(func() -> void:
			if not is_instance_valid(sp) or not sp.is_inside_tree():
				return
			var tw: Tween = sp.create_tween().set_loops()
			tw.tween_property(sp, "position:y", -3.5, 0.75).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
			tw.tween_property(sp, "position:y", 0.0, 0.75).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		)


func remove_food_node(foods: Array, cell: Vector2i, reduced_motion: bool) -> void:
	for f: Food in foods:
		if f.cell == cell:
			foods.erase(f)
			spawn_particle_burst(GridMetrics.cell_center(cell), Color(0.42, 0.94, 1.0, 1.0), Color(0.85, 0.98, 1.0, 0.0), 10, 0.36, 0.0)
			if reduced_motion:
				f.queue_free()
				return
			var tw: Tween = f.create_tween()
			tw.tween_property(f, "scale", Vector2(1.35, 1.35), 0.07).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
			tw.parallel().tween_property(f, "position:y", f.position.y - 18.0, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			tw.tween_property(f, "scale", Vector2.ZERO, 0.15).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
			tw.parallel().tween_property(f, "modulate:a", 0.0, 0.15)
			tw.tween_callback(f.queue_free)
			return


## 胜利终点反馈：蓝花粒子爆散 + 终点 Sprite 弹性放大（reduced_motion 只留粒子）。
func play_win_fx(goal: Goal, reduced_motion: bool) -> void:
	if goal == null:
		return
	spawn_particle_burst(GridMetrics.cell_center(goal.cell), Color(0.45, 0.94, 1.0, 1.0), Color(0.88, 0.98, 1.0, 0.0), 18, 0.55, 0.0)
	if not reduced_motion:
		var goal_sp := goal.get_node_or_null("Sprite2D") as Sprite2D
		if goal_sp != null:
			var tw := goal_sp.create_tween().set_parallel(true)
			tw.tween_property(goal_sp, "scale", Vector2(1.26, 1.26), 0.16).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
			tw.tween_property(goal_sp, "modulate", Color(1.45, 1.65, 1.75, 1.0), 0.16)
			tw.chain().tween_property(goal_sp, "scale", Vector2(1.06, 1.06), 0.24).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			tw.parallel().tween_property(goal_sp, "modulate", Color.WHITE, 0.24)


## 凋谢花丛被踩踏时的枯叶/孢子轻爆散反馈（TileMapLayer 切帧的瞬时手感补充）。
func play_wilt_fx(cell: Vector2i, reduced_motion: bool) -> void:
	if reduced_motion:
		return
	spawn_particle_burst(GridMetrics.cell_center(cell), Color(0.56, 0.72, 0.54, 0.9), Color(0.62, 0.54, 0.44, 0.0), 8, 0.34, 0.0)


## 钥匙被拾取时的移除动画与粒子反馈（返回该钥匙颜色供同帧开门粒子复用）。
func remove_key_node(keys: Array, cell: Vector2i, reduced_motion: bool) -> Color:
	for k: KeyEntity in keys:
		if k.cell == cell:
			var col := k.resolved_color()
			keys.erase(k)
			spawn_particle_burst(GridMetrics.cell_center(cell), col, Color(col.r, col.g, col.b, 0.0), 12, 0.38, 0.0)
			if reduced_motion:
				k.queue_free()
				return col
			var tw: Tween = k.create_tween()
			tw.tween_property(k, "scale", Vector2(1.35, 1.35), 0.07).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
			tw.parallel().tween_property(k, "position:y", k.position.y - 20.0, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			tw.tween_property(k, "scale", Vector2.ZERO, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
			tw.parallel().tween_property(k, "modulate:a", 0.0, 0.14)
			tw.tween_callback(k.queue_free)
			return col
	return Color(0.98, 0.82, 0.30, 1.0)


## 门解锁时的光粒爆散反馈。
func play_door_unlock_fx(door_cells: Array[Vector2i], col: Color, reduced_motion: bool) -> void:
	if reduced_motion:
		return
	for c: Vector2i in door_cells:
		spawn_particle_burst(GridMetrics.cell_center(c), col, Color(1.0, 0.98, 0.88, 0.0), 14, 0.44, 0.0)



## 与 LevelActorView._endpoint_col 同口径的端点列（6=E 7=W 8=S 9=N），供软管延伸临时贴图选片。
func _endpoint_col(d: Vector2i) -> Vector2i:
	match d:
		Vector2i.RIGHT: return Vector2i(6, 0)
		Vector2i.LEFT: return Vector2i(7, 0)
		Vector2i.DOWN: return Vector2i(8, 0)
	return Vector2i(9, 0)   # UP
