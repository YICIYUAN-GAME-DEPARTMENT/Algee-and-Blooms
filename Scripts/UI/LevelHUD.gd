class_name LevelHUD
extends CanvasLayer
## ============================================================================
## LevelHUD — 局内顶栏 + 结算 / 暂停覆盖（全部场景树布局；脚本只更新数值/显隐/动效）
## ============================================================================

signal hint_toggled
signal top_view_toggled
signal minimap_toggled
signal rating_submitted(score: int, confidence: String, notes: String)
signal playtest_restart_requested
signal playtest_exit_requested

var playtest_mode := false

const COLOR_NORMAL := Color(0.14, 0.33, 0.22, 1.0)
const COLOR_URGENT := Color(0.84, 0.27, 0.22, 1.0)
const COLOR_VICTORY := Color(0.78, 0.34, 0.19, 1.0)
const COLOR_BAR_TEXT_NORMAL := Color(1.0, 0.984, 0.949, 1.0)
const COLOR_BAR_TEXT_URGENT := Color(1.0, 0.58, 0.48, 1.0)

@onready var _top_area: Control = $Root/TopArea
@onready var _stats_panel: PanelContainer = $Root/TopArea/StatsPanel
@onready var _length_icon: TextureRect = $Root/TopArea/StatsPanel/StatsRow/LengthBlock/LengthIcon
@onready var _length_gauge: Control = $Root/TopArea/StatsPanel/StatsRow/LengthBlock/LengthGauge
@onready var _length_value: Label = $Root/TopArea/StatsPanel/StatsRow/LengthBlock/LengthGauge/LengthValue
@onready var _length_bar: ProgressBar = $Root/TopArea/StatsPanel/StatsRow/LengthBlock/LengthGauge/LengthBar
@onready var _petal_sep: ColorRect = $Root/TopArea/StatsPanel/StatsRow/PetalSep
@onready var _petal_block: HBoxContainer = $Root/TopArea/StatsPanel/StatsRow/PetalBlock
@onready var _petal_icon: TextureRect = $Root/TopArea/StatsPanel/StatsRow/PetalBlock/PetalIcon
@onready var _petal_value: Label = $Root/TopArea/StatsPanel/StatsRow/PetalBlock/PetalValue
@onready var _petal_done_icon: TextureRect = $Root/TopArea/StatsPanel/StatsRow/PetalBlock/PetalDoneIcon
@onready var _grow_sep: ColorRect = $Root/TopArea/StatsPanel/StatsRow/GrowSep
@onready var _grow_block: HBoxContainer = $Root/TopArea/StatsPanel/StatsRow/GrowBlock
@onready var _grow_icon: TextureRect = $Root/TopArea/StatsPanel/StatsRow/GrowBlock/GrowIcon
@onready var _grow_dots_box: HBoxContainer = $Root/TopArea/StatsPanel/StatsRow/GrowBlock/GrowDots
@onready var _title_pill: PanelContainer = $Root/TopArea/TitlePill
@onready var _level_title: Label = $Root/TopArea/TitlePill/LevelTitle
@onready var _restart: Button = $Root/TopArea/ActionsPanel/Actions/RestartBtn
@onready var _back: Button = $Root/TopArea/ActionsPanel/Actions/BackBtn
@onready var _top_view_btn: Button = $Root/TopArea/ActionsPanel/Actions/TopViewBtn
@onready var _minimap_btn: Button = $Root/TopArea/ActionsPanel/Actions/MinimapBtn
@onready var _hint_btn: Button = $Root/TopArea/ActionsPanel/Actions/HintBtn
@onready var _pause_btn: Button = $Root/TopArea/ActionsPanel/Actions/PauseBtn
@onready var _minimap_panel: PanelContainer = $Root/MinimapPanel
@onready var _minimap_canvas: TacticalMinimapView = $Root/MinimapPanel/VBox/MinimapCanvas

@onready var _seed_btn: Button = $Root/RandomMetaRow/SeedBtn
@onready var _difficulty_label: Label = $Root/RandomMetaRow/DifficultyLabel
@onready var _tag_list: Label = $Root/TagList
@onready var _qa_watermark: Label = $Root/QAWatermark
@onready var _fail_banner: PanelContainer = $Root/FailBanner
@onready var _fail_banner_label: Label = $Root/FailBanner/BannerRow/BannerText
@onready var _hint_notice_panel: PanelContainer = $Root/HintNoticePanel
@onready var _hint_notice_text: Label = $Root/HintNoticePanel/NoticeRow/NoticeText
@onready var _hint_notice_restart: Button = $Root/HintNoticePanel/NoticeRow/NoticeRestartBtn
@onready var _hint_notice_close: Button = $Root/HintNoticePanel/NoticeRow/NoticeCloseBtn

