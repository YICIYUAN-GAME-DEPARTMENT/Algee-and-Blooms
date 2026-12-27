class_name MechA1View3D
extends RefCounted
## ============================================================================
## MechA1View3D — 机关 A1（一次性菌丝孢子触发绽放）3D 立体表现视图
## ----------------------------------------------------------------------------
## 职责：
##   · 按组分配高区分度荧光色（避让希望青 #45D8E8 与常规珊瑚粉 #F0928E）；
##   · 装配每组踏板（FLORA_MechA1_Pad_01.glb）与待放菌苞（FLORA_MechA1_Bud_01.glb）；
##   · 用单一 ArrayMesh 绘制贴地荧光菌丝脉络连线（1 DrawCall）与未触发范围预警环；
##   · 触发后沿菌丝发射光脉冲并爆发同色 3D 荧光绽放花丛（FLORA_MechA1_Bloom_01.glb MultiMesh）。
## 不负责：
##   · 任何触发判定与覆盖格计算（由 C# RuleState 唯一决定）。
## 对外入口：color_for_pair / attach / setup_pairs / sync_state / play_trigger_fx
##           set_reduced_motion / get_triggered_counts / get_shared_materials / dispose
## ============================================================================

const FLORA_SHADER := preload("res://Resources/Shaders/V3/MToonFlora.gdshader")
const OUTLINE_SHADER := preload("res://Resources/Shaders/V3/MToonOutline.gdshader")

const GLB_A1_PAD := "res://Art3D/Flora/FLORA_MechA1_Pad_01.glb"
const GLB_A1_BUD := "res://Art3D/Flora/FLORA_MechA1_Bud_01.glb"
const GLB_A1_BLOOM := "res://Art3D/Flora/FLORA_MechA1_Bloom_01.glb"

## 避让希望青（H≈0.52）与常规珊瑚粉（H≈0.006）的递进高区分度荧光色板
const GROUP_PALETTE: Array[Color] = [
	Color("#F29E5F"), # 0: 琥珀暖橙
	Color("#A78BFA"), # 1: 丁香紫罗兰
	Color("#B5E05A"), # 2: 酸橙嫩绿
	Color("#F0C850"), # 3: 柔光暖金
]

var _host: Node = null
var _root: Node3D = null
var _container: Node3D = null
var _shadow_tint := Color("#1F2D3A")
var _reduced_motion := false

var _bloom_mat: ShaderMaterial = null
var _outline_mat: ShaderMaterial = null
var _vein_mat: StandardMaterial3D = null
var _preview_mat: StandardMaterial3D = null

var _veins_mesh_node: MeshInstance3D = null
var _preview_mmi: MultiMeshInstance3D = null
var _bloom_mmi: MultiMeshInstance3D = null

var _pairs: Array[Dictionary] = [] # {trigger, center, level, color, preview, triggered, pad_node, bud_node, pad_mat, bud_mat, curve_pts}
var _triggered_pair_count := 0
var _claimed_bloom_count := 0


## 为第 index 组 A1 分配独立荧光色（永不撞希望青与珊瑚粉）。
static func color_for_pair(index: int) -> Color:
	var safe_idx := maxi(index, 0)
	if safe_idx < GROUP_PALETTE.size():
		return GROUP_PALETTE[safe_idx]
	var hue := fposmod(0.14 + float(safe_idx) * 0.61803398875, 1.0)
	# 跳过青色带 [0.44, 0.60] 与珊瑚红粉带 [0.91, 1.0] / [0.0, 0.04]
	if hue >= 0.44 and hue <= 0.60:
		hue = fposmod(hue + 0.18, 1.0)
	if hue >= 0.91 or hue <= 0.04:
		hue = 0.11
	return Color.from_hsv(hue, 0.66, 0.94, 1.0)


func attach(host: Node, root: Node3D, shadow_tint: Color) -> void:
	dispose()
	_host = host
	_root = root
	_shadow_tint = shadow_tint
	if _root == null:
		return
	_ensure_materials()

	_container = Node3D.new()
	_container.name = "MechA1Root3D"
	_root.add_child(_container)

	_veins_mesh_node = MeshInstance3D.new()
	_veins_mesh_node.name = "MyceliumVeinsMesh"
	_veins_mesh_node.material_override = _vein_mat
	_veins_mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(_veins_mesh_node)

	var ring := TorusMesh.new()
	ring.inner_radius = 0.28
	ring.outer_radius = 0.37
	ring.rings = 12
	ring.ring_segments = 4
	_preview_mmi = _create_mmi("A1PreviewMMI", ring, _preview_mat, false)

	var fallback_bloom := SphereMesh.new()
	fallback_bloom.radius = 0.32
	fallback_bloom.height = 0.48
	_bloom_mmi = _create_mmi("A1BloomMMI", Stage3DMeshLib.get_mesh(GLB_A1_BLOOM, fallback_bloom), _bloom_mat, true)


