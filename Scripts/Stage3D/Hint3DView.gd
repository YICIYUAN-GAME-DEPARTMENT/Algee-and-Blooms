class_name Hint3DView
extends RefCounted
## ============================================================================
## Hint3DView — V3 3D 全路线动态提示（置顶弱底图 + 光点 + GPU 时衰残影彗尾）
## ----------------------------------------------------------------------------
## 职责：
##   · 底层：HintLaneMath 横向错道低存在感渐变弱底图（始终置顶不遮挡）；
##   · 中层：一次性生成整条带状 ArrayMesh（UV.x=弧长, UV.y=[-1,1]），由
##     HintComet.gdshader 按经过时刻逐像素动态衰减，光点到达终点后彗尾自然收口消散；
##   · 顶层：发光 3D 光点匀速播放一遍，抵达终点后 ORB_FADE_SEC 内渐隐缩收；
##   · 底图继续停留 HOLD_SEC 秒后淡出隐藏并触发完成回调。
## 对外入口：attach / play_timeline / show_route / update / hide_route / is_visible / get_shared_materials / dispose
## ============================================================================

enum PlayState { IDLE, PLAYING, HOLDING, FADING }

const HINT_COMET_SHADER := preload("res://Resources/Shaders/V3/HintComet.gdshader")

const TRACK_BASE_Y := 0.068
const TRACK_PASS_LIFT := 0.008
const TRACK_HALF_W := 0.055
const COMET_Y := 0.125
const COMET_HALF_W := 0.125
const ORB_Y := 0.22

const LANE_SPACING := 0.13
const CORNER_RADIUS := 0.28
const PLAY_SPEED := 5.0
const TRAIL_LIFE := 1.05
const ORB_FADE_SEC := 0.45
const HOLD_SEC := 7.0
const REDUCED_HOLD_SEC := 8.0
const FADE_SEC := 0.45

const COL_START := Color(0.271, 0.890, 0.961, 1.0) # #45E3F5
const COL_MID := Color(0.478, 0.941, 0.722, 1.0)   # #7AF0B8
const COL_END := Color(1.000, 0.847, 0.420, 1.0)   # #FFD86B
const COL_COMET := Color(0.392, 0.957, 1.000, 1.0) # #64F4FF

var _root: Node3D = null
var _track_mesh: MeshInstance3D = null
var _track_mat: StandardMaterial3D = null
var _comet_mesh: MeshInstance3D = null
var _comet_mat: ShaderMaterial = null
var _orb_root: Node3D = null
var _orb_core_mat: StandardMaterial3D = null
var _orb_halo_mat: StandardMaterial3D = null

var _state: PlayState = PlayState.IDLE
var _lane: Dictionary = {}
var _total_arc := 0.0
var _arrive_time := 0.0
var _play_time := 0.0
var _hold_timer := 0.0
var _fade_timer := 0.0
var _active_reduced_motion := false
var _on_finished: Callable = Callable()


func attach(parent: Node3D) -> void:
	dispose()
	if parent == null:
		return
	_root = Node3D.new()
	_root.name = "HintRoute3D"
	_root.visible = false
	parent.add_child(_root)

	_track_mat = _make_vcol_mat(0.32, 20)
	_track_mesh = _make_mesh_node("HintTrack", _track_mat)
	_root.add_child(_track_mesh)

	_comet_mat = ShaderMaterial.new()
	_comet_mat.shader = HINT_COMET_SHADER
	_comet_mat.render_priority = 22
	_comet_mat.set_shader_parameter("play_time", 0.0)
	_comet_mat.set_shader_parameter("play_speed", PLAY_SPEED)
	_comet_mat.set_shader_parameter("trail_life", TRAIL_LIFE)
	_comet_mat.set_shader_parameter("global_alpha", 1.0)
	_comet_mat.set_shader_parameter("comet_color", COL_COMET)
	_comet_mesh = _make_mesh_node("HintComet", _comet_mat)
	_root.add_child(_comet_mesh)

	_orb_root = Node3D.new()
	_orb_root.name = "HintOrb"
	_root.add_child(_orb_root)

	_orb_core_mat = _make_unshaded_mat(Color(0.95, 1.0, 1.0, 1.0), 25)
	var core := MeshInstance3D.new()
	var core_sp := SphereMesh.new()
	core_sp.radius = 0.14; core_sp.height = 0.28; core_sp.radial_segments = 14; core_sp.rings = 8
	core.mesh = core_sp
	core.material_override = _orb_core_mat
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_orb_root.add_child(core)

	_orb_halo_mat = _make_unshaded_mat(Color(0.298, 0.922, 1.0, 0.38), 24)
	var halo := MeshInstance3D.new()
	var halo_sp := SphereMesh.new()
	halo_sp.radius = 0.27; halo_sp.height = 0.54; halo_sp.radial_segments = 14; halo_sp.rings = 8
	halo.mesh = halo_sp
	halo.material_override = _orb_halo_mat
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_orb_root.add_child(halo)