@onready var _overlay: Control = $Root/Overlay
@onready var _overlay_dim: ColorRect = $Root/Overlay/Dim
@onready var _overlay_panel: PanelContainer = $Root/Overlay/Center/Panel
@onready var _victory_badge: TextureRect = $Root/Overlay/Center/Panel/Content/VictoryBadge
@onready var _overlay_text: Label = $Root/Overlay/Center/Panel/Content/Text
@onready var _stats_row: HBoxContainer = $Root/Overlay/Center/Panel/Content/StatsRow
@onready var _steps_label: Label = $Root/Overlay/Center/Panel/Content/StatsRow/StepsPill/StepsLabel
@onready var _best_pill: PanelContainer = $Root/Overlay/Center/Panel/Content/StatsRow/BestPill
@onready var _best_label: Label = $Root/Overlay/Center/Panel/Content/StatsRow/BestPill/BestLabel
@onready var _rating_card: PanelContainer = $Root/Overlay/Center/Panel/Content/RatingCard
@onready var _rating_option: OptionButton = $Root/Overlay/Center/Panel/Content/RatingCard/RatingPanel/RatingOption
@onready var _rating_note: LineEdit = $Root/Overlay/Center/Panel/Content/RatingCard/RatingPanel/RatingNote
@onready var _rating_buttons: HBoxContainer = $Root/Overlay/Center/Panel/Content/RatingCard/RatingPanel/RatingButtons
@onready var _rating_confirm: Button = $Root/Overlay/Center/Panel/Content/RatingCard/RatingPanel/RatingButtons/RatingConfirm
@onready var _rating_skip: Button = $Root/Overlay/Center/Panel/Content/RatingCard/RatingPanel/RatingButtons/RatingSkip
@onready var _rating_result: Label = $Root/Overlay/Center/Panel/Content/RatingCard/RatingPanel/RatingResult
@onready var _next_config_card: PanelContainer = $Root/Overlay/Center/Panel/Content/NextConfigCard
@onready var _next_tier_option: OptionButton = $Root/Overlay/Center/Panel/Content/NextConfigCard/NextConfig/TierRow/NextTierOption
@onready var _next_seed_input: LineEdit = $Root/Overlay/Center/Panel/Content/NextConfigCard/NextConfig/SeedRow/NextSeedInput
@onready var _next: Button = $Root/Overlay/Center/Panel/Content/ActionButtons/NextBtn
@onready var _overlay_restart: Button = $Root/Overlay/Center/Panel/Content/ActionButtons/RestartBtn
@onready var _overlay_back: Button = $Root/Overlay/Center/Panel/Content/ActionButtons/BackBtn

@onready var _pause_overlay: Control = $Root/PauseOverlay
@onready var _pause_dim: ColorRect = $Root/PauseOverlay/Dim
@onready var _pause_panel: PanelContainer = $Root/PauseOverlay/Center/Panel
@onready var _pause_continue: Button = $Root/PauseOverlay/Center/Panel/Content/ContinueButton
@onready var _pause_restart: Button = $Root/PauseOverlay/Center/Panel/Content/RestartButton
@onready var _pause_next: Button = $Root/PauseOverlay/Center/Panel/Content/NextButton
@onready var _pause_settings: Button = $Root/PauseOverlay/Center/Panel/Content/SettingsButton
@onready var _pause_exit: Button = $Root/PauseOverlay/Center/Panel/Content/ExitButton
@onready var _pause_config_card: PanelContainer = $Root/PauseOverlay/Center/Panel/Content/PauseConfigCard
@onready var _pause_tier_option: OptionButton = $Root/PauseOverlay/Center/Panel/Content/PauseConfigCard/PauseNextConfig/TierRow/PauseTierOption
@onready var _pause_seed_input: LineEdit = $Root/PauseOverlay/Center/Panel/Content/PauseConfigCard/PauseNextConfig/SeedRow/PauseSeedInput
@onready var _settings: Control = $SettingsOverlay

## 剧情演出期间由 Level 置位：忽略 Esc（交给剧情层做"跳过"），并隐藏顶栏防遮挡立绘
var dialogue_active := false

const TAG_LABELS := {
	"body_flower": "身长×花海",
	"ring_island": "环岛结构",
	"twin_chamber": "双腔结构",
	"pocket_corridor": "袋形走廊",
	"cluster_pillar": "柱簇回廊",
	"shield_required": "必经遮挡",
	"forced_cut": "强制截断",
	"big_cut": "大幅截断",
	"tight_timing": "紧凑时序",
	"anti_greedy": "反贪心",
	"order_trap": "顺序陷阱",
	"false_shortcut": "假捷径",
	"gate_sequence": "机关时序",
	"forced_truncation": "强制截断",
	"overshoot_return": "诱导回折",
	"mirror_fork": "镜像岔路",
	"mutual_exclusion": "互斥诱饵",
	"body_key": "身长钥匙",
	"last_gasp": "最后一刻",
	"tight_budget": "长度紧张",
	"wilting_bloom": "凋谢花丛",
	"wilting_required": "必用凋谢花",
	"wilting_preserve": "保留B挡花",
	"triggered_bloom": "踩踏绽放",
	"triggered_required": "必用绽放",
	"a1_body_hole": "身体留洞",
	"a1_precollect": "先取资源",
	"key_door": "钥匙与门",
	"door_required": "必开锁门",
	"door_block_proven": "门锁必绕",
	"delayed_unlock": "延后解锁",
	"no_mechanism": "无机关",
	"dense_maze": "密集迷宫",
}

