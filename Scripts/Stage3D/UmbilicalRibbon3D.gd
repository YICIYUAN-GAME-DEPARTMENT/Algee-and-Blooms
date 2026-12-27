class_name UmbilicalRibbon3D
extends RefCounted
## ============================================================================
## UmbilicalRibbon3D — 真实 3D 圆柱扫掠供氧管道（单一无缝 ArrayMesh）
## ----------------------------------------------------------------------------
## 职责：
##   · 把 logic trail 折线的 90° 拐角替换为 6 段平滑圆弧倒角（半径 0.44 格）；
##   · 沿中心线扫掠 10 边光滑 3D 圆管（360° 天然等粗，两端微扩形成立体金属卡箍）；
##   · 材质复用 Standee25D.gdshader(shape_mode=4) + MToonOutline next_pass，
##     开启真实 3D 阴影投射并保留 MToon 刀切硬明暗；
##   · 折返截断时生成独立残段执行 0.20s 微抬 + Dither 化光消散。
## 不负责：
##   · 任何玩法规则或路径判定。
## 对外入口：build_centerline / build_ribbon_mesh / attach / sync_trail / spawn_truncation_dissolve / dispose
## ============================================================================

const STANDEE_SHADER := preload("res://Resources/Shaders/V3/Standee25D.gdshader")
const MTOON_OUTLINE_SHADER := preload("res://Resources/Shaders/V3/mtoon_outline_v3.gdshader")

const PIPE_RADIUS := 0.155
const PIPE_CENTER_Y := 0.140
const RADIAL_SEGMENTS := 10
const CORNER_RADIUS := 0.44
const ARC_SEGMENTS := 6
const FERRULE_LENGTH := 0.14
const FERRULE_SCALE := 1.12
const DISSOLVE_SEC := 0.20

var _mesh_node: MeshInstance3D = null
var _material: ShaderMaterial = null
var _outline_mat: ShaderMaterial = null


## 纯数据构建连续圆角 3D 中心线与累计真实弧长（便于 headless 单元测试断言）。
static func build_centerline(trail: Array[Vector2i], y: float = PIPE_CENTER_Y) -> Dictionary:
	var points := PackedVector3Array()
	var arc_lengths := PackedFloat32Array()
	if trail.size() < 2:
		return {"points": points, "arc_lengths": arc_lengths, "total_length": 0.0}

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
			points.append(p_curr)
			continue
		var r := minf(CORNER_RADIUS, minf(len_in * 0.46, len_out * 0.46))
		var p_start := p_curr - d_in * r
		var p_end := p_curr + d_out * r
		for s in range(ARC_SEGMENTS + 1):
			var t := float(s) / float(ARC_SEGMENTS)
			var u := 1.0 - t
			var pt := u * u * p_start + 2.0 * u * t * p_curr + t * t * p_end
			if points.is_empty() or points[points.size() - 1].distance_to(pt) > 0.002:
				points.append(pt)
	if points[points.size() - 1].distance_to(raw_pts[raw_pts.size() - 1]) > 0.001:
		points.append(raw_pts[raw_pts.size() - 1])

	var total := 0.0
	arc_lengths.append(0.0)
	for i in range(1, points.size()):
		total += points[i].distance_to(points[i - 1])
		arc_lengths.append(total)

	return {"points": points, "arc_lengths": arc_lengths, "total_length": total}


