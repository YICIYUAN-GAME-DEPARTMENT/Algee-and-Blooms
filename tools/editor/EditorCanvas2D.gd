class_name EditorCanvas2D
extends Control
## ============================================================================
## EditorCanvas2D — 可视化关卡编辑器 2D 蓝图画布（涂格/拖拽/范围与解路线叠加）
## ----------------------------------------------------------------------------
## 操作：
##   · 左键/拖动：涂画地板/障碍/凋谢花 B，点放实体，或在「选择/拖拽」模式下拖动实体换格；
##   · 右键：擦除格子或删除光标处实体；
##   · 滚轮缩放，中键（或 Space + 左键）平移画布。
## ============================================================================

signal selection_changed(sel: Dictionary)
signal doc_modified()

enum ToolMode {
	SELECT = 0,
	GROUND = 1,
	OBSTACLE = 2,
	WILTING = 3,
	SPAWN = 4,
	GOAL = 5,
	FOOD = 6,
	MECH = 7,
	A1_PAIR = 8,
	KEY = 9,
	DOOR = 10,
}

const CELL_PX := 56.0
const BG_COL := Color("#1E242B")
const GRID_COL := Color(1.0, 1.0, 1.0, 0.06)
const GROUND_COL := Color("#DDE2DC")
const GROUND_LINE := Color("#9AA69E")
const OBS_COL := Color("#3D4650")
const OBS_HATCH := Color("#55616E")
const WILT_COL := Color("#F5E6D0")

var doc: EditorLevelDoc = null
var tool_mode: ToolMode = ToolMode.GROUND
var selected: Dictionary = {} # {type: String, index: int, part: String}
var solver_route := ""
var active_key_id := 0

var _pan := Vector2(180.0, 110.0)
var _zoom := 1.0
var _panning := false
var _painting := false
var _paint_erase := false
var _dragging_ent := false
var _drag_undo_pushed := false
var _last_paint_cell := Vector2i(-9999, -9999)
var _hover_cell := Vector2i(-9999, -9999)
var _pending_a1_pad := Vector2i(-9999, -9999)
var _space_held := false


func _ready() -> void:
	clip_contents = true
	focus_mode = Control.FOCUS_CLICK
	mouse_filter = Control.MOUSE_FILTER_STOP


func set_doc(d: EditorLevelDoc) -> void:
	doc = d
	selected = {}
	_pending_a1_pad = Vector2i(-9999, -9999)
	fit_view()
	queue_redraw()


func fit_view() -> void:
	if doc == null:
		return
	var b := doc.compute_bounds()
	var origin: Vector2i = b[0]
	var sz: Vector2i = b[1]
	var avail := size if size.x > 100.0 else Vector2(860.0, 620.0)
	var zx := (avail.x - 110.0) / maxf(float(sz.x) * CELL_PX, 1.0)
	var zy := (avail.y - 110.0) / maxf(float(sz.y) * CELL_PX, 1.0)
	_zoom = clampf(minf(zx, zy), 0.35, 1.65)
	var center_cell := Vector2(origin) + Vector2(sz) * 0.5
	_pan = avail * 0.5 - center_cell * CELL_PX * _zoom
	queue_redraw()


func clear_selection() -> void:
	selected = {}
	selection_changed.emit(selected)
	queue_redraw()


func set_solver_route(route: String) -> void:
	solver_route = route
	queue_redraw()


func _screen_to_cell(pos: Vector2) -> Vector2i:
	var local := (pos - _pan) / (CELL_PX * _zoom)
	return Vector2i(int(floor(local.x)), int(floor(local.y)))


func _cell_rect(c: Vector2i) -> Rect2:
	return Rect2(_pan + Vector2(c) * CELL_PX * _zoom, Vector2.ONE * CELL_PX * _zoom)


func _cell_center(c: Vector2i) -> Vector2:
	return _pan + (Vector2(c) + Vector2(0.5, 0.5)) * CELL_PX * _zoom