const TIER_LABELS := {
	"easy": "简单",
	"normal": "普通",
	"hard": "困难",
	"expert": "专家",
}

const TIER_CHOICES := ["easy", "normal", "hard", "expert"]
const TIER_CHOICE_LABELS := ["简单", "普通", "困难", "专家"]

var _grow_dots: Array[TextureRect] = []
var _growth_interval: int = 6
var _generated_seed := 0
var _urgent_tween: Tween = null
var _urgent_dots_tween: Tween = null
var _grow_burst_tween: Tween = null
var _last_grow_elapsed := -1
var _modal_tween: Tween = null
var _fail_tween: Tween = null
var _hint_notice_tween: Tween = null
var _length_fx_tween: Tween = null
var _petal_done_tween: Tween = null
var _petal_cleared := false


func _ready() -> void:
	for child in _grow_dots_box.get_children():
		if child is TextureRect:
			_grow_dots.append(child as TextureRect)
	_restart.pressed.connect(_restart_level)
	_back.pressed.connect(_exit_level)
	_seed_btn.pressed.connect(_copy_generated_seed)
	_seed_btn.visible = false
	_difficulty_label.visible = false
	_tag_list.visible = false
	_qa_watermark.visible = BuildInfo.is_qa()
	_title_pill.visible = false
	_overlay_restart.pressed.connect(_restart_level)
	_overlay_back.pressed.connect(_exit_level)
	_next.pressed.connect(_next_level_from_result)
	_pause_continue.pressed.connect(_close_pause_menu)
	_pause_restart.pressed.connect(_restart_level)
	_pause_next.pressed.connect(_next_level_from_pause)
	_pause_settings.pressed.connect(_open_settings)
	_pause_exit.pressed.connect(_exit_level)
	_pause_btn.pressed.connect(_open_pause_menu)
	_settings.connect("closed", _on_settings_closed)
	_hint_btn.pressed.connect(_on_hint_pressed)
	_top_view_btn.pressed.connect(func() -> void: top_view_toggled.emit())
	_minimap_btn.pressed.connect(func() -> void: minimap_toggled.emit())
	_minimap_canvas.bind_panel_controls({
		"panel": _minimap_panel,
		"zoom_slider": _minimap_panel.get_node("VBox/ZoomRow/ZoomSlider"),
		"resize_grip": _minimap_panel.get_node("VBox/ZoomRow/ResizeGrip"),
		"debug_bar": _minimap_panel.get_node("VBox/StepDebugBar"),
		"step_slider": _minimap_panel.get_node("VBox/StepDebugBar/StepSlider"),
		"step_label": _minimap_panel.get_node("VBox/StepDebugBar/StepLabel"),
	}, BuildInfo.is_dev() or BuildInfo.is_qa())
	_hint_notice_restart.pressed.connect(_restart_level)
	_hint_notice_close.pressed.connect(hide_hint_notice)
	_rating_option.item_selected.connect(_on_rating_selected)
	_rating_confirm.pressed.connect(_on_rating_confirm)
	_rating_skip.pressed.connect(_on_rating_skip)
	for i in TIER_CHOICES.size():
		_next_tier_option.add_item(TIER_CHOICE_LABELS[i])
		_pause_tier_option.add_item(TIER_CHOICE_LABELS[i])
	_next_config_card.visible = false
	_pause_config_card.visible = false
	_setup_rating_options()
	hide_result()
	_close_pause_menu()


func _input(event: InputEvent) -> void:
	if _settings.visible or get_viewport().is_input_handled():
		return
	if dialogue_active:
		return
	if playtest_mode and event.is_action_pressed("pause") and not event.is_echo():
		_close_pause_menu()
		playtest_exit_requested.emit()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("pause") and not event.is_echo() and not _overlay.visible:
		if _pause_overlay.visible:
			_close_pause_menu()
		else:
			_open_pause_menu()
		get_viewport().set_input_as_handled()


## 结算 / 暂停 / 设置任一面板打开时，关卡层应忽略 R 等快捷操作。
func is_modal_open() -> bool:
	return _overlay.visible or _pause_overlay.visible or _settings.visible


## 花瓣提供的步长：每片食物给最大身长增加的格数
func set_petal_gain(gain: int) -> void:
	_petal_value.text = "+%d" % gain if gain > 0 else str(gain)


## 本关没有花瓣时隐藏该信息块并收缩统计卡片
func set_petal_visible(visible_now: bool) -> void:
	_petal_block.visible = visible_now
	_petal_sep.visible = visible_now
	_stats_panel.reset_size()


func _is_reduced_motion() -> bool:
	var sm := get_node_or_null("/root/SettingsManager")
	if sm == null:
		return false
	var v: Variant = sm.get("reduced_motion")
	return v != null and bool(v)


