class_name GroundDecals3D
extends RefCounted
## ============================================================================
## GroundDecals3D — V3 语义地面贴花与墙根微景合批器（2 DrawCalls）
## ----------------------------------------------------------------------------
## 职责：
##   · 语义地标 1：查理出生点旁沿可走通路方向的淡暗履带压痕（无视幕次自动贴地）；
##   · 语义地标 2：终点蓝花底座柔和青蓝（#45D8E8）地面反光晕；
##   · 分幕墙根微景小件（1 MultiMesh DrawCall，严格 <0.05m 贴地不抢判格）：
##     Act 1 碎苔石/枯叶 | Act 2 混凝土碎块 | Act 3 排水小铁片/碎瓷 | Act 4 洁净地板标线块。
## 不负责：
##   · 任何可走/障碍玩法规则判定。
## 对外入口：build / get_decal_count / dispose
## ============================================================================

const DECAL_Y := 0.0105

var _container: Node3D = null
var _decal_count := 0


func build(root: Node3D, config: Dictionary) -> int:
	dispose(root)
	if root == null:
		return 0

	var floor_cells: Array[Vector2i] = []
	floor_cells.assign(config.get("floor_cells", []))
	var obstacle_cells: Array[Vector2i] = []
	obstacle_cells.assign(config.get("obstacle_cells", []))
	var spawn_cell: Vector2i = config.get("spawn_cell", Vector2i(-9999, -9999))
	var goal_cell: Vector2i = config.get("goal_cell", Vector2i(-9999, -9999))
	var act_id: int = clampi(int(config.get("act_id", 1)), 1, 4)
	var seed_salt: int = int(config.get("seed_salt", 1))
	var shadow_tint: Color = config.get("shadow_tint", Color("#2A3328"))

	var floor_set: Dictionary = {}
	for c: Vector2i in floor_cells:
		floor_set[c] = true
	var obs_set: Dictionary = {}
	for oc: Vector2i in obstacle_cells:
		obs_set[oc] = true

	_container = Node3D.new()
	_container.name = "GroundDecals3DContainer"
	root.add_child(_container)

	# 1. 语义地标：终点蓝花青蓝底光 + 查理履带压痕（合批 1 DrawCall）
	var st_sem := SurfaceTool.new()
	st_sem.begin(Mesh.PRIMITIVE_TRIANGLES)
	var has_sem := false
	if floor_set.has(goal_cell) and not obs_set.has(goal_cell):
		_add_radial_disc(st_sem, Board3DAssembler.cell_to_world(goal_cell, DECAL_Y), 0.48,
				Color(0.271, 0.847, 0.910, 0.34), Color(0.271, 0.847, 0.910, 0.0))
		has_sem = true
	if floor_set.has(spawn_cell) and not obs_set.has(spawn_cell):
		var dir := DecorPreset.pick_track_dir(spawn_cell, Vector2i.ZERO, floor_set, obs_set)
		var d2 := Vector2(dir) if dir != Vector2i.ZERO else Vector2.RIGHT
		_add_spawn_tracks(st_sem, Board3DAssembler.cell_to_world(spawn_cell, DECAL_Y), d2,
				Color(shadow_tint.r * 0.7, shadow_tint.g * 0.7, shadow_tint.b * 0.7, 0.34))
		has_sem = true
	# 自然接触阴影：在每个障碍底座下合批柔和 AO 圆晕（0 额外 DrawCall，无生硬功能边框）
	var obs_ao_in := Color(shadow_tint.r * 0.55, shadow_tint.g * 0.55, shadow_tint.b * 0.55, 0.34)
	var obs_ao_out := Color(obs_ao_in.r, obs_ao_in.g, obs_ao_in.b, 0.0)
	for oc: Vector2i in obstacle_cells:
		if floor_set.has(oc):
			_add_radial_disc(st_sem, Board3DAssembler.cell_to_world(oc, DECAL_Y - 0.002), 0.58, obs_ao_in, obs_ao_out)
			has_sem = true

	if has_sem:
		var sem_mat := StandardMaterial3D.new()
		sem_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		sem_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		sem_mat.vertex_color_use_as_albedo = true
		var sem_node := MeshInstance3D.new()
		sem_node.name = "SemanticDecalsMesh"
		sem_node.mesh = st_sem.commit()
		sem_node.material_override = sem_mat
		sem_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_container.add_child(sem_node)

	# 2. 墙根/障碍旁微景碎石小件（1 MultiMesh DrawCall，严格低矮不扰判格）
	var placements: Array[Dictionary] = []
	var used_cells: Dictionary = {}
	for c: Vector2i in floor_cells:
		if obs_set.has(c) or c == spawn_cell or c == goal_cell or used_cells.has(c):
			continue
		var weight := 0.02
		var bias_dir := Vector2.ZERO
		for d: Vector2i in DecorPreset.CARDINAL_DIRS:
			var n := c + d
			if obs_set.has(n) or not floor_set.has(n):
				weight += 0.14
				bias_dir += Vector2(d)
		if DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xDEC1) >= clampf(weight, 0.0, 0.30):
			continue
		used_cells[c] = true
		if bias_dir.length_squared() > 0.01:
			bias_dir = bias_dir.normalized() * 0.24
		var jx := (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xDEC2) - 0.5) * 0.28 + bias_dir.x
		var jz := (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xDEC3) - 0.5) * 0.28 + bias_dir.y
		var yaw := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xDEC4) * TAU
		var sx := 0.11 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xDEC5) * 0.12
		var sz := 0.09 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xDEC6) * 0.11
		var sy := 0.026 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xDEC7) * 0.022
		placements.append({
			"pos": Board3DAssembler.cell_to_world(c, sy * 0.5) + Vector3(jx, 0.0, jz),
			"yaw": yaw,
			"scale": Vector3(sx, sy, sz),
			"color": _chip_color_for_act(act_id, c, seed_salt),
		})

	_decal_count = placements.size()
	if not placements.is_empty():
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		var box := BoxMesh.new()
		box.size = Vector3.ONE
		mm.mesh = box
		mm.instance_count = placements.size()
		for i in range(placements.size()):
			var item: Dictionary = placements[i]
			var xf := Transform3D(Basis.from_euler(Vector3(0.0, float(item["yaw"]), 0.0)).scaled(item["scale"]), item["pos"])
			mm.set_instance_transform(i, xf)
			mm.set_instance_color(i, item["color"])
		var chip_mat := Stage3DMToon.make_material({
			"shadow_tint": shadow_tint,
			"receive_shadow_rate": 0.6,
			"outline_width": 0.0,
			"use_uv2_normal": false,
			"use_vertex_color": true,
			"use_dither": false,
		})
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "GroundDecalsMMI"
		mmi.multimesh = mm
		mmi.material_override = chip_mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_container.add_child(mmi)

	return _decal_count


