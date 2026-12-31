class_name TacticalMinimapView
extends Control
## ============================================================================
## TacticalMinimapView — 右上角极简手账「无文字」导航小地图
## ----------------------------------------------------------------------------
## 交互（零常驻说明文字、零文字按钮）：
##   · 底部细滑条 / 滚轮缩放（0.65×–3.2×），左键拖拽平移，双击左键复位全图；
##   · 左下角斜角拖拽手柄自由调整窗口大小（双击切换紧凑/大窗）；
##   · 悬停读数通过原生 tooltip_text 轻弹；
##   · 逐步回看栏（细滑条 + k/N）严格仅在 Dev/QA 且已产生多步历史时可见。
## ============================================================================

const MIN_ZOOM := 0.65
const MAX_ZOOM := 3.2
const ZOOM_STEP := 1.18
const MIN_PANEL_W := 220.0
const MAX_PANEL_W := 520.0
const MIN_PANEL_H := 220.0
const MAX_PANEL_H := 540.0
const COMPACT_W := 272.0
const COMPACT_H := 296.0
const LARGE_W := 440.0
const LARGE_H := 464.0
const PANEL_RIGHT := -32.0
const PANEL_TOP := 168.0

var _live_snapshot: Dictionary = {}
var _history: Array[Dictionary] = []
var _inspect_index := -1
var _debug_steps_enabled := false

var _zoom := 1.0
var _pan := Vector2.ZERO
var _dragging := false
var _last_drag_pos := Vector2.ZERO
var _hover_cell := Vector2i(-9999, -9999)
var _expanded := false
var _resizing := false
var _resize_start_global := Vector2.ZERO
var _resize_start_left := -304.0
var _resize_start_bottom := 464.0

var _panel: PanelContainer = null
var _panel_top := 104.0
var _highlight_cells: Array[Vector2i] = []
var _zoom_slider: HSlider = null
var _resize_grip: Control = null
var _debug_bar: HBoxContainer = null
var _step_slider: HSlider = null
var _step_label: Label = null