func play_timeline(timeline: Dictionary, reduced_motion: bool = false, on_finished: Callable = Callable()) -> void:
	if _root == null:
		return
	var frames: Array = timeline.get("frames", [])
	if frames.size() < 2:
		hide_route()
		return
	var cells: Array[Vector2i] = []
	for raw_f in frames:
		var fd: Dictionary = raw_f
		cells.append(fd.get("head", Vector2i.ZERO) as Vector2i)
	_lane = HintLaneMath.build_lane_points_2d(cells, 1.0, LANE_SPACING, CORNER_RADIUS)
	_total_arc = float(_lane.get("total_length", 0.0))
	if _total_arc <= 0.001:
		hide_route()
		return

	_active_reduced_motion = reduced_motion
	_on_finished = on_finished
	_track_mesh.mesh = _build_track_mesh(_lane, reduced_motion)
	_comet_mesh.mesh = _build_comet_ribbon_mesh(_lane)

	_arrive_time = _total_arc / PLAY_SPEED
	_play_time = 0.0
	_hold_timer = 0.0
	_fade_timer = 0.0
	_track_mat.albedo_color.a = 0.32
	_orb_core_mat.albedo_color.a = 1.0
	_orb_halo_mat.albedo_color.a = 0.38
	_orb_root.scale = Vector3.ONE
	_comet_mat.set_shader_parameter("play_time", 0.0)
	_comet_mat.set_shader_parameter("play_speed", PLAY_SPEED)
	_comet_mat.set_shader_parameter("trail_life", TRAIL_LIFE)
	_comet_mat.set_shader_parameter("global_alpha", 1.0)
	_root.visible = true

	if reduced_motion:
		_orb_root.visible = false
		_comet_mesh.visible = false
		_state = PlayState.HOLDING
		_hold_timer = REDUCED_HOLD_SEC
	else:
		_orb_root.visible = true
		_comet_mesh.visible = true
		var start_s := HintLaneMath.sample_at_arc(_lane, 0.0)
		var sp: Vector2 = start_s["pos"]
		_orb_root.position = Vector3(sp.x, ORB_Y, sp.y)
		_state = PlayState.PLAYING


## 兼容旧接口：将纯方向串包装成时间线后直接播放一遍。
func show_route(route: String, spawn: Vector2i, head: Vector2i = Vector2i(-1, -1)) -> void:
	var cells := _decode_route(route, spawn)
	if head.x >= 0:
		var last_idx := -1
		for i in range(cells.size()):
			if cells[i] == head:
				last_idx = i
		if last_idx > 0:
			var sliced: Array[Vector2i] = []
			for i in range(last_idx, cells.size()):
				sliced.append(cells[i])
			cells = sliced
	if cells.size() < 2:
		hide_route()
		return
	var frames: Array = []
	for i in range(cells.size()):
		frames.append({"step": i, "head": cells[i], "is_cut": false})
	play_timeline({"frames": frames, "total_steps": cells.size() - 1}, false)


func update(delta: float, _reduced_motion: bool = false) -> void:
	if _root == null or _state == PlayState.IDLE:
		return
	match _state:
		PlayState.PLAYING:
			_play_time += delta
			var play_arc := minf(_play_time * PLAY_SPEED, _total_arc)
			var s := HintLaneMath.sample_at_arc(_lane, play_arc)
			var pos: Vector2 = s["pos"]
			_orb_root.position = Vector3(pos.x, ORB_Y, pos.y)
			_comet_mat.set_shader_parameter("play_time", _play_time)
			if _play_time >= _arrive_time:
				_state = PlayState.HOLDING
				_hold_timer = HOLD_SEC
		PlayState.HOLDING:
			_hold_timer -= delta
			_play_time += delta
			if not _active_reduced_motion:
				if _orb_root.visible:
					var orb_t := clampf((_play_time - _arrive_time) / ORB_FADE_SEC, 0.0, 1.0)
					if orb_t >= 1.0:
						_orb_root.visible = false
					else:
						var remain := 1.0 - orb_t
						_orb_core_mat.albedo_color.a = remain
						_orb_halo_mat.albedo_color.a = 0.38 * remain
						_orb_root.scale = Vector3.ONE * lerpf(1.0, 0.35, orb_t)
				if _comet_mesh.visible:
					_comet_mat.set_shader_parameter("play_time", _play_time)
					if _play_time > _arrive_time + TRAIL_LIFE + 0.05:
						_comet_mesh.visible = false
			if _hold_timer <= 0.0:
				_state = PlayState.FADING
				_fade_timer = FADE_SEC
		PlayState.FADING:
			_fade_timer -= delta
			var a := clampf(_fade_timer / FADE_SEC, 0.0, 1.0)
			_track_mat.albedo_color.a = 0.32 * a
			if _comet_mesh.visible:
				_comet_mat.set_shader_parameter("global_alpha", a)
			if _orb_root.visible:
				_orb_core_mat.albedo_color.a *= a
				_orb_halo_mat.albedo_color.a *= a
			if _fade_timer <= 0.0:
				_finish_and_hide()


