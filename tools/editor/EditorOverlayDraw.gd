class_name EditorOverlayDraw
extends Node2D
## ============================================================================
## EditorOverlayDraw — F6 关卡编辑器 2D 辅助叠层（仅画辅助线，不画任何瓦片/实体）
## ----------------------------------------------------------------------------
## 职责：
##   · 绘制无限参考细网格、选中框、A1 待连线虚线、悬停格框；
##   · 借用 HintLaneMath 按多遍横向错道 + 渐变色 + 方向箭头 + 截断圈绘制求解路线；
##   · 当 playback_step >= 0 时，叠加对应步数的身体管道、头部光圈、粉花/A1 占格与锁门。
## ============================================================================

const GRID_COL := Color(1.0, 1.0, 1.0, 0.04)
const LANE_SPACING := 8.0
const CORNER_RADIUS := 12.0

const OPT_COL_START := Color(0.24, 0.88, 0.94, 0.95)
const OPT_COL_MID := Color(0.32, 0.62, 0.98, 0.95)
const OPT_COL_END := Color(0.72, 0.45, 0.98, 0.95)

const CHEESE_COL_START := Color(1.00, 0.78, 0.30, 0.96)
const CHEESE_COL_MID := Color(0.98, 0.48, 0.30, 0.96)
const CHEESE_COL_END := Color(0.92, 0.24, 0.36, 0.96)

const CUT_COL := Color(1.00, 0.48, 0.32, 0.95)

var cam: Camera2D = null
var board_snapshot: Dictionary = {}
var solver_route := ""
var solver_route_is_cheese := false
var spawn_cell := Vector2i.ZERO
var has_spawn := false
var hover_cell := Vector2i(-9999, -9999)
var selected_cells: Array[Vector2i] = []
var pending_a1_pad := Vector2i(-9999, -9999)
var timeline: Dictionary = {}
var playback_step := -1


func _draw() -> void:
	var cell_px := float(GridMetrics.CELL_PX)
	# 1. Subtle world-space reference grid covering current camera view
	if cam != null:
		var vp_size := get_viewport_rect().size / maxf(cam.zoom.x, 0.05)
		var min_x := int(floor((cam.position.x - vp_size.x * 0.5) / cell_px)) - 1
		var max_x := int(ceil((cam.position.x + vp_size.x * 0.5) / cell_px)) + 1
		var min_y := int(floor((cam.position.y - vp_size.y * 0.5) / cell_px)) - 1
		var max_y := int(ceil((cam.position.y + vp_size.y * 0.5) / cell_px)) + 1
		var w := 1.0 / maxf(cam.zoom.x, 0.1)
		for x in range(min_x, max_x + 1):
			var px := float(x) * cell_px
			draw_line(Vector2(px, float(min_y) * cell_px), Vector2(px, float(max_y) * cell_px), GRID_COL, w)
		for y in range(min_y, max_y + 1):
			var py := float(y) * cell_px
			draw_line(Vector2(float(min_x) * cell_px, py), Vector2(float(max_x) * cell_px, py), GRID_COL, w)

	# 1.5 Shared worldbuilding botanical board (solid gapped tiles + SVG glyphs)
	if not board_snapshot.is_empty():
		BotanicalMapRenderer.draw_board_world(self, board_snapshot, cell_px, Vector2.ZERO, {
			"show_mech_levels": true,
			"editor_mode": true,
		})

	# 2. Optional active frame snapshot (mech_cells / locked_doors / body trail)
	var frames: Array = timeline.get("frames", [])
	var has_active_frame := playback_step >= 0 and playback_step < frames.size()
	if has_active_frame:
		_draw_frame_footprints(frames[playback_step] as Dictionary, cell_px)

	# 3. Lane-offset gradient route overlay with directional chevrons & cut rings
	if not solver_route.is_empty() and has_spawn:
		_draw_lane_route(cell_px, has_active_frame)

	# 4. Active frame trail & head drawn above route lines for crisp readability
	if has_active_frame:
		_draw_frame_trail(frames[playback_step] as Dictionary, cell_px)

	# 5. Selected cell / entity outline(s)
	for sc: Vector2i in selected_cells:
		var sr := Rect2(Vector2(sc) * cell_px, Vector2.ONE * cell_px).grow(-2.0)
		draw_rect(sr, Color("#F29E5F"), false, 4.0)

	# 6. Pending A1 rubber-band line
	if pending_a1_pad.x != -9999 and hover_cell.x != -9999:
		draw_dashed_line(GridMetrics.cell_center(pending_a1_pad), GridMetrics.cell_center(hover_cell), Color("#F29E5F"), 4.0, 14.0)

	# 7. Hover cursor rect
	if hover_cell.x != -9999:
		var hr := Rect2(Vector2(hover_cell) * cell_px, Vector2.ONE * cell_px)
		draw_rect(hr, Color(0.95, 0.62, 0.37, 0.92), false, 3.0)


