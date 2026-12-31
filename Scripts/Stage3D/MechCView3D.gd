class_name MechCView3D
extends RefCounted
## ============================================================================
## MechCView3D — 机关 C（共生无花果巨苞门 + 异形花粉囊钥匙）3D 立体表现视图
## ----------------------------------------------------------------------------
## 职责：
##   · 纯植物授粉语义（严守零动物红线），颜色 + 几何形态双重编码（避让希望青/珊瑚粉/奶油白）；
##   · 锁定门：闭合无花果巨苞（FLORA_MechC_MotherClosed_01.glb）+ 冠顶 N 枚凹槽授粉进度眼；
##   · 钥匙：按 key_id % 3 分配 4瓣/3瓣/5瓣异形花粉囊 .glb，与同色锁门同频呼吸 + 轻花粉漂流引导；
##   · 拾取钥匙时发射 3D 抛物线荧光花粉弧飞入对应巨苞冠顶，解锁瞬间切换五瓣平展花盘可通行态。
## 不负责：
##   · 任何钥匙拾取、计数或解锁规则判定（由 C# RuleState 唯一决定）。
## 对外入口：color_for_key_id / pod_glb_for_key_id / attach / setup_entities / update_idle
##           sync_doors / on_key_collected / set_reduced_motion / get_counts / get_shared_materials / dispose
## ============================================================================

const GLB_MOTHER_CLOSED := "res://Art3D/Flora/FLORA_MechC_MotherClosed_01.glb"
const GLB_MOTHER_OPEN := "res://Art3D/Flora/FLORA_MechC_MotherOpen_01.glb"
const GLB_POD_4 := "res://Art3D/Flora/FLORA_MechC_Pod4_01.glb"
const GLB_POD_3 := "res://Art3D/Flora/FLORA_MechC_Pod3_01.glb"
const GLB_POD_5 := "res://Art3D/Flora/FLORA_MechC_Pod5_01.glb"

## 避让希望青 (#45D8E8)、珊瑚粉 (#F0928E) 与机关 B 奶油白 (#F5E6D0) 的分组色板
const GROUP_PALETTE: Array[Color] = [
	Color("#F0B44C"), # 0: 暖珀金
	Color("#4BC98E"), # 1: 翠玉绿
	Color("#A87BF5"), # 2: 紫晶堇
	Color("#E86842"), # 3: 朱砂橙
]

const SOCKET_RIM_COLOR := Color("#1D4A3D")

var _host: Node = null
var _root: Node3D = null
var _container: Node3D = null
var _shadow_tint := Color("#1F2D3A")
var _reduced_motion := false
var _time := 0.0

var _socket_mesh: SphereMesh = null
var _bead_mesh: SphereMesh = null
var _bezel_mesh: TorusMesh = null
var _bezel_mat: StandardMaterial3D = null
var _wisp_mesh: SphereMesh = null
var _halo_mesh: TorusMesh = null

var _doors: Array[Dictionary] = []
var _keys: Array[Dictionary] = []


## 按 key_id 分配独立高区分度色彩（永不撞希望青与珊瑚粉）。
static func color_for_key_id(key_id: int) -> Color:
	var safe_id := maxi(key_id, 0)
	if safe_id < GROUP_PALETTE.size():
		return GROUP_PALETTE[safe_id]
	var hue := fposmod(0.10 + float(safe_id) * 0.61803398875, 1.0)
	if hue >= 0.45 and hue <= 0.60:
		hue = fposmod(hue + 0.18, 1.0)
	if hue >= 0.91 or hue <= 0.04:
		hue = 0.08
	return Color.from_hsv(hue, 0.68, 0.94, 1.0)


## 双重编码：key_id % 3 映射不同多瓣异形花粉囊模型。
static func pod_glb_for_key_id(key_id: int) -> String:
	match maxi(key_id, 0) % 3:
		1:
			return GLB_POD_3
		2:
			return GLB_POD_5
		_:
			return GLB_POD_4


func attach(host: Node, root: Node3D, shadow_tint: Color) -> void:
	dispose()
	_host = host
	_root = root
	_shadow_tint = shadow_tint
	if _root == null:
		return
	_ensure_shared_assets()
	_container = Node3D.new()
	_container.name = "MechCRoot3D"
	_root.add_child(_container)


