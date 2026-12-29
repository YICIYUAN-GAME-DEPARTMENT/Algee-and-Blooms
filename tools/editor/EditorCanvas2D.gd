class_name EditorCanvas2D
extends SubViewportContainer
## ============================================================================
## EditorCanvas2D — 蓝图预览视口控制器（单一资产源：真实 TileMapLayer + 真预制体）
## ----------------------------------------------------------------------------
## 职责：
##   · 直接把 EditorLevelDoc 同步到场景树中的 Ground/Obstacles/WiltingBlooms
##     与 EntityRoot（复用 Scenes/Entities/*.tscn 真预制体，与 Godot 编辑器 100% 一致）；
##   · 驱动 BlueprintCam 缩放/平移，将鼠标事件映射至逻辑格坐标处理涂格与实体拖拽；
##   · 仅把辅助线（参考网格、求解路线、选中框、悬停框）交给 RouteLayer 绘制。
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

const SPAWN_SCENE := preload("res://Scenes/Entities/PlayerSpawn.tscn")
const GOAL_SCENE := preload("res://Scenes/Entities/Goal.tscn")
const FOOD_SCENE := preload("res://Scenes/Entities/Food.tscn")
const MECH_SCENE := preload("res://Scenes/Entities/Mechanism.tscn")
const A1_SCENE := preload("res://Scenes/Entities/TriggeredBloomPair.tscn")
const KEY_SCENE := preload("res://Scenes/Entities/Key.tscn")
const DOOR_SCENE := preload("res://Scenes/Entities/Door.tscn")

var doc: EditorLevelDoc = null
var tool_mode: ToolMode = ToolMode.GROUND
var selected: Dictionary = {}
var solver_route := ""
var active_key_id := 0

var _panning := false
var _painting := false
var _paint_erase := false
var _dragging_ent := false
var _drag_undo_pushed := false
var _last_paint_cell := Vector2i(-9999, -9999)
var _hover_cell := Vector2i(-9999, -9999)
var _pending_a1_pad := Vector2i(-9999, -9999)
var _space_held := false

@onready var _vp: SubViewport = $BlueprintViewport
@onready var _cam: Camera2D = $BlueprintViewport/BlueprintCam
@onready var _ground: TileMapLayer = $BlueprintViewport/PreviewWorld/Ground
@onready var _obstacles: TileMapLayer = $BlueprintViewport/PreviewWorld/Obstacles
@onready var _wilting: TileMapLayer = $BlueprintViewport/PreviewWorld/WiltingBlooms
@onready var _entity_root: Node2D = $BlueprintViewport/PreviewWorld/EntityRoot
@onready var _overlay: EditorOverlayDraw = $BlueprintViewport/RouteLayer


func _ready() -> void:
	if _overlay != null:
		_overlay.cam = _cam
		_overlay.queue_redraw()


func set_doc(d: EditorLevelDoc) -> void:
	doc = d
	selected = {}
	_pending_a1_pad = Vector2i(-9999, -9999)
	sync_world()
	fit_view()


