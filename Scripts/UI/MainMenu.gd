extends Control
## ============================================================================
## MainMenu — 两段式开幕演出 + 方案 A 贴纸菜单（场景树布局；脚本只驱动动效与接线）
## ----------------------------------------------------------------------------
## Stage 1 (开幕)：居中大 Logo 悬浮于顶部青瓷晴空，背景居中 0.78x 全览四幕；
## Stage 2 (菜单)：点击/按键后背景右移推近至 0.90x（零模糊、人物让出左侧），
##                 Logo 滑至左上角，4 枚贴纸按钮顺次弹入。
## 从选关返回、reduced_motion 或 headless 时直接进入 Stage 2。
## ============================================================================

const BG_NATIVE := Vector2(2720.0, 1530.0)
const VIEW_SIZE := Vector2(1920.0, 1080.0)

const INTRO_BG_SCALE := Vector2(0.78, 0.78)
const INTRO_BG_POS := Vector2(-100.8, -56.7)
const MENU_BG_SCALE := Vector2(0.90, 0.90)
const MENU_BG_POS := Vector2(-24.0, -110.0)

const INTRO_TITLE_POS := Vector2(540.0, 46.0)
const INTRO_TITLE_SCALE := Vector2(1.08, 1.08)
const MENU_TITLE_POS := Vector2(-88.0, 56.0)
const MENU_TITLE_SCALE := Vector2(0.68, 0.68)

const PARALLAX_PX := 14.0

static var _intro_played := false

@onready var _bg: TextureRect = $BackgroundStage/Background
@onready var _spores: CPUParticles2D = $BackgroundStage/SporeParticles
@onready var _title_cluster: Control = $TitleCluster
@onready var _title_paper: TextureRect = $TitleCluster/TitlePaper
@onready var _press_prompt: PanelContainer = $PressStartPrompt
@onready var _menu_frame: VBoxContainer = $MenuFrame
@onready var _start: Button = $MenuFrame/StartButton
@onready var _random: Button = $MenuFrame/RandomButton
@onready var _settings: Button = $MenuFrame/SettingsButton
@onready var _quit: Button = $MenuFrame/QuitButton
@onready var _settings_overlay: Control = $SettingsOverlay
@onready var _privacy: Control = $PrivacyConsent

var _stage_expanded := false
var _transitioning := false
var _base_bg_pos := INTRO_BG_POS
var _base_bg_scale := INTRO_BG_SCALE
var _parallax_offset := Vector2.ZERO
var _prompt_tween: Tween = null
var _buttons: Array[Button] = []


func _ready() -> void:
	_buttons = [_start, _random, _settings, _quit]
	_start.pressed.connect(_on_start)
	_random.pressed.connect(_on_random)
	_settings.pressed.connect(_open_settings)
	_quit.pressed.connect(_on_quit)
	_settings_overlay.connect("closed", _on_settings_closed)
	_privacy.connect("closed", _on_privacy_closed)

	var rm := _is_reduced_motion()
	if _title_paper.material is ShaderMaterial:
		(_title_paper.material as ShaderMaterial).set_shader_parameter("reduced_motion", 1.0 if rm else 0.0)
	_spores.emitting = not rm

	var privacy_open := BuildInfo.is_release() and Telemetry.consent == Telemetry.Consent.UNKNOWN
	if privacy_open:
		_apply_menu_state_instant()
		_privacy.call("open")
	elif _intro_played or rm or DisplayServer.get_name() == "headless":
		_apply_menu_state_instant()
		_start.grab_focus()
	else:
		_apply_intro_state()


func _is_reduced_motion() -> bool:
	var sm := get_node_or_null("/root/SettingsManager")
	if sm == null:
		return false
	var v: Variant = sm.get("reduced_motion")
	return v != null and bool(v)


func _apply_intro_state() -> void:
	_stage_expanded = false
	_base_bg_pos = INTRO_BG_POS
	_base_bg_scale = INTRO_BG_SCALE
	_bg.scale = INTRO_BG_SCALE
	_bg.position = INTRO_BG_POS
	_title_cluster.position = INTRO_TITLE_POS
	_title_cluster.scale = INTRO_TITLE_SCALE
	_press_prompt.visible = true
	_press_prompt.modulate.a = 1.0
	_menu_frame.visible = false
	for btn in _buttons:
		btn.modulate.a = 0.0
	_start_prompt_pulse()


