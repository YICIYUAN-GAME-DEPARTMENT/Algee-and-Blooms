class_name RatingPanelController
extends VBoxContainer
## ============================================================================
## RatingPanelController — 极简 4 行评分卡控制器（0–100 流光滑条 + 顶格收缩成圆球）
## ----------------------------------------------------------------------------
## Row 1: RatingTitle
## Row 2: RatingMainRow = [SliderBox (流光滑条 <-> 圆形恢复按钮)] [WarningGlyphs] [ScoreInput]
## Row 3: RatingNote
## Row 4: RatingButtons (Confirm / Skip)
## 常规态 0–99；拉满 100 或输入 >= 100 时触发流光 shader 并把滑条收缩为圆形按钮，
## 右侧浮现 3 枚矢量警告三角与扩宽整数输入框，零纵向跳动。
## ============================================================================

signal rating_submitted(score: int, confidence: String, notes: String)

const SLIDER_FULL_WIDTH := 292.0
const SLIDER_MORPH_START_WIDTH := 280.0
const SLIDER_ORB_WIDTH := 52.0
const WARNING_OVERDRIVE_WIDTH := 108.0
const INPUT_NORMAL_WIDTH := 96.0
const INPUT_OVERDRIVE_WIDTH := 144.0
const SLIDER_STEP := 5.0
const MAX_CUSTOM_SCORE := 999

@onready var _title_label: Label = $RatingTitle
@onready var _slider_box: Control = $RatingMainRow/SliderBox
@onready var _track_fx: ColorRect = $RatingMainRow/SliderBox/TrackFx
@onready var _score_slider: HSlider = $RatingMainRow/SliderBox/ScoreSlider
@onready var _orb_btn: Button = $RatingMainRow/SliderBox/OrbBtn
@onready var _warning_glyphs: Control = $RatingMainRow/WarningGlyphs
@onready var _score_input: LineEdit = $RatingMainRow/ScoreInput
@onready var _rating_note: LineEdit = $RatingNote
@onready var _rating_buttons: HBoxContainer = $RatingButtons
@onready var _rating_confirm: Button = $RatingButtons/RatingConfirm
@onready var _rating_skip: Button = $RatingButtons/RatingSkip
@onready var _rating_result: Label = $RatingResult

var _has_selection := false
var _score := 0
var _overdrive := false
var _is_dragging := false
var _syncing_ui := false
var _locked := false
var _morph_tween: Tween = null


func _ready() -> void:
	_score_slider.min_value = 0.0
	_score_slider.max_value = 100.0
	_score_slider.step = SLIDER_STEP
	_score_slider.value_changed.connect(_on_slider_value_changed)
	_score_slider.drag_started.connect(_on_slider_drag_started)
	_score_slider.drag_ended.connect(_on_slider_drag_ended)
	_orb_btn.pressed.connect(_on_orb_pressed)
	_score_input.text_changed.connect(_on_input_text_changed)
	_score_input.text_submitted.connect(_on_input_submitted)
	_score_input.gui_input.connect(_on_input_gui_input)
	_rating_confirm.pressed.connect(_on_confirm_pressed)
	_rating_skip.pressed.connect(_on_skip_pressed)
	_apply_slider_style()
	_apply_visual_state(0.0, false)


func _apply_slider_style() -> void:
	# 隐藏 HSlider 原生轨道与填充，保留透明拖动热区与圆润白色手绘旋钮
	var empty := StyleBoxEmpty.new()
	_score_slider.add_theme_stylebox_override("slider", empty)
	_score_slider.add_theme_stylebox_override("grabber_area", empty)
	_score_slider.add_theme_stylebox_override("grabber_area_highlight", empty)
	var orb_empty := StyleBoxEmpty.new()
	_orb_btn.add_theme_stylebox_override("normal", orb_empty)
	_orb_btn.add_theme_stylebox_override("hover", orb_empty)
	_orb_btn.add_theme_stylebox_override("pressed", orb_empty)
	_orb_btn.add_theme_stylebox_override("focus", orb_empty)
	_score_input.add_theme_constant_override("minimum_character_width", 1)


func reset_panel(show_note: bool) -> void:
	if is_instance_valid(_morph_tween):
		_morph_tween.kill()
		_morph_tween = null
	_has_selection = false
	_score = 0
	_overdrive = false
	_is_dragging = false
	_locked = false
	_syncing_ui = true
	_score_slider.value = 0.0
	_score_input.text = ""
	_rating_note.text = ""
	_syncing_ui = false

	_title_label.text = "关卡评分"
	_rating_note.visible = show_note
	_rating_buttons.visible = true
	_rating_result.visible = false
	_score_slider.editable = true
	_score_slider.visible = true
	_orb_btn.visible = false
	_orb_btn.disabled = true
	_warning_glyphs.visible = false
	_warning_glyphs.custom_minimum_size.x = 0.0
	_warning_glyphs.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_score_input.editable = true
	_score_input.custom_minimum_size.x = INPUT_NORMAL_WIDTH
	_slider_box.custom_minimum_size.x = SLIDER_FULL_WIDTH
	_rating_note.editable = true
	_rating_confirm.disabled = true
	_rating_skip.disabled = false
	_apply_visual_state(0.0, false)