func get_decal_count() -> int:
	return _decal_count


func dispose(root: Node3D = null) -> void:
	_decal_count = 0
	if _container != null and is_instance_valid(_container):
		if _container.get_parent() != null:
			_container.get_parent().remove_child(_container)
		_container.queue_free()
	_container = null
	if root != null:
		var old := root.get_node_or_null("GroundDecals3DContainer")
		if old != null:
			root.remove_child(old)
			old.queue_free()


static func _chip_color_for_act(act_id: int, c: Vector2i, seed_salt: int) -> Color:
	var r := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xDEC9)
	match act_id:
		1:
			return Color("#495D3E") if r < 0.55 else Color("#6C5A44")
		2:
			return Color("#6A6D6B") if r < 0.65 else Color("#505557")
		3:
			return Color("#4C5C62") if r < 0.6 else Color("#6D594A")
		_:
			return Color("#6B7C84") if r < 0.7 else Color("#5398A6")


static func _add_radial_disc(st: SurfaceTool, center: Vector3, radius: float, col_in: Color, col_out: Color) -> void:
	var segs := 18
	for i in range(segs):
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var p1 := center + Vector3(cos(a0) * radius, 0.0, sin(a0) * radius)
		var p2 := center + Vector3(cos(a1) * radius, 0.0, sin(a1) * radius)
		st.set_color(col_in); st.set_normal(Vector3.UP); st.add_vertex(center)
		st.set_color(col_out); st.set_normal(Vector3.UP); st.add_vertex(p2)
		st.set_color(col_out); st.set_normal(Vector3.UP); st.add_vertex(p1)


static func _add_spawn_tracks(st: SurfaceTool, center: Vector3, dir2: Vector2, col: Color) -> void:
	var fwd := Vector3(dir2.x, 0.0, dir2.y).normalized()
	var right := Vector3(-fwd.z, 0.0, fwd.x)
	for side: float in [-0.20, 0.20]:
		for k in range(4):
			var c := center + fwd * (0.16 + float(k) * 0.14) + right * side
			var hw := right * 0.065
			var hl := fwd * 0.042
			var v0 := c - hw - hl; var v1 := c + hw - hl; var v2 := c + hw + hl; var v3 := c - hw + hl
			var fade := col.a * (1.0 - float(k) * 0.18)
			var fc := Color(col.r, col.g, col.b, fade)
			st.set_color(fc); st.set_normal(Vector3.UP); st.add_vertex(v0)
			st.set_color(fc); st.set_normal(Vector3.UP); st.add_vertex(v1)
			st.set_color(fc); st.set_normal(Vector3.UP); st.add_vertex(v2)
			st.set_color(fc); st.set_normal(Vector3.UP); st.add_vertex(v0)
			st.set_color(fc); st.set_normal(Vector3.UP); st.add_vertex(v2)
			st.set_color(fc); st.set_normal(Vector3.UP); st.add_vertex(v3)