## 初始化本关所有钥匙与门（keys_data: [{cell, key_id}], doors_data: [{cell, key_id, required_count}], required_counts: Array[int]）。
func setup_entities(keys_data: Array, doors_data: Array, required_counts: Array[int]) -> void:
	_clear_entities()
	if _container == null:
		return

	var fallback_closed := SphereMesh.new()
	fallback_closed.radius = 0.36; fallback_closed.height = 0.86
	var closed_mesh := Stage3DMeshLib.get_mesh(GLB_MOTHER_CLOSED, fallback_closed)

	for i in range(doors_data.size()):
		var d: Dictionary = doors_data[i]
		var cell: Vector2i = d.get("cell", Vector2i.ZERO)
		var key_id: int = maxi(int(d.get("key_id", 0)), 0)
		var req: int = required_counts[i] if i < required_counts.size() else maxi(int(d.get("required_count", 1)), 1)
		req = maxi(req, 1)
		var col := color_for_key_id(key_id)

		var pivot := Node3D.new()
		pivot.name = "DoorFig_%d" % i
		pivot.position = Board3DAssembler.cell_to_world(cell, 0.0)
		_container.add_child(pivot)

		# 母囊保持天然深翠果皮色，由前倾带色凹槽 + 底座分段弧环清晰编码钥匙颜色与数量
		var body_mat := _make_flora_mat(Color.WHITE, 0.012)
		var body := MeshInstance3D.new()
		body.name = "Body"
		body.mesh = closed_mesh
		body.material_override = body_mat
		body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		pivot.add_child(body)

		var sockets_root := Node3D.new()
		sockets_root.name = "CrownSockets"
		pivot.add_child(sockets_root)
		var socket_entries := _build_crown_sockets(sockets_root, req, col)

		var arcs_root := Node3D.new()
		arcs_root.name = "GroundArcs"
		pivot.add_child(arcs_root)
		var arc_mats := _build_ground_arcs(arcs_root, req, col)

		_doors.append({
			"cell": cell,
			"key_id": key_id,
			"required": req,
			"collected": 0,
			"unlocked": false,
			"color": col,
			"pivot": pivot,
			"body": body,
			"body_mat": body_mat,
			"sockets_root": sockets_root,
			"socket_entries": socket_entries,
			"arcs_root": arcs_root,
			"arc_mats": arc_mats,
		})

	var fallback_pod := SphereMesh.new()
	fallback_pod.radius = 0.24; fallback_pod.height = 0.44
	for i in range(keys_data.size()):
		var k: Dictionary = keys_data[i]
		var cell: Vector2i = k.get("cell", Vector2i.ZERO)
		var key_id: int = maxi(int(k.get("key_id", 0)), 0)
		var col := color_for_key_id(key_id)
		var pod_mesh := Stage3DMeshLib.get_mesh(pod_glb_for_key_id(key_id), fallback_pod)

		var pivot := Node3D.new()
		pivot.name = "KeyPod_%d" % i
		pivot.position = Board3DAssembler.cell_to_world(cell, 0.0)
		_container.add_child(pivot)

		var pod_mat := _make_flora_mat(col, 0.0)
		var body := MeshInstance3D.new()
		body.name = "PodMesh"
		body.mesh = pod_mesh
		body.material_override = pod_mat
		body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		pivot.add_child(body)

		var halo_mat := StandardMaterial3D.new()
		halo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		halo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		halo_mat.albedo_color = Color(col.r, col.g, col.b, 0.34)
		var halo := MeshInstance3D.new()
		halo.name = "Halo"
		halo.mesh = _halo_mesh
		halo.material_override = halo_mat
		halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		halo.position = Vector3(0.0, 0.015, 0.0)
		pivot.add_child(halo)

		var wisp_mat := StandardMaterial3D.new()
		wisp_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		wisp_mat.albedo_color = col.lightened(0.32)
		var wisp := MeshInstance3D.new()
		wisp.name = "PollenWisp_%d" % i
		wisp.mesh = _wisp_mesh
		wisp.material_override = wisp_mat
		wisp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		wisp.visible = false
		_container.add_child(wisp)

		_keys.append({
			"cell": cell,
			"key_id": key_id,
			"color": col,
			"collected": false,
			"pivot": pivot,
			"body": body,
			"wisp": wisp,
			"phase": float(i) * 0.37,
		})


