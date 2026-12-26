class_name UmbilicalRibbon3D
extends RefCounted
## ============================================================================
## UmbilicalRibbon3D — 连续程序化 2.5D 贴地供氧管道（单一无缝 ArrayMesh）
## ----------------------------------------------------------------------------
## 职责：
##   · 把 logic trail 折线的 90° 拐角替换为 6 段平滑圆弧倒角（半径 0.44 格）；
##   · 沿真实曲线累计连续弧长写入 UV.x，横向 UV.y 交由 Standee25D.gdshader
##     (shape_mode=4) 绘制炭黑波纹管、绝对等距 #45D8E8 荧光环与半圆柱受光；
##   · 折返截断时生成独立残段执行 0.20s 微抬 + Dither 化光消散。
## 不负责：
##   · 任何玩法规则或路径判定。
## 对外入口：build_centerline / build_ribbon_mesh / attach / sync_trail / spawn_truncation_dissolve / dispose
## ============================================================================

const STANDEE_SHADER := preload("res://Resources/Shaders/V3/Standee25D.gdshader")
const PIPE_Y := 0.028
const CORNER_RADIUS := 0.44
const ARC_SEGMENTS := 6
const HALF_WIDTH := 0.165
const CAMERA_PITCH_DEG := 48.0
const DISSOLVE_SEC := 0.20

var _mesh_node: MeshInstance3D = null
var _material: ShaderMaterial = null


## 按相机俯角计算 Z 轴反投影宽度补偿系数（48° ≈ 1.3456），保证 360° 屏幕管道绝对等宽。
static func get_z_width_compensation(pitch_deg: float = CAMERA_PITCH_DEG) -> float:
	return 1.0 / maxf(sin(deg_to_rad(pitch_deg)), 0.25)


## 纯数据构建连续圆角中心线与累计弧长（含屏幕等距弧长 screen_arc_lengths 供荧光环均匀排布）。
static func build_centerline(trail: Array[Vector2i], y: float = PIPE_Y, pitch_deg: float = CAMERA_PITCH_DEG) -> Dictionary:
	var points := PackedVector3Array()
	var arc_lengths := PackedFloat32Array()
	var screen_arc_lengths := PackedFloat32Array()
	if trail.size() < 2:
		return {"points": points, "arc_lengths": arc_lengths, "screen_arc_lengths": screen_arc_lengths, "total_length": 0.0, "total_screen_length": 0.0}

	var raw_pts: Array[Vector3] = []
	for c: Vector2i in trail:
		raw_pts.append(Vector3(float(c.x), y, float(c.y)))

	points.append(raw_pts[0])
	for i in range(1, raw_pts.size() - 1):
		var p_prev := raw_pts[i - 1]
		var p_curr := raw_pts[i]
		var p_next := raw_pts[i + 1]
		var v_in := p_curr - p_prev
		var v_out := p_next - p_curr
		var len_in := v_in.length()
		var len_out := v_out.length()
		if len_in < 0.001 or len_out < 0.001:
			continue
		var d_in := v_in / len_in
		var d_out := v_out / len_out
		var dot_val := clampf(d_in.dot(d_out), -1.0, 1.0)
		if dot_val > 0.995 or dot_val < -0.995:
			# 共线直段或极端 180° 回头：保留拐点防止 NaN
			points.append(p_curr)
			continue
		var r := minf(CORNER_RADIUS, minf(len_in * 0.46, len_out * 0.46))
		var p_start := p_curr - d_in * r
		var p_end := p_curr + d_out * r
		for s in range(ARC_SEGMENTS + 1):
			var t := float(s) / float(ARC_SEGMENTS)
			var u := 1.0 - t
			# 二次贝塞尔逼近圆弧倒角（p_start -> p_curr -> p_end），零 NaN 且 C1 平滑相切
			var pt := u * u * p_start + 2.0 * u * t * p_curr + t * t * p_end
			if points.is_empty() or points[points.size() - 1].distance_to(pt) > 0.002:
				points.append(pt)
	if points[points.size() - 1].distance_to(raw_pts[raw_pts.size() - 1]) > 0.001:
		points.append(raw_pts[raw_pts.size() - 1])

	var total := 0.0
	var total_screen := 0.0
	var sin_pitch := maxf(sin(deg_to_rad(pitch_deg)), 0.25)
	arc_lengths.append(0.0)
	screen_arc_lengths.append(0.0)
	for i in range(1, points.size()):
		var dp := points[i] - points[i - 1]
		total += dp.length()
		total_screen += sqrt(dp.x * dp.x + (dp.z * sin_pitch) * (dp.z * sin_pitch))
		arc_lengths.append(total)
		screen_arc_lengths.append(total_screen)

	return {
		"points": points,
		"arc_lengths": arc_lengths,
		"screen_arc_lengths": screen_arc_lengths,
		"total_length": total,
		"total_screen_length": total_screen,
	}