## 本关花瓣是否全部吃完：吃完保留该栏，将 +N 切换为对勾图标（避免顶栏突兀塌缩）
func set_petal_cleared(cleared: bool) -> void:
	var just_cleared := cleared and not _petal_cleared
	_petal_cleared = cleared
	_petal_value.visible = not cleared
	_petal_done_icon.visible = cleared
	_petal_icon.modulate = Color(0.88, 0.94, 0.92, 0.80) if cleared else Color.WHITE
	if not cleared:
		if is_instance_valid(_petal_done_tween):
			_petal_done_tween.kill()
		_petal_done_icon.scale = Vector2.ONE
		return
	if just_cleared and not _is_reduced_motion():
		if is_instance_valid(_petal_done_tween):
			_petal_done_tween.kill()
		_petal_done_icon.pivot_offset = _petal_done_icon.size * 0.5
		_petal_done_icon.scale = Vector2(0.45, 0.45)
		_petal_done_tween = create_tween()
		_petal_done_tween.tween_property(_petal_done_icon, "scale", Vector2(1.18, 1.18), 0.14).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_petal_done_tween.tween_property(_petal_done_icon, "scale", Vector2.ONE, 0.16).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	else:
		_petal_done_icon.scale = Vector2.ONE


## 吃到花瓣时触发管道进度条与数字弹跳/闪烁反馈
func pulse_length_gain() -> void:
	if is_instance_valid(_length_fx_tween):
		_length_fx_tween.kill()
	_length_gauge.pivot_offset = _length_gauge.size * 0.5
	_length_value.pivot_offset = _length_value.size * 0.5
	_length_icon.pivot_offset = _length_icon.size * 0.5
	if _is_reduced_motion():
		_length_gauge.scale = Vector2.ONE
		_length_value.scale = Vector2.ONE
		_length_icon.scale = Vector2.ONE
		_length_value.modulate = Color.WHITE
		_length_bar.modulate = Color(1.25, 1.35, 1.40, 1.0)
		_length_fx_tween = create_tween()
		_length_fx_tween.tween_property(_length_bar, "modulate", Color.WHITE, 0.20).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		return
	_length_gauge.scale = Vector2.ONE
	_length_value.scale = Vector2.ONE
	_length_icon.scale = Vector2.ONE
	_length_value.modulate = Color(0.55, 1.0, 1.0, 1.0)
	_length_bar.modulate = Color(1.42, 1.56, 1.62, 1.0)
	_length_fx_tween = create_tween().set_parallel(true)
	_length_fx_tween.tween_property(_length_gauge, "scale", Vector2(1.13, 1.22), 0.09).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_length_fx_tween.tween_property(_length_icon, "scale", Vector2(1.22, 1.22), 0.09).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_length_fx_tween.tween_property(_length_value, "scale", Vector2(1.22, 1.22), 0.09).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_length_fx_tween.tween_property(_length_gauge, "scale", Vector2.ONE, 0.22).set_delay(0.09).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_length_fx_tween.tween_property(_length_icon, "scale", Vector2.ONE, 0.22).set_delay(0.09).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_length_fx_tween.tween_property(_length_value, "scale", Vector2.ONE, 0.22).set_delay(0.09).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_length_fx_tween.tween_property(_length_value, "modulate", Color.WHITE, 0.30).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_length_fx_tween.tween_property(_length_bar, "modulate", Color.WHITE, 0.32).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


## 当前身长 / 身长上限 + 叠字进度条
func set_length(current: int, maximum: int) -> void:
	_length_value.text = "%d/%d" % [current, maximum]
	var ratio := clampf(float(current) / float(maxi(maximum, 1)), 0.0, 1.0)
	_length_bar.value = ratio * 100.0
	var near_cap := maximum > 0 and current >= maximum
	_length_value.add_theme_color_override("font_color", COLOR_BAR_TEXT_URGENT if near_cap else COLOR_BAR_TEXT_NORMAL)


