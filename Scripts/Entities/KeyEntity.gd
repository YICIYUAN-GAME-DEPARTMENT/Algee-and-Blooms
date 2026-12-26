@tool
class_name KeyEntity
extends CellEntity
## ============================================================================
## KeyEntity — 机关 C：钥匙实体（独立节点，按 key_id 与 DoorEntity 配对）
## ----------------------------------------------------------------------------
## 规则：
##   · 玩家踏入拾取（一次性）；花丛不会拾取，被花覆盖则玩家不可达；
##   · key_id 决定归属颜色组（非负整数，无数量上限）；同 key_id 可放任意多把钥匙。
## 职责：纯表现与编辑器占位绘制；玩法判定全部在 C# RuleState。
## ============================================================================

const GROUP_PALETTE: Array[Color] = [
	Color(0.98, 0.78, 0.22, 1.0),  # 0: 金黄
	Color(0.32, 0.84, 0.96, 1.0),  # 1: 天青
	Color(0.96, 0.44, 0.46, 1.0),  # 2: 珊瑚红
	Color(0.42, 0.88, 0.56, 1.0),  # 3: 翠绿
	Color(0.76, 0.56, 0.98, 1.0),  # 4: 薰衣草紫
	Color(0.98, 0.58, 0.82, 1.0),  # 5: 玫粉
]

@export_range(0, 999999) var key_id: int = 0:
	set(v):
		key_id = maxi(v, 0)
		queue_redraw()

## 留空（alpha=0）时按 key_id 自动配色；需要定制时可覆写颜色。
@export var custom_color: Color = Color(0.0, 0.0, 0.0, 0.0):
	set(v):
		custom_color = v
		queue_redraw()


static func color_for_key_id(id: int) -> Color:
	var safe_id := maxi(id, 0)
	if safe_id < GROUP_PALETTE.size():
		return GROUP_PALETTE[safe_id]
	# 超出基础色板时使用黄金角步进生成高区分度颜色
	var hue := fposmod(0.12 + float(safe_id) * 0.61803398875, 1.0)
	return Color.from_hsv(hue, 0.68, 0.95, 1.0)


func resolved_color() -> Color:
	return custom_color if custom_color.a > 0.0 else color_for_key_id(key_id)


func _ready() -> void:
	super._ready()
	# 编辑器里 Ground/Obstacles 默认 z_index=0，抬到 1 避免被底图盖住
	z_index = 1 if Engine.is_editor_hint() else 0
	queue_redraw()


func to_spec_dict() -> Dictionary:
	return {
		"cell": cell,
		"key_id": key_id,
	}


func _draw() -> void:
	var sp := get_node_or_null("Sprite2D") as Sprite2D
	if sp != null and sp.texture != null:
		return
	var col := resolved_color()
	var outline := Color(0.14, 0.12, 0.10, 0.92)
	var highlight := Color(1.0, 0.98, 0.90, 0.85)

	# 钥匙环（左侧）
	var bow_center := Vector2(-11.0, 0.0)
	draw_circle(bow_center, 12.5, outline)
	draw_circle(bow_center, 10.0, col)
	draw_circle(bow_center, 4.5, outline)
	draw_arc(bow_center, 7.5, -2.5, -0.8, 8, highlight, 2.0)

	# 钥匙杆与齿（右侧）
	var shaft_rect := Rect2(Vector2(-1.5, -3.5), Vector2(24.0, 7.0))
	draw_rect(shaft_rect.grow(2.0), outline, true)
	draw_rect(shaft_rect, col, true)

	var tooth_a := Rect2(Vector2(11.0, 3.0), Vector2(4.5, 8.5))
	var tooth_b := Rect2(Vector2(17.5, 3.0), Vector2(4.5, 6.0))
	draw_rect(tooth_a.grow(1.8), outline, true)
	draw_rect(tooth_b.grow(1.8), outline, true)
	draw_rect(tooth_a, col, true)
	draw_rect(tooth_b, col, true)

	# 多组钥匙时在底部显示组号角标，方便编辑器与游玩辨认
	if key_id > 0:
		var font := ThemeDB.fallback_font
		if font != null:
			var label := "#%d" % key_id
			var text_pos := Vector2(-14.0, 28.0)
			draw_string_outline(font, text_pos, label, HORIZONTAL_ALIGNMENT_CENTER, 28.0, 12, 3, outline)
			draw_string(font, text_pos, label, HORIZONTAL_ALIGNMENT_CENTER, 28.0, 12, Color.WHITE)