func sync_world() -> void:
	if _ground == null or _obstacles == null or _wilting == null or _entity_root == null:
		return
	_ground.clear()
	_obstacles.clear()
	_wilting.clear()
	for ch: Node in _entity_root.get_children():
		_entity_root.remove_child(ch)
		ch.queue_free()
	if doc == null:
		_sync_overlay()
		return

	for k: Variant in doc.ground.keys():
		_ground.set_cell(k as Vector2i, 0, Vector2i.ZERO)
	for k: Variant in doc.obstacles.keys():
		_obstacles.set_cell(k as Vector2i, 0, Vector2i.ZERO)
	for k: Variant in doc.wilting.keys():
		_wilting.set_cell(k as Vector2i, 0, Vector2i.ZERO)

	if doc.has_spawn:
		var sp := SPAWN_SCENE.instantiate() as PlayerSpawn
		sp.cell = doc.spawn_cell
		sp.position = GridMetrics.cell_center(doc.spawn_cell)
		sp.z_index = 3
		_entity_root.add_child(sp)
	if doc.has_goal:
		var gl := GOAL_SCENE.instantiate() as Goal
		gl.cell = doc.goal_cell
		gl.position = GridMetrics.cell_center(doc.goal_cell)
		gl.z_index = 3
		_entity_root.add_child(gl)
	for fc: Vector2i in doc.foods:
		var fn := FOOD_SCENE.instantiate() as Food
		fn.cell = fc
		fn.position = GridMetrics.cell_center(fc)
		fn.z_index = 3
		_entity_root.add_child(fn)
	for md: Dictionary in doc.mechanisms:
		var mn := MECH_SCENE.instantiate() as Mechanism
		mn.blueprint_preview = true
		mn.cell = md["cell"]
		mn.initial_level = int(md.get("initial_level", 0))
		mn.position = GridMetrics.cell_center(md["cell"])
		mn.z_index = 3
		_entity_root.add_child(mn)
		mn.queue_redraw()
	for td: Dictionary in doc.triggered_blooms:
		var tn := A1_SCENE.instantiate() as TriggeredBloomPair
		tn.blueprint_preview = true
		tn.pad_cell = td["pad_cell"]
		tn.target_cell = td["target_cell"]
		tn.bloom_level = int(td.get("bloom_level", 1))
		tn.pair_color = td.get("pair_color", Color(0.95, 0.56, 0.32))
		_entity_root.add_child(tn)
		tn.queue_redraw()
	for kd: Dictionary in doc.keys:
		var kn := KEY_SCENE.instantiate() as KeyEntity
		kn.cell = kd["cell"]
		kn.key_id = int(kd.get("key_id", 0))
		kn.custom_color = kd.get("custom_color", Color(0, 0, 0, 0))
		kn.position = GridMetrics.cell_center(kd["cell"])
		kn.z_index = 3
		_entity_root.add_child(kn)
	for dd: Dictionary in doc.doors:
		var dn := DOOR_SCENE.instantiate() as DoorEntity
		dn.blueprint_preview = true
		dn.cell = dd["cell"]
		dn.key_id = int(dd.get("key_id", 0))
		dn.required_count = int(dd.get("required_count", 1))
		dn.custom_color = dd.get("custom_color", Color(0, 0, 0, 0))
		dn.position = GridMetrics.cell_center(dd["cell"])
		dn.z_index = 3
		_entity_root.add_child(dn)
		dn.queue_redraw()
	_sync_overlay()


func fit_view() -> void:
	if doc == null or _cam == null:
		return
	var b := doc.compute_bounds()
	var origin: Vector2i = b[0]
	var sz: Vector2i = b[1]
	var cell_px := float(GridMetrics.CELL_PX)
	var avail := size if size.x > 100.0 else Vector2(800.0, 640.0)
	var zx := (avail.x - 110.0) / maxf(float(sz.x) * cell_px, 1.0)
	var zy := (avail.y - 110.0) / maxf(float(sz.y) * cell_px, 1.0)
	var z := clampf(minf(zx, zy), 0.22, 1.25)
	_cam.zoom = Vector2(z, z)
	_cam.position = (Vector2(origin) + Vector2(sz) * 0.5) * cell_px
	_sync_overlay()


func set_solver_route(route: String) -> void:
	solver_route = route
	_sync_overlay()


func queue_redraw_view() -> void:
	sync_world()


func _sync_overlay() -> void:
	if _overlay == null:
		return
	_overlay.cam = _cam
	_overlay.solver_route = solver_route
	_overlay.has_spawn = (doc != null and doc.has_spawn)
	_overlay.spawn_cell = doc.spawn_cell if doc != null else Vector2i.ZERO
	_overlay.hover_cell = _hover_cell
	_overlay.pending_a1_pad = _pending_a1_pad
	var sel_cells: Array[Vector2i] = []
	if doc != null and not selected.is_empty():
		var t := str(selected["type"])
		var idx := int(selected["index"])
		match t:
			"spawn":
				if doc.has_spawn: sel_cells.append(doc.spawn_cell)
			"goal":
				if doc.has_goal: sel_cells.append(doc.goal_cell)
			"food":
				if idx < doc.foods.size(): sel_cells.append(doc.foods[idx])
			"mech":
				if idx < doc.mechanisms.size(): sel_cells.append(doc.mechanisms[idx]["cell"])
			"a1":
				if idx < doc.triggered_blooms.size():
					sel_cells.append(doc.triggered_blooms[idx]["pad_cell"])
					sel_cells.append(doc.triggered_blooms[idx]["target_cell"])
			"key":
				if idx < doc.keys.size(): sel_cells.append(doc.keys[idx]["cell"])
			"door":
				if idx < doc.doors.size(): sel_cells.append(doc.doors[idx]["cell"])
	_overlay.selected_cells = sel_cells
	_overlay.queue_redraw()


func _screen_to_cell(local_pos: Vector2) -> Vector2i:
	var vp_size := Vector2(_vp.size) if _vp != null and _vp.size.x > 0 else size
	var scale_ratio := Vector2(vp_size.x / maxf(size.x, 1.0), vp_size.y / maxf(size.y, 1.0))
	var vp_pos := local_pos * scale_ratio
	var world_pos := _cam.position + (vp_pos - vp_size * 0.5) / maxf(_cam.zoom.x, 0.05)
	return GridMetrics.pos_to_cell(world_pos)