## 花丛（机关）距下次生长的剩余有效步数（1–24 步压缩花苞图元表达，含步进微弹与预警呼吸）
func set_growth_countdown(steps_left: int, interval: int = 0) -> void:
	if interval > 0:
		_growth_interval = interval
	elif steps_left > _growth_interval:
		_growth_interval = steps_left
	var st := GrowDotsHelper.compute_slot_states(steps_left, _growth_interval)
	var caps: Array = st["capacities"]
	var filled: Array = st["filled"]
	var raw_elapsed: int = int(st["raw_elapsed"])
	var active_slot: int = int(st["active_slot"])
	var lit_slots: Array = st["lit_slots"]
	var urgent: bool = bool(st["urgent"])
	for i in _grow_dots.size():
		var dot := _grow_dots[i]
		dot.visible = i < caps.size()
		if not dot.visible:
			continue
		dot.texture = GrowDotsHelper.texture_for(int(caps[i]), int(filled[i]), urgent)
	_grow_block.tooltip_text = "花丛生长：还剩 %d / %d 步" % [maxi(steps_left, 0), _growth_interval]
	# Stage 1: 每走 1 步刚递增的那颗槽位做一次微弹 + 暖粉闪光（支持半填/三分之一填）
	if _last_grow_elapsed >= 0 and raw_elapsed > _last_grow_elapsed and active_slot >= 0 and active_slot < _grow_dots.size():
		var new_dot := _grow_dots[active_slot]
		new_dot.pivot_offset = new_dot.size * 0.5
		if not _is_reduced_motion():
			var dtw := create_tween().set_parallel(true)
			new_dot.scale = Vector2(0.65, 0.65)
			new_dot.modulate = Color(1.55, 1.15, 1.35, 1.0)
			dtw.tween_property(new_dot, "scale", Vector2(1.34, 1.34), 0.08).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
			dtw.tween_property(new_dot, "scale", Vector2.ONE, 0.12).set_delay(0.08).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
			dtw.tween_property(new_dot, "modulate", Color.WHITE, 0.20).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		else:
			new_dot.modulate = Color(1.35, 1.05, 1.20, 1.0)
			create_tween().tween_property(new_dot, "modulate", Color.WHITE, 0.18)
	_last_grow_elapsed = raw_elapsed
	_set_growth_urgent_pulse(urgent, lit_slots)


## Stage 2: 剩 1 步生长预警 —— 强化花核呼吸 + 已部分/完全点亮槽位同步脉冲
func _set_growth_urgent_pulse(active: bool, lit_slots: Array = []) -> void:
	if is_instance_valid(_urgent_tween):
		_urgent_tween.kill()
		_urgent_tween = null
	if is_instance_valid(_urgent_dots_tween):
		_urgent_dots_tween.kill()
		_urgent_dots_tween = null
	_grow_icon.pivot_offset = _grow_icon.size * 0.5
	_grow_icon.scale = Vector2.ONE
	_grow_icon.modulate = Color.WHITE
	for dot in _grow_dots:
		dot.scale = Vector2.ONE
		dot.modulate = Color.WHITE
	if not active or not _grow_block.visible:
		return
	var rm := _is_reduced_motion()
	if rm:
		_urgent_tween = create_tween().set_loops()
		_urgent_tween.tween_property(_grow_icon, "modulate", Color(1.30, 0.90, 0.96, 1.0), 0.28).set_trans(Tween.TRANS_SINE)
		_urgent_tween.tween_property(_grow_icon, "modulate", Color.WHITE, 0.28).set_trans(Tween.TRANS_SINE)
		return
	_urgent_tween = create_tween().set_loops().set_parallel(true)
	_urgent_tween.tween_property(_grow_icon, "scale", Vector2(1.24, 1.24), 0.28).set_trans(Tween.TRANS_SINE)
	_urgent_tween.tween_property(_grow_icon, "modulate", Color(1.32, 0.92, 0.98, 1.0), 0.28).set_trans(Tween.TRANS_SINE)
	_urgent_tween.chain().set_parallel(true)
	_urgent_tween.tween_property(_grow_icon, "scale", Vector2.ONE, 0.28).set_trans(Tween.TRANS_SINE)
	_urgent_tween.tween_property(_grow_icon, "modulate", Color.WHITE, 0.28).set_trans(Tween.TRANS_SINE)

	if not lit_slots.is_empty():
		_urgent_dots_tween = create_tween().set_loops()
		var up_tw := _urgent_dots_tween.parallel()
		for raw_idx in lit_slots:
			var idx := int(raw_idx)
			if idx >= 0 and idx < _grow_dots.size() and _grow_dots[idx].visible:
				var d := _grow_dots[idx]
				d.pivot_offset = d.size * 0.5
				up_tw.tween_property(d, "scale", Vector2(1.16, 1.16), 0.28).set_trans(Tween.TRANS_SINE)
		var dn_tw := _urgent_dots_tween.chain().parallel()
		for raw_idx in lit_slots:
			var idx := int(raw_idx)
			if idx >= 0 and idx < _grow_dots.size() and _grow_dots[idx].visible:
				dn_tw.tween_property(_grow_dots[idx], "scale", Vector2.ONE, 0.28).set_trans(Tween.TRANS_SINE)


