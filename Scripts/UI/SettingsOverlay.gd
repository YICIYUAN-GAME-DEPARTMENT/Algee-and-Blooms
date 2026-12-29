extends Control
## ============================================================================
## SettingsOverlay — 共享设置面板（画面 / 声音 / 键位）
## ----------------------------------------------------------------------------
## 布局全部在 Scene 定义；本脚本只读写 SettingsManager、处理按键捕获。
## 可被主菜单与暂停菜单复用：open() / close()，关闭时发 closed 信号。
## ============================================================================

signal closed

const KEY_ACTIONS := [
	["move_up", "上"],
	["move_down", "下"],
	["move_left", "左"],
	["move_right", "右"],
	["restart", "重开"],
	["pause", "暂停"],
]

const KEY_DISPLAY_MAP := {
	"Up": "↑",
	"Down": "↓",
	"Left": "←",
	"Right": "→",
	"Escape": "Esc",
	"Space": "Space",
	"Backspace": "⌫",
	"Enter": "Enter",
}

const FPS_LABELS: Array[String] = ["30 FPS", "60 FPS", "不限"]

@onready var _dim: ColorRect = $Dim
@onready var _panel: PanelContainer = $Center/Panel
@onready var _tabs: TabContainer = $Center/Panel/Content/Tabs
@onready var _fullscreen: CheckButton = $Center/Panel/Content/Tabs/Video/FullscreenRow/FullscreenToggle
@onready var _vsync: CheckButton = $Center/Panel/Content/Tabs/Video/VsyncRow/VsyncToggle
@onready var _quality: OptionButton = $Center/Panel/Content/Tabs/Video/QualityRow/QualityOption
@onready var _fps_cap: OptionButton = $Center/Panel/Content/Tabs/Video/FpsCapRow/FpsCapOption
@onready var _reduced_motion: CheckButton = $Center/Panel/Content/Tabs/Video/ReducedMotionRow/ReducedMotionToggle
@onready var _master: HSlider = $Center/Panel/Content/Tabs/Audio/MasterRow/MasterSlider
@onready var _master_value: Label = $Center/Panel/Content/Tabs/Audio/MasterRow/MasterValue
@onready var _sfx: HSlider = $Center/Panel/Content/Tabs/Audio/SfxRow/SfxSlider
@onready var _sfx_value: Label = $Center/Panel/Content/Tabs/Audio/SfxRow/SfxValue
@onready var _key_hint: Label = $Center/Panel/Content/Tabs/Keys/KeyHint
@onready var _reset_keys: Button = $Center/Panel/Content/Tabs/Keys/ResetKeys
@onready var _privacy_toggle: CheckButton = $Center/Panel/Content/Tabs/Privacy/TelemetryRow/TelemetryToggle
@onready var _privacy_hint: Label = $Center/Panel/Content/Tabs/Privacy/PrivacyHint
@onready var _privacy_export: Button = $Center/Panel/Content/Tabs/Privacy/Actions/ExportDiagnostics
@onready var _privacy_open: Button = $Center/Panel/Content/Tabs/Privacy/Actions/OpenDataDir
@onready var _privacy_delete: Button = $Center/Panel/Content/Tabs/Privacy/Actions/DeleteData
@onready var _privacy_version: Label = $Center/Panel/Content/Tabs/Privacy/VersionLabel
@onready var _privacy_policy: Button = $Center/Panel/Content/Tabs/Privacy/PolicyButton
@onready var _delete_confirm: ConfirmationDialog = $DeleteConfirm
@onready var _back: Button = $Center/Panel/Content/Back