## 从中心线扫掠生成单一封闭 3D 圆柱管道 ArrayMesh（1 Surface = 1 DrawCall）。
static func build_ribbon_mesh(centerline: Dictionary, radius: float = PIPE_RADIUS) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var points: PackedVector3Array = centerline.get("points", PackedVector3Array())
	var arc_lengths: PackedFloat32Array = centerline.get("arc_lengths", PackedFloat32Array())
	var total_len: float = float(centerline.get("total_length", 0.0))
	var count := points.size()
	if count < 2:
		return mesh

	var packed_len := clampf(total_len / 64.0, 0.0, 1.0)
	var vcol := Color(1.0, 1.0, 1.0, packed_len)
	var rings_pos: Array = []
	var rings_nrm: Array = []
	var tangents: Array[Vector3] = []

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
		tangents.append(tangent)

		var right := tangent.cross(Vector3.UP).normalized()
		var s := arc_lengths[i]
		var is_ferrule := (s < FERRULE_LENGTH) or ((total_len - s) < FERRULE_LENGTH)
		var local_r := radius * (FERRULE_SCALE if is_ferrule else 1.0)

		var ring_p := PackedVector3Array()
		var ring_n := PackedVector3Array()
		for k in range(RADIAL_SEGMENTS + 1):
			var theta := TAU * float(k) / float(RADIAL_SEGMENTS)
			var nrm := (right * cos(theta) + Vector3.UP * sin(theta)).normalized()
			ring_n.append(nrm)
			ring_p.append(points[i] + nrm * local_r)
		rings_pos.append(ring_p)
		rings_nrm.append(ring_n)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# 管壁扫掠面片
	for i in range(count - 1):
		var p0: PackedVector3Array = rings_pos[i]
		var p1: PackedVector3Array = rings_pos[i + 1]
		var n0: PackedVector3Array = rings_nrm[i]
		var n1: PackedVector3Array = rings_nrm[i + 1]
		var s0 := arc_lengths[i]
		var s1 := arc_lengths[i + 1]
		for k in range(RADIAL_SEGMENTS):
			var v0 := float(k) / float(RADIAL_SEGMENTS)
			var v1 := float(k + 1) / float(RADIAL_SEGMENTS)
			_add_quad(
				st,
				p0[k], p1[k], p1[k + 1], p0[k + 1],
				n0[k], n1[k], n1[k + 1], n0[k + 1],
				Vector2(s0, v0), Vector2(s1, v0), Vector2(s1, v1), Vector2(s0, v1),
				vcol
			)

	# 首尾封口圆盘，避免两端空心穿帮
	_add_cap(st, points[0], rings_pos[0], -tangents[0], 0.0, vcol)
	_add_cap(st, points[count - 1], rings_pos[count - 1], tangents[count - 1], total_len, vcol)

	var committed := st.commit()
	return committed if committed != null else mesh


static func _add_quad(
	st: SurfaceTool,
	a: Vector3, b: Vector3, c: Vector3, d: Vector3,
	na: Vector3, nb: Vector3, nc: Vector3, nd: Vector3,
	ua: Vector2, ub: Vector2, uc: Vector2, ud: Vector2,
	col: Color
) -> void:
	var face_n := (na + nb + nc + nd).normalized()
	var pb := b; var pd := d
	var pnb := nb; var pnd := nd
	var pub := ub; var pud := ud
	# Godot 4 默认顺时针（CW）为正面：(c-a) × (b-a) 与外法线同向
	if (c - a).cross(pb - a).dot(face_n) < 0.0:
		pb = d; pd = b
		pnb = nd; pnd = nb
		pub = ud; pud = ub
	st.set_color(col); st.set_normal(na);  st.set_uv(ua);  st.add_vertex(a)
	st.set_color(col); st.set_normal(pnb); st.set_uv(pub); st.add_vertex(pb)
	st.set_color(col); st.set_normal(nc);  st.set_uv(uc);  st.add_vertex(c)

	st.set_color(col); st.set_normal(na);  st.set_uv(ua);  st.add_vertex(a)
	st.set_color(col); st.set_normal(nc);  st.set_uv(uc);  st.add_vertex(c)
	st.set_color(col); st.set_normal(pnd); st.set_uv(pud); st.add_vertex(pd)


static func _add_cap(
	st: SurfaceTool,
	center: Vector3,
	ring: PackedVector3Array,
	out_normal: Vector3,
	s_coord: float,
	col: Color
) -> void:
	var n := out_normal.normalized()
	var uv := Vector2(s_coord, 0.5)
	for k in range(RADIAL_SEGMENTS):
		var a := center
		var b := ring[k]
		var c := ring[k + 1]
		if (c - a).cross(b - a).dot(n) < 0.0:
			var tmp := b
			b = c
			c = tmp
		st.set_color(col); st.set_normal(n); st.set_uv(uv); st.add_vertex(a)
		st.set_color(col); st.set_normal(n); st.set_uv(uv); st.add_vertex(b)
		st.set_color(col); st.set_normal(n); st.set_uv(uv); st.add_vertex(c)