## Stage 3: 花丛正式生长瞬间 —— 花核强弹旋闪 + 整排花苞波浪盛放扫过
func pulse_growth_trigger() -> void:
	if not _grow_block.visible:
		return
	if is_instance_valid(_grow_burst_tween):
		_grow_burst_tween.kill()
		_grow_burst_tween = null
	if is_instance_valid(_urgent_tween):
		_urgent_tween.kill()
		_urgent_tween = null
	if is_instance_valid(_urgent_dots_tween):
		_urgent_dots_tween.kill()
		_urgent_dots_tween = null
	_grow_icon.pivot_offset = _grow_icon.size * 0.5
	_grow_icon.scale = Vector2.ONE
	_grow_icon.rotation = 0.0
	if _is_reduced_motion():
		_grow_icon.modulate = Color(1.45, 1.05, 1.35, 1.0)
		_grow_burst_tween = create_tween().set_parallel(true)
		_grow_burst_tween.tween_property(_grow_icon, "modulate", Color.WHITE, 0.24).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		for dot in _grow_dots:
			if dot.visible:
				dot.modulate = Color(1.45, 1.05, 1.35, 1.0)
				_grow_burst_tween.tween_property(dot, "modulate", Color.WHITE, 0.24).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		return
	_grow_icon.modulate = Color(1.75, 1.10, 1.55, 1.0)
	_grow_burst_tween = create_tween().set_parallel(true)
	_grow_burst_tween.tween_property(_grow_icon, "scale", Vector2(1.40, 1.40), 0.10).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_grow_burst_tween.tween_property(_grow_icon, "scale", Vector2.ONE, 0.24).set_delay(0.10).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_grow_burst_tween.tween_property(_grow_icon, "rotation", 0.20, 0.08).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_grow_burst_tween.tween_property(_grow_icon, "rotation", -0.14, 0.10).set_delay(0.08).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	_grow_burst_tween.tween_property(_grow_icon, "rotation", 0.0, 0.14).set_delay(0.18).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_grow_burst_tween.tween_property(_grow_icon, "modulate", Color.WHITE, 0.34).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	var wave_idx := 0
	for dot in _grow_dots:
		if not dot.visible:
			continue
		dot.pivot_offset = dot.size * 0.5
		dot.scale = Vector2.ONE
		var dly := float(wave_idx) * 0.03
		dot.modulate = Color(1.65, 1.05, 1.48, 1.0)
		_grow_burst_tween.tween_property(dot, "scale", Vector2(1.38, 1.38), 0.09).set_delay(dly).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_grow_burst_tween.tween_property(dot, "scale", Vector2.ONE, 0.20).set_delay(dly + 0.09).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_grow_burst_tween.tween_property(dot, "modulate", Color.WHITE, 0.28).set_delay(dly).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		wave_idx += 1


## 本关无机关时隐藏生长倒计时并收缩统计卡片
func set_growth_visible(visible_now: bool) -> void:
	_grow_block.visible = visible_now
	_grow_sep.visible = visible_now
	if not visible_now:
		_set_growth_urgent_pulse(false)
	_stats_panel.reset_size()


## 顶栏关卡标题：第 N 关 · 关卡名
func set_level_title(title: String) -> void:
	_level_title.text = title
	_title_pill.visible = not title.is_empty()
	_title_pill.reset_size()


## 随机关卡：显示"复制种子"按钮并记录当前种子。
func set_generated_seed(seed_value: int) -> void:
	_generated_seed = seed_value
	_seed_btn.visible = seed_value > 0
	_seed_btn.text = "复制种子"


## 随机关卡：显示实测难度分、真实最短步数、生成模型与障碍模型。
func set_difficulty(score: int, steps: int, model: String = "", generator: String = "",
		tier: String = "", mode: String = "", requested_tier: String = "") -> void:
	var text := "难度 %d" % score
	if not tier.is_empty():
		text += " (%s)" % tier
	text += " · %d 步" % steps
	if not generator.is_empty():
		text += " · " + generator
	if not model.is_empty():
		text += " / " + model
	if not requested_tier.is_empty() and requested_tier != tier.to_lower():
		text += " · 请求%s" % TIER_LABELS.get(requested_tier, requested_tier)
	_difficulty_label.text = text
	_difficulty_label.visible = score > 0
	if mode.begins_with("fallback"):
		_difficulty_label.add_theme_color_override("font_color", Color(1.0, 0.80, 0.50, 0.98))
	else:
		_difficulty_label.add_theme_color_override("font_color", Color(0.96, 0.94, 0.89, 0.96))


## release 随机关卡：只显示玩家可理解的难度档，不暴露算法分/模型/标签。
func set_player_difficulty(tier: String) -> void:
	if tier.is_empty():
		_difficulty_label.visible = false
		return
	_difficulty_label.text = "难度 " + str(TIER_LABELS.get(tier.to_lower(), tier))
	_difficulty_label.visible = true
	_difficulty_label.add_theme_color_override("font_color", Color(1.0, 0.988, 0.92, 1.0))


## 随机关卡：左上角纵向列出事后标签（每行一个）。
func set_tags(tags: Array) -> void:
	var lines: Array[String] = []
	for tag in tags:
		var key := str(tag)
		lines.append(TAG_LABELS.get(key, key))
	_tag_list.text = "\n".join(lines)
	_tag_list.visible = not lines.is_empty()
	_tag_list.reset_size()


func _copy_generated_seed() -> void:
	if _generated_seed <= 0:
		return
	DisplayServer.clipboard_set(str(_generated_seed))
	_seed_btn.text = "已复制"
	await get_tree().create_timer(1.2).timeout
	if is_instance_valid(_seed_btn):
		_seed_btn.text = "复制种子"


