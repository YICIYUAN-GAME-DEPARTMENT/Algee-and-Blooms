class_name RatingWarningGlyphs
extends Control
## ============================================================================
## RatingWarningGlyphs — 3 枚矢量警告三角标识（替代 ⚠️ emoji，零缺字风险）
## ============================================================================

@export var icon_color: Color = Color(0.90, 0.62, 0.22, 1.0)
@export var stroke_color: Color = Color(0.19, 0.24, 0.22, 0.92)
@export var glyph_count: int = 3

var _phase := 0.0


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_phase += delta * 3.4
	queue_redraw()


func _draw() -> void:
	if glyph_count <= 0:
		return
	var w := size.x
	var h := size.y
	var tri_h := clampf(minf(h * 0.72, (w / float(glyph_count)) * 0.78), 14.0, 28.0)
	var tri_w := tri_h * 1.12
	var gap := (w - tri_w * float(glyph_count)) / float(glyph_count + 1)
	var cy := h * 0.52

	for i in glyph_count:
		var pulse := 0.86 + 0.14 * sin(_phase - float(i) * 0.65)
		var cx := gap + tri_w * 0.5 + float(i) * (tri_w + gap)
		var top := Vector2(cx, cy - tri_h * 0.50)
		var bl := Vector2(cx - tri_w * 0.50, cy + tri_h * 0.44)
		var br := Vector2(cx + tri_w * 0.50, cy + tri_h * 0.44)
		var pts := PackedVector2Array([top, br, bl])
		var fill := Color(icon_color.r, icon_color.g, icon_color.b, icon_color.a * pulse)
		draw_colored_polygon(pts, fill)
		draw_polyline(PackedVector2Array([top, br, bl, top]), stroke_color, 1.8, true)

		# 居中叹号
		var bar_top := Vector2(cx, cy - tri_h * 0.14)
		var bar_bot := Vector2(cx, cy + tri_h * 0.16)
		draw_line(bar_top, bar_bot, stroke_color, 2.2, true)
		draw_circle(Vector2(cx, cy + tri_h * 0.29), 1.45, stroke_color)
