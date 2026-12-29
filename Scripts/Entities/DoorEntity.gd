@tool
class_name DoorEntity
extends CellEntity
## ============================================================================
## DoorEntity — 机关 C：门实体（独立节点，按 key_id + required_count 与钥匙配对）
## ----------------------------------------------------------------------------
## 规则：
##   · required_count = 1（默认）：拾取 1 把同 key_id 钥匙即解锁（支持 1对1 / 1对多）；
##   · required_count = N（>1）：需累计拾取 N 把同 key_id 钥匙才解锁（多钥匙大门 / 阶梯门）；
##   · required_count = 0（快捷）：自动匹配本关该 key_id 的全部钥匙（至少 1 把）；
##   · 锁定时阻挡玩家、常规生长花与机关 A1；解锁后变为普通可走地板。
## 职责：纯表现与编辑器占位绘制；玩法判定全部在 C# RuleState。
## ============================================================================

@export_range(0, 999999) var key_id: int = 0:
	set(v):
		key_id = maxi(v, 0)
		queue_redraw()

## 需要拾取多少把同 key_id 钥匙才能开门；0 = 自动要求本关该 key_id 的全部钥匙（至少 1 把）。
@export_range(0, 999999) var required_count: int = 1:
	set(v):
		required_count = maxi(v, 0)
		if Engine.is_editor_hint() or blueprint_preview:
			_resolved_required = required_count
		queue_redraw()

## 留空（alpha=0）时按 key_id 自动配色；需要定制时可覆写颜色。
@export var custom_color: Color = Color(0.0, 0.0, 0.0, 0.0):
	set(v):
		custom_color = v
		queue_redraw()

var blueprint_preview := false
var _collected: int = 0
var _resolved_required: int = 1
var _unlocked: bool = false


func resolved_color() -> Color:
	return custom_color if custom_color.a > 0.0 else KeyEntity.color_for_key_id(key_id)


func _ready() -> void:
	super._ready()
	_resolved_required = maxi(required_count, 1)
	# 编辑器里 Ground/Obstacles 默认 z_index=0，抬到 1 避免被底图盖住
	z_index = 2 if (Engine.is_editor_hint() or blueprint_preview) else 0
	queue_redraw()


func is_unlocked() -> bool:
	return _unlocked


func set_door_state(collected: int, required: int, unlocked: bool) -> void:
	_collected = maxi(collected, 0)
	_resolved_required = maxi(required, 1)
	_unlocked = unlocked
	var sp := get_node_or_null("Sprite2D") as Sprite2D
	if sp != null and sp.texture != null:
		sp.modulate = Color(1.0, 1.0, 1.0, 0.25) if _unlocked else Color.WHITE
	queue_redraw()


func to_spec_dict() -> Dictionary:
	return {
		"cell": cell,
		"key_id": key_id,
		"required_count": required_count,
	}


func _draw() -> void:
	var col := resolved_color()
	var sp := get_node_or_null("Sprite2D") as Sprite2D
	var has_tex := sp != null and sp.texture != null
	var half := GridMetrics.CELL_PX * 0.5
	var outline := Color(0.14, 0.12, 0.10, 0.94)

	if not has_tex:
		if _unlocked:
			# 解锁态：柔和的敞开门框底痕，明确提示此格现已可通行
			var open_rect := Rect2(Vector2(-half + 6.0, -half + 6.0), Vector2(GridMetrics.CELL_PX - 12.0, GridMetrics.CELL_PX - 12.0))
			draw_rect(open_rect, Color(col.r, col.g, col.b, 0.10), true)
			draw_rect(open_rect, Color(col.r, col.g, col.b, 0.38), false, 2.5)
			return

		# 锁定态：带金属/木栏杆与中心锁孔的门框
		var outer := Rect2(Vector2(-half + 5.0, -half + 5.0), Vector2(GridMetrics.CELL_PX - 10.0, GridMetrics.CELL_PX - 10.0))
		var inner := outer.grow(-5.0)
		draw_rect(outer, outline, true)
		draw_rect(outer.grow(-2.0), Color(col.r * 0.36, col.g * 0.36, col.b * 0.36, 0.96), true)
		draw_rect(outer.grow(-2.0), col, false, 3.5)

		# 纵向栅栏条
		for x_off: float in [-18.0, 0.0, 18.0]:
			draw_line(Vector2(x_off, inner.position.y), Vector2(x_off, inner.end.y), Color(col.r, col.g, col.b, 0.62), 4.0)
		# 横向加固梁
		draw_line(Vector2(inner.position.x, -12.0), Vector2(inner.end.x, -12.0), col, 3.0)
		draw_line(Vector2(inner.position.x, 12.0), Vector2(inner.end.x, 12.0), col, 3.0)

		# 中心锁徽
		draw_circle(Vector2.ZERO, 13.0, outline)
		draw_circle(Vector2.ZERO, 10.5, col)
		draw_circle(Vector2(0.0, -2.0), 3.2, outline)
		var keyhole := PackedVector2Array([
			Vector2(-2.2, 0.0),
			Vector2(2.2, 0.0),
			Vector2(3.6, 6.5),
			Vector2(-3.6, 6.5),
		])
		draw_colored_polygon(keyhole, outline)

	if _unlocked:
		return

	# 数量/进度角标（多钥匙门或 ALL 模式必显；单钥匙门仅在 key_id > 0 时显示组号）
	var badge := ""
	if Engine.is_editor_hint() or blueprint_preview:
		if required_count == 0:
			badge = "ALL"
		elif required_count > 1:
			badge = "×%d" % required_count
		elif key_id > 0:
			badge = "#%d" % key_id
	else:
		if _resolved_required > 1:
			badge = "%d/%d" % [_collected, _resolved_required]
		elif key_id > 0:
			badge = "#%d" % key_id

	if not badge.is_empty():
		var font := ThemeDB.fallback_font
		if font != null:
			var pill := Rect2(Vector2(-32.0, 14.0), Vector2(64.0, 20.0))
			draw_rect(pill, Color(0.08, 0.07, 0.06, 0.84), true)
			draw_rect(pill, col, false, 1.5)
			draw_string(font, Vector2(-32.0, 29.0), badge, HORIZONTAL_ALIGNMENT_CENTER, 64.0, 13, Color.WHITE)