func set_recorded(score: int) -> void:
	_rating_result.visible = true
	if score < 0:
		_rating_result.text = "已跳过"
	elif BuildInfo.is_qa() or BuildInfo.is_dev():
		_rating_result.text = "已记录：你的 %d" % score
	else:
		_rating_result.text = "已记录，谢谢！"


func _on_slider_drag_started() -> void:
	_is_dragging = true


func _on_slider_value_changed(val: float) -> void:
	if _syncing_ui or _locked:
		return
	var iv := clampi(int(round(val)), 0, 100)
	_score = iv
	_has_selection = true
	_rating_confirm.disabled = false
	_syncing_ui = true
	_score_input.text = str(iv)
	_syncing_ui = false
	if _is_dragging:
		# 拖拽途中不抽走滑条、不打断操作惯性：触顶先预览流光，拖回 <100 立即可退回
		var od_preview := 1.0 if iv >= 100 else 0.0
		_update_shader_params(float(iv) / 100.0, od_preview, 0.0, 1.0)
		return
	_update_shader_params(float(iv) / 100.0, 1.0 if _overdrive else 0.0, 1.0 if _overdrive else 0.0, 1.0)
	if iv >= 100 and not _overdrive:
		_enter_overdrive(100, false)


func _on_slider_drag_ended(_value_changed: bool) -> void:
	_is_dragging = false
	if _locked or not _has_selection:
		return
	if _score >= 100 and not _overdrive:
		_enter_overdrive(_score, true)


func _on_orb_pressed() -> void:
	if _locked:
		return
	_exit_overdrive(95)


func _on_input_gui_input(event: InputEvent) -> void:
	if _locked or not _score_input.has_focus():
		return
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_nudge_input_score(1)
			_score_input.accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_nudge_input_score(-1)
			_score_input.accept_event()
	elif event is InputEventKey and event.pressed:
		var key := event as InputEventKey
		if key.keycode == KEY_UP:
			_nudge_input_score(1)
			_score_input.accept_event()
		elif key.keycode == KEY_DOWN:
			_nudge_input_score(-1)
			_score_input.accept_event()


func _nudge_input_score(delta: int) -> void:
	var base := _score if _has_selection else 0
	var new_val := clampi(base + delta, 0, MAX_CUSTOM_SCORE)
	_score = new_val
	_has_selection = true
	_rating_confirm.disabled = false
	_syncing_ui = true
	_score_input.text = str(new_val)
	_score_input.caret_column = _score_input.text.length()
	_syncing_ui = false
	if new_val >= 100:
		if not _overdrive:
			_enter_overdrive(new_val, false)
	else:
		if _overdrive:
			_exit_overdrive(new_val)
		else:
			_syncing_ui = true
			_score_slider.value = float(new_val)
			_syncing_ui = false
			_update_shader_params(float(new_val) / 100.0, 0.0, 0.0, 1.0)


func _on_input_text_changed(raw: String) -> void:
	if _syncing_ui or _locked:
		return
	var digits := ""
	for ch in raw:
		if ch >= "0" and ch <= "9":
			digits += ch
	if digits != raw:
		var caret := _score_input.caret_column
		_syncing_ui = true
		_score_input.text = digits
		_score_input.caret_column = mini(caret - 1 if caret > 0 else 0, digits.length())
		_syncing_ui = false
	if digits.is_empty():
		_has_selection = false
		_rating_confirm.disabled = true
		_update_shader_params(0.0, 0.0, 0.0, 0.0)
		return
	var val := clampi(int(digits), 0, MAX_CUSTOM_SCORE)
	if val != int(digits):
		_syncing_ui = true
		_score_input.text = str(val)
		_score_input.caret_column = _score_input.text.length()
		_syncing_ui = false
	_score = val
	_has_selection = true
	_rating_confirm.disabled = false
	if val >= 100:
		if not _overdrive:
			_enter_overdrive(val, false)
	else:
		if _overdrive:
			_exit_overdrive(val)
		else:
			_syncing_ui = true
			_score_slider.value = float(val)
			_syncing_ui = false
			_update_shader_params(float(val) / 100.0, 0.0, 0.0, 1.0)


func _on_input_submitted(_raw: String) -> void:
	if _has_selection and not _locked:
		_on_confirm_pressed()