func _gui_input(event: InputEvent) -> void:
	if doc == null:
		return
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.keycode == KEY_SPACE:
			_space_held = ke.pressed
			accept_event()
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_at(mb.position, 1.12); accept_event(); return
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_at(mb.position, 0.89); accept_event(); return
		if mb.button_index == MOUSE_BUTTON_MIDDLE or (_space_held and mb.button_index == MOUSE_BUTTON_LEFT):
			_panning = mb.pressed; accept_event(); return
		var cell := _screen_to_cell(mb.position)
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				grab_focus()
				_on_left_press(cell)
			else:
				_painting = false
				_dragging_ent = false
				_drag_undo_pushed = false
				_last_paint_cell = Vector2i(-9999, -9999)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				_on_right_press(cell)
			else:
				_painting = false
				_paint_erase = false
				_last_paint_cell = Vector2i(-9999, -9999)
			accept_event()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _panning:
			_pan += mm.relative
			queue_redraw()
			return
		var cell := _screen_to_cell(mm.position)
		if cell != _hover_cell:
			_hover_cell = cell
			if _painting and cell != _last_paint_cell:
				_apply_brush(cell, _paint_erase)
			elif _dragging_ent:
				_drag_selected_to(cell)
			queue_redraw()


func _zoom_at(anchor: Vector2, factor: float) -> void:
	var new_zoom := clampf(_zoom * factor, 0.35, 2.2)
	var before := (anchor - _pan) / _zoom
	_zoom = new_zoom
	_pan = anchor - before * _zoom
	queue_redraw()


func _on_left_press(cell: Vector2i) -> void:
	_last_paint_cell = cell
	match tool_mode:
		ToolMode.SELECT:
			var hit := _hit_entity(cell)
			selected = hit
			selection_changed.emit(selected)
			if not hit.is_empty():
				_dragging_ent = true
				_drag_undo_pushed = false
			queue_redraw()
		ToolMode.GROUND, ToolMode.OBSTACLE, ToolMode.WILTING:
			doc.push_undo()
			_painting = true
			_paint_erase = false
			_apply_brush(cell, false)
		ToolMode.SPAWN:
			doc.push_undo()
			doc.has_spawn = true; doc.spawn_cell = cell; doc.ground[cell] = true
			selected = {"type": "spawn", "index": 0}
			selection_changed.emit(selected); doc_modified.emit(); queue_redraw()
		ToolMode.GOAL:
			doc.push_undo()
			doc.has_goal = true; doc.goal_cell = cell; doc.ground[cell] = true
			selected = {"type": "goal", "index": 0}
			selection_changed.emit(selected); doc_modified.emit(); queue_redraw()
		ToolMode.FOOD:
			doc.push_undo()
			if not doc.foods.has(cell):
				doc.foods.append(cell)
			doc.ground[cell] = true
			selected = {"type": "food", "index": doc.foods.find(cell)}
			selection_changed.emit(selected); doc_modified.emit(); queue_redraw()
		ToolMode.MECH:
			doc.push_undo()
			doc.mechanisms.append({"cell": cell, "initial_level": 0})
			doc.ground[cell] = true
			selected = {"type": "mech", "index": doc.mechanisms.size() - 1}
			selection_changed.emit(selected); doc_modified.emit(); queue_redraw()
		ToolMode.A1_PAIR:
			if _pending_a1_pad.x == -9999:
				_pending_a1_pad = cell
				queue_redraw()
			else:
				doc.push_undo()
				var palette := [Color(0.95, 0.56, 0.32), Color(0.72, 0.54, 0.96), Color(0.56, 0.88, 0.42)]
				doc.triggered_blooms.append({
					"pad_cell": _pending_a1_pad,
					"target_cell": cell,
					"bloom_level": 1,
					"pair_color": palette[doc.triggered_blooms.size() % palette.size()],
				})
				doc.ground[_pending_a1_pad] = true
				doc.ground[cell] = true
				_pending_a1_pad = Vector2i(-9999, -9999)
				selected = {"type": "a1", "index": doc.triggered_blooms.size() - 1}
				selection_changed.emit(selected); doc_modified.emit(); queue_redraw()
		ToolMode.KEY:
			doc.push_undo()
			doc.keys.append({"cell": cell, "key_id": active_key_id, "custom_color": Color(0, 0, 0, 0)})
			doc.ground[cell] = true
			selected = {"type": "key", "index": doc.keys.size() - 1}
			selection_changed.emit(selected); doc_modified.emit(); queue_redraw()
		ToolMode.DOOR:
			doc.push_undo()
			doc.doors.append({"cell": cell, "key_id": active_key_id, "required_count": 1, "custom_color": Color(0, 0, 0, 0)})
			doc.ground[cell] = true
			selected = {"type": "door", "index": doc.doors.size() - 1}
			selection_changed.emit(selected); doc_modified.emit(); queue_redraw()