func _apply_menu_state_instant() -> void:
	_intro_played = true
	_stage_expanded = true
	_transitioning = false
	_stop_prompt_pulse()
	_base_bg_pos = MENU_BG_POS
	_base_bg_scale = MENU_BG_SCALE
	_bg.scale = MENU_BG_SCALE
	_bg.position = MENU_BG_POS
	_title_cluster.position = MENU_TITLE_POS
	_title_cluster.scale = MENU_TITLE_SCALE
	_press_prompt.visible = false
	_menu_frame.visible = true
	for btn in _buttons:
		btn.modulate.a = 1.0


func _start_prompt_pulse() -> void:
	_stop_prompt_pulse()
	_prompt_tween = create_tween().set_loops()
	_prompt_tween.tween_property(_press_prompt, "modulate:a", 0.45, 0.95).set_trans(Tween.TRANS_SINE)
	_prompt_tween.tween_property(_press_prompt, "modulate:a", 1.0, 0.95).set_trans(Tween.TRANS_SINE)


func _stop_prompt_pulse() -> void:
	if is_instance_valid(_prompt_tween):
		_prompt_tween.kill()
		_prompt_tween = null


func _input(event: InputEvent) -> void:
	if _stage_expanded or _transitioning:
		return
	var is_click: bool = event is InputEventMouseButton and (event as InputEventMouseButton).pressed
	var is_key: bool = event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo
	if is_click or is_key:
		get_viewport().set_input_as_handled()
		expand_to_menu()


## 外部/测试入口：从开幕态平滑展开到主菜单态。
func expand_to_menu() -> void:
	if _stage_expanded or _transitioning:
		return
	_intro_played = true
	_transitioning = true
	_stop_prompt_pulse()

	if _is_reduced_motion():
		_apply_menu_state_instant()
		_start.grab_focus()
		return

	_base_bg_pos = MENU_BG_POS
	_base_bg_scale = MENU_BG_SCALE
	var tw := create_tween().set_parallel(true)
	tw.tween_property(_bg, "position", MENU_BG_POS, 0.58).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(_bg, "scale", MENU_BG_SCALE, 0.58).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(_title_cluster, "position", MENU_TITLE_POS, 0.55).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(_title_cluster, "scale", MENU_TITLE_SCALE, 0.55).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(_press_prompt, "modulate:a", 0.0, 0.22).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

	_menu_frame.visible = true
	for i in _buttons.size():
		var btn := _buttons[i]
		btn.modulate.a = 0.0
		btn.scale = Vector2(0.92, 0.92)
		var delay := 0.18 + float(i) * 0.065
		var btw := create_tween().set_parallel(true)
		btw.tween_property(btn, "modulate:a", 1.0, 0.24).set_delay(delay).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		btw.tween_property(btn, "scale", Vector2.ONE, 0.32).set_delay(delay).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

	await tw.finished
	_press_prompt.visible = false
	_stage_expanded = true
	_transitioning = false
	_start.grab_focus()


func _process(delta: float) -> void:
	if _transitioning or _is_reduced_motion():
		return
	var mp := get_viewport().get_mouse_position()
	var norm := (mp / VIEW_SIZE - Vector2(0.5, 0.5)) * 2.0
	var target := -norm.clamp(Vector2(-1, -1), Vector2(1, 1)) * PARALLAX_PX
	_parallax_offset = _parallax_offset.lerp(target, minf(1.0, delta * 5.0))
	var rw := BG_NATIVE.x * _bg.scale.x
	var rh := BG_NATIVE.y * _bg.scale.y
	var min_x := minf(0.0, VIEW_SIZE.x - rw)
	var min_y := minf(0.0, VIEW_SIZE.y - rh)
	_bg.position = Vector2(
		clampf(_base_bg_pos.x + _parallax_offset.x, min_x, 0.0),
		clampf(_base_bg_pos.y + _parallax_offset.y, min_y, 0.0)
	)


func _on_start() -> void:
	GameManager.change_scene(GameManager.level_select_scene)


## 随机关卡：难度 / 种子等选项在结算与暂停界面按需选择。
func _on_random() -> void:
	GameManager.start_generated_mode(
			GameManager.generated_tier,
			GameManager.generated_obstacle_model,
			GameManager.generated_generator_model)


func _open_settings() -> void:
	_settings_overlay.call("open")


func _on_settings_closed() -> void:
	_settings.grab_focus()


func _on_privacy_closed() -> void:
	_start.grab_focus()


func _on_quit() -> void:
	get_tree().quit()