var _key_buttons: Dictionary = {}
var _listening_action := ""
var _refreshing := false
var _open_tween: Tween = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_tabs.set_tab_title(0, "画面")
	_tabs.set_tab_title(1, "声音")
	_tabs.set_tab_title(2, "键位")
	_tabs.set_tab_title(3, "隐私")
	_key_buttons = {
		"move_up": $Center/Panel/Content/Tabs/Keys/KeyGrid/KeyMoveUp,
		"move_down": $Center/Panel/Content/Tabs/Keys/KeyGrid/KeyMoveDown,
		"move_left": $Center/Panel/Content/Tabs/Keys/KeyGrid/KeyMoveLeft,
		"move_right": $Center/Panel/Content/Tabs/Keys/KeyGrid/KeyMoveRight,
		"restart": $Center/Panel/Content/Tabs/Keys/KeyGrid/KeyRestart,
		"pause": $Center/Panel/Content/Tabs/Keys/KeyGrid/KeyPause,
	}
	for action: String in _key_buttons.keys():
		var button := _key_buttons[action] as Button
		button.pressed.connect(_on_rebind_pressed.bind(action))
	_fullscreen.toggled.connect(_on_fullscreen_toggled)
	_vsync.toggled.connect(_on_vsync_toggled)
	_quality.clear()
	for label: String in Stage3DQuality.PRESET_LABELS:
		_quality.add_item(label)
	_quality.item_selected.connect(_on_quality_selected)
	_fps_cap.clear()
	for label: String in FPS_LABELS:
		_fps_cap.add_item(label)
	_fps_cap.item_selected.connect(_on_fps_cap_selected)
	_reduced_motion.toggled.connect(_on_reduced_motion_toggled)
	_master.value_changed.connect(_on_master_changed)
	_sfx.value_changed.connect(_on_sfx_changed)
	_reset_keys.pressed.connect(_on_reset_keys)
	_privacy_toggle.toggled.connect(_on_privacy_toggled)
	_privacy_export.pressed.connect(_on_privacy_export)
	_privacy_open.pressed.connect(_on_privacy_open)
	_privacy_delete.pressed.connect(_on_privacy_delete)
	_privacy_policy.pressed.connect(_on_privacy_policy)
	_delete_confirm.confirmed.connect(_on_delete_confirmed)
	_back.pressed.connect(close)


