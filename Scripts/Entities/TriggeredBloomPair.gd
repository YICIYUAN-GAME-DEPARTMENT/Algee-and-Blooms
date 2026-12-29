@tool
class_name TriggeredBloomPair
extends Node2D
## ============================================================================
## TriggeredBloomPair — 机关 A1：一次性触发绽放花（二级组合预制体）
## ----------------------------------------------------------------------------
## 结构：
##   TriggeredBloomPair（根节点：导出 bloom_level / pair_color / pad_cell / target_cell）
##   ├─ Pad    （触发踏板；勾选 Editable Children 可直接拖动对齐格子，或改 pad_cell）
##   └─ Target （目标花核；勾选 Editable Children 可直接拖动对齐格子，或改 target_cell）
## 职责：纯表现与编辑器预览（绘制配对引导线 + 八边形绽放范围预览）；
##       玩法判定全部在 C# RuleState。
## ============================================================================

@export_range(0, 4) var bloom_level: int = 1:
	set(v):
		bloom_level = clampi(v, 0, 4)
		queue_redraw()

@export var pair_color: Color = Color(0.95, 0.56, 0.32, 1.0):
	set(v):
		pair_color = v
		queue_redraw()

@export var pad_cell: Vector2i = Vector2i.ZERO:
	set(v):
		pad_cell = v
		_sync_children_to_cells()
		queue_redraw()

@export var target_cell: Vector2i = Vector2i(3, 0):
	set(v):
		target_cell = v
		_sync_children_to_cells()
		queue_redraw()

var blueprint_preview := false
var _triggered := false
var _runtime_preview_cells: Array[Vector2i] = []
var _last_root_pos := Vector2.ZERO
var _last_pad_pos := Vector2(-999999, -999999)
var _last_target_pos := Vector2(-999999, -999999)


func _ready() -> void:
	# 编辑器里 Ground/Obstacles/Bg 默认 z_index=0，抬到 1 避免被底图盖住；
	# 运行时 LevelActorView 会把地板与障碍降到 -1，这里切回 -1 让它贴地并在玩家/绽放花下方。
	z_index = 2 if (Engine.is_editor_hint() or blueprint_preview) else -1
	_sync_children_to_cells()
	_last_root_pos = position
	if Engine.is_editor_hint():
		set_process(true)
	queue_redraw()


func _process(_delta: float) -> void:
	if not Engine.is_editor_hint():
		return
	var pad := get_node_or_null("Pad") as Node2D
	var target := get_node_or_null("Target") as Node2D
	# 如果作者整体拖动根节点，按格偏移同步平移 Pad 与 Target，并把根节点归零保持坐标干净
	if position != _last_root_pos:
		var delta_cell := GridMetrics.pos_to_cell(position) - GridMetrics.pos_to_cell(_last_root_pos)
		if delta_cell != Vector2i.ZERO:
			pad_cell += delta_cell
			target_cell += delta_cell
		position = Vector2.ZERO
		_last_root_pos = Vector2.ZERO
		_sync_children_to_cells()
		queue_redraw()
		return
	var changed := false
	if pad != null and pad.position != _last_pad_pos:
		pad_cell = GridMetrics.pos_to_cell(pad.position)
		pad.position = GridMetrics.cell_center(pad_cell)
		_last_pad_pos = pad.position
		changed = true
	if target != null and target.position != _last_target_pos:
		target_cell = GridMetrics.pos_to_cell(target.position)
		target.position = GridMetrics.cell_center(target_cell)
		_last_target_pos = target.position
		changed = true
	if changed:
		queue_redraw()


func is_triggered() -> bool:
	return _triggered


func set_triggered(triggered: bool) -> void:
	_triggered = triggered
	queue_redraw()


func set_runtime_preview_cells(cells: Array[Vector2i]) -> void:
	_runtime_preview_cells = cells.duplicate()
	queue_redraw()


func to_spec_dict() -> Dictionary:
	return {
		"trigger": pad_cell,
		"center": target_cell,
		"level": bloom_level,
	}


func _sync_children_to_cells() -> void:
	if not is_inside_tree() and not Engine.is_editor_hint():
		return
	var pad := get_node_or_null("Pad") as Node2D
	if pad != null:
		pad.position = GridMetrics.cell_center(pad_cell)
		_last_pad_pos = pad.position
	var target := get_node_or_null("Target") as Node2D
	if target != null:
		target.position = GridMetrics.cell_center(target_cell)
		_last_target_pos = target.position