## 同色呼吸共鸣与无连线花粉飘流引导（减少动效时完全静止）。
func update_idle(delta: float, reduced_motion: bool) -> void:
	_reduced_motion = reduced_motion
	if _doors.is_empty() and _keys.is_empty():
		return
	if reduced_motion:
		for d: Dictionary in _doors:
			if not bool(d["unlocked"]):
				(d["body"] as MeshInstance3D).scale = Vector3.ONE
		for k: Dictionary in _keys:
			if not bool(k["collected"]):
				var b := k["body"] as MeshInstance3D
				b.position.y = 0.0
				b.scale = Vector3.ONE
			(k["wisp"] as MeshInstance3D).visible = false
		return

	_time += delta
	for d: Dictionary in _doors:
		if bool(d["unlocked"]):
			continue
		var kid := int(d["key_id"])
		var pulse := sin(_time * 2.4 + float(kid) * 1.35)
		(d["body"] as MeshInstance3D).scale = Vector3(1.0 + pulse * 0.032, 1.0 - pulse * 0.020, 1.0 + pulse * 0.032)
		for se: Dictionary in d.get("socket_entries", []):
			var bead := se.get("bead") as MeshInstance3D
			if bead != null and bead.visible:
				bead.scale = Vector3.ONE * (1.0 + pulse * 0.10)

	for k: Dictionary in _keys:
		var wisp := k["wisp"] as MeshInstance3D
		if bool(k["collected"]):
			wisp.visible = false
			continue
		var kid := int(k["key_id"])
		var pulse := sin(_time * 2.4 + float(kid) * 1.35)
		var body := k["body"] as MeshInstance3D
		body.position.y = 0.04 + pulse * 0.045
		body.rotation.y = _time * 0.85 + float(kid)
		body.scale = Vector3.ONE * (1.0 + pulse * 0.055)

		var target_cell := _nearest_locked_door_cell(k["cell"], kid)
		if target_cell == Vector2i(-99999, -99999):
			wisp.visible = false
		else:
			wisp.visible = true
			var t := fposmod(_time * 0.38 + float(k["phase"]), 1.0)
			var p0 := Board3DAssembler.cell_to_world(k["cell"], 0.36)
			var p1 := Board3DAssembler.cell_to_world(target_cell, 0.82)
			var pos := p0.lerp(p1, t)
			pos.y += sin(t * PI) * 0.58
			wisp.position = pos
			var s := sin(t * PI)
			wisp.scale = Vector3.ONE * maxf(s, 0.05)