## 初始化本关所有 A1 配对（pairs_data: [{trigger, center, level}], preview_cells_list: Array[Array[Vector2i]]）。
func setup_pairs(pairs_data: Array, preview_cells_list: Array) -> void:
	_clear_pair_nodes()
	if _container == null or pairs_data.is_empty():
		_rebuild_veins_and_previews()
		return

	var fallback_pad := CylinderMesh.new()
	fallback_pad.top_radius = 0.36; fallback_pad.bottom_radius = 0.40; fallback_pad.height = 0.10
	var fallback_bud := SphereMesh.new()
	fallback_bud.radius = 0.28; fallback_bud.height = 0.50

	var pad_mesh := Stage3DMeshLib.get_mesh(GLB_A1_PAD, fallback_pad)
	var bud_mesh := Stage3DMeshLib.get_mesh(GLB_A1_BUD, fallback_bud)

	for i in range(pairs_data.size()):
		var d: Dictionary = pairs_data[i]
		var pad_cell: Vector2i = d.get("trigger", Vector2i.ZERO)
		var target_cell: Vector2i = d.get("center", Vector2i.ZERO)
		var lv: int = int(d.get("level", 1))
		var col := color_for_pair(i)

		var preview: Array[Vector2i] = []
		if i < preview_cells_list.size():
			preview.assign(preview_cells_list[i])

		var pad_mat := _make_tinted_flora_mat(col, 0.0)
		var pad_node := MeshInstance3D.new()
		pad_node.name = "A1Pad_%d" % i
		pad_node.mesh = pad_mesh
		pad_node.material_override = pad_mat
		pad_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		pad_node.position = Board3DAssembler.cell_to_world(pad_cell, 0.008)
		_container.add_child(pad_node)

		var bud_mat := _make_tinted_flora_mat(col, 0.022)
		var bud_node := MeshInstance3D.new()
		bud_node.name = "A1Bud_%d" % i
		bud_node.mesh = bud_mesh
		bud_node.material_override = bud_mat
		bud_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		bud_node.position = Board3DAssembler.cell_to_world(target_cell, 0.0)
		_container.add_child(bud_node)

		var curve_pts := _sample_vein_curve(pad_cell, target_cell, i)
		_pairs.append({
			"trigger": pad_cell,
			"center": target_cell,
			"level": lv,
			"color": col,
			"preview": preview,
			"triggered": false,
			"pad_node": pad_node,
			"bud_node": bud_node,
			"pad_mat": pad_mat,
			"bud_mat": bud_mat,
			"curve_pts": curve_pts,
		})

	_rebuild_veins_and_previews()


## 同步每组触发状态与场上所有已绽放 A1 格子的 MultiMesh。
func sync_state(triggered_flags: Array[bool], claimed_cells: Array[Vector2i]) -> void:
	_triggered_pair_count = 0
	var cell_to_color: Dictionary = {}
	for i in range(_pairs.size()):
		var entry: Dictionary = _pairs[i]
		var is_trig: bool = triggered_flags[i] if i < triggered_flags.size() else false
		entry["triggered"] = is_trig
		if is_trig:
			_triggered_pair_count += 1
		var col: Color = entry["color"]
		var pad_node := entry["pad_node"] as MeshInstance3D
		var bud_node := entry["bud_node"] as MeshInstance3D
		var pad_mat := entry["pad_mat"] as ShaderMaterial
		if pad_node != null:
			pad_node.scale = Vector3(0.95, 0.55, 0.95) if is_trig else Vector3.ONE
		if pad_mat != null:
			pad_mat.set_shader_parameter("base_color", Color(0.50, 0.53, 0.50, 1.0) if is_trig else col)
		if bud_node != null:
			bud_node.visible = not is_trig
		if is_trig:
			var prev: Array[Vector2i] = entry["preview"]
			for pc: Vector2i in prev:
				cell_to_color[pc] = col
			cell_to_color[entry["center"]] = col

	_rebuild_veins_and_previews()

	_claimed_bloom_count = claimed_cells.size()
	if _bloom_mmi == null or _bloom_mmi.multimesh == null:
		return
	var mm := _bloom_mmi.multimesh
	mm.instance_count = claimed_cells.size()
	var fallback_col := color_for_pair(0)
	for i in range(claimed_cells.size()):
		var c: Vector2i = claimed_cells[i]
		var yaw := DecorPreset.hash_01(c.x, c.y, 0xA109) * TAU
		var sc := 0.94 + DecorPreset.hash_01(c.x, c.y, 0xA173) * 0.12
		var xf := Transform3D(Basis.from_euler(Vector3(0.0, yaw, 0.0)).scaled(Vector3.ONE * sc), Board3DAssembler.cell_to_world(c, 0.0))
		mm.set_instance_transform(i, xf)
		var tint: Color = cell_to_color.get(c, fallback_col)
		mm.set_instance_color(i, tint)


