class_name DialogueOverlay
extends CanvasLayer
## ============================================================================
## DialogueOverlay — 底部双角色非阻塞气泡对话层（左阿吉 / 右查理 + 居中窄气泡）
## ----------------------------------------------------------------------------
## 职责：
##   · 全程不阻塞棋盘输入/视角/小地图操作（Root 及空白区 mouse_filter=IGNORE）；
##   · 底部左右各站立绘（说话人提亮上浮，听者略暗微缩），居中窄气泡复刻专属名牌；
##   · 三轨推进：点击气泡/立绘 + 打字完定时自动推进（悬停暂停）+ 玩家走步推进；
##   · 左下角常驻折角文件回看按钮，展开手账气泡式对话记录抽屉并支持一键重播。
## 数据约定：读取 Resources/Dialogue/*.json 与 Characters.json，零侵入改写剧本。
## ============================================================================

const CHAR_DB_PATH := "res://Resources/Dialogue/Characters.json"
const TYPE_CHARS_PER_SEC := 34.0
const AUTO_ADVANCE_BASE_SEC := 1.8
const AUTO_ADVANCE_PER_CHAR := 0.085
const AUTO_ADVANCE_MIN_SEC := 2.2
const AUTO_ADVANCE_MAX_SEC := 5.2
const END_HOLD_SEC := 2.4
const STEP_MIN_DWELL_TYPED := 0.8
const STEP_MIN_DWELL_TYPING := 1.4

const COLOR_ALGEE_BORDER := Color("#F29E5F")
const COLOR_CHARLIE_BORDER := Color("#45D8E8")
const COLOR_DEFAULT_BORDER := Color("#4A6B54")
const COLOR_BUBBLE_BG := Color("#F7EFE1")
const COLOR_LISTENER_MOD := Color(0.68, 0.70, 0.72, 0.88)

const COLOR_ALGEE_NAME := Color("#C66A2B")
const COLOR_CHARLIE_NAME := Color("#1B8CA0")
const COLOR_DEFAULT_NAME := Color("#4A6B54")

const HISTORY_BTN_LOW_TOP := -92.0
const HISTORY_BTN_HIGH_TOP := -342.0
const HISTORY_BTN_SIZE := 64.0

signal finished(completed: bool)

var _active := false
var _story_path := ""
var _latest_story_path := ""
var _lines: Array = []
var _line_index := -1
var _typing := false
var _char_count := 0
var _typed_chars := 0.0
var _shown_chars := 0
var _line_elapsed := 0.0
var _post_type_elapsed := 0.0
var _bubble_hovered := false
var _characters: Dictionary = {}
var _texture_cache: Dictionary = {}
var _history_entries: Array[Dictionary] = []
var _history_keys: Dictionary = {}
var _registered_lines: Array[Dictionary] = []
var _algee_style: StyleBoxFlat = null
var _charlie_style: StyleBoxFlat = null
var _default_style: StyleBoxFlat = null
var _algee_base_y := 10.0
var _charlie_base_y := 16.0

@onready var _bottom_dock: Control = $Root/BottomDock
@onready var _algee_btn: Button = $Root/BottomDock/AlgeeBtn
@onready var _algee_portrait: TextureRect = $Root/BottomDock/AlgeeBtn/AlgeePortrait
@onready var _charlie_btn: Button = $Root/BottomDock/CharlieBtn
@onready var _charlie_portrait: TextureRect = $Root/BottomDock/CharlieBtn/CharliePortrait
@onready var _bubble_panel: PanelContainer = $Root/BottomDock/BubbleWrap/BubblePanel
@onready var _text_label: Label = $Root/BottomDock/BubbleWrap/BubblePanel/Content/Text
@onready var _continue_hint: Label = $Root/BottomDock/BubbleWrap/BubblePanel/Content/ContinueHint
@onready var _algee_plate: Control = $Root/BottomDock/BubbleWrap/AlgeeNameplate
@onready var _algee_name: Label = $Root/BottomDock/BubbleWrap/AlgeeNameplate/NameLabel
@onready var _charlie_plate: PanelContainer = $Root/BottomDock/BubbleWrap/CharlieNameplate
@onready var _charlie_name: Label = $Root/BottomDock/BubbleWrap/CharlieNameplate/Row/NameLabel
@onready var _skip_btn: Button = $Root/BottomDock/BubbleWrap/SkipBtn
@onready var _history_btn: Button = $Root/HistoryBtn
@onready var _history_layer: Control = $Root/HistoryLayer
@onready var _history_backdrop: Button = $Root/HistoryLayer/HistoryBackdrop
@onready var _replay_btn: Button = $Root/HistoryLayer/HistoryCard/VBox/HeaderRow/ReplayBtn
@onready var _close_btn: Button = $Root/HistoryLayer/HistoryCard/VBox/HeaderRow/CloseBtn
@onready var _log_list: VBoxContainer = $Root/HistoryLayer/HistoryCard/VBox/Scroll/LogList
@onready var _scroll: ScrollContainer = $Root/HistoryLayer/HistoryCard/VBox/Scroll