## 同步门锁进度眼与开启态（door_states: [{collected, required, unlocked}]）。
func sync_doors(door_states: Array[Dictionary]) -> void:
	var fallback_open := CylinderMesh.new()
	fallback_open.top_radius = 0.42; fallback_open.bottom_radius = 0.44; fallback_open.height = 0.06
	var open_mesh := Stage3DMeshLib.get_mesh(GLB_MOTHER_OPEN, fallback_open)

	for i in range(mini(_doors.size(), door_states.size())):
		var d: Dictionary = _doors[i]
		var st: Dictionary = door_states[i]
		var collected: int = maxi(int(st.get("collected", 0)), 0)
		var req: int = maxi(int(st.get("required", d["required"])), 1)
		var unlocked: bool = bool(st.get("unlocked", false))
		var was_unlocked: bool = bool(d["unlocked"])
		d["collected"] = collected
		d["required"] = req
		d["unlocked"] = unlocked

		var col: Color = d["color"]
		var sockets_root := d["sockets_root"] as Node3D
		var socket_entries: Array = d["socket_entries"]
		if socket_entries.size() != req:
			socket_entries = _build_crown_sockets(sockets_root, req, col)
			d["socket_entries"] = socket_entries
		for s_idx in range(socket_entries.size()):
			var se: Dictionary = socket_entries[s_idx]
			var is_lit := s_idx < collected
			var bead := se["bead"] as MeshInstance3D
			bead.visible = is_lit
			if is_lit:
				(se["bead_mat"] as StandardMaterial3D).albedo_color = col.lightened(0.42)

		var arcs_root := d["arcs_root"] as Node3D
		var arc_mats: Array = d["arc_mats"]
		if arc_mats.size() != req:
			arc_mats = _build_ground_arcs(arcs_root, req, col)
			d["arc_mats"] = arc_mats
		for a_idx in range(arc_mats.size()):
			var amat := arc_mats[a_idx] as StandardMaterial3D
			if a_idx < collected:
				amat.albedo_color = Color(col.lightened(0.36).r, col.lightened(0.36).g, col.lightened(0.36).b, 0.96)
			else:
				amat.albedo_color = Color(col.r * 0.34, col.g * 0.34, col.b * 0.34, 0.62)

		var body := d["body"] as MeshInstance3D
		var body_mat := d["body_mat"] as ShaderMaterial
		if unlocked:
			sockets_root.visible = false
			arcs_root.visible = false
			if not was_unlocked:
				body.mesh = open_mesh
				body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				Stage3DMToon.set_base_color(body_mat, Color.WHITE.lerp(col, 0.12))
				Stage3DMToon.set_sway(body_mat, 0.0, 1.6, _reduced_motion)
				body.scale = Vector3.ONE
				if not _reduced_motion and _host != null:
					_play_five_petal_bloom_open(d["pivot"] as Node3D, col)
					body.scale = Vector3(0.35, 0.25, 0.35)
					var tw := body.create_tween()
					tw.tween_property(body, "scale", Vector3(1.10, 1.0, 1.10), 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
					tw.tween_property(body, "scale", Vector3.ONE, 0.12)
		else:
			sockets_root.visible = true
			arcs_root.visible = true


## 拾取花粉囊：移除模型并向所有同 key_id 锁门发射 3D 抛物线荧光花粉弧。
func on_key_collected(cell: Vector2i, key_id: int, target_door_cells: Array[Vector2i], reduced_motion: bool) -> void:
	var col := color_for_key_id(key_id)
	for k: Dictionary in _keys:
		if k["cell"] == cell and not bool(k["collected"]):
			k["collected"] = true
			col = k["color"]
			(k["pivot"] as Node3D).visible = false
			(k["wisp"] as Node3D).visible = false
			break

	if reduced_motion or _container == null or _host == null:
		return
	var targets: Array[Vector2i] = target_door_cells.duplicate()
	if targets.is_empty():
		for d: Dictionary in _doors:
			if int(d["key_id"]) == key_id:
				targets.append(d["cell"])
	for tc: Vector2i in targets:
		_spawn_pollen_arc(cell, tc, col)


func set_reduced_motion(enabled: bool) -> void:
	_reduced_motion = enabled
	for d: Dictionary in _doors:
		Stage3DMToon.set_reduced_motion(d["body_mat"] as ShaderMaterial, enabled)


## 返回 (剩余钥匙数, 锁定门数, 已解锁门数) 供测试核对。
func get_counts() -> Vector3i:
	var rem_keys := 0
	for k: Dictionary in _keys:
		if not bool(k["collected"]):
			rem_keys += 1
	var locked := 0
	var unlocked := 0
	for d: Dictionary in _doors:
		if bool(d["unlocked"]):
			unlocked += 1
		else:
			locked += 1
	return Vector3i(rem_keys, locked, unlocked)


func get_shared_materials() -> Array[Material]:
	var out: Array[Material] = []
	for d: Dictionary in _doors:
		var m := d["body_mat"] as Material
		if m != null:
			out.append(m)
			break
	return out


func dispose() -> void:
	_doors.clear()
	_keys.clear()
	_time = 0.0
	if _container != null and is_instance_valid(_container):
		if _container.get_parent() != null:
			_container.get_parent().remove_child(_container)
		_container.queue_free()
	_container = null


func _ensure_shared_assets() -> void:
	if _socket_mesh == null:
		_socket_mesh = SphereMesh.new()
		_socket_mesh.radius = 0.088
		_socket_mesh.height = 0.055
		_socket_mesh.radial_segments = 10
		_socket_mesh.rings = 4
	if _bead_mesh == null:
		_bead_mesh = SphereMesh.new()
		_bead_mesh.radius = 0.098
		_bead_mesh.height = 0.196
		_bead_mesh.radial_segments = 10
		_bead_mesh.rings = 5
	if _bezel_mesh == null:
		_bezel_mesh = TorusMesh.new()
		_bezel_mesh.inner_radius = 0.072
		_bezel_mesh.outer_radius = 0.118
		_bezel_mesh.rings = 12
		_bezel_mesh.ring_segments = 5
	if _bezel_mat == null:
		_bezel_mat = StandardMaterial3D.new()
		_bezel_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_bezel_mat.albedo_color = SOCKET_RIM_COLOR
	if _wisp_mesh == null:
		_wisp_mesh = SphereMesh.new()
		_wisp_mesh.radius = 0.052
		_wisp_mesh.height = 0.104
		_wisp_mesh.radial_segments = 6
		_wisp_mesh.rings = 3
	if _halo_mesh == null:
		_halo_mesh = TorusMesh.new()
		_halo_mesh.inner_radius = 0.25
		_halo_mesh.outer_radius = 0.34
		_halo_mesh.rings = 14
		_halo_mesh.ring_segments = 4


func _make_flora_mat(col: Color, sway: float) -> ShaderMaterial:
	return Stage3DMToon.make_material({
		"color": col,
		"shadow_tint": _shadow_tint,
		"receive_shadow_rate": 0.0,
		"rim_color": col * 0.28,
		"rim_power": 3.0,
		"outline_width": Stage3DMToon.OUTLINE_FLORA,
		"use_uv2_normal": true,
		"sway_amp": sway,
		"reduced_motion": _reduced_motion,
	})


static func _front_socket_positions(count: int) -> Array[Vector3]:
	var n := clampi(count, 1, 6)
	match n:
		1:
			return [Vector3(0.0, 0.56, 0.36)]
		2:
			return [Vector3(-0.19, 0.55, 0.32), Vector3(0.19, 0.55, 0.32)]
		3:
			return [Vector3(-0.26, 0.51, 0.25), Vector3(0.0, 0.59, 0.36), Vector3(0.26, 0.51, 0.25)]
		4:
			return [Vector3(-0.28, 0.49, 0.22), Vector3(-0.11, 0.59, 0.35), Vector3(0.11, 0.59, 0.35), Vector3(0.28, 0.49, 0.22)]
		5:
			return [Vector3(-0.30, 0.46, 0.19), Vector3(-0.16, 0.56, 0.31), Vector3(0.0, 0.62, 0.36), Vector3(0.16, 0.56, 0.31), Vector3(0.30, 0.46, 0.19)]
		_:
			var out: Array[Vector3] = []
			for i in range(n):
				var t := (float(i) / float(maxi(n - 1, 1))) * 2.0 - 1.0
				var ang := t * 1.15
				out.append(Vector3(sin(ang) * 0.33, 0.58 - absf(t) * 0.10, cos(ang) * 0.36))
			return out


## 前倾高可见凹槽：外圈果皮色镶边 + 中心深槽带钥匙色（与亮发光花粉珠强反差）。
func _build_crown_sockets(sockets_root: Node3D, count: int, col: Color) -> Array:
	for ch in sockets_root.get_children():
		ch.queue_free()
	var entries: Array = []
	var positions := _front_socket_positions(count)
	var well_col := col.darkened(0.68)
	var well_mat := StandardMaterial3D.new()
	well_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	well_mat.albedo_color = well_col

	for i in range(positions.size()):
		var pos := positions[i]
		var holder := Node3D.new()
		holder.position = pos
		var normal := Vector3(pos.x, pos.y - 0.34, pos.z).normalized()
		var up_ref := Vector3.UP if absf(normal.dot(Vector3.UP)) < 0.95 else Vector3.BACK
		var right := up_ref.cross(normal).normalized()
		var fwd := normal.cross(right).normalized()
		holder.basis = Basis(right, normal, fwd)
		sockets_root.add_child(holder)

		var bezel := MeshInstance3D.new()
		bezel.mesh = _bezel_mesh
		bezel.material_override = _bezel_mat
		bezel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(bezel)

		var well := MeshInstance3D.new()
		well.mesh = _socket_mesh
		well.material_override = well_mat
		well.position = Vector3(0.0, -0.012, 0.0)
		well.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(well)

		var bead_mat := StandardMaterial3D.new()
		bead_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		bead_mat.albedo_color = col.lightened(0.42)
		var bead := MeshInstance3D.new()
		bead.mesh = _bead_mesh
		bead.material_override = bead_mat
		bead.position = Vector3(0.0, 0.036, 0.0)
		bead.visible = false
		bead.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(bead)

		entries.append({"well": well, "bead": bead, "bead_mat": bead_mat})
	return entries


## 底座 N 段贴地授粉弧瓣环（48° 与 80° 俯视皆可一眼数清需钥数与已集段数）。
func _build_ground_arcs(arcs_root: Node3D, count: int, col: Color) -> Array:
	for ch in arcs_root.get_children():
		ch.queue_free()
	var mats: Array = []
	var n := clampi(count, 1, 6)
	var gap := 0.24 if n > 1 else 0.0
	var span := (TAU / float(n)) - gap
	var r_in := 0.43
	var r_out := 0.515
	var y_h := 0.016
	for i in range(n):
		var a_start := PI * 0.5 - span * 0.5 + float(i) * (TAU / float(n))
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var segs := maxi(6, int(ceil(span * 8.0)))
		for s in range(segs):
			var a0 := a_start + span * float(s) / float(segs)
			var a1 := a_start + span * float(s + 1) / float(segs)
			var p00 := Vector3(cos(a0) * r_in, y_h, sin(a0) * r_in)
			var p01 := Vector3(cos(a0) * r_out, y_h, sin(a0) * r_out)
			var p10 := Vector3(cos(a1) * r_in, y_h, sin(a1) * r_in)
			var p11 := Vector3(cos(a1) * r_out, y_h, sin(a1) * r_out)
			st.set_normal(Vector3.UP); st.add_vertex(p00)
			st.set_normal(Vector3.UP); st.add_vertex(p01)
			st.set_normal(Vector3.UP); st.add_vertex(p11)
			st.set_normal(Vector3.UP); st.add_vertex(p00)
			st.set_normal(Vector3.UP); st.add_vertex(p11)
			st.set_normal(Vector3.UP); st.add_vertex(p10)
		var amat := StandardMaterial3D.new()
		amat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		amat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		amat.albedo_color = Color(col.r * 0.34, col.g * 0.34, col.b * 0.34, 0.62)
		var mi := MeshInstance3D.new()
		mi.name = "Arc_%d" % i
		mi.mesh = st.commit()
		mi.material_override = amat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		arcs_root.add_child(mi)
		mats.append(amat)
	return mats


func _clear_entities() -> void:
	for d: Dictionary in _doors:
		var p := d["pivot"] as Node
		if p != null and is_instance_valid(p):
			p.queue_free()
	for k: Dictionary in _keys:
		for key_name: String in ["pivot", "wisp"]:
			var n := k[key_name] as Node
			if n != null and is_instance_valid(n):
				n.queue_free()
	_doors.clear()
	_keys.clear()


func _nearest_locked_door_cell(from_cell: Vector2i, key_id: int) -> Vector2i:
	var best := Vector2i(-99999, -99999)
	var best_d2 := 999999999
	for d: Dictionary in _doors:
		if bool(d["unlocked"]) or int(d["key_id"]) != key_id:
			continue
		var dc: Vector2i = d["cell"]
		var d2 := (dc - from_cell).length_squared()
		if d2 < best_d2:
			best_d2 = d2
			best = dc
	return best


func _spawn_pollen_arc(from_cell: Vector2i, to_cell: Vector2i, col: Color) -> void:
	var orb := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 0.11
	sph.height = 0.22
	sph.radial_segments = 8
	sph.rings = 4
	orb.mesh = sph
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = col.lightened(0.38)
	orb.material_override = mat
	orb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var p0 := Board3DAssembler.cell_to_world(from_cell, 0.36)
	var p1 := Board3DAssembler.cell_to_world(to_cell, 0.84)
	var peak := p0.lerp(p1, 0.5) + Vector3(0.0, 1.15, 0.0)
	orb.position = p0
	_container.add_child(orb)
	var tw := orb.create_tween()
	tw.tween_method(func(t: float) -> void:
		if not is_instance_valid(orb):
			return
		var a := p0.lerp(peak, t)
		var b := peak.lerp(p1, t)
		orb.position = a.lerp(b, t)
	, 0.0, 1.0, 0.28).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(orb, "scale", Vector3.ONE * 0.01, 0.08)
	tw.tween_callback(func() -> void:
		_spawn_socket_flash(p1, col)
		orb.queue_free()
	)


## 授粉弧抵达巨苞冠顶时的瞬间光环闪烁反馈。
func _spawn_socket_flash(world_pos: Vector3, col: Color) -> void:
	if _container == null or _host == null:
		return
	var ring := MeshInstance3D.new()
	ring.mesh = _halo_mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(col.r, col.g, col.b, 0.85)
	ring.material_override = mat
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.position = world_pos
	ring.scale = Vector3.ONE * 0.35
	_container.add_child(ring)
	var tw := ring.create_tween().set_parallel(true)
	tw.tween_property(ring, "scale", Vector3.ONE * 1.45, 0.24).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(mat, "albedo_color:a", 0.0, 0.24)
	tw.chain().tween_callback(ring.queue_free)


## 真 3D 五瓣铰链盛放开苞动画（5 片花壳绕底端向外翻折 82° + 荧光花粉迸散）。
func _play_five_petal_bloom_open(pivot: Node3D, col: Color) -> void:
	if pivot == null or not is_instance_valid(pivot) or _host == null:
		return
	var fx_root := Node3D.new()
	fx_root.name = "BloomOpenFx"
	pivot.add_child(fx_root)
	var petal_mesh := SphereMesh.new()
	petal_mesh.radius = 0.20
	petal_mesh.height = 0.56
	petal_mesh.radial_segments = 8
	petal_mesh.rings = 4
	var petal_mat := _make_flora_mat(Color("#2A6857"), 0.0)
	for k in range(5):
		var ang := TAU * float(k) / 5.0
		var hinge := Node3D.new()
		hinge.rotation.y = ang
		hinge.position = Vector3(cos(ang) * 0.14, 0.08, sin(ang) * 0.14)
		fx_root.add_child(hinge)
		var leaf := MeshInstance3D.new()
		leaf.mesh = petal_mesh
		leaf.material_override = petal_mat
		leaf.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		leaf.scale = Vector3(0.95, 1.0, 0.42)
		leaf.position = Vector3(0.0, 0.28, 0.0)
		hinge.add_child(leaf)
		var tw := leaf.create_tween().set_parallel(true)
		tw.tween_property(hinge, "rotation:z", -deg_to_rad(82.0), 0.30).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_property(leaf, "scale", Vector3(0.05, 0.05, 0.05), 0.14).set_delay(0.24)
	# 10 粒柔和同色授粉光点向上绽散
	var spark_mat := StandardMaterial3D.new()
	spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	spark_mat.albedo_color = col.lightened(0.35)
	for i in range(10):
		var ang := TAU * float(i) / 10.0 + 0.15
		var sp := MeshInstance3D.new()
		sp.mesh = _wisp_mesh
		sp.material_override = spark_mat
		sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sp.position = Vector3(0.0, 0.32, 0.0)
		fx_root.add_child(sp)
		var dist := 0.52 + float(i % 3) * 0.14
		var dst := Vector3(cos(ang) * dist, 0.65 + float(i % 2) * 0.22, sin(ang) * dist)
		var stw := sp.create_tween().set_parallel(true)
		stw.tween_property(sp, "position", dst, 0.38).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		stw.tween_property(sp, "scale", Vector3.ONE * 0.01, 0.38).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	var cleanup := fx_root.create_tween()
	cleanup.tween_interval(0.42)
	cleanup.tween_callback(fx_root.queue_free)