func _apply_morph_widths(t: float) -> void:
	# 3 个可见控件 + 2 个 12px 间距在 t=0 为 292+0+84+24=400，t=1 为 52+108+144+24=328，全程 <=400 零跳变
	_slider_box.custom_minimum_size.x = lerpf(SLIDER_MORPH_START_WIDTH, SLIDER_ORB_WIDTH, t)
	_warning_glyphs.custom_minimum_size.x = lerpf(0.0, WARNING_OVERDRIVE_WIDTH, t)
	_score_input.custom_minimum_size.x = lerpf(INPUT_NORMAL_WIDTH, INPUT_OVERDRIVE_WIDTH, t)


func _enter_overdrive(initial_score: int, focus_input: bool) -> void:
	_overdrive = true
	_score = maxi(initial_score, 100)
	_has_selection = true
	_rating_confirm.disabled = false
	_score_slider.visible = false
	_orb_btn.visible = true
	_orb_btn.disabled = false
	_warning_glyphs.visible = true
	_apply_morph_widths(0.0)
	_syncing_ui = true
	_score_input.text = str(_score)
	_syncing_ui = false

	if is_instance_valid(_morph_tween):
		_morph_tween.kill()
	_morph_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_morph_tween.tween_property(_warning_glyphs, "modulate:a", 1.0, 0.24)
	_morph_tween.tween_method(func(p: float) -> void:
		_apply_morph_widths(p)
		_update_shader_params(1.0, p, p, 1.0), 0.0, 1.0, 0.28)
	if focus_input:
		_score_input.grab_focus()
		_score_input.select_all()


func _exit_overdrive(target_score: int) -> void:
	_overdrive = false
	_score = clampi(target_score, 0, 99)
	_has_selection = true
	_rating_confirm.disabled = false
	_orb_btn.disabled = true
	_orb_btn.visible = false
	_syncing_ui = true
	_score_slider.value = float(_score)
	_score_input.text = str(_score)
	_syncing_ui = false

	var ratio := float(_score) / 100.0
	if is_instance_valid(_morph_tween):
		_morph_tween.kill()
	_morph_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_morph_tween.tween_property(_warning_glyphs, "modulate:a", 0.0, 0.16)
	_morph_tween.tween_method(func(p: float) -> void:
		_apply_morph_widths(p)
		_update_shader_params(ratio, p, p, 1.0), 1.0, 0.0, 0.26)
	_morph_tween.chain().tween_callback(func() -> void:
		if not _overdrive:
			_warning_glyphs.visible = false
			_warning_glyphs.custom_minimum_size.x = 0.0
			_slider_box.custom_minimum_size.x = SLIDER_FULL_WIDTH
			_score_input.custom_minimum_size.x = INPUT_NORMAL_WIDTH
			_score_slider.visible = true)


func _apply_visual_state(ratio: float, overdrive_on: bool) -> void:
	var od := 1.0 if overdrive_on else 0.0
	var act := 1.0 if _has_selection else 0.0
	_update_shader_params(ratio, od, od, act)


func _update_shader_params(ratio: float, overdrive_val: float, orb_val: float, active_val: float) -> void:
	var mat := _track_fx.material as ShaderMaterial
	if mat == null:
		return
	mat.set_shader_parameter("fill_ratio", ratio)
	mat.set_shader_parameter("overdrive", overdrive_val)
	mat.set_shader_parameter("orb_mode", orb_val)
	mat.set_shader_parameter("active_state", active_val)
	mat.set_shader_parameter("box_size", _slider_box.size if _slider_box.size.x > 1.0 else _slider_box.custom_minimum_size)


func _process(_delta: float) -> void:
	if not is_visible_in_tree():
		return
	var mat := _track_fx.material as ShaderMaterial
	if mat != null:
		mat.set_shader_parameter("box_size", _slider_box.size if _slider_box.size.x > 1.0 else _slider_box.custom_minimum_size)


func _on_confirm_pressed() -> void:
	if not _has_selection or _locked:
		return
	var score := clampi(_score, 0, MAX_CUSTOM_SCORE)
	_disable_controls()
	_rating_result.visible = true
	_rating_result.text = "已记录：你的 %d" % score
	rating_submitted.emit(score, "medium", _rating_note.text)


func _on_skip_pressed() -> void:
	if _locked:
		return
	_disable_controls()
	_rating_result.visible = true
	_rating_result.text = "已跳过"
	rating_submitted.emit(-1, "low", "skipped")


func _disable_controls() -> void:
	_locked = true
	_score_slider.editable = false
	_orb_btn.disabled = true
	_score_input.editable = false
	_rating_note.editable = false
	_rating_confirm.disabled = true
	_rating_skip.disabled = true
