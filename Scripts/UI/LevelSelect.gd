extends Control
## ============================================================================
## LevelSelect — 选关界面（双列卡片网格；测试期全开，展示通关状态与最佳步数）
## ============================================================================

const LEVEL_CARD_SCENE: PackedScene = preload("res://Scenes/UI/LevelCard.tscn")
const COLOR_CLEARED := Color(0.76, 0.36, 0.2, 1.0)
const COLOR_PENDING := Color(0.38, 0.52, 0.42, 0.85)
const FLOWER_PENDING_TINT := Color(0.55, 0.68, 0.58, 0.26)

@onready var _list: GridContainer = $Frame/Margin/Layout/Scroll/CardMargin/List
@onready var _scroll: ScrollContainer = $Frame/Margin/Layout/Scroll
@onready var _empty_state: Label = $Frame/Margin/Layout/EmptyState
@onready var _progress_pill: PanelContainer = $Frame/Margin/Layout/Header/ProgressPill
@onready var _progress_label: Label = $Frame/Margin/Layout/Header/ProgressPill/ProgressLabel
@onready var _back: Button = $Frame/Margin/Layout/Header/BackButton


func _ready() -> void:
	_back.pressed.connect(GameManager.back_to_main_menu)
	_scan_levels()


func _scan_levels() -> void:
	var levels := GameManager.list_levels()
	if levels.is_empty():
		_show_empty_state()
		return

	var cleared_count := 0
	for entry: Dictionary in levels:
		var card := LEVEL_CARD_SCENE.instantiate() as Button
		if card == null:
			push_error("LevelSelect: LevelCard.tscn 根节点必须是 Button")
			return
		var level_id: int = int(entry.id)
		var best: int = SaveManager.best_steps_for("level_%d" % level_id)
		var is_cleared := best > 0
		if is_cleared:
			cleared_count += 1

		var num_label := card.get_node("Row/Badge/Number") as Label
		var name_label := card.get_node("Row/Info/Name") as Label
		var meta_label := card.get_node("Row/Info/Meta") as Label
		var flower_icon := card.get_node("Row/StatusSlot/FlowerIcon") as TextureRect
		var cleared_stamp := card.get_node_or_null("Row/StatusSlot/ClearedStamp") as TextureRect
		var badge := card.get_node("Row/Badge") as PanelContainer

		num_label.text = "%02d" % level_id
		name_label.text = str(entry.name)
		if is_cleared:
			meta_label.text = "最佳 %d 步" % best
			meta_label.add_theme_color_override("font_color", COLOR_CLEARED)
			flower_icon.visible = false
			if cleared_stamp != null:
				cleared_stamp.visible = true
			badge.theme_type_variation = &"Badge"
			num_label.add_theme_color_override("font_color", Color(1, 0.984, 0.902, 1))
		else:
			meta_label.text = "未通关"
			meta_label.add_theme_color_override("font_color", COLOR_PENDING)
			flower_icon.visible = true
			flower_icon.modulate = FLOWER_PENDING_TINT
			if cleared_stamp != null:
				cleared_stamp.visible = false
			badge.theme_type_variation = &"BadgeMuted"
			num_label.add_theme_color_override("font_color", Color(0.961, 0.902, 0.816, 0.92))

		var path: String = entry.path
		card.pressed.connect(func(): GameManager.start_level(path))
		_list.add_child(card)

	_progress_pill.visible = true
	_progress_label.text = "已通关 %d / %d" % [cleared_count, levels.size()]


func _show_empty_state() -> void:
	_scroll.visible = false
	_progress_pill.visible = false
	_empty_state.visible = true