func _draw_lane_route(cell_px: float, dimmed: bool) -> void:
	var cells := _decode_cells()
	if cells.size() < 2:
		return
	var origin_off := Vector2.ONE * (cell_px * 0.5)
	var lane := HintLaneMath.build_lane_points_2d(cells, cell_px, LANE_SPACING, CORNER_RADIUS, origin_off)
	var pts: PackedVector2Array = lane.get("points", PackedVector2Array())
	var arcs: PackedFloat32Array = lane.get("arc_lengths", PackedFloat32Array())
	var total := maxf(float(lane.get("total_length", 1.0)), 0.001)
	if pts.size() < 2:
		return

	var alpha_scale := 0.52 if dimmed else 1.0
	var bg_col := Color(0.18, 0.06, 0.06, 0.72 * alpha_scale) if solver_route_is_cheese else Color(0.05, 0.14, 0.20, 0.72 * alpha_scale)
	draw_polyline(pts, bg_col, 9.5, true)

	for i in range(pts.size() - 1):
		var t := clampf((arcs[i] + arcs[i + 1]) * 0.5 / total, 0.0, 1.0)
		var seg_col := _route_gradient(t, solver_route_is_cheese)
		seg_col.a *= alpha_scale
		draw_line(pts[i], pts[i + 1], seg_col, 4.5, true)

	# 沿程方向小箭头
	var step := maxf(cell_px * 1.15, 64.0)
	var s := step * 0.55
	while s < total - cell_px * 0.3:
		var sm := HintLaneMath.sample_at_arc(lane, s)
		var p: Vector2 = sm["pos"]
		var tn: Vector2 = sm["tangent"]
		var rn := Vector2(-tn.y, tn.x)
		var col := _route_gradient(float(sm["t"]), solver_route_is_cheese)
		col.a *= alpha_scale
		var tip := p + tn * 8.5
		var bl := p - tn * 5.0 - rn * 6.0
		var br := p - tn * 5.0 + rn * 6.0
		draw_colored_polygon(PackedVector2Array([bl, tip, br]), col)
		s += step

	# 截断标记环
	var frames: Array = timeline.get("frames", [])
	for raw_f in frames:
		var fd: Dictionary = raw_f
		if bool(fd.get("is_cut", false)):
			var tc: Vector2i = fd.get("cut_target", fd.get("head", Vector2i.ZERO))
			var center := GridMetrics.cell_center(tc)
			draw_arc(center, cell_px * 0.34, 0.0, TAU, 20, Color(CUT_COL.r, CUT_COL.g, CUT_COL.b, 0.88 * alpha_scale), 3.0)


func _draw_frame_footprints(frame: Dictionary, cell_px: float) -> void:
	var mech_cells: Array = frame.get("mech_cells", [])
	for raw_mc in mech_cells:
		var mc := raw_mc as Vector2i
		var mr := Rect2(Vector2(mc) * cell_px, Vector2.ONE * cell_px).grow(-3.0)
		draw_rect(mr, Color(0.95, 0.42, 0.62, 0.36), true)
		draw_rect(mr, Color(0.96, 0.54, 0.72, 0.78), false, 2.0)

	var locked_doors: Array = frame.get("locked_doors", [])
	for raw_dc in locked_doors:
		var dc := raw_dc as Vector2i
		var dr := Rect2(Vector2(dc) * cell_px, Vector2.ONE * cell_px).grow(-5.0)
		draw_rect(dr, Color(0.95, 0.72, 0.28, 0.34), true)
		draw_rect(dr, Color(0.98, 0.82, 0.42, 0.85), false, 2.5)


func _draw_frame_trail(frame: Dictionary, cell_px: float) -> void:
	var trail: Array = frame.get("trail", [])
	if trail.size() >= 2:
		var tpts := PackedVector2Array()
		for raw_c in trail:
			tpts.append(GridMetrics.cell_center(raw_c as Vector2i))
		draw_polyline(tpts, Color(0.06, 0.22, 0.24, 0.82), 20.0, true)
		draw_polyline(tpts, Color(0.32, 0.92, 0.96, 0.86), 13.0, true)
	var head: Vector2i = frame.get("head", Vector2i.ZERO)
	var hc := GridMetrics.cell_center(head)
	draw_circle(hc, cell_px * 0.26, Color(0.94, 1.0, 1.0, 0.92))
	draw_arc(hc, cell_px * 0.29, 0.0, TAU, 24, Color(0.18, 0.86, 0.94, 1.0), 3.5)
	if bool(frame.get("is_cut", false)):
		draw_arc(hc, cell_px * 0.42, 0.0, TAU, 24, CUT_COL, 4.5)


func _decode_cells() -> Array[Vector2i]:
	var frames: Array = timeline.get("frames", [])
	if not frames.is_empty():
		var out: Array[Vector2i] = []
		for raw_f in frames:
			out.append((raw_f as Dictionary).get("head", Vector2i.ZERO) as Vector2i)
		return out
	var cells: Array[Vector2i] = [spawn_cell]
	var cur := spawn_cell
	for i in range(solver_route.length()):
		match solver_route.substr(i, 1):
			"A": cur += Vector2i.LEFT
			"D": cur += Vector2i.RIGHT
			"W": cur += Vector2i.UP
			"S": cur += Vector2i.DOWN
			_: continue
		cells.append(cur)
	return cells


static func _route_gradient(t: float, is_cheese: bool) -> Color:
	var u := clampf(t, 0.0, 1.0)
	if is_cheese:
		return CHEESE_COL_START.lerp(CHEESE_COL_MID, u * 2.0) if u < 0.5 else CHEESE_COL_MID.lerp(CHEESE_COL_END, (u - 0.5) * 2.0)
	return OPT_COL_START.lerp(OPT_COL_MID, u * 2.0) if u < 0.5 else OPT_COL_MID.lerp(OPT_COL_END, (u - 0.5) * 2.0)