func _on_right_press(cell: Vector2i) -> void:
	if _pending_a1_pad.x != -9999:
		_pending_a1_pad = Vector2i(-9999, -9999)
		queue_redraw()
		return
	if tool_mode in [ToolMode.GROUND, ToolMode.OBSTACLE, ToolMode.WILTING]:
		doc.push_undo()
		_painting = true
		_paint_erase = true
		_apply_brush(cell, true)
		return
	var hit := _hit_entity(cell)
	if not hit.is_empty():
		delete_entity(hit)


func delete_entity(hit: Dictionary) -> void:
	if doc == null or hit.is_empty():
		return
	doc.push_undo()
	var t := str(hit.get("type", ""))
	var idx := int(hit.get("index", 0))
	match t:
		"spawn": doc.has_spawn = false
		"goal": doc.has_goal = false
		"food":
			if idx >= 0 and idx < doc.foods.size(): doc.foods.remove_at(idx)
		"mech":
			if idx >= 0 and idx < doc.mechanisms.size(): doc.mechanisms.remove_at(idx)
		"a1":
			if idx >= 0 and idx < doc.triggered_blooms.size(): doc.triggered_blooms.remove_at(idx)
		"key":
			if idx >= 0 and idx < doc.keys.size(): doc.keys.remove_at(idx)
		"door":
			if idx >= 0 and idx < doc.doors.size(): doc.doors.remove_at(idx)
	selected = {}
	selection_changed.emit(selected)
	doc_modified.emit()
	queue_redraw()


func _apply_brush(cell: Vector2i, erase: bool) -> void:
	_last_paint_cell = cell
	match tool_mode:
		ToolMode.GROUND:
			if erase:
				doc.ground.erase(cell)
				doc.obstacles.erase(cell)
				doc.wilting.erase(cell)
			else:
				doc.ground[cell] = true
		ToolMode.OBSTACLE:
			if erase:
				doc.obstacles.erase(cell)
			else:
				doc.ground[cell] = true
				doc.obstacles[cell] = true
		ToolMode.WILTING:
			if erase:
				doc.wilting.erase(cell)
			else:
				doc.ground[cell] = true
				doc.wilting[cell] = true
	doc_modified.emit()
	queue_redraw()


func _drag_selected_to(cell: Vector2i) -> void:
	if selected.is_empty():
		return
	if not _drag_undo_pushed:
		doc.push_undo()
		_drag_undo_pushed = true
	var t := str(selected["type"])
	var idx := int(selected["index"])
	match t:
		"spawn": doc.spawn_cell = cell
		"goal": doc.goal_cell = cell
		"food":
			if idx < doc.foods.size(): doc.foods[idx] = cell
		"mech":
			if idx < doc.mechanisms.size(): doc.mechanisms[idx]["cell"] = cell
		"a1":
			if idx < doc.triggered_blooms.size():
				if str(selected.get("part", "target")) == "pad":
					doc.triggered_blooms[idx]["pad_cell"] = cell
				else:
					doc.triggered_blooms[idx]["target_cell"] = cell
		"key":
			if idx < doc.keys.size(): doc.keys[idx]["cell"] = cell
		"door":
			if idx < doc.doors.size(): doc.doors[idx]["cell"] = cell
	doc.ground[cell] = true
	selection_changed.emit(selected)
	doc_modified.emit()