## 播放触发瞬间：菌丝光脉冲从踏板疾驰到目标菌苞 + 孢子绽放弹出反馈。
func play_trigger_fx(pair_index: int, added_cells: Array, reduced_motion: bool) -> void:
	if reduced_motion or _container == null or _host == null:
		return
	var col := color_for_pair(pair_index)
	if pair_index >= 0 and pair_index < _pairs.size():
		var entry: Dictionary = _pairs[pair_index]
		col = entry["color"]
		var pts: PackedVector3Array = entry["curve_pts"]
		if pts.size() >= 2:
			_spawn_vein_pulse(pts, col)

	var bloom_mesh := Stage3DMeshLib.get_mesh(GLB_A1_BLOOM, SphereMesh.new())
	var pop_mat := _make_tinted_flora_mat(col, 0.0)
	var max_pops := mini(added_cells.size(), 12)
	for i in range(max_pops):
		var c: Vector2i = added_cells[i] as Vector2i
		var pop := MeshInstance3D.new()
		pop.mesh = bloom_mesh
		pop.material_override = pop_mat
		pop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		pop.position = Board3DAssembler.cell_to_world(c, 0.02)
		pop.scale = Vector3.ONE * 0.22
		_container.add_child(pop)
		var tw := _host.create_tween()
		tw.tween_property(pop, "scale", Vector3.ONE * 1.18, 0.14).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_property(pop, "scale", Vector3.ONE, 0.12)
		tw.tween_callback(func() -> void:
			if is_instance_valid(pop):
				pop.queue_free()
		)


func set_reduced_motion(enabled: bool) -> void:
	_reduced_motion = enabled
	var rm := 1.0 if enabled else 0.0
	if _bloom_mat != null:
		_bloom_mat.set_shader_parameter("reduced_motion", rm)
	for entry: Dictionary in _pairs:
		var bud_mat := entry["bud_mat"] as ShaderMaterial
		if bud_mat != null:
			bud_mat.set_shader_parameter("reduced_motion", rm)


func get_triggered_counts() -> Vector2i:
	return Vector2i(_triggered_pair_count, _claimed_bloom_count)


func get_shared_materials() -> Array[Material]:
	var out: Array[Material] = []
	for m: Material in [_bloom_mat, _outline_mat, _vein_mat, _preview_mat]:
		if m != null:
			out.append(m)
	return out


func dispose() -> void:
	_pairs.clear()
	_triggered_pair_count = 0
	_claimed_bloom_count = 0
	if _container != null and is_instance_valid(_container):
		if _container.get_parent() != null:
			_container.get_parent().remove_child(_container)
		_container.queue_free()
	_container = null
	_veins_mesh_node = null
	_preview_mmi = null
	_bloom_mmi = null


func _ensure_materials() -> void:
	if _outline_mat == null:
		_outline_mat = ShaderMaterial.new()
		_outline_mat.shader = OUTLINE_SHADER
		_outline_mat.set_shader_parameter("outline_width", 0.014)
		_outline_mat.set_shader_parameter("use_uv2_normal", true)

	if _bloom_mat == null:
		_bloom_mat = ShaderMaterial.new()
		_bloom_mat.shader = FLORA_SHADER
		_bloom_mat.set_shader_parameter("base_color", Color.WHITE)
		_bloom_mat.set_shader_parameter("use_vertex_color", true)
		_bloom_mat.set_shader_parameter("sway_amp", 0.018)
		_bloom_mat.next_pass = _outline_mat
	_bloom_mat.set_shader_parameter("shadow_tint", _shadow_tint)

	if _vein_mat == null:
		_vein_mat = StandardMaterial3D.new()
		_vein_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_vein_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_vein_mat.vertex_color_use_as_albedo = true
		_vein_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	if _preview_mat == null:
		_preview_mat = StandardMaterial3D.new()
		_preview_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_preview_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_preview_mat.vertex_color_use_as_albedo = true