static func build_snapshot(
	grid: GridSystem,
	state: LevelState,
	initial_wilting: Array[Vector2i],
	triggered_pairs: Array,
	keys: Array,
	doors: Array,
	collected_keys: Dictionary = {},
	foods_source: Array = [],
	mech_centers_source: Array[Vector2i] = []
) -> Dictionary:
	var floors: Array[Vector2i] = []
	var obstacles: Array[Vector2i] = []
	var origin := Vector2i.ZERO
	var board_size := Vector2i.ONE
	if grid != null:
		origin = grid.origin
		board_size = Vector2i(maxi(grid.size.x, 1), maxi(grid.size.y, 1))
		for fc_v: Variant in grid.floor_cells.keys():
			floors.append(fc_v as Vector2i)
		for oc_v: Variant in grid.obstacles.keys():
			obstacles.append(oc_v as Vector2i)

	var foods: Array[Vector2i] = []
	for f_item: Variant in foods_source:
		if f_item is Vector2i:
			foods.append(f_item as Vector2i)
		elif f_item != null and is_instance_valid(f_item):
			foods.append(f_item.cell)

	var trail: Array[Vector2i] = []
	var mech_claimed: Array[Vector2i] = []
	var mech_next: Array[Vector2i] = []
	var mech_levels: Array[int] = []
	var wilted_set: Dictionary = {}
	var obs_set: Dictionary = {}
	for oc: Vector2i in obstacles:
		obs_set[oc] = true
	var spawn := Vector2i.ZERO
	var goal := Vector2i.ZERO
	if state != null:
		trail = state.trail.duplicate()
		spawn = state.spawn_cell
		goal = state.goal_cell
		for mc: Vector2i in state.get_claimed_cells():
			if not obs_set.has(mc):
				mech_claimed.append(mc)
		for nc: Vector2i in state.get_next_growth_cells():
			if not obs_set.has(nc):
				mech_next.append(nc)
		for wc: Vector2i in state.get_wilted_cells():
			wilted_set[wc] = true
		mech_levels = state.get_mech_levels()

	var wilt_intact: Array[Vector2i] = []
	var wilt_wilted: Array[Vector2i] = []
	for bc: Vector2i in initial_wilting:
		if wilted_set.has(bc):
			wilt_wilted.append(bc)
		else:
			wilt_intact.append(bc)

	var a1_items: Array = []
	for i in range(triggered_pairs.size()):
		var tb: Variant = triggered_pairs[i]
		var ds: Dictionary = tb if tb is Dictionary else tb.to_spec_dict()
		var trig: bool = state.is_triggered_index(i) if state != null else false
		var preview: Array = state.get_triggered_preview_cells(i) if state != null else []
		var custom_c: Color = ds.get("color", ds.get("pair_color", Color(0, 0, 0, 0)))
		a1_items.append({
			"trigger": ds.get("trigger", Vector2i.ZERO),
			"center": ds.get("center", Vector2i.ZERO),
			"triggered": trig,
			"preview": preview,
			"color": custom_c if custom_c.a > 0.01 else BotanicalMapRenderer.a1_color(i),
		})

	var key_items: Array = []
	for k: Variant in keys:
		var kd: Dictionary = k if k is Dictionary else k.to_spec_dict()
		var kc: Vector2i = kd.get("cell", Vector2i.ZERO)
		if collected_keys.has(kc):
			continue
		var kid := int(kd.get("key_id", 0))
		var custom_c: Color = kd.get("color", kd.get("custom_color", Color(0, 0, 0, 0)))
		key_items.append({
			"cell": kc,
			"key_id": kid,
			"color": custom_c if custom_c.a > 0.01 else BotanicalMapRenderer.key_color(kid),
		})

	var door_items: Array = []
	for i in range(doors.size()):
		var d: Variant = doors[i]
		var dd: Dictionary = d if d is Dictionary else d.to_spec_dict()
		var kid := int(dd.get("key_id", 0))
		var req := state.get_door_required_count(i) if state != null else int(dd.get("required_count", 1))
		var got := state.get_collected_key_count(kid) if state != null else 0
		var unlocked: bool = state.is_door_unlocked(i) if state != null else false
		var custom_c: Color = dd.get("color", dd.get("custom_color", Color(0, 0, 0, 0)))
		door_items.append({
			"cell": dd.get("cell", Vector2i.ZERO),
			"key_id": kid,
			"required_count": maxi(req, 1),
			"collected_count": got,
			"unlocked": unlocked,
			"color": custom_c if custom_c.a > 0.01 else BotanicalMapRenderer.key_color(kid),
		})

	return {
		"origin": origin, "size": board_size,
		"floor": floors, "obstacles": obstacles,
		"has_spawn": true, "spawn": spawn,
		"has_goal": true, "goal": goal,
		"foods": foods, "trail": trail,
		"mech_centers": mech_centers_source.duplicate(), "mech_levels": mech_levels,
		"mech_claimed": mech_claimed, "mech_next": mech_next,
		"wilting_intact": wilt_intact, "wilting_wilted": wilt_wilted,
		"triggered_blooms": a1_items, "keys": key_items, "doors": door_items,
	}


func bind_panel_controls(controls: Dictionary, debug_steps_enabled: bool) -> void:
	_debug_steps_enabled = debug_steps_enabled
	_panel = controls.get("panel") as PanelContainer
	_zoom_slider = controls.get("zoom_slider") as HSlider
	_resize_grip = controls.get("resize_grip") as Control
	_debug_bar = controls.get("debug_bar") as HBoxContainer
	_step_slider = controls.get("step_slider") as HSlider
	_step_label = controls.get("step_label") as Label

	if _zoom_slider != null:
		_zoom_slider.min_value = MIN_ZOOM
		_zoom_slider.max_value = MAX_ZOOM
		_zoom_slider.set_value_no_signal(_zoom)
		_zoom_slider.value_changed.connect(func(v: float) -> void: _set_zoom_exact(v, size * 0.5))

	if _resize_grip != null:
		_resize_grip.mouse_default_cursor_shape = Control.CURSOR_BDIAGSIZE
		_resize_grip.draw.connect(_draw_resize_grip)
		_resize_grip.gui_input.connect(_on_resize_grip_input)
		_resize_grip.queue_redraw()

	if _step_slider != null:
		_step_slider.value_changed.connect(func(v: float) -> void: set_inspect_step(int(roundf(v))))
	_sync_debug_bar()


