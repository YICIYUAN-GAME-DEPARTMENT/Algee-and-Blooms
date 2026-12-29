class_name EditorRoutePlaybackController
extends RefCounted
## ============================================================================
## EditorRoutePlaybackController — 2D 编辑器求解/逃课路线连续步进回放控制器
## ----------------------------------------------------------------------------
## 职责：管理 tools/LevelEditor.tscn 声明的 RoutePlaybackBar，构建 RouteTimeline，
##       驱动滑块/单步/播放暂停，将 active step 同步至 EditorCanvas2D 叠层。
## 不负责：创建 UI 节点（全部由 .tscn 声明）。
## ============================================================================

const STEP_SEC := 0.25
const EVENT_PAUSE_SEC := 0.18

var _bar: PanelContainer = null
var _btn_start: Button = null
var _btn_prev: Button = null
var _btn_play: Button = null
var _btn_next: Button = null
var _btn_end: Button = null
var _btn_clear: Button = null
var _slider: HSlider = null
var _label: Label = null
var _canvas: EditorCanvas2D = null

var _timeline: Dictionary = {}
var _total_steps := 0
var _step := -1
var _playing := false
var _accum := 0.0
var _suppress_slider := false


func bind(bar: PanelContainer, canvas: EditorCanvas2D) -> void:
	_bar = bar
	_canvas = canvas
	if _bar == null:
		return
	var row := _bar.get_node("PlaybackRow")
	_btn_start = row.get_node("BtnStepStart") as Button
	_btn_prev = row.get_node("BtnStepPrev") as Button
	_btn_play = row.get_node("BtnPlayPause") as Button
	_btn_next = row.get_node("BtnStepNext") as Button
	_btn_end = row.get_node("BtnStepEnd") as Button
	_btn_clear = row.get_node("BtnClearRoute") as Button
	_slider = row.get_node("RouteSlider") as HSlider
	_label = row.get_node("RouteStepLabel") as Label

	_btn_start.pressed.connect(func(): _stop(); _set_step(0))
	_btn_end.pressed.connect(func(): _stop(); _set_step(_total_steps))
	_btn_prev.pressed.connect(func(): _stop(); _set_step(maxi(0, (0 if _step < 0 else _step) - 1)))
	_btn_next.pressed.connect(func(): _stop(); _set_step(mini(_total_steps, (0 if _step < 0 else _step) + 1)))
	_btn_play.pressed.connect(_toggle_play)
	_btn_clear.pressed.connect(clear_route)
	_slider.value_changed.connect(_on_slider_changed)
	_bar.visible = false


func show_route(spec: LevelSpecAdapter, route: String, is_cheese: bool = false) -> void:
	if route.is_empty():
		clear_route()
		return
	_stop()
	var tl: Dictionary = {}
	if spec != null and spec.is_valid():
		var st := LevelState.new()
		st.setup_from_spec(spec)
		st.start()
		tl = st.build_route_timeline(route)
	_timeline = tl
	_total_steps = int(tl.get("total_steps", route.length()))
	_step = -1
	if _canvas != null:
		_canvas.set_solver_route(route, is_cheese, _timeline, -1)
	if _bar != null:
		_suppress_slider = true
		_slider.min_value = 0
		_slider.max_value = maxi(_total_steps, 1)
		_slider.value = 0
		_suppress_slider = false
		_bar.visible = true
		_refresh_label()


func clear_route() -> void:
	_stop()
	_timeline = {}
	_total_steps = 0
	_step = -1
	if _canvas != null:
		_canvas.set_solver_route("", false, {}, -1)
	if _bar != null:
		_bar.visible = false


func update(delta: float) -> void:
	if not _playing or _total_steps <= 0:
		return
	_accum -= delta
	if _accum > 0.0:
		return
	if _step >= _total_steps:
		_stop()
		return
	_set_step(_step + 1)
	var extra := 0.0
	var frames: Array = _timeline.get("frames", [])
	if _step >= 0 and _step < frames.size():
		var fd: Dictionary = frames[_step]
		if bool(fd.get("is_cut", false)) or bool(fd.get("grew", false)):
			extra = EVENT_PAUSE_SEC
	_accum = STEP_SEC + extra


func _toggle_play() -> void:
	if _total_steps <= 0:
		return
	if _playing:
		_stop()
		return
	if _step < 0 or _step >= _total_steps:
		_set_step(0)
	_playing = true
	_accum = STEP_SEC
	if _btn_play != null:
		_btn_play.text = "⏸"


func _stop() -> void:
	_playing = false
	if _btn_play != null:
		_btn_play.text = "▶"


func _on_slider_changed(val: float) -> void:
	if _suppress_slider:
		return
	_stop()
	_set_step(int(round(val)))


func _set_step(idx: int) -> void:
	_step = clampi(idx, 0, _total_steps)
	if _slider != null:
		_suppress_slider = true
		_slider.value = _step
		_suppress_slider = false
	if _canvas != null:
		_canvas.set_playback_step(_step)
	_refresh_label()


func _refresh_label() -> void:
	if _label == null:
		return
	if _step < 0:
		_label.text = "全览 (%d 步)" % _total_steps
		return
	var tag_suffix := ""
	var frames: Array = _timeline.get("frames", [])
	if _step >= 0 and _step < frames.size():
		var tag := str((frames[_step] as Dictionary).get("event_tag", ""))
		match tag:
			"cut": tag_suffix = " · 截断"
			"food": tag_suffix = " · 花瓣"
			"key": tag_suffix = " · 钥匙"
			"door": tag_suffix = " · 开门"
			"a1": tag_suffix = " · A1绽放"
			"b_wilt": tag_suffix = " · B凋谢"
			"grow": tag_suffix = " · 花生长"
			"goal": tag_suffix = " · 终点"
	_label.text = "步 %d/%d%s" % [_step, _total_steps, tag_suffix]
