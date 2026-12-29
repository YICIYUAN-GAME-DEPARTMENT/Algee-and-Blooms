class_name EditorOverlayDraw
extends Node2D
## ============================================================================
## EditorOverlayDraw — F6 关卡编辑器 2D 辅助叠层（仅画辅助线，不画任何瓦片/实体）
## ----------------------------------------------------------------------------
## 职责：绘制无限参考细网格、求解器最优路线、A1 待连线虚线、选中框与悬停格框。
## ============================================================================

const GRID_COL := Color(1.0, 1.0, 1.0, 0.06)

var cam: Camera2D = null
var solver_route := ""
var spawn_cell := Vector2i.ZERO
var has_spawn := false
var hover_cell := Vector2i(-9999, -9999)
var selected_cells: Array[Vector2i] = []
var pending_a1_pad := Vector2i(-9999, -9999)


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

	# 2. Optimal solver route overlay (glowing cyan centerline)
	if not solver_route.is_empty() and has_spawn:
		var pts := PackedVector2Array()
		var cur := spawn_cell
		pts.append(GridMetrics.cell_center(cur))
		for i in range(solver_route.length()):
			match solver_route.substr(i, 1):
				"A": cur += Vector2i.LEFT
				"D": cur += Vector2i.RIGHT
				"W": cur += Vector2i.UP
				"S": cur += Vector2i.DOWN
			pts.append(GridMetrics.cell_center(cur))
		if pts.size() >= 2:
			draw_polyline(pts, Color(0.06, 0.20, 0.24, 0.85), 11.0, true)
			draw_polyline(pts, Color(0.27, 0.85, 0.91, 0.96), 5.5, true)

	# 3. Selected cell / entity outline(s)
	for sc: Vector2i in selected_cells:
		var sr := Rect2(Vector2(sc) * cell_px, Vector2.ONE * cell_px).grow(-2.0)
		draw_rect(sr, Color("#F29E5F"), false, 4.0)

	# 4. Pending A1 rubber-band line
	if pending_a1_pad.x != -9999 and hover_cell.x != -9999:
		draw_dashed_line(GridMetrics.cell_center(pending_a1_pad), GridMetrics.cell_center(hover_cell), Color("#F29E5F"), 4.0, 14.0)

	# 5. Hover cursor rect
	if hover_cell.x != -9999:
		var hr := Rect2(Vector2(hover_cell) * cell_px, Vector2.ONE * cell_px)
		draw_rect(hr, Color(0.95, 0.62, 0.37, 0.92), false, 3.0)