func update_board(snapshot: Dictionary) -> void:
	push_live_snapshot(snapshot, false)


func push_live_snapshot(snapshot: Dictionary, reset_history: bool = false) -> void:
	_live_snapshot = snapshot
	if _debug_steps_enabled:
		if reset_history:
			_history.clear()
			_inspect_index = -1
		if not snapshot.is_empty():
			var step_count := maxi((snapshot.get("trail", []) as Array).size() - 1, 0)
			if _history.is_empty() or _history.size() <= step_count or reset_history:
				_history.append(snapshot)
			else:
				_history[_history.size() - 1] = snapshot
			_inspect_index = -1
	_sync_debug_bar()
	queue_redraw()


func is_debug_steps_enabled() -> bool:
	return _debug_steps_enabled


func get_zoom() -> float:
	return _zoom


func get_history_count() -> int:
	return _history.size()


func zoom_by(factor: float, pivot: Vector2) -> void:
	_set_zoom_exact(_zoom * factor, pivot)


func _set_zoom_exact(target: float, pivot: Vector2) -> void:
	var old_zoom := _zoom
	_zoom = clampf(target, MIN_ZOOM, MAX_ZOOM)
	var ratio := _zoom / maxf(old_zoom, 0.001)
	var center := size * 0.5
	_pan = (pivot - center) * (1.0 - ratio) + _pan * ratio
	if _zoom_slider != null:
		_zoom_slider.set_value_no_signal(_zoom)
	queue_redraw()


func reset_view() -> void:
	_zoom = 1.0
	_pan = Vector2.ZERO
	if _zoom_slider != null:
		_zoom_slider.set_value_no_signal(1.0)
	queue_redraw()


func set_panel_top(top_y: float) -> void:
	_panel_top = top_y
	if _panel != null:
		var h := clampf(_panel.offset_bottom - _panel.offset_top, MIN_PANEL_H, MAX_PANEL_H)
		_panel.offset_top = _panel_top
		_panel.offset_bottom = _panel_top + h


func get_panel_top() -> float:
	return _panel_top


func set_highlight_cells(cells: Array[Vector2i]) -> void:
	_highlight_cells = cells.duplicate()
	queue_redraw()


func toggle_expanded() -> void:
	_expanded = not _expanded
	if _panel != null:
		var w := LARGE_W if _expanded else COMPACT_W
		var h := LARGE_H if _expanded else COMPACT_H
		_panel.offset_left = PANEL_RIGHT - w
		_panel.offset_top = _panel_top
		_panel.offset_bottom = _panel_top + h
	queue_redraw()


func set_inspect_step(idx: int) -> void:
	if not _debug_steps_enabled or _history.is_empty():
		return
	if idx < 0 or idx >= _history.size() - 1:
		_inspect_index = -1
	else:
		_inspect_index = clampi(idx, 0, _history.size() - 1)
	_sync_debug_bar()
	queue_redraw()


func _effective_inspect_index() -> int:
	return 0 if _history.is_empty() else (_history.size() - 1 if _inspect_index < 0 else _inspect_index)


func _active_snapshot() -> Dictionary:
	if _debug_steps_enabled and _inspect_index >= 0 and _inspect_index < _history.size():
		return _history[_inspect_index]
	return _live_snapshot


func _compute_transform(snapshot: Dictionary) -> Dictionary:
	var bsize: Vector2i = snapshot.get("size", Vector2i.ONE)
	var origin: Vector2i = snapshot.get("origin", Vector2i.ZERO)
	var bw := float(maxi(bsize.x, 1))
	var bh := float(maxi(bsize.y, 1))
	var pad := 10.0
	var avail := Vector2(maxf(size.x - pad * 2.0, 1.0), maxf(size.y - pad * 2.0, 1.0))
	var cell_px := minf(avail.x / bw, avail.y / bh) * _zoom
	var draw_size := Vector2(bw * cell_px, bh * cell_px)
	var board_top_left := (size - draw_size) * 0.5 + _pan
	return {
		"cell_px": cell_px,
		"world_origin_px": board_top_left - Vector2(origin) * cell_px,
	}


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			zoom_by(ZOOM_STEP, mb.position)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			zoom_by(1.0 / ZOOM_STEP, mb.position)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and mb.double_click:
				reset_view()
				_dragging = false
			else:
				_dragging = mb.pressed
				_last_drag_pos = mb.position
			accept_event()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _dragging:
			_pan += mm.position - _last_drag_pos
			_last_drag_pos = mm.position
			tooltip_text = ""
			queue_redraw()
			accept_event()
			return
		_update_hover(mm.position)