## 从中心线挤出单一无缝贴地 ArrayMesh（1 Surface = 1 DrawCall，含俯角反投影等宽补偿）。
static func build_ribbon_mesh(
	centerline: Dictionary,
	half_width: float = HALF_WIDTH,
	pitch_deg: float = CAMERA_PITCH_DEG
) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var points: PackedVector3Array = centerline.get("points", PackedVector3Array())
	var screen_arcs: PackedFloat32Array = centerline.get("screen_arc_lengths", centerline.get("arc_lengths", PackedFloat32Array()))
	var total_len: float = float(centerline.get("total_screen_length", centerline.get("total_length", 0.0)))
	var count := points.size()
	if count < 2:
		return mesh

	var z_comp := get_z_width_compensation(pitch_deg)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var packed_len := clampf(total_len / 64.0, 0.0, 1.0)
	var prev_left := Vector3.ZERO
	var prev_right := Vector3.ZERO
	var prev_s := 0.0
	var prev_col := Color.WHITE

	for i in range(count):
		var tangent := Vector3.ZERO
		if i == 0:
			tangent = points[1] - points[0]
		elif i == count - 1:
			tangent = points[i] - points[i - 1]
		else:
			var t_in := (points[i] - points[i - 1]).normalized()
			var t_out := (points[i + 1] - points[i]).normalized()
			tangent = t_in + t_out
			if tangent.length() < 0.001:
				tangent = t_out
		tangent.y = 0.0
		if tangent.length() < 0.0001:
			tangent = Vector3.RIGHT
		tangent = tangent.normalized()
		# 在 XZ 平面向右法线：tangent × UP；按 1/sin(pitch) 对 Z 分量反投影补偿以保持屏幕等宽
		var right := tangent.cross(Vector3.UP).normalized()
		var offset := Vector3(right.x * half_width, 0.0, right.z * half_width * z_comp)
		var left_v := points[i] - offset
		var right_v := points[i] + offset
		var s := screen_arcs[i]
		var col := Color(right.x * 0.5 + 0.5, 0.0, right.z * 0.5 + 0.5, packed_len)

		if i > 0:
			# 朝 +Y 正面（Godot CW 绕序）
			st.set_normal(Vector3.UP); st.set_color(prev_col); st.set_uv(Vector2(prev_s, 0.0)); st.add_vertex(prev_left)
			st.set_normal(Vector3.UP); st.set_color(col);      st.set_uv(Vector2(s, 0.0));      st.add_vertex(left_v)
			st.set_normal(Vector3.UP); st.set_color(col);      st.set_uv(Vector2(s, 1.0));      st.add_vertex(right_v)

			st.set_normal(Vector3.UP); st.set_color(prev_col); st.set_uv(Vector2(prev_s, 0.0)); st.add_vertex(prev_left)
			st.set_normal(Vector3.UP); st.set_color(col);      st.set_uv(Vector2(s, 1.0));      st.add_vertex(right_v)
			st.set_normal(Vector3.UP); st.set_color(prev_col); st.set_uv(Vector2(prev_s, 1.0)); st.add_vertex(prev_right)

		prev_left = left_v
		prev_right = right_v
		prev_s = s
		prev_col = col

	var committed := st.commit()
	return committed if committed != null else mesh