func attach(parent: Node3D, shadow_tint: Color) -> void:
	dispose()
	if parent == null:
		return
	_outline_mat = ShaderMaterial.new()
	_outline_mat.shader = MTOON_OUTLINE_SHADER
	_outline_mat.set_shader_parameter("_OutlineWidthMode", 2.0)
	_outline_mat.set_shader_parameter("_OutlineWidth", Stage3DMToon.OUTLINE_PIPE)
	_outline_mat.set_shader_parameter("_OutlineColorMode", 0.0)
	_outline_mat.set_shader_parameter("_OutlineColor", Color("#1C2422"))
	_outline_mat.set_shader_parameter("_UseUv2OutlineNormal", false)
	_outline_mat.set_shader_parameter("_UseDitherFade", false)

	_material = ShaderMaterial.new()
	_material.shader = STANDEE_SHADER
	_material.set_shader_parameter("shape_mode", 4)
	_material.set_shader_parameter("shading_shift", 0.02)
	_material.set_shader_parameter("shading_toony", 0.96)
	_material.set_shader_parameter("receive_shadow_rate", 1.0)
	_material.set_shader_parameter("shadow_tint", shadow_tint)
	_material.set_shader_parameter("pipe_alpha", 1.0)
	_material.next_pass = _outline_mat

	_mesh_node = MeshInstance3D.new()
	_mesh_node.name = "UmbilicalRibbon3D"
	_mesh_node.material_override = _material
	# 真 3D 圆管开启阴影投射，在地板切出干净硬影
	_mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parent.add_child(_mesh_node)


func sync_trail(trail: Array[Vector2i], urgency: float = 0.0, reduced_motion: bool = false) -> void:
	if _mesh_node == null:
		return
	var cl := build_centerline(trail, PIPE_CENTER_Y)
	_mesh_node.mesh = build_ribbon_mesh(cl, PIPE_RADIUS)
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


## 拾取充能花瓣时沿管道自阿吉端(1)流向查理端(0)的明亮希望青脉冲波。
func play_recharge_wave(reduced_motion: bool) -> void:
	if reduced_motion or _mesh_node == null or not is_instance_valid(_mesh_node) or _material == null:
		return
	var tw := _mesh_node.create_tween()
	tw.tween_method(func(v: float) -> void:
		if is_instance_valid(_material):
			_material.set_shader_parameter("recharge_wave", v)
	, 1.08, -0.10, 0.42).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_callback(func() -> void:
		if is_instance_valid(_material):
			_material.set_shader_parameter("recharge_wave", -1.0)
	)


## 折返截断时生成截去段的临时 3D 残管 + 断口青白泄压气雾粒子环，执行 0.20s 消散后自动销毁。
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
	var cl := build_centerline(cut_trail, PIPE_CENTER_Y + 0.02)
	var mesh := build_ribbon_mesh(cl, PIPE_RADIUS)
	var mat := _material.duplicate() as ShaderMaterial
	mat.next_pass = null
	mat.set_shader_parameter("pipe_alpha", 0.95)
	mat.set_shader_parameter("urgency", 0.6)
	var ghost := MeshInstance3D.new()
	ghost.name = "UmbilicalCutGhost"
	ghost.mesh = mesh
	ghost.material_override = mat
	ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(ghost)
	var tw := ghost.create_tween().set_parallel(true)
	tw.tween_property(ghost, "position:y", 0.14, DISSOLVE_SEC).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_method(func(a: float) -> void:
		if is_instance_valid(mat):
			mat.set_shader_parameter("pipe_alpha", a)
	, 0.95, 0.0, DISSOLVE_SEC)
	tw.chain().tween_callback(ghost.queue_free)

	# 断口处 8 粒青白泄压气雾微粒环向爆发
	var cut_pos := Board3DAssembler.cell_to_world(cut_trail[0], PIPE_CENTER_Y + 0.06)
	var mist_mesh := SphereMesh.new()
	mist_mesh.radius = 0.055; mist_mesh.height = 0.11; mist_mesh.radial_segments = 6; mist_mesh.rings = 3
	var mist_mat := StandardMaterial3D.new()
	mist_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mist_mat.albedo_color = Color("#9CF0FA")
	for i in range(8):
		var ang := TAU * float(i) / 8.0 + 0.2
		var p := MeshInstance3D.new()
		p.mesh = mist_mesh
		p.material_override = mist_mat
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.position = cut_pos
		parent.add_child(p)
		var dst := cut_pos + Vector3(cos(ang) * 0.42, 0.20 + float(i % 2) * 0.10, sin(ang) * 0.42)
		var ptw := p.create_tween().set_parallel(true)
		ptw.tween_property(p, "position", dst, 0.26).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		ptw.tween_property(p, "scale", Vector3.ONE * 0.01, 0.26).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		ptw.chain().tween_callback(p.queue_free)


func get_material() -> Material:
	return _material


func dispose() -> void:
	if _mesh_node != null and is_instance_valid(_mesh_node):
		if _mesh_node.get_parent() != null:
			_mesh_node.get_parent().remove_child(_mesh_node)
		_mesh_node.queue_free()
	_mesh_node = null