## 结算面板：victory=true 时显示"下一关"按钮与成绩胶囊；评分面板仅在随机关卡显示。
func show_result(text: String, victory := false, steps: int = -1, best_steps: int = -1) -> void:
	_close_pause_menu()
	hide_fail_banner()
	hide_hint_notice()
	_victory_badge.visible = victory
	if victory and steps >= 0:
		_overlay_text.text = "胜利！"
		_stats_row.visible = true
		_steps_label.text = "步数 %d" % steps
		_best_pill.visible = best_steps > 0
		if best_steps > 0:
			_best_label.text = "最佳 %d" % best_steps
	else:
		_overlay_text.text = text
		_stats_row.visible = false
	_overlay_text.add_theme_color_override("font_color", COLOR_VICTORY if victory else COLOR_NORMAL)
	_next.visible = victory and not playtest_mode
	if victory:
		_refresh_next_config()
	else:
		_next_config_card.visible = false
	_reset_rating_panel()
	_overlay.visible = true
	_animate_modal(_overlay_dim, _overlay_panel)
	if victory:
		if not _is_reduced_motion():
			_victory_badge.scale = Vector2(1.45, 1.45)
			_victory_badge.rotation = -0.14
			var btw := create_tween().set_parallel(true)
			btw.tween_property(_victory_badge, "scale", Vector2.ONE, 0.34).set_delay(0.12).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
			btw.tween_property(_victory_badge, "rotation", 0.0, 0.32).set_delay(0.12).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_next.grab_focus()
	else:
		_overlay_restart.grab_focus()


func hide_result() -> void:
	_overlay.visible = false
	_rating_card.visible = false
	hide_fail_banner()
	hide_hint_notice()


## 非模态提示状态通知（例如偏离解法后进入不可解态）；duration_sec > 0 自动消失。
func show_hint_notice(text: String, show_restart: bool = true, duration_sec: float = 6.0) -> void:
	if not is_instance_valid(_hint_notice_panel):
		return
	if is_instance_valid(_hint_notice_tween):
		_hint_notice_tween.kill()
		_hint_notice_tween = null
	_hint_notice_text.text = text
	_hint_notice_restart.visible = show_restart
	_hint_notice_panel.visible = true
	_hint_notice_panel.reset_size()
	_hint_notice_panel.modulate.a = 1.0 if _is_reduced_motion() else 0.0
	_hint_notice_tween = create_tween()
	if not _is_reduced_motion():
		_hint_notice_tween.tween_property(_hint_notice_panel, "modulate:a", 1.0, 0.18).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	if duration_sec > 0.0:
		_hint_notice_tween.tween_interval(duration_sec)
		_hint_notice_tween.tween_property(_hint_notice_panel, "modulate:a", 0.0, 0.30).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		_hint_notice_tween.tween_callback(func() -> void:
			if is_instance_valid(_hint_notice_panel):
				_hint_notice_panel.visible = false
		)


func hide_hint_notice() -> void:
	if is_instance_valid(_hint_notice_tween):
		_hint_notice_tween.kill()
		_hint_notice_tween = null
	if is_instance_valid(_hint_notice_panel):
		_hint_notice_panel.visible = false


## 失败横幅：屏幕下部提示按 R 重试；失败不是模态，玩家仍可按 R。
func show_fail_banner(text := "本关已失败，按 R 重试本关卡") -> void:
	_close_pause_menu()
	_fail_banner_label.text = text
	_fail_banner.visible = true
	if is_instance_valid(_fail_tween):
		_fail_tween.kill()
	_fail_banner.modulate.a = 0.0
	_fail_tween = create_tween()
	_fail_tween.tween_property(_fail_banner, "modulate:a", 1.0, 0.22).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func hide_fail_banner() -> void:
	_fail_banner.visible = false


func set_hint_available(value: bool) -> void:
	_hint_btn.disabled = not value
	if not value:
		set_hint_active(false)


func set_hint_active(value: bool) -> void:
	_hint_btn.tooltip_text = "重播提示" if value else "提示"
	_hint_btn.theme_type_variation = &"IconButtonActive" if value else &"IconButton"

func set_top_view_available(value: bool) -> void:
	_top_view_btn.visible = value

func set_top_view_active(active: bool) -> void:
	_top_view_btn.tooltip_text = "恢复斜视角 (V)" if active else "俯视角 (V)"
	_top_view_btn.theme_type_variation = &"IconButtonActive" if active else &"IconButton"

func set_minimap_visible(open: bool) -> void:
	_minimap_panel.visible = open and not dialogue_active
	_minimap_btn.theme_type_variation = &"IconButtonActive" if open else &"IconButton"

func is_minimap_visible() -> bool:
	return _minimap_panel.visible

func update_minimap(snapshot: Dictionary, reset_history: bool = false) -> void:
	if _minimap_canvas != null:
		_minimap_canvas.push_live_snapshot(snapshot, reset_history)