func _make_tinted_flora_mat(col: Color, sway: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = FLORA_SHADER
	mat.set_shader_parameter("base_color", col)
	mat.set_shader_parameter("shadow_tint", _shadow_tint)
	mat.set_shader_parameter("use_vertex_color", true)
	mat.set_shader_parameter("sway_amp", sway)
	mat.set_shader_parameter("reduced_motion", 1.0 if _reduced_motion else 0.0)
	mat.next_pass = _outline_mat
	return mat


func _create_mmi(node_name: String, mesh: Mesh, mat: Material, cast_shadow: bool) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = 0
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(mmi)
	return mmi


func _clear_pair_nodes() -> void:
	for entry: Dictionary in _pairs:
		for key: String in ["pad_node", "bud_node"]:
			var n := entry.get(key) as Node
			if n != null and is_instance_valid(n):
				n.queue_free()
	_pairs.clear()


func _rebuild_veins_and_previews() -> void:
	if _veins_mesh_node != null:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var has_vein := false
		for entry: Dictionary in _pairs:
			var pts: PackedVector3Array = entry["curve_pts"]
			if pts.size() < 2:
				continue
			var col: Color = entry["color"]
			var is_trig: bool = bool(entry["triggered"])
			var vcol := Color(col.r, col.g, col.b, 0.20 if is_trig else 0.78)
			var half_w := 0.032 if is_trig else 0.052
			for s in range(pts.size() - 1):
				var a := pts[s]
				var b := pts[s + 1]
				var dir := (b - a)
				dir.y = 0.0
				if dir.length_squared() < 0.0001:
					continue
				var side := Vector3(-dir.z, 0.0, dir.x).normalized() * half_w
				var v0 := a - side
				var v1 := a + side
				var v2 := b + side
				var v3 := b - side
				st.set_color(vcol); st.set_normal(Vector3.UP); st.add_vertex(v0)
				st.set_color(vcol); st.set_normal(Vector3.UP); st.add_vertex(v1)
				st.set_color(vcol); st.set_normal(Vector3.UP); st.add_vertex(v2)
				st.set_color(vcol); st.set_normal(Vector3.UP); st.add_vertex(v0)
				st.set_color(vcol); st.set_normal(Vector3.UP); st.add_vertex(v2)
				st.set_color(vcol); st.set_normal(Vector3.UP); st.add_vertex(v3)
				has_vein = true
		_veins_mesh_node.mesh = st.commit() if has_vein else null

	if _preview_mmi != null and _preview_mmi.multimesh != null:
		var prev_items: Array[Dictionary] = []
		for entry: Dictionary in _pairs:
			if bool(entry["triggered"]):
				continue
			var col: Color = entry["color"]
			var pcol := Color(col.r, col.g, col.b, 0.42)
			var preview: Array[Vector2i] = entry["preview"]
			for c: Vector2i in preview:
				prev_items.append({"cell": c, "color": pcol})
		var mm := _preview_mmi.multimesh
		mm.instance_count = prev_items.size()
		for i in range(prev_items.size()):
			var item: Dictionary = prev_items[i]
			var c: Vector2i = item["cell"]
			mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Board3DAssembler.cell_to_world(c, 0.015)))
			mm.set_instance_color(i, item["color"])


static func _sample_vein_curve(pad_cell: Vector2i, target_cell: Vector2i, pair_idx: int) -> PackedVector3Array:
	var pts := PackedVector3Array()
	if pad_cell == target_cell:
		return pts
	var p0 := Board3DAssembler.cell_to_world(pad_cell, 0.024)
	var p1 := Board3DAssembler.cell_to_world(target_cell, 0.024)
	var chord := p1 - p0
	var perp := Vector3(-chord.z, 0.0, chord.x).normalized()
	var bend := clampf(chord.length() * 0.12, 0.14, 0.42) * (1.0 if (pair_idx % 2 == 0) else -1.0)
	var segs := 12
	for i in range(segs + 1):
		var t := float(i) / float(segs)
		var base := p0.lerp(p1, t)
		var offset := perp * sin(t * PI) * bend
		pts.append(base + offset)
	return pts


func _spawn_vein_pulse(pts: PackedVector3Array, col: Color) -> void:
	var orb := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 0.11
	sph.height = 0.22
	sph.radial_segments = 8
	sph.rings = 4
	orb.mesh = sph
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = col.lightened(0.35)
	orb.material_override = mat
	orb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	orb.position = pts[0] + Vector3(0.0, 0.08, 0.0)
	_container.add_child(orb)
	var tw := _host.create_tween()
	var seg_dur := 0.18 / float(maxi(pts.size() - 1, 1))
	for i in range(1, pts.size()):
		tw.tween_property(orb, "position", pts[i] + Vector3(0.0, 0.08, 0.0), seg_dur)
	tw.tween_property(orb, "scale", Vector3.ONE * 0.01, 0.08)
	tw.tween_callback(func() -> void:
		if is_instance_valid(orb):
			orb.queue_free()
	)