func attach(parent: Node3D, shadow_tint: Color) -> void:
	dispose()
	if parent == null:
		return
	_material = ShaderMaterial.new()
	_material.shader = STANDEE_SHADER
	_material.set_shader_parameter("shape_mode", 4)
	_material.set_shader_parameter("shading_shift", 0.02)
	_material.set_shader_parameter("shadow_tint", shadow_tint)
	_material.set_shader_parameter("pipe_alpha", 1.0)
	_mesh_node = MeshInstance3D.new()
	_mesh_node.name = "UmbilicalRibbon3D"
	_mesh_node.material_override = _material
	# 投受分离：管道本体绝不投自阴影，只接收 3D 墙体与粉花阴影
	_mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(_mesh_node)


func sync_trail(trail: Array[Vector2i], urgency: float = 0.0, reduced_motion: bool = false) -> void:
	if _mesh_node == null:
		return
	var cl := build_centerline(trail, PIPE_Y)
	_mesh_node.mesh = build_ribbon_mesh(cl, HALF_WIDTH)
	_mesh_node.visible = trail.size() >= 2
	if _material != null:
		_material.set_shader_parameter("urgency", urgency)
		_material.set_shader_parameter("reduced_motion", 1.0 if reduced_motion else 0.0)


func set_shadow_tint(shadow_tint: Color) -> void:
	if _material != null:
		_material.set_shader_parameter("shadow_tint", shadow_tint)


func set_reduced_motion(enabled: bool) -> void:
	if _material != null:
		_material.set_shader_parameter("reduced_motion", 1.0 if enabled else 0.0)


## 折返截断时生成截去段的临时条带，执行 0.20s 微抬 + 化光消散后自动销毁。
func spawn_truncation_dissolve(
	host: Node,
	parent: Node3D,
	prev_trail: Array[Vector2i],
	new_len: int,
	reduced_motion: bool
) -> void:
	if host == null or parent == null or reduced_motion:
		return
	if new_len < 1 or prev_trail.size() <= new_len:
		return
	var cut_trail: Array[Vector2i] = []
	for i in range(maxi(0, new_len - 1), prev_trail.size()):
		cut_trail.append(prev_trail[i])
	if cut_trail.size() < 2:
		return
	var cl := build_centerline(cut_trail, PIPE_Y + 0.01)
	var mesh := build_ribbon_mesh(cl, HALF_WIDTH)
	var mat := _material.duplicate() as ShaderMaterial
	mat.set_shader_parameter("pipe_alpha", 0.95)
	mat.set_shader_parameter("urgency", 0.6)
	var ghost := MeshInstance3D.new()
	ghost.name = "UmbilicalCutGhost"
	ghost.mesh = mesh
	ghost.material_override = mat
	ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(ghost)
	var tw := host.create_tween().set_parallel(true)
	tw.tween_property(ghost, "position:y", 0.14, DISSOLVE_SEC).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_method(func(a: float) -> void:
		if is_instance_valid(mat):
			mat.set_shader_parameter("pipe_alpha", a)
	, 0.95, 0.0, DISSOLVE_SEC)
	tw.chain().tween_callback(func() -> void:
		if is_instance_valid(ghost):
			ghost.queue_free()
	)


func get_material() -> Material:
	return _material


func dispose() -> void:
	if _mesh_node != null and is_instance_valid(_mesh_node):
		if _mesh_node.get_parent() != null:
			_mesh_node.get_parent().remove_child(_mesh_node)
		_mesh_node.queue_free()
	_mesh_node = null