func set_rating_recorded(score: int) -> void:
	_rating_result.visible = true
	if score < 0:
		_rating_result.text = "已跳过"
	elif BuildInfo.is_qa() or BuildInfo.is_dev():
		_rating_result.text = "已记录：你的 %d" % score
	else:
		_rating_result.text = "已记录，谢谢！"


func _on_hint_pressed() -> void:
	hint_toggled.emit()


func _setup_rating_options() -> void:
	_rating_option.clear()
	_rating_option.add_item("请选择")
	for v in range(0, 101, 10):
		_rating_option.add_item(str(v))
	_rating_option.selected = 0
	_rating_confirm.disabled = true


func _reset_rating_panel() -> void:
	# 评分卡只在随机关卡且已同意遥测时显示；release 不收集自由文本备注。
	_rating_card.visible = GameManager.generated_mode and Telemetry.can_collect()
	_rating_option.visible = true
	_rating_note.visible = BuildInfo.is_qa() or BuildInfo.is_dev()
	_rating_buttons.visible = true
	_rating_result.visible = false
	_rating_option.disabled = false
	_rating_note.editable = true
	_rating_confirm.disabled = true
	_rating_skip.disabled = false
	_rating_option.selected = 0
	_rating_note.text = ""


func _on_rating_selected(index: int) -> void:
	_rating_confirm.disabled = index <= 0


func _on_rating_confirm() -> void:
	var idx := _rating_option.selected
	if idx <= 0:
		return
	var score := (idx - 1) * 10
	_disable_rating_controls()
	_rating_result.visible = true
	_rating_result.text = "已记录：你的 %d" % score
	rating_submitted.emit(score, "medium", _rating_note.text)


func _on_rating_skip() -> void:
	_disable_rating_controls()
	_rating_result.visible = true
	_rating_result.text = "已跳过"
	rating_submitted.emit(-1, "low", "skipped")


func _disable_rating_controls() -> void:
	_rating_option.disabled = true
	_rating_note.editable = false
	_rating_confirm.disabled = true
	_rating_skip.disabled = true


func set_dialogue_active(value: bool) -> void:
	dialogue_active = value
	_top_area.visible = not value
	if value:
		_minimap_panel.visible = false


func _open_pause_menu() -> void:
	_refresh_next_config()
	_pause_overlay.visible = true
	get_tree().paused = true
	_animate_modal(_pause_dim, _pause_panel)
	_pause_continue.grab_focus()


func _animate_modal(dim: ColorRect, panel: PanelContainer) -> void:
	if is_instance_valid(_modal_tween):
		_modal_tween.kill()
	panel.reset_size()
	panel.pivot_offset = panel.size * 0.5
	dim.modulate.a = 0.0
	panel.modulate.a = 0.0
	panel.scale = Vector2(0.92, 0.92)
	_modal_tween = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS).set_parallel(true)
	_modal_tween.tween_property(dim, "modulate:a", 1.0, 0.16)
	_modal_tween.tween_property(panel, "modulate:a", 1.0, 0.18)
	_modal_tween.tween_property(panel, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _open_settings() -> void:
	_settings.call("open")


func _on_settings_closed() -> void:
	_pause_continue.grab_focus()


func _close_pause_menu() -> void:
	get_tree().paused = false
	_pause_overlay.visible = false
	var vp := get_viewport()
	if vp != null:
		vp.gui_release_focus()


func _restart_level() -> void:
	hide_hint_notice(); _close_pause_menu()
	if playtest_mode:
		playtest_restart_requested.emit(); return
	GameManager.restart_level()

func _exit_level() -> void:
	_close_pause_menu()
	if playtest_mode:
		playtest_exit_requested.emit(); return
	GameManager.back_to_level_select()

func _next_level_from_result() -> void:
	_start_next_code(_selected_tier(_next_tier_option), _next_seed_input.text.strip_edges())

func _next_level_from_pause() -> void:
	_start_next_code(_selected_tier(_pause_tier_option), _pause_seed_input.text.strip_edges())

func _start_next_code(tier: String, seed_code: String) -> void:
	_close_pause_menu(); GameManager.start_next_level_with_code(tier, seed_code)

func _start_next(tier: String, seed_value: int) -> void:
	_close_pause_menu(); GameManager.start_next_level_with(tier, seed_value)


func _refresh_next_config() -> void:
	var tier_index := TIER_CHOICES.find(GameManager.generated_tier)
	if tier_index < 0:
		tier_index = 1
	_next_tier_option.select(tier_index)
	_pause_tier_option.select(tier_index)
	_next_seed_input.text = ""
	_pause_seed_input.text = ""
	_next_config_card.visible = GameManager.generated_mode
	_pause_config_card.visible = GameManager.generated_mode


func _selected_tier(option: OptionButton) -> String:
	var index := option.selected
	return TIER_CHOICES[index] if index >= 0 and index < TIER_CHOICES.size() else ""


func _seed_value(input: LineEdit) -> int:
	var text := input.text.strip_edges()
	if not text.is_valid_int():
		return 0
	return maxi(int(text), 0)


func _exit_tree() -> void:
	get_tree().paused = false
