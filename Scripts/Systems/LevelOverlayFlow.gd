class_name LevelOverlayFlow
extends RefCounted
## ============================================================================
## LevelOverlayFlow — 剧情覆盖层与解法提示覆盖层的懒实例与显示流程（纯表现层 helper）
## ----------------------------------------------------------------------------
## 职责：
##   · 运行时懒实例化 DialogueOverlay（挂 Level 子节点）并按原信号时序播剧情；
##   · 剧情期间抑制/恢复 HUD 提示可用性与暂停；
##   · 懒实例化 HintOverlay（挂 World，排在 PlayerCells 前）并显示/隐藏路线；
##   · 记录提示使用次数（供评分遥测读取）。
## 不负责：
##   · 解法求解（Level._route_for_hint 调 LevelState.solve_exact 后把路线字符串传入）；
##   · 胜负判定/输入锁/剧情触发时机（Level 编排）；不新增节点名或场景结构。
## ============================================================================

## 剧情覆盖层场景（运行时按需实例，场景树见 Scenes/Dialogue/DialogueOverlay.tscn）
const DIALOGUE_SCENE_PATH := "res://Scenes/Dialogue/DialogueOverlay.tscn"
const HINT_OVERLAY_SCENE := preload("res://Scenes/UI/HintOverlay.tscn")

var _host: Node = null
var _world: Node2D = null
var _hud: LevelHUD = null
var _player_cells: TileMapLayer = null
## 剧情覆盖层（运行时懒实例化的 DialogueOverlay）
var _dialogue: DialogueOverlay = null
## 解法提示覆盖层（运行时懒实例化）
var _hint_overlay: HintOverlay = null
var _hint_used_count := 0
var _hint_first_step := -1


func bind(host: Node, world: Node2D, hud: LevelHUD, player_cells: TileMapLayer) -> void:
	_host = host
	_world = world
	_hud = hud
	_player_cells = player_cells


## 非阻塞底部气泡对话：立即开始播放，不隐藏 HUD、不禁用提示或暂停。
func start_story(level_id: int, story_path: String) -> void:
	var overlay := _ensure_dialogue(level_id)
	if overlay == null:
		return
	overlay.play(story_path)


## 静默登记本关剧情：不自动弹出气泡，仅显示左下角折角文件回看/重播图标。
func register_level_story(level_id: int, story_path: String) -> void:
	var overlay := _ensure_dialogue(level_id)
	if overlay == null:
		return
	overlay.register_story(story_path)


func notify_player_step(step_count: int) -> void:
	if _dialogue != null and is_instance_valid(_dialogue):
		_dialogue.notify_player_step(step_count)


func is_history_open() -> bool:
	return _dialogue != null and is_instance_valid(_dialogue) and _dialogue.is_history_open()


## 兼容旧签名：转发至非阻塞 start_story。
func play_story(level_id: int, story_path: String, _hint_allowed: Callable) -> void:
	start_story(level_id, story_path)


func _ensure_dialogue(level_id: int) -> DialogueOverlay:
	if _dialogue == null:
		var scene := load(DIALOGUE_SCENE_PATH) as PackedScene
		if scene == null:
			push_error("Level %d: 无法加载剧情覆盖层 %s" % [level_id, DIALOGUE_SCENE_PATH])
			return null
		_dialogue = scene.instantiate() as DialogueOverlay
		_host.add_child(_dialogue)
	return _dialogue


func _ensure_hint_overlay() -> void:
	if _hint_overlay != null:
		return
	_hint_overlay = HINT_OVERLAY_SCENE.instantiate() as HintOverlay
	_world.add_child(_hint_overlay)
	if _player_cells != null:
		_world.move_child(_hint_overlay, _player_cells.get_index())
	_hint_overlay.visible = false


## 显示 / 隐藏解法提示；路线只做视觉引导，不移动玩家、不改变规则。
## route_provider 由 Level 传入（LevelState 求解 → 路线字符串）；本 helper 只做覆盖层显示。
func toggle_hint(is_finished: bool, story_active: bool, route_provider: Callable,
		spawn_cell: Vector2i, head_cell: Vector2i, steps: int) -> void:
	if is_finished or story_active:
		return
	_ensure_hint_overlay()
	if _hint_overlay.visible:
		_hint_overlay.hide_route()
		_hud.set_hint_active(false)
		return
	var route := str(route_provider.call())
	if route.is_empty():
		_hud.set_hint_available(false)
		return
	_hint_used_count += 1
	if _hint_first_step < 0:
		_hint_first_step = steps
	_hint_overlay.show_route(route, spawn_cell, head_cell)
	_hud.set_hint_active(true)


func show_hint_cells(cells: Array[Vector2i], steps: int) -> void:
	_ensure_hint_overlay()
	if cells.size() < 2:
		return
	_hint_used_count += 1
	if _hint_first_step < 0:
		_hint_first_step = steps
	_hint_overlay.show_cells(cells)
	if is_instance_valid(_hud):
		_hud.set_hint_active(true)


func hide_hint() -> void:
	if _hint_overlay != null and is_instance_valid(_hint_overlay):
		_hint_overlay.hide_route()
	if is_instance_valid(_hud):
		_hud.set_hint_active(false)


func hint_used_count() -> int:
	return _hint_used_count
