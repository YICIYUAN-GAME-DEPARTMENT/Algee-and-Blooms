extends Control
## ============================================================================
## PrivacyConsent — 首次启动遥测同意（全屏模态）
## ----------------------------------------------------------------------------
## release 且 Telemetry.consent == UNKNOWN 时由 MainMenu 打开。
## Allow / LocalOnly 写 SettingsManager；Later / Esc 保持 UNKNOWN，不记录。
## ============================================================================

signal decided(state: int)
signal closed

@onready var _allow: Button = $Center/Panel/Margin/Content/Buttons/AllowButton
@onready var _local_only: Button = $Center/Panel/Margin/Content/Buttons/LocalOnlyButton
@onready var _later: Button = $Center/Panel/Margin/Content/Buttons/LaterButton
@onready var _policy_button: Button = $Center/Panel/Margin/Content/PolicyButton
@onready var _policy_panel: PanelContainer = $Center/Panel/Margin/Content/PolicyPanel


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_allow.pressed.connect(_on_allow)
	_local_only.pressed.connect(_on_local_only)
	_later.pressed.connect(_on_later)
	_policy_button.pressed.connect(_on_policy)


func open() -> void:
	visible = true
	_policy_panel.visible = false
	_allow.grab_focus()


func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel") and not event.is_echo():
		_on_later()
		get_viewport().set_input_as_handled()


func _on_allow() -> void:
	Telemetry.set_consent(Telemetry.Consent.GRANTED, "first_run")
	decided.emit(Telemetry.Consent.GRANTED)
	close()


func _on_local_only() -> void:
	Telemetry.set_consent(Telemetry.Consent.DENIED, "first_run")
	decided.emit(Telemetry.Consent.DENIED)
	close()


func _on_later() -> void:
	close()


func _on_policy() -> void:
	_policy_panel.visible = not _policy_panel.visible
	_policy_button.text = "收起隐私说明" if _policy_panel.visible else "查看隐私说明"