func _gui_input(event: InputEvent) -> void:
	if doc == null or _cam == null:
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
				_painting = false; _dragging_ent = false; _drag_undo_pushed = false
				_last_paint_cell = Vector2i(-9999, -9999)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				_on_right_press(cell)
			else:
				_painting = false; _paint_erase = false
				_last_paint_cell = Vector2i(-9999, -9999)
			accept_event()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _panning:
			_cam.position -= mm.relative / maxf(_cam.zoom.x, 0.05)
			_sync_overlay()
			return
		var cell := _screen_to_cell(mm.position)
		if cell != _hover_cell:
			_hover_cell = cell
			if _painting and cell != _last_paint_cell:
				_apply_brush(cell, _paint_erase)
			elif _dragging_ent:
				_drag_selected_to(cell)
			else:
				_sync_overlay()


func _zoom_at(local_pos: Vector2, factor: float) -> void:
	var vp_size := Vector2(_vp.size) if _vp != null and _vp.size.x > 0 else size
	var vp_pos := local_pos * Vector2(vp_size.x / maxf(size.x, 1.0), vp_size.y / maxf(size.y, 1.0))
	var before := _cam.position + (vp_pos - vp_size * 0.5) / maxf(_cam.zoom.x, 0.05)
	var new_z := clampf(_cam.zoom.x * factor, 0.22, 1.8)
	_cam.zoom = Vector2(new_z, new_z)
	_cam.position = before - (vp_pos - vp_size * 0.5) / new_z
	_sync_overlay()


func _on_left_press(cell: Vector2i) -> void:
	_last_paint_cell = cell
	match tool_mode:
		ToolMode.SELECT:
			selected = _hit_entity(cell)
			selection_changed.emit(selected)
			if not selected.is_empty():
				_dragging_ent = true; _drag_undo_pushed = false
			_sync_overlay()
		ToolMode.GROUND, ToolMode.OBSTACLE, ToolMode.WILTING:
			doc.push_undo(); _painting = true; _paint_erase = false
			_apply_brush(cell, false)
		ToolMode.SPAWN:
			doc.push_undo(); doc.has_spawn = true; doc.spawn_cell = cell; doc.ground[cell] = true
			selected = {"type": "spawn", "index": 0}
			_notify_change(true)
		ToolMode.GOAL:
			doc.push_undo(); doc.has_goal = true; doc.goal_cell = cell; doc.ground[cell] = true
			selected = {"type": "goal", "index": 0}
			_notify_change(true)
		ToolMode.FOOD:
			doc.push_undo()
			if not doc.foods.has(cell): doc.foods.append(cell)
			doc.ground[cell] = true
			selected = {"type": "food", "index": doc.foods.find(cell)}
			_notify_change(true)
		ToolMode.MECH:
			doc.push_undo()
			doc.mechanisms.append({"cell": cell, "initial_level": 0})
			doc.ground[cell] = true
			selected = {"type": "mech", "index": doc.mechanisms.size() - 1}
			_notify_change(true)
		ToolMode.A1_PAIR:
			if _pending_a1_pad.x == -9999:
				_pending_a1_pad = cell; _sync_overlay()
			else:
				doc.push_undo()
				var palette := [Color(0.95, 0.56, 0.32), Color(0.72, 0.54, 0.96), Color(0.56, 0.88, 0.42)]
				doc.triggered_blooms.append({
					"pad_cell": _pending_a1_pad, "target_cell": cell, "bloom_level": 1,
					"pair_color": palette[doc.triggered_blooms.size() % palette.size()],
				})
				doc.ground[_pending_a1_pad] = true; doc.ground[cell] = true
				_pending_a1_pad = Vector2i(-9999, -9999)
				selected = {"type": "a1", "index": doc.triggered_blooms.size() - 1}
				_notify_change(true)
		ToolMode.KEY:
			doc.push_undo()
			doc.keys.append({"cell": cell, "key_id": active_key_id, "custom_color": Color(0, 0, 0, 0)})
			doc.ground[cell] = true
			selected = {"type": "key", "index": doc.keys.size() - 1}
			_notify_change(true)
		ToolMode.DOOR:
			doc.push_undo()
			doc.doors.append({"cell": cell, "key_id": active_key_id, "required_count": 1, "custom_color": Color(0, 0, 0, 0)})
			doc.ground[cell] = true
			selected = {"type": "door", "index": doc.doors.size() - 1}
			_notify_change(true)