func hide_route() -> void:
	_state = PlayState.IDLE
	_on_finished = Callable()
	if _root != null:
		_root.visible = false


func is_visible() -> bool:
	return _root != null and _root.visible


func is_orb_visible() -> bool:
	return _orb_root != null and _orb_root.visible


func is_comet_visible() -> bool:
	return _comet_mesh != null and _comet_mesh.visible


func get_state_name() -> String:
	match _state:
		PlayState.PLAYING: return "PLAYING"
		PlayState.HOLDING: return "HOLDING"
		PlayState.FADING: return "FADING"
		_: return "IDLE"


func get_shared_materials() -> Array[Material]:
	var mats: Array[Material] = []
	for m in [_track_mat, _comet_mat, _orb_core_mat, _orb_halo_mat]:
		if m != null:
			mats.append(m)
	return mats


func dispose() -> void:
	_state = PlayState.IDLE
	_on_finished = Callable()
	if _root != null and is_instance_valid(_root):
		if _root.get_parent() != null:
			_root.get_parent().remove_child(_root)
		_root.queue_free()
	_root = null


func _finish_and_hide() -> void:
	var cb := _on_finished
	_on_finished = Callable()
	_state = PlayState.IDLE
	if _root != null:
		_root.visible = false
	if cb.is_valid():
		cb.call()


static func _gradient_color(t: float) -> Color:
	var u := clampf(t, 0.0, 1.0)
	if u < 0.5:
		return COL_START.lerp(COL_MID, u * 2.0)
	return COL_MID.lerp(COL_END, (u - 0.5) * 2.0)


static func _build_track_mesh(lane: Dictionary, include_chevrons: bool) -> ArrayMesh:
	var points: PackedVector2Array = lane.get("points", PackedVector2Array())
	var arcs: PackedFloat32Array = lane.get("arc_lengths", PackedFloat32Array())
	var passes: PackedInt32Array = lane.get("pass_indices", PackedInt32Array())
	var total := maxf(float(lane.get("total_length", 1.0)), 0.001)
	if points.size() < 2:
		return ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var prev_l := Vector3.ZERO
	var prev_r := Vector3.ZERO
	var prev_col := Color.WHITE
	for i in range(points.size()):
		var t_dir := (points[1] - points[0]) if i == 0 else ((points[i] - points[i - 1]) if i == points.size() - 1 else ((points[i] - points[i - 1]).normalized() + (points[i + 1] - points[i]).normalized()))
		var tn := t_dir.normalized() if t_dir.length_squared() > 0.0001 else Vector2.RIGHT
		var rn := Vector2(-tn.y, tn.x)
		var y := TRACK_BASE_Y + float(passes[i]) * TRACK_PASS_LIFT
		var c := points[i]
		var lv := Vector3(c.x - rn.x * TRACK_HALF_W, y, c.y - rn.y * TRACK_HALF_W)
		var rv := Vector3(c.x + rn.x * TRACK_HALF_W, y, c.y + rn.y * TRACK_HALF_W)
		var col := _gradient_color(arcs[i] / total)
		if i > 0:
			st.set_color(prev_col); st.set_normal(Vector3.UP); st.add_vertex(prev_l)
			st.set_color(col);      st.set_normal(Vector3.UP); st.add_vertex(lv)
			st.set_color(col);      st.set_normal(Vector3.UP); st.add_vertex(rv)
			st.set_color(prev_col); st.set_normal(Vector3.UP); st.add_vertex(prev_l)
			st.set_color(col);      st.set_normal(Vector3.UP); st.add_vertex(rv)
			st.set_color(prev_col); st.set_normal(Vector3.UP); st.add_vertex(prev_r)
		prev_l = lv; prev_r = rv; prev_col = col
	if include_chevrons:
		var step := 1.25
		var s := 0.65
		while s < total - 0.3:
			var sm := HintLaneMath.sample_at_arc(lane, s)
			var p: Vector2 = sm["pos"]
			var tn: Vector2 = sm["tangent"]
			var rn := Vector2(-tn.y, tn.x)
			var y := TRACK_BASE_Y + float(sm["pass_idx"]) * TRACK_PASS_LIFT + 0.006
			var col := _gradient_color(float(sm["t"]))
			var tip := Vector3(p.x + tn.x * 0.14, y, p.y + tn.y * 0.14)
			var bl := Vector3(p.x - tn.x * 0.08 - rn.x * 0.11, y, p.y - tn.y * 0.08 - rn.y * 0.11)
			var br := Vector3(p.x - tn.x * 0.08 + rn.x * 0.11, y, p.y - tn.y * 0.08 + rn.y * 0.11)
			st.set_color(col); st.set_normal(Vector3.UP); st.add_vertex(bl)
			st.set_color(col); st.set_normal(Vector3.UP); st.add_vertex(tip)
			st.set_color(col); st.set_normal(Vector3.UP); st.add_vertex(br)
			s += step
	var mesh := st.commit()
	return mesh if mesh != null else ArrayMesh.new()