func _draw() -> void:
	var pad_pos := GridMetrics.cell_center(pad_cell)
	var target_pos := GridMetrics.cell_center(target_cell)
	var half := GridMetrics.CELL_PX * 0.5

	if not _triggered:
		# 1. 预览目标绽放范围（编辑器按八边形公式；运行时按 RuleState 返回的有效地板格）
		var preview_cells: Array[Vector2i] = _get_preview_cells()
		var fill_col := Color(pair_color.r, pair_color.g, pair_color.b, 0.16)
		var border_col := Color(pair_color.r, pair_color.g, pair_color.b, 0.52)
		var inset := 6.0
		for c: Vector2i in preview_cells:
			var center := GridMetrics.cell_center(c)
			var rect := Rect2(center - Vector2(half - inset, half - inset),
					Vector2((half - inset) * 2.0, (half - inset) * 2.0))
			draw_rect(rect, fill_col, true)
			draw_rect(rect, border_col, false, 2.0)

		# 2. 踏板 ↔ 目标花核引导虚线
		if pad_cell != target_cell:
			draw_dashed_line(pad_pos, target_pos, Color(pair_color.r, pair_color.g, pair_color.b, 0.62), 3.0, 10.0)

	# 3. 占位绘制（当 Sprite2D 未挂贴图时生效，方便前期直接搭关验证手感）
	var pad_sp := get_node_or_null("Pad/Sprite2D") as Sprite2D
	if pad_sp == null or pad_sp.texture == null:
		_draw_pad_placeholder(pad_pos)

	var target_sp := get_node_or_null("Target/Sprite2D") as Sprite2D
	if target_sp == null or target_sp.texture == null:
		_draw_target_placeholder(target_pos)


func _draw_pad_placeholder(center: Vector2) -> void:
	var r := 24.0
	var pts := PackedVector2Array([
		center + Vector2(0, -r),
		center + Vector2(r, 0),
		center + Vector2(0, r),
		center + Vector2(-r, 0),
	])
	if _triggered:
		draw_colored_polygon(pts, Color(0.45, 0.44, 0.42, 0.42))
		draw_polyline(pts + PackedVector2Array([pts[0]]), Color(0.65, 0.63, 0.60, 0.55), 2.0)
	else:
		draw_colored_polygon(pts, Color(pair_color.r, pair_color.g, pair_color.b, 0.34))
		draw_polyline(pts + PackedVector2Array([pts[0]]), pair_color, 3.0)
		draw_circle(center, 7.5, pair_color)


func _draw_target_placeholder(center: Vector2) -> void:
	if _triggered:
		draw_circle(center, 14.0, Color(pair_color.r, pair_color.g, pair_color.b, 0.45))
		return
	draw_circle(center, 20.0, Color(pair_color.r, pair_color.g, pair_color.b, 0.30))
	draw_arc(center, 20.0, 0.0, TAU, 24, pair_color, 2.5)
	draw_circle(center, 6.0, Color(1.0, 0.96, 0.86, 0.92))
	# 用外圈小点直观标出绽放等级（1..4）
	var pips := maxi(bloom_level, 0)
	for i in pips:
		var ang := -PI * 0.5 + TAU * float(i) / float(maxi(pips, 1))
		draw_circle(center + Vector2(cos(ang), sin(ang)) * 13.0, 3.0, pair_color)


func _get_preview_cells() -> Array[Vector2i]:
	if not Engine.is_editor_hint() and not _runtime_preview_cells.is_empty():
		return _runtime_preview_cells
	var out: Array[Vector2i] = []
	@warning_ignore("integer_division")
	var k := (bloom_level + 1) / 2
	for dy in range(-k, k + 1):
		for dx in range(-k, k + 1):
			var d1 := absi(dx) + absi(dy)
			var d_inf := maxi(absi(dx), absi(dy))
			var cover_lv := maxi(0, maxi(2 * d1 - 2, 2 * d_inf - 1))
			if cover_lv <= bloom_level:
				out.append(target_cell + Vector2i(dx, dy))
	return out