func _ready() -> void:
	_algee_base_y = _algee_portrait.position.y
	_charlie_base_y = _charlie_portrait.position.y
	_build_bubble_styles()
	_algee_btn.pressed.connect(advance)
	_charlie_btn.pressed.connect(advance)
	_bubble_panel.gui_input.connect(_on_bubble_gui_input)
	_bubble_panel.mouse_entered.connect(func() -> void: _bubble_hovered = true)
	_bubble_panel.mouse_exited.connect(func() -> void: _bubble_hovered = false)
	_skip_btn.pressed.connect(skip)
	_history_btn.pressed.connect(toggle_history)
	_history_backdrop.pressed.connect(close_history)
	_close_btn.pressed.connect(close_history)
	_replay_btn.pressed.connect(_on_replay_pressed)
	_continue_hint.visible = false
	_bottom_dock.visible = false
	_history_layer.visible = false
	_history_btn.visible = false
	_sync_history_btn_pos()
	show()


func _unhandled_input(event: InputEvent) -> void:
	if _history_layer.visible and event.is_action_pressed("ui_cancel") and not event.is_echo():
		close_history()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if not _active or _history_layer.visible:
		return
	var tree := get_tree()
	if tree != null and tree.paused:
		return
	_line_elapsed += delta
	if _typing:
		_typed_chars += delta * TYPE_CHARS_PER_SEC
		var shown := mini(int(_typed_chars), _char_count)
		_text_label.text = _current_text().substr(0, shown)
		if shown > _shown_chars:
			var sfx := get_node_or_null("/root/SfxManager")
			if sfx != null and sfx.has_method("play_text_blip"):
				sfx.call("play_text_blip")
			_shown_chars = shown
		if shown >= _char_count:
			_typing = false
			_post_type_elapsed = 0.0
			_continue_hint.visible = true
	elif not _bubble_hovered:
		_post_type_elapsed += delta
		var is_last := _line_index >= _lines.size() - 1
		var wait_sec := END_HOLD_SEC if is_last else clampf(
			AUTO_ADVANCE_BASE_SEC + float(_char_count) * AUTO_ADVANCE_PER_CHAR,
			AUTO_ADVANCE_MIN_SEC, AUTO_ADVANCE_MAX_SEC)
		if _post_type_elapsed >= wait_sec:
			advance()


## 登记本关剧情但不自动弹出（供已读重开/重进关卡静默提供回看图标）。
func register_story(story_path: String) -> void:
	if story_path.is_empty():
		return
	if not _load_characters():
		return
	var loaded := _read_story_lines(story_path)
	if loaded.is_empty():
		return
	_latest_story_path = story_path
	_registered_lines = loaded
	_history_btn.visible = true
	_sync_history_btn_pos()


## 开始播放一段底部非阻塞气泡对话；若已有对话在播则平滑切换为新剧情。
func play(story_path: String) -> void:
	if not _load_characters():
		push_error("DialogueOverlay: 无法读取角色注册表 %s" % CHAR_DB_PATH)
		finished.emit(false)
		return
	var loaded := _read_story_lines(story_path)
	if loaded.is_empty():
		push_error("DialogueOverlay: 无法读取/解析剧本 %s" % story_path)
		finished.emit(false)
		return
	if _active:
		_active = false
	_lines = loaded
	_story_path = story_path
	_latest_story_path = story_path
	_registered_lines = loaded
	_active = true
	_bubble_hovered = false
	_line_index = -1
	_bottom_dock.visible = true
	_history_btn.visible = true
	_sync_history_btn_pos()
	_set_character_portrait("algee", "normal")
	_set_character_portrait("charlie", "normal")
	show()
	_show_next_line()