func _hit_entity(cell: Vector2i) -> Dictionary:
	if doc.has_spawn and doc.spawn_cell == cell:
		return {"type": "spawn", "index": 0}
	if doc.has_goal and doc.goal_cell == cell:
		return {"type": "goal", "index": 0}
	for i in range(doc.doors.size()):
		if doc.doors[i]["cell"] == cell:
			return {"type": "door", "index": i}
	for i in range(doc.keys.size()):
		if doc.keys[i]["cell"] == cell:
			return {"type": "key", "index": i}
	for i in range(doc.triggered_blooms.size()):
		if doc.triggered_blooms[i]["pad_cell"] == cell:
			return {"type": "a1", "index": i, "part": "pad"}
		if doc.triggered_blooms[i]["target_cell"] == cell:
			return {"type": "a1", "index": i, "part": "target"}
	for i in range(doc.mechanisms.size()):
		if doc.mechanisms[i]["cell"] == cell:
			return {"type": "mech", "index": i}
	for i in range(doc.foods.size()):
		if doc.foods[i] == cell:
			return {"type": "food", "index": i}
	return {}


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG_COL, true)
	if doc == null:
		return
	var step := CELL_PX * _zoom
	# Background reference grid
	var min_x := int(floor(-_pan.x / step)) - 1
	var max_x := int(ceil((size.x - _pan.x) / step)) + 1
	var min_y := int(floor(-_pan.y / step)) - 1
	var max_y := int(ceil((size.y - _pan.y) / step)) + 1
	for x in range(min_x, max_x + 1):
		var px := _pan.x + float(x) * step
		draw_line(Vector2(px, 0.0), Vector2(px, size.y), GRID_COL, 1.0)
	for y in range(min_y, max_y + 1):
		var py := _pan.y + float(y) * step
		draw_line(Vector2(0.0, py), Vector2(size.x, py), GRID_COL, 1.0)

	# 1. Ground, Obstacles, Wilting tiles
	for k: Variant in doc.ground.keys():
		var r := _cell_rect(k as Vector2i)
		draw_rect(r, GROUND_COL, true)
		draw_rect(r, GROUND_LINE, false, 1.2)
	for k: Variant in doc.obstacles.keys():
		var r := _cell_rect(k as Vector2i)
		draw_rect(r, OBS_COL, true)
		draw_line(r.position + Vector2(3, r.size.y - 3), r.end - Vector2(3, 3) - Vector2(0, r.size.y - 6), OBS_HATCH, 2.0)
		draw_line(r.position + Vector2(r.size.x * 0.45, 3), r.position + Vector2(3, r.size.y * 0.45), OBS_HATCH, 2.0)
		draw_line(r.end - Vector2(r.size.x * 0.45, 3), r.end - Vector2(3, r.size.y * 0.45), OBS_HATCH, 2.0)
		draw_rect(r, Color("#232A31"), false, 2.0)
	var font := ThemeDB.fallback_font
	for k: Variant in doc.wilting.keys():
		var r := _cell_rect(k as Vector2i).grow(-2.5 * _zoom)
		draw_rect(r, WILT_COL, true)
		draw_rect(r, Color("#8D7B5E"), false, 2.0)
		if font != null:
			draw_string(font, r.position + Vector2(0, r.size.y * 0.68), "B", HORIZONTAL_ALIGNMENT_CENTER, r.size.x, int(clampf(18.0 * _zoom, 10.0, 24.0)), Color("#5A4E3B"))

	# 2. A1 links & previews
	for i in range(doc.triggered_blooms.size()):
		var tb: Dictionary = doc.triggered_blooms[i]
		var pc: Color = tb.get("pair_color", Color(0.95, 0.56, 0.32))
		var p_pos := _cell_center(tb["pad_cell"])
		var t_pos := _cell_center(tb["target_cell"])
		draw_dashed_line(p_pos, t_pos, Color(pc.r, pc.g, pc.b, 0.85), 2.5, 8.0)
		if not selected.is_empty() and str(selected["type"]) == "a1" and int(selected["index"]) == i:
			var lv := int(tb.get("bloom_level", 1))
			for dy in range(-lv, lv + 1):
				for dx in range(-lv, lv + 1):
					if absi(dx) + absi(dy) <= lv:
						var mr := _cell_rect((tb["target_cell"] as Vector2i) + Vector2i(dx, dy)).grow(-2)
						draw_rect(mr, Color(pc.r, pc.g, pc.b, 0.16), true)
		draw_circle(p_pos, step * 0.28, Color("#28302E"))
		draw_circle(p_pos, step * 0.22, pc)
		draw_circle(t_pos, step * 0.34, Color("#28302E"))
		draw_circle(t_pos, step * 0.27, pc)
		if font != null:
			draw_string(font, t_pos + Vector2(-step * 0.3, 5), "A%d" % int(tb.get("bloom_level", 1)), HORIZONTAL_ALIGNMENT_CENTER, step * 0.6, int(clampf(13.0 * _zoom, 9.0, 18.0)), Color.WHITE)

	# 2.5 Optimal solver route overlay (drawn under S/E/+L icons so text stays razor-sharp)
	if not solver_route.is_empty() and doc.has_spawn:
		var pts := PackedVector2Array()
		var cur := doc.spawn_cell
		pts.append(_cell_center(cur))
		for i in range(solver_route.length()):
			match solver_route.substr(i, 1):
				"A": cur += Vector2i.LEFT
				"D": cur += Vector2i.RIGHT
				"W": cur += Vector2i.UP
				"S": cur += Vector2i.DOWN
			pts.append(_cell_center(cur))
		if pts.size() >= 2:
			draw_polyline(pts, Color(0.08, 0.22, 0.26, 0.80), 7.0 * _zoom, true)
			draw_polyline(pts, Color(0.27, 0.85, 0.91, 0.95), 3.6 * _zoom, true)

	# 3. Entities
	var fs := int(clampf(18.0 * _zoom, 10.0, 26.0))
	for fc: Vector2i in doc.foods:
		var cp := _cell_center(fc)
		draw_circle(cp, step * 0.26, Color("#28302E"))
		draw_circle(cp, step * 0.21, Color("#45D8E8"))
		if font != null:
			draw_string(font, cp + Vector2(-step * 0.3, fs * 0.35), "+L", HORIZONTAL_ALIGNMENT_CENTER, step * 0.6, int(fs * 0.72), Color("#1A2220"))
	for i in range(doc.mechanisms.size()):
		var md: Dictionary = doc.mechanisms[i]
		var mc: Vector2i = md["cell"]
		var cp := _cell_center(mc)
		var lv := int(md.get("initial_level", 0))
		var poly := PackedVector2Array([cp + Vector2(0, -step * 0.36), cp + Vector2(step * 0.36, 0), cp + Vector2(0, step * 0.36), cp + Vector2(-step * 0.36, 0)])
		draw_colored_polygon(poly, Color("#F0928E") if lv >= 0 else Color("#5F8DC7"))
		draw_polyline(PackedVector2Array([poly[0], poly[1], poly[2], poly[3], poly[0]]), Color("#28302E"), 2.5)
		if font != null:
			draw_string(font, cp + Vector2(-step * 0.35, fs * 0.34), str(lv), HORIZONTAL_ALIGNMENT_CENTER, step * 0.7, int(fs * 0.85), Color("#1D2220"))
	for kd: Dictionary in doc.keys:
		var col: Color = kd["custom_color"] if (kd["custom_color"] as Color).a > 0.0 else KeyEntity.color_for_key_id(int(kd["key_id"]))
		var cp := _cell_center(kd["cell"])
		draw_circle(cp, step * 0.27, Color("#28302E"))
		draw_circle(cp, step * 0.21, col)
		if font != null:
			draw_string(font, cp + Vector2(-step * 0.3, fs * 0.34), "K%d" % int(kd["key_id"]), HORIZONTAL_ALIGNMENT_CENTER, step * 0.6, int(fs * 0.68), Color("#141818"))
	for dd: Dictionary in doc.doors:
		var col: Color = dd["custom_color"] if (dd["custom_color"] as Color).a > 0.0 else KeyEntity.color_for_key_id(int(dd["key_id"]))
		var r := _cell_rect(dd["cell"]).grow(-4.0 * _zoom)
		draw_rect(r, col.darkened(0.45), true)
		draw_rect(r, col, false, 3.0)
		if font != null:
			var rq := int(dd["required_count"])
			var lb := "D%d:%s" % [int(dd["key_id"]), "ALL" if rq == 0 else str(rq)]
			draw_string(font, r.position + Vector2(0, r.size.y * 0.65), lb, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, int(clampf(11.0 * _zoom, 8.0, 15.0)), Color.WHITE)
	if doc.has_spawn:
		var r := _cell_rect(doc.spawn_cell).grow(-5.0 * _zoom)
		draw_rect(r, Color("#28302E"), true)
		draw_rect(r, Color("#45D8E8"), false, 3.0)
		if font != null:
			draw_string(font, r.position + Vector2(0, r.size.y * 0.72), "S", HORIZONTAL_ALIGNMENT_CENTER, r.size.x, fs, Color("#45D8E8"))
	if doc.has_goal:
		var cp := _cell_center(doc.goal_cell)
		draw_circle(cp, step * 0.36, Color("#45D8E8"))
		draw_circle(cp, step * 0.22, Color("#D95536"))
		if font != null:
			draw_string(font, cp + Vector2(-step * 0.3, fs * 0.34), "E", HORIZONTAL_ALIGNMENT_CENTER, step * 0.6, fs, Color.WHITE)

	# 5. Pending A1 preview & hover cursor
	if _pending_a1_pad.x != -9999:
		draw_dashed_line(_cell_center(_pending_a1_pad), _cell_center(_hover_cell), Color("#F29E5F"), 2.5, 6.0)
	if _hover_cell.x != -9999:
		draw_rect(_cell_rect(_hover_cell), Color("#F29E5F"), false, 2.0)
