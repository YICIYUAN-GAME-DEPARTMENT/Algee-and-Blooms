class_name LevelHintController
extends RefCounted
## ============================================================================
## LevelHintController — 局内全路线提示编排器（纯流程控制，无 UI 节点创建）
## ----------------------------------------------------------------------------
## 职责：
##   · 点击提示始终从当前精确 RuleState 求解剩余全路线并重新播放一遍（不随走随缩）；
##   · 3D 舞台调用 Hint3DView.play_timeline（弱底图错道 + 光点彗尾 + 7s 后自动消隐）；
##   · 玩家在提示后偏离可解路线时，用轻量预算探测当前局面，若确证无解则弹非模态提醒；
##   · 2D 回退路径传精确格序列给 HintOverlay.show_cells，根治 cells.find(head) 倒跳 Bug。
## ============================================================================

const HINT_SOLVE_BUDGET := 2_000_000
const DEVIATION_PROBE_BUDGET := 80_000

var _state: LevelState = null
var _hud: LevelHUD = null
var _stage3d: LevelStage3D = null
var _overlay: LevelOverlayFlow = null

var _initial_route_cache := ""
var _initial_cache_ready := false
var _active_route := ""
var _expected_cursor := 0
var _watching_deviation := false
var _unsolvable_notified := false
var _hint_used_count := 0


func bind(state: LevelState, hud: LevelHUD, stage3d: LevelStage3D, overlay: LevelOverlayFlow) -> void:
	_state = state
	_hud = hud
	_stage3d = stage3d
	_overlay = overlay


func set_stage3d(stage3d: LevelStage3D) -> void:
	_stage3d = stage3d


func reset_cache() -> void:
	_initial_route_cache = ""
	_initial_cache_ready = false
	_active_route = ""
	_expected_cursor = 0
	_watching_deviation = false
	_unsolvable_notified = false


func hint_used_count() -> int:
	return _hint_used_count


func request_hint(is_finished: bool, story_active: bool, generated_active: bool, reduced_motion: bool) -> void:
	if is_finished or story_active or _state == null:
		return
	var route := _resolve_current_route(generated_active)
	if route.is_empty():
		return
	var tl: Dictionary = _state.build_route_timeline(route)
	if int(tl.get("total_steps", 0)) <= 0:
		return

	_hint_used_count += 1
	_active_route = route
	_expected_cursor = 0
	_watching_deviation = true
	_unsolvable_notified = false
	if is_instance_valid(_hud):
		_hud.hide_hint_notice()

	if _stage3d != null:
		_stage3d.play_hint_timeline(tl, reduced_motion, _on_playback_finished)
		if is_instance_valid(_hud):
			_hud.set_hint_active(true)
	elif _overlay != null:
		var cells := _cells_from_timeline(tl)
		_overlay.show_hint_cells(cells, _state.steps)
		if is_instance_valid(_hud):
			_hud.set_hint_active(true)


func on_player_moved(dir_char: String, is_finished: bool, is_failed: bool) -> void:
	if not _watching_deviation or is_finished or is_failed or _unsolvable_notified:
		return
	if _state == null or _active_route.is_empty() or dir_char.is_empty():
		return
	if _expected_cursor < _active_route.length() and _active_route.substr(_expected_cursor, 1) == dir_char:
		_expected_cursor += 1
		return
	# 玩家偏离了当前提示路线：保持画面不变，只做轻量残局无解探测
	_expected_cursor = _active_route.length() + 1
	var probe: Dictionary = _state.solve_astar_from_current(DEVIATION_PROBE_BUDGET)
	if str(probe.get("status", "")) == "UNSOLVABLE":
		_unsolvable_notified = true
		if is_instance_valid(_hud):
			_hud.show_hint_notice("当前状态已无解，按 R 可重开本关", true, 6.0)


func hide_hint() -> void:
	if _stage3d != null:
		_stage3d.hide_hint()
	if _overlay != null:
		_overlay.hide_hint()
	if is_instance_valid(_hud):
		_hud.set_hint_active(false)


func resolve_route_for_compat(generated_active: bool) -> String:
	return _resolve_current_route(generated_active)


func _resolve_current_route(generated_active: bool) -> String:
	if _state.steps == 0 and generated_active and not GameManager.generated_route.is_empty():
		return GameManager.generated_route
	if _state.steps == 0 and _initial_cache_ready and not _initial_route_cache.is_empty():
		return _initial_route_cache
	var solved: Dictionary = _state.solve_astar_from_current(HINT_SOLVE_BUDGET)
	var status := str(solved.get("status", "UNKNOWN"))
	if status == "SOLVABLE":
		var r := str(solved.get("route", ""))
		if _state.steps == 0:
			_initial_route_cache = r
			_initial_cache_ready = true
		return r
	hide_hint()
	if status == "UNSOLVABLE":
		_unsolvable_notified = true
		if is_instance_valid(_hud):
			_hud.show_hint_notice("当前状态已无解，按 R 可重开本关", true, 6.0)
	else:
		if is_instance_valid(_hud):
			_hud.show_hint_notice("当前局面较复杂，暂未找到路线", false, 4.0)
	return ""


func _on_playback_finished() -> void:
	if is_instance_valid(_hud):
		_hud.set_hint_active(false)


static func _cells_from_timeline(tl: Dictionary) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var frames: Array = tl.get("frames", [])
	for raw_f in frames:
		var fd: Dictionary = raw_f
		cells.append(fd.get("head", Vector2i.ZERO) as Vector2i)
	return cells