## 推进一句：打字中立即出全本句；已完整显示则切下一句（末句则收起底栏）。
func advance() -> void:
	if not _active:
		return
	if _typing:
		_typing = false
		_typed_chars = float(_char_count)
		_shown_chars = _char_count
		_post_type_elapsed = 0.0
		_text_label.text = _current_text()
		_continue_hint.visible = true
		return
	if _line_index >= _lines.size() - 1:
		_end(true)
	else:
		_show_next_line()


## 玩家有效走步通知：优先响应下一句可选 trigger_step，否则按基础停留时长自动跟进。
func notify_player_step(step_count: int) -> void:
	if not _active or _history_layer.visible:
		return
	var next_idx := _line_index + 1
	if next_idx < _lines.size():
		var next_line: Dictionary = _lines[next_idx]
		if next_line.has("trigger_step"):
			var req_step := int(next_line.get("trigger_step", 0))
			if step_count >= req_step:
				_typing = false
				_show_next_line()
			return
	var min_dwell := STEP_MIN_DWELL_TYPING if _typing else STEP_MIN_DWELL_TYPED
	if _line_elapsed >= min_dwell:
		if _typing:
			_typing = false
			_show_next_line()
		else:
			advance()


## 跳过当前对话段并收起底栏（保留左下角回看图标）。
func skip() -> void:
	if _active:
		_end(false)


func toggle_history() -> void:
	if _history_layer.visible:
		close_history()
	else:
		_rebuild_history_list()
		_bottom_dock.visible = false
		_history_layer.visible = true
		_sync_history_btn_pos()
		call_deferred("_scroll_history_to_bottom")


func close_history() -> void:
	_history_layer.visible = false
	_bottom_dock.visible = _active
	_sync_history_btn_pos()


func is_history_open() -> bool:
	return _history_layer != null and _history_layer.visible


func is_dock_visible() -> bool:
	return _bottom_dock != null and _bottom_dock.visible


func get_history_count() -> int:
	return _history_entries.size()


func get_current_line_index() -> int:
	return _line_index


func _on_bubble_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			advance()
			_bubble_panel.accept_event()


func _on_replay_pressed() -> void:
	close_history()
	if not _latest_story_path.is_empty():
		play(_latest_story_path)


func _current_text() -> String:
	if _line_index < 0 or _line_index >= _lines.size():
		return ""
	return str((_lines[_line_index] as Dictionary).get("text", ""))


func _show_next_line() -> void:
	_line_index += 1
	if _line_index >= _lines.size():
		_end(true)
		return
	_apply_line(_lines[_line_index])


func _apply_line(line: Dictionary) -> void:
	var speaker := str(line.get("speaker", ""))
	var pose := str(line.get("pose", ""))
	var name_override := str(line.get("name", ""))
	var text := str(line.get("text", ""))
	if text.is_empty():
		_show_next_line()
		return
	var display_name := _resolve_display_name(speaker, name_override)
	_record_history(speaker, display_name, text, _story_path, _line_index)

	if speaker == "algee":
		_algee_plate.visible = true
		_algee_name.text = display_name
		_charlie_plate.visible = false
		_bubble_panel.add_theme_stylebox_override("panel", _algee_style)
		_place_skip_btn(true)
		_set_character_portrait("algee", pose)
		_focus_portrait(_algee_portrait, true)
		_focus_portrait(_charlie_portrait, false)
	elif speaker == "charlie":
		_charlie_plate.visible = true
		_charlie_name.text = display_name
		_algee_plate.visible = false
		_bubble_panel.add_theme_stylebox_override("panel", _charlie_style)
		_place_skip_btn(false)
		_set_character_portrait("charlie", pose)
		_focus_portrait(_algee_portrait, false)
		_focus_portrait(_charlie_portrait, true)
	else:
		_algee_plate.visible = false
		_charlie_plate.visible = false
		_bubble_panel.add_theme_stylebox_override("panel", _default_style)
		_place_skip_btn(true)
		_focus_portrait(_algee_portrait, false)
		_focus_portrait(_charlie_portrait, false)

	_text_label.text = ""
	_char_count = text.length()
	_typed_chars = 0.0
	_shown_chars = 0
	_line_elapsed = 0.0
	_post_type_elapsed = 0.0
	_typing = true
	_continue_hint.visible = false


