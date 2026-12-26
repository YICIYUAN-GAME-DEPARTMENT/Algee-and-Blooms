extends Node3D
## ============================================================================
## Stage3DFoundationTests — V3 Phase 0 自动化 headless 验证
## ----------------------------------------------------------------------------
## 校验项：
##   1. Greedy Meshing 合并数、覆盖面积与零隐藏面；
##   2. 暴露边界收集（含内部镂空洞口）与 recessed / elevated 壳体网格合法性；
##   3. UmbilicalRibbon3D 连续管道圆角中心线零 NaN、单调弧长、1 DrawCall；
##   4. Stage3DQuality HiDPI 3D 内部分辨率钳制；
##   5. Board3DAssembler + Standee25DView + UmbilicalRibbon3D 50 次重建无残留子节点。
## ============================================================================

var _passed := 0
var _failed := 0


func _ready() -> void:
	_test_greedy_meshing_solid()
	_test_greedy_meshing_and_edges_with_holes()
	_test_mtoon_addon_available()
	_test_ribbon_geometry()
	_test_quality_scaling()
	await _test_rebuild_leak_safety()
	print("=== Stage3DFoundationTests: %d checks passed, %d failed ===" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		push_error("Stage3DFoundationTests FAIL: " + label)


func _test_greedy_meshing_solid() -> void:
	var cells: Array[Vector2i] = []
	for y in range(16):
		for x in range(16):
			cells.append(Vector2i(x, y))
	var rects := Board3DAssembler.greedy_merge_rects(cells)
	_check(rects.size() == 1, "16x16 solid board merges to 1 rect (got %d)" % rects.size())
	var mesh := Board3DAssembler.build_floor_mesh(rects)
	_check(mesh.get_surface_count() == 1, "solid floor mesh has 1 surface")
	var verts: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	_check(verts.size() == 6, "solid floor mesh has 2 triangles / 6 verts (got %d)" % verts.size())

	var edges := Board3DAssembler.collect_exposed_edges(cells)
	_check((edges["north"] as Array).size() == 1, "solid north edge merges to 1 run")
	_check((edges["south"] as Array).size() == 1, "solid south edge merges to 1 run")
	_check((edges["west"] as Array).size() == 1, "solid west edge merges to 1 run")
	_check((edges["east"] as Array).size() == 1, "solid east edge merges to 1 run")


func _test_greedy_meshing_and_edges_with_holes() -> void:
	var holes := {}
	for hy in range(3, 6):
		for hx in range(3, 6):
			holes[Vector2i(hx, hy)] = true
	for hy in range(10, 12):
		for hx in range(10, 13):
			holes[Vector2i(hx, hy)] = true
	var cells: Array[Vector2i] = []
	for y in range(16):
		for x in range(16):
			var c := Vector2i(x, y)
			if not holes.has(c):
				cells.append(c)
	var rects := Board3DAssembler.greedy_merge_rects(cells)
	_check(rects.size() <= 10, "16x16 with 2 holes merges to <= 10 rects (got %d)" % rects.size())

	var covered := {}
	var area := 0
	var overlap := false
	for r: Rect2i in rects:
		area += r.size.x * r.size.y
		for dy in range(r.size.y):
			for dx in range(r.size.x):
				var p := Vector2i(r.position.x + dx, r.position.y + dy)
				if covered.has(p):
					overlap = true
				covered[p] = true
	_check(not overlap, "merged rects have zero overlap")
	_check(area == cells.size() and covered.size() == cells.size(), "merged rects cover exact floor cell set")

	var edges := Board3DAssembler.collect_exposed_edges(cells)
	# 外缘 4×16=64；洞口1(3x3) 4×3=12；洞口2(3x2) 2×(3+2)=10 → 理论暴露边总长 = 86
	var total_len := 0
	for dir_key: String in ["north", "south", "west", "east"]:
		for seg: Dictionary in edges[dir_key]:
			total_len += int(seg["end"]) - int(seg["start"])
	_check(total_len == 86, "exposed edges exact length with 2 holes == 86 (got %d)" % total_len)

	var recessed_mesh := Board3DAssembler.build_shell_mesh(edges, "recessed")
	var elevated_mesh := Board3DAssembler.build_shell_mesh(edges, "elevated")
	_check(recessed_mesh.get_surface_count() == 1, "recessed shell has 1 surface")
	_check(elevated_mesh.get_surface_count() == 1, "elevated shell has 1 surface")

	var classified := Board3DAssembler.classify_exposed_edges(cells)
	var outer_len := 0
	var hole_len := 0
	for dir_key: String in ["north", "south", "west", "east"]:
		for seg: Dictionary in classified["outer"][dir_key]:
			outer_len += int(seg["end"]) - int(seg["start"])
		for seg: Dictionary in classified["holes"][dir_key]:
			hole_len += int(seg["end"]) - int(seg["start"])
	_check(outer_len == 64, "classified outer edges exact length == 64 (got %d)" % outer_len)
	_check(hole_len == 22, "classified hole edges exact length == 22 (got %d)" % hole_len)
	_check(outer_len + hole_len == 86, "classified total edges == 86")

	var hole_only := {
		"outer": {"north": [], "south": [], "west": [], "east": []},
		"holes": classified["holes"],
	}
	var hole_shell := Board3DAssembler.build_shell_mesh(hole_only, "recessed")
	var hole_verts: PackedVector3Array = hole_shell.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var max_hole_y := -999.0
	for v: Vector3 in hole_verts:
		if v.y > max_hole_y:
			max_hole_y = v.y
	_check(hole_verts.size() > 0 and max_hole_y <= 0.001, "recessed hole walls stay at or below y=0 (max_y=%.3f)" % max_hole_y)


func _test_mtoon_addon_available() -> void:
	var shader_path := "res://addons/Godot-MToon-Shader/mtoon.gdshader"
	_check(ResourceLoader.exists(shader_path), "Godot-MToon-Shader mtoon.gdshader exists")
	var sh := load(shader_path) as Shader
	_check(sh != null, "Godot-MToon-Shader mtoon.gdshader loads cleanly")


func _test_ribbon_geometry() -> void:
	var trails: Array = [
		[Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(2, 1), Vector2i(2, 2)], # L 型
		[Vector2i(0, 0), Vector2i(3, 0), Vector2i(3, 2), Vector2i(0, 2)], # U 型
		[Vector2i(0, 0), Vector2i(2, 0), Vector2i(2, 2), Vector2i(4, 2), Vector2i(4, 0), Vector2i(6, 0)], # S 型
	]
	# 30 格蛇形折线
	var snake: Array[Vector2i] = []
	for row in range(6):
		for col in range(5):
			var x := col if (row % 2 == 0) else (4 - col)
			snake.append(Vector2i(x, row))
	trails.append(snake)

	for raw_t in trails:
		var t: Array[Vector2i] = []
		t.assign(raw_t)
		var cl := UmbilicalRibbon3D.build_centerline(t)
		var pts: PackedVector3Array = cl["points"]
		var arcs: PackedFloat32Array = cl["arc_lengths"]
		var total: float = float(cl["total_length"])
		_check(pts.size() >= t.size() and total > 0.0, "ribbon centerline valid for %d-cell trail" % t.size())
		var finite_ok := true
		var monotonic_ok := true
		for i in range(pts.size()):
			var p := pts[i]
			if is_nan(p.x) or is_nan(p.y) or is_nan(p.z) or is_inf(p.x) or is_inf(p.y) or is_inf(p.z):
				finite_ok = false
			if i > 0 and arcs[i] <= arcs[i - 1]:
				monotonic_ok = false
		_check(finite_ok, "ribbon centerline has no NaN/Inf")
		_check(monotonic_ok, "ribbon arc lengths strictly monotonic")

		var mesh := UmbilicalRibbon3D.build_ribbon_mesh(cl)
		_check(mesh.get_surface_count() == 1, "ribbon mesh is 1 surface (1 DrawCall)")
		var verts: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var expected_verts := (pts.size() - 1) * UmbilicalRibbon3D.RADIAL_SEGMENTS * 6 + UmbilicalRibbon3D.RADIAL_SEGMENTS * 6
		_check(verts.size() == expected_verts, "3D cylinder pipe vertex count matches segments (got %d expected %d)" % [verts.size(), expected_verts])

	# 3D 圆柱横纵天然等粗与厚度验证
	var horiz_t: Array[Vector2i] = [Vector2i(0, 0), Vector2i(3, 0)]
	var vert_t: Array[Vector2i] = [Vector2i(0, 0), Vector2i(0, 3)]
	var hm := UmbilicalRibbon3D.build_ribbon_mesh(UmbilicalRibbon3D.build_centerline(horiz_t))
	var vm := UmbilicalRibbon3D.build_ribbon_mesh(UmbilicalRibbon3D.build_centerline(vert_t))
	var h_verts: PackedVector3Array = hm.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var v_verts: PackedVector3Array = vm.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var hz_min := h_verts[0].z; var hz_max := h_verts[0].z
	var hy_min := h_verts[0].y; var hy_max := h_verts[0].y
	for v: Vector3 in h_verts:
		hz_min = minf(hz_min, v.z); hz_max = maxf(hz_max, v.z)
		hy_min = minf(hy_min, v.y); hy_max = maxf(hy_max, v.y)
	var vx_min := v_verts[0].x; var vx_max := v_verts[0].x
	for v: Vector3 in v_verts:
		vx_min = minf(vx_min, v.x); vx_max = maxf(vx_max, v.x)
	var h_diam := hz_max - hz_min
	var v_diam := vx_max - vx_min
	var y_thick := hy_max - hy_min
	_check(y_thick >= UmbilicalRibbon3D.PIPE_RADIUS * 1.8, "3D cylinder has vertical thickness (%.3f)" % y_thick)
	_check(absf(h_diam - v_diam) < 0.002, "3D cylinder horizontal & vertical diameters match (h=%.4f v=%.4f)" % [h_diam, v_diam])


func _test_quality_scaling() -> void:
	var s1 := Stage3DQuality.compute_3d_scale(1800, Stage3DQuality.QUALITY_STANDARD)
	var s2 := Stage3DQuality.compute_3d_scale(1080, Stage3DQuality.QUALITY_STANDARD)
	var s3 := Stage3DQuality.compute_3d_scale(1440, Stage3DQuality.QUALITY_POWER_SAVE)
	_check(absf(s1 - 0.6) < 0.001, "1800p standard clamps to 0.6 (got %.3f)" % s1)
	_check(absf(s2 - 1.0) < 0.001, "1080p standard stays 1.0 (got %.3f)" % s2)
	_check(absf(s3 - 0.625) < 0.001, "1440p power_save clamps to 0.625 (got %.3f)" % s3)


func _test_rebuild_leak_safety() -> void:
	var stage_root := Node3D.new()
	var actor_root := Node3D.new()
	add_child(stage_root)
	add_child(actor_root)

	var assembler := Board3DAssembler.new()
	var standees := Standee25DView.new()
	standees.attach(self, actor_root, Color("#2A3328"))

	var cells: Array[Vector2i] = []
	for y in range(8):
		for x in range(8):
			cells.append(Vector2i(x, y))
	var obs: Array[Vector2i] = [Vector2i(3, 3), Vector2i(4, 3)]
	var foods: Array[Vector2i] = [Vector2i(2, 2), Vector2i(6, 5)]
	var trail: Array[Vector2i] = [Vector2i(1, 1), Vector2i(2, 1), Vector2i(2, 2), Vector2i(3, 2)]

	for _i in range(50):
		assembler.assemble(stage_root, {
			"floor_cells": cells,
			"obstacle_cells": obs,
			"board_origin": Vector2i.ZERO,
			"board_size": Vector2i(8, 8),
			"perspective": "elevated" if (_i % 2 == 0) else "recessed",
			"enable_mist": true,
		})
		standees.setup_entities(Vector2i(1, 1), Vector2i(7, 7), foods)
		standees.sync_player(trail, false, 0.0, true)

	assembler.dispose(stage_root)
	standees.dispose()
	await get_tree().process_frame
	_check(stage_root.get_child_count() == 0, "stage_root has 0 residual children after 50 rebuilds")
	_check(actor_root.get_child_count() == 0, "actor_root has 0 residual children after 50 rebuilds")
	stage_root.queue_free()
	actor_root.queue_free()