func open() -> void:
	visible = true
	_listening_action = ""
	_refresh()
	if is_instance_valid(_open_tween):
		_open_tween.kill()
	_panel.pivot_offset = _panel.size * 0.5
	_dim.modulate.a = 0.0
	_panel.modulate.a = 0.0
	_panel.scale = Vector2(0.93, 0.93)
	_open_tween = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS).set_parallel(true)
	_open_tween.tween_property(_dim, "modulate:a", 1.0, 0.16)
	_open_tween.tween_property(_panel, "modulate:a", 1.0, 0.18)
	_open_tween.tween_property(_panel, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_back.grab_focus()


func close() -> void:
	if not visible:
		return
	_listening_action = ""
	visible = false
	closed.emit()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if _delete_confirm.visible:
		return
	if not _listening_action.is_empty():
		if event is InputEventKey and event.pressed and not event.echo:
			_capture_key(event as InputEventKey)
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("ui_cancel") and not event.is_echo():
		close()
		get_viewport().set_input_as_handled()


# ── 画面 / 声音 ───────────────────────────────────────────────
func _refresh() -> void:
	_refreshing = true
	_fullscreen.button_pressed = SettingsManager.fullscreen
	_vsync.button_pressed = SettingsManager.vsync
	_quality.select(clampi(SettingsManager.quality_preset, 0, Stage3DQuality.PRESET_LABELS.size() - 1))
	var fps_idx := SettingsManager.FPS_CAP_OPTIONS.find(SettingsManager.fps_cap)
	_fps_cap.select(fps_idx if fps_idx >= 0 else 1)
	_reduced_motion.button_pressed = SettingsManager.reduced_motion
	_master.value = roundf(SettingsManager.master_volume * 100.0)
	_sfx.value = roundf(SettingsManager.sfx_volume * 100.0)
	_refreshing = false
	_update_volume_labels()
	_key_hint.text = "点击按键后按下新键；Esc 取消。"
	_refresh_key_labels()
	_refresh_privacy()


func _on_fullscreen_toggled(pressed: bool) -> void:
	if _refreshing:
		return
	SettingsManager.set_fullscreen(pressed)


func _on_vsync_toggled(pressed: bool) -> void:
	if _refreshing:
		return
	SettingsManager.set_vsync(pressed)


func _on_quality_selected(index: int) -> void:
	if _refreshing:
		return
	SettingsManager.set_quality_preset(index)


func _on_fps_cap_selected(index: int) -> void:
	if _refreshing:
		return
	if index >= 0 and index < SettingsManager.FPS_CAP_OPTIONS.size():
		SettingsManager.set_fps_cap(SettingsManager.FPS_CAP_OPTIONS[index])


func _on_reduced_motion_toggled(pressed: bool) -> void:
	if _refreshing:
		return
	SettingsManager.set_reduced_motion(pressed)


func _on_master_changed(value: float) -> void:
	if _refreshing:
		return
	SettingsManager.set_master_volume(value / 100.0)
	_update_volume_labels()


func _on_sfx_changed(value: float) -> void:
	if _refreshing:
		return
	SettingsManager.set_sfx_volume(value / 100.0)
	_update_volume_labels()


func _update_volume_labels() -> void:
	_master_value.text = "%d%%" % int(roundf(_master.value))
	_sfx_value.text = "%d%%" % int(roundf(_sfx.value))


# ── 隐私 / 遥测 ────────────────────────────────────────────────
func _refresh_privacy() -> void:
	var granted := Telemetry.consent == Telemetry.Consent.GRANTED
	_privacy_toggle.set_pressed_no_signal(granted)
	_privacy_toggle.disabled = BuildInfo.is_qa()
	if BuildInfo.is_qa():
		_privacy_hint.text = "QA 通道：运行期记录到 user://telemetry_qa/，不写入玩家设置与生产目录。"
	elif BuildInfo.is_dev():
		_privacy_hint.text = "开发通道：运行期默认记录到项目 data/telemetry/，不写入玩家设置与生产目录。" if granted else "开发通道：本次运行已临时关闭记录，不写入玩家设置与生产目录。"
	elif granted:
		_privacy_hint.text = "已开启：仅记录随机关卡布局与结果，保存在本机；可随时关闭并删除。"
	elif Telemetry.consent == Telemetry.Consent.DENIED:
		_privacy_hint.text = "已关闭：不会记录任何游玩数据。"
	else:
		_privacy_hint.text = "未选择：不会记录任何游玩数据。"
	_privacy_version.text = "版本 " + BuildInfo.summary()


func _on_privacy_toggled(pressed: bool) -> void:
	if _refreshing:
		return
	Telemetry.set_consent(Telemetry.Consent.GRANTED if pressed else Telemetry.Consent.DENIED, "settings")
	_refresh_privacy()


func _on_privacy_export() -> void:
	var path := Telemetry.export_bundle()
	if path.is_empty():
		_privacy_hint.text = "诊断包导出失败，请检查日志目录权限。"
		return
	var abs_path := ProjectSettings.globalize_path(path)
	_privacy_hint.text = "诊断包已生成：" + abs_path
	OS.shell_open(abs_path)


func _on_privacy_open() -> void:
	if BuildInfo.is_dev() or BuildInfo.is_qa():
		var dir_abs := ProjectSettings.globalize_path(Telemetry.storage_dir())
		DirAccess.make_dir_recursive_absolute(dir_abs)
		OS.shell_open(dir_abs)
		return
	OS.shell_open(OS.get_user_data_dir())


func _on_privacy_delete() -> void:
	_delete_confirm.popup_centered()


func _on_delete_confirmed() -> void:
	Telemetry.delete_local_data()
	_refresh_privacy()
	_privacy_hint.text = "已删除本地遥测、诊断包与日志。"


func _on_privacy_policy() -> void:
	var path := OS.get_executable_path().get_base_dir().path_join("PRIVACY.txt")
	if not FileAccess.file_exists(path):
		path = ProjectSettings.globalize_path("res://packaging/PRIVACY.txt")
	if FileAccess.file_exists(path):
		OS.shell_open(path)
	else:
		_privacy_hint.text = "未找到 PRIVACY.txt。"


# ── 键位 ───────────────────────────────────────────────────────
func _refresh_key_labels() -> void:
	for action: String in _key_buttons.keys():
		var button := _key_buttons[action] as Button
		var raw: String = SettingsManager.key_label(action)
		button.text = str(KEY_DISPLAY_MAP.get(raw, raw))


func _on_rebind_pressed(action: String) -> void:
	_listening_action = action
	var button := _key_buttons[action] as Button
	button.text = "按任意键…"
	_key_hint.text = "按下新键，Esc 取消"


func _capture_key(event: InputEventKey) -> void:
	var code := event.physical_keycode if event.physical_keycode != 0 else event.keycode
	if code == KEY_ESCAPE:
		_listening_action = ""
		_key_hint.text = "已取消"
		_refresh_key_labels()
		return
	if code in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]:
		return
	if SettingsManager.rebind(_listening_action, code):
		_key_hint.text = "已更新"
	else:
		_key_hint.text = "该键已被其他操作占用"
	_listening_action = ""
	_refresh_key_labels()


func _on_reset_keys() -> void:
	SettingsManager.reset_keybinds()
	_key_hint.text = "已恢复默认键位"
	_listening_action = ""
	_refresh_key_labels()