func _place_skip_btn(on_right: bool) -> void:
	if on_right:
		_skip_btn.anchor_left = 1.0
		_skip_btn.anchor_right = 1.0
		_skip_btn.offset_left = -110.0
		_skip_btn.offset_right = -20.0
	else:
		_skip_btn.anchor_left = 0.0
		_skip_btn.anchor_right = 0.0
		_skip_btn.offset_left = 20.0
		_skip_btn.offset_right = 110.0


func _focus_portrait(portrait: TextureRect, speaking: bool) -> void:
	var base_y := _algee_base_y if portrait == _algee_portrait else _charlie_base_y
	var target_y := base_y - (12.0 if speaking else 0.0)
	var target_scale := Vector2.ONE if speaking else Vector2(0.92, 0.92)
	var target_mod := Color.WHITE if speaking else COLOR_LISTENER_MOD
	if _is_reduced_motion():
		portrait.position.y = target_y
		portrait.scale = target_scale
		portrait.modulate = target_mod
		return
	var tw := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(portrait, "position:y", target_y, 0.16)
	tw.tween_property(portrait, "scale", target_scale, 0.16)
	tw.tween_property(portrait, "modulate", target_mod, 0.16)


func _set_character_portrait(speaker: String, pose: String) -> void:
	var target := _algee_portrait if speaker == "algee" else (_charlie_portrait if speaker == "charlie" else null)
	if target == null:
		return
	var char_data: Dictionary = _characters.get(speaker, {})
	var poses: Dictionary = char_data.get("poses", {})
	var path := ""
	if not pose.is_empty() and poses.has(pose):
		path = str(poses[pose])
	elif not poses.is_empty():
		path = str(poses.values()[0])
	if path.is_empty():
		return
	var tex := _cached_texture(path)
	if tex != null:
		target.texture = tex


func _resolve_display_name(speaker: String, override_name: String) -> String:
	if not override_name.is_empty():
		return override_name
	var char_data: Dictionary = _characters.get(speaker, {})
	return str(char_data.get("name", ""))


func _record_history(speaker: String, display_name: String, text: String, story_path: String, idx: int) -> void:
	var key := "%s#%d" % [story_path, idx]
	if _history_keys.has(key):
		return
	_history_keys[key] = true
	_history_entries.append({
		"speaker": speaker,
		"name": display_name,
		"text": text,
	})


