class_name MechHudBarController
extends PanelContainer
## ============================================================================
## MechHudBarController — 左上角第二栏极简机关计数与 3D 高亮控制条
## ----------------------------------------------------------------------------
## 设计原则：
##   · 高度图标化：每枚芯片严格为「1 枚手账 SVG 图标 + 1 个整数」，无斜杠、无文字；
##   · 仅展示本关实际存在的机关；归零时半透明保留避免顶栏跳动；无机关时整条隐藏；
##   · 悬停临时预览 3D 四面光柱高亮，单击锁定/解锁（玩家迈步后自动解除锁定）。
## ============================================================================

signal highlight_requested(kind: String)

const ICON_PATHS := {
	"pink_core": "res://Art/UI/MapGlyphs/GLYPH_PinkCore.svg",
	"mech_b": "res://Art/UI/MapGlyphs/GLYPH_WiltingIntact.svg",
	"mech_a1": "res://Art/UI/MapGlyphs/GLYPH_A1Pad.svg",
	"mech_c_key": "res://Art/UI/MapGlyphs/GLYPH_FigPod.svg",
	"mech_c_door": "res://Art/UI/MapGlyphs/GLYPH_FigMotherClosed.svg",
}

const TOOLTIP_NAMES := {
	"pink_core": "粉花主花序",
	"mech_b": "绒冠惊羞花",
	"mech_a1": "菌丝孢子花",
	"mech_c_key": "花粉钥匙",
	"mech_c_door": "共生无花果门",
}

const KIND_ORDER: Array[String] = ["pink_core", "mech_b", "mech_a1", "mech_c_key", "mech_c_door"]

@onready var _row: HBoxContainer = $MechRow

var _chips: Dictionary = {} # kind -> {btn, icon, label}
var _hover_kind := ""
var _locked_kind := ""
var _active_kind := ""
var _style_normal: StyleBoxFlat = null
var _style_active: StyleBoxFlat = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	_ensure_styles()


## items: Array[{kind: String, count: int, present: bool}]
func set_summary(items: Array[Dictionary]) -> void:
	_ensure_styles()
	if _row == null:
		return
	var map: Dictionary = {}
	for item: Dictionary in items:
		var k: String = str(item.get("kind", ""))
		if not k.is_empty():
			map[k] = item

	var visible_count := 0
	for kind: String in KIND_ORDER:
		var present := map.has(kind) and bool(map[kind].get("present", int(map[kind].get("count", 0)) > 0))
		if not present:
			if _chips.has(kind):
				(_chips[kind]["btn"] as Button).visible = false
			if _locked_kind == kind:
				_locked_kind = ""
			if _hover_kind == kind:
				_hover_kind = ""
			continue

		visible_count += 1
		var chip := _ensure_chip(kind)
		var btn := chip["btn"] as Button
		var lbl := chip["label"] as Label
		var count := maxi(int(map[kind].get("count", 0)), 0)
		btn.visible = true
		lbl.text = str(count)
		btn.modulate.a = 0.45 if count == 0 else 1.0

	visible = visible_count > 0
	if not visible:
		_hover_kind = ""
		_locked_kind = ""
	reset_size()
	_refresh_chip_styles()
	_emit_active_if_changed()


func clear_lock() -> void:
	if _locked_kind.is_empty():
		return
	_locked_kind = ""
	_refresh_chip_styles()
	_emit_active_if_changed()


func get_visible_chip_count() -> int:
	var n := 0
	for k: Variant in _chips.keys():
		var btn := (_chips[k]["btn"] as Button)
		if btn != null and btn.visible:
			n += 1
	return n


func get_locked_kind() -> String:
	return _locked_kind


func get_active_kind() -> String:
	return _active_kind


func _ensure_styles() -> void:
	if _style_normal == null:
		_style_normal = StyleBoxFlat.new()
		_style_normal.bg_color = Color(0.16, 0.22, 0.20, 0.08)
		_style_normal.border_width_left = 1
		_style_normal.border_width_top = 1
		_style_normal.border_width_right = 1
		_style_normal.border_width_bottom = 1
		_style_normal.border_color = Color(0.16, 0.22, 0.20, 0.16)
		_style_normal.set_corner_radius_all(12)
		_style_normal.content_margin_left = 8.0
		_style_normal.content_margin_right = 10.0
		_style_normal.content_margin_top = 4.0
		_style_normal.content_margin_bottom = 4.0
	if _style_active == null:
		_style_active = _style_normal.duplicate() as StyleBoxFlat
		_style_active.bg_color = Color(0.95, 0.62, 0.37, 0.28)
		_style_active.border_width_left = 2
		_style_active.border_width_top = 2
		_style_active.border_width_right = 2
		_style_active.border_width_bottom = 2
		_style_active.border_color = Color(0.86, 0.44, 0.22, 0.95)


func _ensure_chip(kind: String) -> Dictionary:
	if _chips.has(kind):
		return _chips[kind]
	var btn := Button.new()
	btn.name = "Chip_%s" % kind
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(56, 36)
	btn.tooltip_text = "%s（悬停预览 · 点击锁定高亮）" % str(TOOLTIP_NAMES.get(kind, kind))
	btn.add_theme_stylebox_override("normal", _style_normal)
	btn.add_theme_stylebox_override("hover", _style_active)
	btn.add_theme_stylebox_override("pressed", _style_active)
	btn.add_theme_stylebox_override("focus", _style_normal)

	var hbox := HBoxContainer.new()
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	hbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	hbox.add_theme_constant_override("separation", 6)
	btn.add_child(hbox)

	var tex_rect := TextureRect.new()
	tex_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tex_rect.custom_minimum_size = Vector2(24, 24)
	tex_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var path: String = str(ICON_PATHS.get(kind, ""))
	if not path.is_empty() and ResourceLoader.exists(path):
		tex_rect.texture = load(path) as Texture2D
	hbox.add_child(tex_rect)

	var lbl := Label.new()
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.text = "0"
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_color_override("font_color", Color(0.157, 0.188, 0.18, 1.0))
	lbl.add_theme_font_size_override("font_size", 20)
	hbox.add_child(lbl)

	btn.mouse_entered.connect(_on_chip_mouse_entered.bind(kind))
	btn.mouse_exited.connect(_on_chip_mouse_exited.bind(kind))
	btn.pressed.connect(_on_chip_pressed.bind(kind))
	_row.add_child(btn)

	var entry := {"btn": btn, "icon": tex_rect, "label": lbl}
	_chips[kind] = entry
	return entry


func _on_chip_mouse_entered(kind: String) -> void:
	_hover_kind = kind
	_refresh_chip_styles()
	_emit_active_if_changed()


func _on_chip_mouse_exited(kind: String) -> void:
	if _hover_kind == kind:
		_hover_kind = ""
	_refresh_chip_styles()
	_emit_active_if_changed()


func _on_chip_pressed(kind: String) -> void:
	_locked_kind = "" if _locked_kind == kind else kind
	_refresh_chip_styles()
	_emit_active_if_changed()


func _refresh_chip_styles() -> void:
	var target := _hover_kind if not _hover_kind.is_empty() else _locked_kind
	for k: Variant in _chips.keys():
		var kind := str(k)
		var btn := _chips[kind]["btn"] as Button
		var active := (kind == _locked_kind) or (kind == target and not _hover_kind.is_empty())
		btn.add_theme_stylebox_override("normal", _style_active if active else _style_normal)


func _emit_active_if_changed() -> void:
	var next := _hover_kind if not _hover_kind.is_empty() else _locked_kind
	if next != _active_kind:
		_active_kind = next
		highlight_requested.emit(_active_kind)