func _on_right_press(cell: Vector2i) -> void:
	if _pending_a1_pad.x != -9999:
		_pending_a1_pad = Vector2i(-9999, -9999); _sync_overlay(); return
	if tool_mode in [ToolMode.GROUND, ToolMode.OBSTACLE, ToolMode.WILTING]:
		doc.push_undo(); _painting = true; _paint_erase = true
		_apply_brush(cell, true)
		return
	var hit := _hit_entity(cell)
	if not hit.is_empty():
		delete_entity(hit)


func delete_entity(hit: Dictionary) -> void:
	if doc == null or hit.is_empty():
		return
	doc.push_undo()
	var idx := int(hit.get("index", 0))
	match str(hit.get("type", "")):
		"spawn": doc.has_spawn = false
		"goal": doc.has_goal = false
		"food":
			if idx < doc.foods.size(): doc.foods.remove_at(idx)
		"mech":
			if idx < doc.mechanisms.size(): doc.mechanisms.remove_at(idx)
		"a1":
			if idx < doc.triggered_blooms.size(): doc.triggered_blooms.remove_at(idx)
		"key":
			if idx < doc.keys.size(): doc.keys.remove_at(idx)
		"door":
			if idx < doc.doors.size(): doc.doors.remove_at(idx)
	selected = {}
	_notify_change(true)


func _apply_brush(cell: Vector2i, erase: bool) -> void:
	_last_paint_cell = cell
	match tool_mode:
		ToolMode.GROUND:
			if erase:
				doc.ground.erase(cell); doc.obstacles.erase(cell); doc.wilting.erase(cell)
				_ground.erase_cell(cell); _obstacles.erase_cell(cell); _wilting.erase_cell(cell)
			else:
				doc.ground[cell] = true; _ground.set_cell(cell, 0, Vector2i.ZERO)
		ToolMode.OBSTACLE:
			if erase:
				doc.obstacles.erase(cell); _obstacles.erase_cell(cell)
			else:
				doc.ground[cell] = true; doc.obstacles[cell] = true
				_ground.set_cell(cell, 0, Vector2i.ZERO); _obstacles.set_cell(cell, 0, Vector2i.ZERO)
		ToolMode.WILTING:
			if erase:
				doc.wilting.erase(cell); _wilting.erase_cell(cell)
			else:
				doc.ground[cell] = true; doc.wilting[cell] = true
				_ground.set_cell(cell, 0, Vector2i.ZERO); _wilting.set_cell(cell, 0, Vector2i.ZERO)
	doc_modified.emit()
	_sync_overlay()


func _drag_selected_to(cell: Vector2i) -> void:
	if selected.is_empty():
		return
	if not _drag_undo_pushed:
		doc.push_undo(); _drag_undo_pushed = true
	var idx := int(selected["index"])
	match str(selected["type"]):
		"spawn": doc.spawn_cell = cell
		"goal": doc.goal_cell = cell
		"food":
			if idx < doc.foods.size(): doc.foods[idx] = cell
		"mech":
			if idx < doc.mechanisms.size(): doc.mechanisms[idx]["cell"] = cell
		"a1":
			if idx < doc.triggered_blooms.size():
				doc.triggered_blooms[idx]["pad_cell" if str(selected.get("part", "target")) == "pad" else "target_cell"] = cell
		"key":
			if idx < doc.keys.size(): doc.keys[idx]["cell"] = cell
		"door":
			if idx < doc.doors.size(): doc.doors[idx]["cell"] = cell
	doc.ground[cell] = true
	_notify_change(true)


func _notify_change(emit_sel: bool) -> void:
	sync_world()
	if emit_sel:
		selection_changed.emit(selected)
	doc_modified.emit()


func _hit_entity(cell: Vector2i) -> Dictionary:
	if doc.has_spawn and doc.spawn_cell == cell:
		return {"type": "spawn", "index": 0}
	if doc.has_goal and doc.goal_cell == cell:
		return {"type": "goal", "index": 0}
	for i in range(doc.doors.size()):
		if doc.doors[i]["cell"] == cell: return {"type": "door", "index": i}
	for i in range(doc.keys.size()):
		if doc.keys[i]["cell"] == cell: return {"type": "key", "index": i}
	for i in range(doc.triggered_blooms.size()):
		if doc.triggered_blooms[i]["pad_cell"] == cell: return {"type": "a1", "index": i, "part": "pad"}
		if doc.triggered_blooms[i]["target_cell"] == cell: return {"type": "a1", "index": i, "part": "target"}
	for i in range(doc.mechanisms.size()):
		if doc.mechanisms[i]["cell"] == cell: return {"type": "mech", "index": i}
	for i in range(doc.foods.size()):
		if doc.foods[i] == cell: return {"type": "food", "index": i}
	return {}