func _on_resize_grip_input(event: InputEvent) -> void:
	if _panel == null:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and mb.double_click:
				toggle_expanded()
				_resizing = false
			elif mb.pressed:
				_resizing = true
				_resize_start_global = mb.global_position
				_resize_start_left = _panel.offset_left
				_resize_start_bottom = _panel.offset_bottom
			else:
				_resizing = false
			_resize_grip.accept_event()
	elif event is InputEventMouseMotion and _resizing:
		var mm := event as InputEventMouseMotion
		var delta := mm.global_position - _resize_start_global
		var new_w := clampf(PANEL_RIGHT - (_resize_start_left + delta.x), MIN_PANEL_W, MAX_PANEL_W)
		var new_h := clampf((_resize_start_bottom + delta.y) - _panel_top, MIN_PANEL_H, MAX_PANEL_H)
		_panel.offset_left = PANEL_RIGHT - new_w
		_panel.offset_bottom = _panel_top + new_h
		_resize_grip.accept_event()
		queue_redraw()


func _draw_resize_grip() -> void:
	if _resize_grip == null:
		return
	var col := Color(0.157, 0.188, 0.180, 0.62)
	var h := _resize_grip.size.y
	for i in range(3):
		var o := float(i) * 5.0 + 3.0
		_resize_grip.draw_line(Vector2(2.0, h - o - 6.0), Vector2(o + 6.0, h - 2.0), col, 1.8, true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT:
		_dragging = false
		_hover_cell = Vector2i(-9999, -9999)
		tooltip_text = ""
		queue_redraw()


func _update_hover(pos: Vector2) -> void:
	var snap := _active_snapshot()
	if snap.is_empty():
		return
	var xf := _compute_transform(snap)
	var cell_px := maxf(float(xf["cell_px"]), 1.0)
	var rel := (pos - (xf["world_origin_px"] as Vector2)) / cell_px
	var c := Vector2i(int(floor(rel.x)), int(floor(rel.y)))
	if c != _hover_cell:
		_hover_cell = c
		tooltip_text = BotanicalMapRenderer.describe_cell(snap, c)
		queue_redraw()


func _sync_debug_bar() -> void:
	var show_bar := _debug_steps_enabled and _history.size() > 1
	if _debug_bar != null:
		_debug_bar.visible = show_bar
	if not show_bar:
		return
	var max_idx := _history.size() - 1
	var cur := _effective_inspect_index()
	if _step_slider != null:
		_step_slider.max_value = max_idx
		_step_slider.set_value_no_signal(cur)
	if _step_label != null:
		_step_label.text = "%d/%d" % [cur, max_idx]


func _draw() -> void:
	var bg_sb := StyleBoxFlat.new()
	bg_sb.bg_color = BotanicalMapRenderer.COL_CANVAS_BG
	bg_sb.set_corner_radius_all(10)
	bg_sb.anti_aliasing = true
	draw_style_box(bg_sb, Rect2(Vector2.ZERO, size))
	var snap := _active_snapshot()
	if snap.is_empty():
		return
	var xf := _compute_transform(snap)
	BotanicalMapRenderer.draw_board_world(self, snap, float(xf["cell_px"]), xf["world_origin_px"], {
		"hover_cell": _hover_cell,
		"show_mech_levels": _debug_steps_enabled,
	})
	if not _highlight_cells.is_empty():
		var cpx := float(xf["cell_px"])
		var worig := xf["world_origin_px"] as Vector2
		var col := Color(0.95, 0.62, 0.37, 0.92)
		for hc: Vector2i in _highlight_cells:
			var r := Rect2(worig + Vector2(hc) * cpx + Vector2(1.5, 1.5), Vector2(cpx - 3.0, cpx - 3.0))
			draw_rect(r, col, false, maxf(2.0, cpx * 0.12))