func _rebuild_history_list() -> void:
	for ch in _log_list.get_children():
		ch.queue_free()
	var source: Array = _history_entries
	if source.is_empty() and not _registered_lines.is_empty():
		var fallback: Array = []
		for item: Dictionary in _registered_lines:
			var sp := str(item.get("speaker", ""))
			fallback.append({
				"speaker": sp,
				"name": _resolve_display_name(sp, str(item.get("name", ""))),
				"text": str(item.get("text", "")),
			})
		source = fallback

	var body_font: Font = _log_list.get_theme_font("font")
	for entry_v: Variant in source:
		var entry: Dictionary = entry_v as Dictionary
		var sp := str(entry.get("speaker", ""))
		var nm := str(entry.get("name", ""))
		var tx := str(entry.get("text", ""))
		var row_wrap := MarginContainer.new()
		row_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row_wrap.add_theme_constant_override("margin_left", 4)
		row_wrap.add_theme_constant_override("margin_right", 14)
		row_wrap.add_theme_constant_override("margin_top", 2)
		row_wrap.add_theme_constant_override("margin_bottom", 2)
		var row := HBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.alignment = BoxContainer.ALIGNMENT_END if sp == "charlie" else BoxContainer.ALIGNMENT_BEGIN
		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_SHRINK_END if sp == "charlie" else Control.SIZE_SHRINK_BEGIN
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color("#F9F2E5")
		sb.border_width_left = 2; sb.border_width_top = 2; sb.border_width_right = 2; sb.border_width_bottom = 2
		sb.border_color = COLOR_ALGEE_BORDER if sp == "algee" else (COLOR_CHARLIE_BORDER if sp == "charlie" else COLOR_DEFAULT_BORDER)
		sb.set_corner_radius_all(12)
		sb.content_margin_left = 14; sb.content_margin_right = 14; sb.content_margin_top = 8; sb.content_margin_bottom = 8
		card.add_theme_stylebox_override("panel", sb)
		var inner := VBoxContainer.new()
		inner.add_theme_constant_override("separation", 3)
		if not nm.is_empty():
			var name_lbl := Label.new()
			name_lbl.text = nm
			name_lbl.add_theme_font_size_override("font_size", 15)
			name_lbl.add_theme_color_override("font_color", COLOR_ALGEE_NAME if sp == "algee" else (COLOR_CHARLIE_NAME if sp == "charlie" else COLOR_DEFAULT_NAME))
			inner.add_child(name_lbl)
		var lbl := Label.new()
		lbl.text = tx
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.add_theme_color_override("font_color", Color(0.157, 0.188, 0.18, 1.0))
		lbl.add_theme_font_size_override("font_size", 20)
		var line_w := body_font.get_string_size(tx, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x if body_font != null else float(tx.length() * 20)
		lbl.custom_minimum_size.x = clampf(ceilf(line_w) + 12.0, 48.0, 440.0)
		inner.add_child(lbl)
		card.add_child(inner)
		row.add_child(card)
		row_wrap.add_child(row)
		_log_list.add_child(row_wrap)


func _scroll_history_to_bottom() -> void:
	if is_instance_valid(_scroll):
		var bar := _scroll.get_v_scroll_bar()
		if bar != null:
			bar.value = bar.max_value


func _build_bubble_styles() -> void:
	_algee_style = _make_bubble_style(COLOR_ALGEE_BORDER)
	_charlie_style = _make_bubble_style(COLOR_CHARLIE_BORDER)
	_default_style = _make_bubble_style(COLOR_DEFAULT_BORDER)
	_bubble_panel.add_theme_stylebox_override("panel", _algee_style)


func _make_bubble_style(border_col: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = COLOR_BUBBLE_BG
	sb.border_width_left = 3; sb.border_width_top = 3; sb.border_width_right = 3; sb.border_width_bottom = 3
	sb.border_color = border_col
	sb.set_corner_radius_all(18)
	sb.content_margin_left = 24.0
	sb.content_margin_right = 20.0
	sb.content_margin_top = 18.0
	sb.content_margin_bottom = 12.0
	sb.shadow_color = Color(0.06, 0.10, 0.08, 0.22)
	sb.shadow_size = 8
	sb.shadow_offset = Vector2(0, 3)
	return sb


func _sync_history_btn_pos() -> void:
	var top := HISTORY_BTN_HIGH_TOP if _bottom_dock.visible else HISTORY_BTN_LOW_TOP
	_history_btn.offset_top = top
	_history_btn.offset_bottom = top + HISTORY_BTN_SIZE


func _cached_texture(path: String) -> Texture2D:
	if _texture_cache.has(path):
		return _texture_cache[path] as Texture2D
	if not ResourceLoader.exists(path):
		push_warning("DialogueOverlay: 立绘资源缺失 %s" % path)
		return null
	var tex := load(path) as Texture2D
	if tex != null:
		_texture_cache[path] = tex
	return tex


func _load_characters() -> bool:
	if not _characters.is_empty():
		return true
	var fa := FileAccess.open(CHAR_DB_PATH, FileAccess.READ)
	if fa == null:
		return false
	var data: Variant = JSON.parse_string(fa.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		return false
	_characters = (data as Dictionary).get("characters", {})
	return typeof(_characters) == TYPE_DICTIONARY and not _characters.is_empty()


func _read_story_lines(path: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return out
	var data: Variant = JSON.parse_string(fa.get_as_text())
	if typeof(data) != TYPE_DICTIONARY:
		return out
	var raw: Variant = (data as Dictionary).get("lines", [])
	if typeof(raw) != TYPE_ARRAY:
		return out
	for item: Variant in raw:
		if typeof(item) == TYPE_DICTIONARY:
			out.append(item as Dictionary)
	return out


func _is_reduced_motion() -> bool:
	var sm := get_node_or_null("/root/SettingsManager")
	if sm == null:
		return false
	var v: Variant = sm.get("reduced_motion")
	return v != null and bool(v)


func _end(completed: bool) -> void:
	_active = false
	_typing = false
	_bubble_hovered = false
	_bottom_dock.visible = false
	_sync_history_btn_pos()
	finished.emit(completed)