## 一次性构建整条彗尾带状网格：UV.x = 累计弧长，UV.y = 横向 [-1, 1]。
static func _build_comet_ribbon_mesh(lane: Dictionary) -> ArrayMesh:
	var points: PackedVector2Array = lane.get("points", PackedVector2Array())
	var arcs: PackedFloat32Array = lane.get("arc_lengths", PackedFloat32Array())
	if points.size() < 2:
		return ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var prev_l := Vector3.ZERO
	var prev_r := Vector3.ZERO
	var prev_arc := 0.0
	for i in range(points.size()):
		var t_dir := (points[1] - points[0]) if i == 0 else ((points[i] - points[i - 1]) if i == points.size() - 1 else ((points[i] - points[i - 1]).normalized() + (points[i + 1] - points[i]).normalized()))
		var tn := t_dir.normalized() if t_dir.length_squared() > 0.0001 else Vector2.RIGHT
		var rn := Vector2(-tn.y, tn.x)
		var c := points[i]
		var a := arcs[i]
		var lv := Vector3(c.x - rn.x * COMET_HALF_W, COMET_Y, c.y - rn.y * COMET_HALF_W)
		var rv := Vector3(c.x + rn.x * COMET_HALF_W, COMET_Y, c.y + rn.y * COMET_HALF_W)
		if i > 0:
			st.set_uv(Vector2(prev_arc, -1.0)); st.set_normal(Vector3.UP); st.add_vertex(prev_l)
			st.set_uv(Vector2(a, -1.0));        st.set_normal(Vector3.UP); st.add_vertex(lv)
			st.set_uv(Vector2(a, 1.0));         st.set_normal(Vector3.UP); st.add_vertex(rv)
			st.set_uv(Vector2(prev_arc, -1.0)); st.set_normal(Vector3.UP); st.add_vertex(prev_l)
			st.set_uv(Vector2(a, 1.0));         st.set_normal(Vector3.UP); st.add_vertex(rv)
			st.set_uv(Vector2(prev_arc, 1.0));  st.set_normal(Vector3.UP); st.add_vertex(prev_r)
		prev_l = lv; prev_r = rv; prev_arc = a
	var mesh := st.commit()
	return mesh if mesh != null else ArrayMesh.new()


static func _make_mesh_node(node_name: String, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.name = node_name
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return m


static func _make_vcol_mat(alpha: float, priority: int) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = true
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.render_priority = priority
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(1.0, 1.0, 1.0, alpha)
	return mat


static func _make_unshaded_mat(col: Color, priority: int) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = true
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.render_priority = priority
	mat.albedo_color = col
	return mat


static func _decode_route(route: String, spawn: Vector2i) -> Array[Vector2i]:
	var cells: Array[Vector2i] = [spawn]
	var cur := spawn
	for i in range(route.length()):
		match route[i]:
			"A": cur += Vector2i.LEFT
			"D": cur += Vector2i.RIGHT
			"W": cur += Vector2i.UP
			"S": cur += Vector2i.DOWN
			_:
				continue
		cells.append(cur)
	return cells
