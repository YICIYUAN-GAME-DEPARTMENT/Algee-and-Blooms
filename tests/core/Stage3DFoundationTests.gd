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
	_test_phase1_glb_assets()
	_test_phase2_glb_assets()
	_test_act2_road_and_props()
	_test_act134_props_and_puddles()
	_test_flora_mech_b_states()
	_test_mech_a1_and_c_views()
	_test_grow_dots_helper()
	_test_hint_lane_math()
	_test_hint_3d_view_lifecycle()
	_test_readability_topview_and_minimap()
	_test_ribbon_geometry()
	_test_quality_scaling()
	_test_phase4_scene_themes_and_semantics()
	_test_phase4_texture_and_matcap_slots()
	await _test_phase4_all_8_subscenes_setup()
	await _test_rebuild_leak_safety()
	await _test_16_random_topologies_stress()
	await _test_all_4_acts_levels_end_to_end()
	Stage3DTextures.clear_cache()
	Stage3DMeshLib.clear_cache()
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

	var classified := Board3DAssembler.classify_exposed_edges(cells)
	var recessed_mesh := Board3DAssembler.build_shell_mesh(classified, "recessed")
	var elevated_mesh := Board3DAssembler.build_shell_mesh(classified, "elevated")
	_check(recessed_mesh.get_surface_count() == 1, "recessed shell has 1 surface (interior holes)")
	_check(elevated_mesh.get_surface_count() == 1, "elevated shell has 1 surface")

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
	var mat := Stage3DMToon.make_material({"sway_amp": 0.02, "outline_width": Stage3DMToon.OUTLINE_PROP})
	_check(mat != null and mat.shader != null, "Stage3DMToon builds valid MToon ShaderMaterial")
	_check(mat.shader.resource_path.find("/mtoon") != -1 and mat.shader.resource_path.find("/mtoon_outline") == -1, "MToon V3 surface path matches MToon Inspector plugin")
	var np := mat.next_pass as ShaderMaterial
	_check(np != null and np.shader != null and np.shader.resource_path.find("mtoon_outline") != -1, "MToon V3 outline next_pass matches MToon Inspector plugin")
	Stage3DMToon.set_sway(mat, 0.045, 3.2, false)
	_check(absf(float(mat.get_shader_parameter("_SwayAmp")) - float(np.get_shader_parameter("_SwayAmp"))) < 0.0001, "MToon V3 surface and outline sway stay strictly synchronized")


func _test_phase1_glb_assets() -> void:
	var glb_paths := [
		Props3DView.GLB_BARRIER_1X1, Props3DView.GLB_BARRIER_2X1, Props3DView.GLB_GUARDRAIL_2X1,
		Props3DView.GLB_RUINWALL_2X1, Props3DView.GLB_RUIN_2X2, Props3DView.GLB_LAMP_1X1,
		Props3DView.GLB_PILLAR_1X1, Props3DView.GLB_EBOX_1X1,
		Flora3DView.GLB_PINK_RANGE, Flora3DView.GLB_PINK_BUD, Flora3DView.GLB_PINK_BLOOM,
		Flora3DView.GLB_MECHB_INTACT, Flora3DView.GLB_MECHB_WILTED,
	]
	for p: String in glb_paths:
		var m := Stage3DMeshLib.get_mesh(p)
		_check(m != null and m.get_surface_count() > 0, "GLB mesh extracted cleanly: %s" % p.get_file())


func _test_phase2_glb_assets() -> void:
	var glb_paths := [
		Props3DView.GLB_ACT1_MEGAROCKS_2X2, Props3DView.GLB_ACT1_LOG_2X1, Props3DView.GLB_ACT1_STUMP_2X1,
		Props3DView.GLB_ACT1_TREE_1X1, Props3DView.GLB_ACT1_STUMP_1X1, Props3DView.GLB_ACT1_BOULDER_1X1,
		Props3DView.GLB_ACT1_SIGN_1X1,
		Props3DView.GLB_ACT3_GREENHOUSE_2X2, Props3DView.GLB_ACT3_TURNSTILE_2X1, Props3DView.GLB_ACT3_BENCH_2X1,
		Props3DView.GLB_ACT3_STEEL_1X1, Props3DView.GLB_ACT3_GRATE_1X1, Props3DView.GLB_ACT3_PILLAR_1X1,
		Props3DView.GLB_ACT4_POD_2X2, Props3DView.GLB_ACT4_CABINET_2X1, Props3DView.GLB_ACT4_INCUBATOR_2X1,
		Props3DView.GLB_ACT4_SERVER_1X1, Props3DView.GLB_ACT4_TERMINAL_1X1, Props3DView.GLB_ACT4_CRATE_1X1,
		MechA1View3D.GLB_A1_PAD, MechA1View3D.GLB_A1_BUD, MechA1View3D.GLB_A1_BLOOM,
		MechCView3D.GLB_MOTHER_CLOSED, MechCView3D.GLB_MOTHER_OPEN,
		MechCView3D.GLB_POD_4, MechCView3D.GLB_POD_3, MechCView3D.GLB_POD_5,
	]
	for p: String in glb_paths:
		var m := Stage3DMeshLib.get_mesh(p)
		_check(m != null and m.get_surface_count() > 0, "Phase 2 GLB extracted cleanly: %s" % p.get_file())


func _test_act2_road_and_props() -> void:
	var holes := {Vector2i(5, 5): true, Vector2i(6, 5): true, Vector2i(5, 6): true, Vector2i(6, 6): true}
	var floor_cells: Array[Vector2i] = []
	var floor_set := {}
	for y in range(12):
		for x in range(12):
			var c := Vector2i(x, y)
			if not holes.has(c):
				floor_cells.append(c)
				floor_set[c] = true
	var root := Node3D.new()
	add_child(root)
	var road := Road3DBuilder.new()
	var r_stats := road.build(root, {
		"floor_cells": floor_cells,
		"board_origin": Vector2i.ZERO,
		"board_size": Vector2i(12, 12),
		"seed_salt": 4242,
	})
	_check(bool(r_stats.get("enabled", false)) and int(r_stats.get("road_tris", 0)) > 0, "Act 2 static 3D road generated")
	var asphalt_node := root.get_node_or_null("RoadAsphaltMesh") as MeshInstance3D
	_check(asphalt_node != null and asphalt_node.mesh != null, "RoadAsphaltMesh attached")
	if asphalt_node != null and asphalt_node.mesh != null:
		var rverts: PackedVector3Array = asphalt_node.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var hole_hit := false
		for v: Vector3 in rverts:
			var cx := int(floor(v.x + 0.5))
			var cy := int(floor(v.z + 0.5))
			if holes.has(Vector2i(cx, cy)) and absf(v.x - float(cx)) < 0.45 and absf(v.z - float(cy)) < 0.45:
				hole_hit = true
		_check(not hole_hit, "Act 2 static road strictly clipped away from interior holes")

	var props := Props3DView.new()
	var obs: Array[Vector2i] = [
		Vector2i(1, 1), Vector2i(2, 1), Vector2i(1, 2), Vector2i(2, 2),
		Vector2i(8, 3), Vector2i(9, 3), Vector2i(10, 8), Vector2i(3, 9),
	]
	var p_stats := props.build(root, {
		"obstacle_cells": obs,
		"surface_zones": r_stats.get("surface_zones", {}),
		"seed_salt": 4242,
	})
	_check(int(p_stats.get("prop_count", 0)) > 0 and int(p_stats.get("draw_batches", 0)) <= 8, "Act 2 Props3DView built within batch budget")
	var faded := props.update_occlusion([Vector2i(1, 0), Vector2i(8, 2)])
	_check(faded == 0, "Props3DView keeps obstacles solid opaque without Dither fade (faded=%d)" % faded)
	_check(props.get_cell_top_y(Vector2i(1, 1), 0.0) > 0.1, "Props3DView records positive obstacle top_y height for core mounting")
	road.dispose(root)
	props.dispose(root)
	remove_child(root)
	root.free()


func _test_act134_props_and_puddles() -> void:
	var holes := {Vector2i(4, 4): true, Vector2i(5, 4): true, Vector2i(4, 5): true, Vector2i(5, 5): true}
	var floor_cells: Array[Vector2i] = []
	for y in range(10):
		for x in range(10):
			var c := Vector2i(x, y)
			if not holes.has(c):
				floor_cells.append(c)
	var obs: Array[Vector2i] = [
		Vector2i(1, 1), Vector2i(2, 1), Vector2i(1, 2), Vector2i(2, 2),
		Vector2i(6, 2), Vector2i(7, 2), Vector2i(8, 7), Vector2i(3, 8),
	]
	var detected_holes := HoleFracture3D.collect_interior_hole_cells(floor_cells)
	_check(detected_holes.size() == 4, "HoleFracture3D detects exact 4 interior hole cells (got %d)" % detected_holes.size())

	var root := Node3D.new()
	add_child(root)
	var asm := Board3DAssembler.new()
	var props := Props3DView.new()
	var water := WaterTopology3D.new()
	var frac := HoleFracture3D.new()
	var decals := GroundDecals3D.new()
	for aid: int in [1, 2, 3, 4]:
		asm.assemble(root, {
			"act_id": aid,
			"seed_salt": aid * 777,
			"floor_cells": floor_cells,
			"obstacle_cells": obs,
			"board_origin": Vector2i.ZERO,
			"board_size": Vector2i(10, 10),
			"perspective": "elevated" if aid == 2 else "recessed",
			"skip_default_obstacles": true,
		})
		if aid == 1:
			var ot := root.get_node_or_null("OuterTerrainContainer")
			_check(ot != null and ot.get_node_or_null("OuterTerrainMesh") != null, "Act 1 builds watertight OuterTerrainMesh")
		elif aid == 2:
			var ot2 := root.get_node_or_null("OuterTerrainContainer")
			_check(ot2 != null and ot2.get_node_or_null("AbyssBuildingsMMI") != null, "Act 2 builds multi-tier AbyssBuildingsMMI")
		elif aid == 3:
			var ot3 := root.get_node_or_null("OuterTerrainContainer")
			_check(ot3 != null and ot3.get_node_or_null("OuterTerrainMesh") != null, "Act 3 builds watertight OuterTerrainMesh")
			var ws := water.build(root, {
				"floor_cells": floor_cells,
				"obstacle_cells": obs,
				"board_origin": Vector2i.ZERO,
				"board_size": Vector2i(10, 10),
				"spawn_cell": Vector2i(0, 0),
				"goal_cell": Vector2i(9, 9),
				"seed_salt": 303,
			})
			_check(int(ws.get("puddle_cells", 0)) >= 2 and int(ws.get("cluster_count", 0)) >= 1, "Act 3 WaterTopology3D builds connected SDF puddles")
			_check(root.get_node_or_null("WaterTopologyMesh") != null, "WaterTopologyMesh attached")
			water.on_actor_step(Vector2i(3, 3), false)
			water.dispose(root)
		elif aid == 4:
			var ot4 := root.get_node_or_null("OuterTerrainContainer")
			_check(ot4 != null and ot4.get_node_or_null("OuterTerrainMesh") != null, "Act 4 builds watertight OuterTerrainMesh")
			_check(root.get_node_or_null("ArchiveTrimMesh") != null, "Act 4 builds ArchiveTrimMesh")
		var fs := frac.build(root, {
			"act_id": aid,
			"perspective": "elevated" if aid == 2 else "recessed",
			"floor_cells": floor_cells,
			"seed_salt": aid * 777,
		})
		_check(int(fs.get("fracture_edges", 0)) > 0 and int(fs.get("pit_cells", 0)) == 4, "Act %d HoleFracture3D builds rims & deep pit interiors" % aid)
		decals.build(root, {
			"act_id": aid,
			"floor_cells": floor_cells,
			"obstacle_cells": obs,
			"spawn_cell": Vector2i(0, 0),
			"goal_cell": Vector2i(9, 9),
			"seed_salt": aid * 777,
		})
		_check(root.get_node_or_null("GroundDecals3DContainer") != null, "Act %d GroundDecals3D builds semantic & micro decals" % aid)
		var p_stats := props.build(root, {
			"act_id": aid,
			"obstacle_cells": obs,
			"seed_salt": aid * 777,
		})
		_check(int(p_stats.get("prop_count", 0)) > 0 and int(p_stats.get("draw_batches", 0)) <= 8, "Act %d Props3DView built cleanly" % aid)
		decals.dispose(root)
		frac.dispose(root)
		props.dispose(root)
		asm.dispose(root)
	remove_child(root)
	root.free()


func _test_flora_mech_b_states() -> void:
	var root := Node3D.new()
	add_child(root)
	var flora := Flora3DView.new()
	flora.attach(self, root, Color("#1F2D3A"))
	var init_w: Array[Vector2i] = [Vector2i(3, 3), Vector2i(4, 3), Vector2i(5, 3)]
	var empty_w: Array[Vector2i] = []
	flora.sync_wilting(init_w, empty_w)
	_check(flora.get_wilting_counts() == Vector2i(3, 0), "Mech B starts with 3 intact, 0 wilted")
	var one_w: Array[Vector2i] = [Vector2i(4, 3)]
	flora.sync_wilting(init_w, one_w)
	_check(flora.get_wilting_counts() == Vector2i(2, 1), "Mech B transitions to 2 intact, 1 wilted")
	flora.dispose()
	remove_child(root)
	root.free()


func _test_mech_a1_and_c_views() -> void:
	var root := Node3D.new()
	add_child(root)
	# Color isolation check (never Hope cyan or coral pink)
	for i in range(6):
		var a1c := MechA1View3D.color_for_pair(i)
		var cc := MechCView3D.color_for_key_id(i)
		_check(a1c.h < 0.44 or a1c.h > 0.60, "MechA1 group %d avoids Hope cyan" % i)
		_check(cc.h < 0.44 or cc.h > 0.60, "MechC group %d avoids Hope cyan" % i)

	var a1 := MechA1View3D.new()
	a1.attach(self, root, Color("#1B2D36"))
	var pairs := [{"trigger": Vector2i(2, 2), "center": Vector2i(5, 2), "level": 1}]
	var previews := [[Vector2i(5, 2), Vector2i(4, 2), Vector2i(6, 2), Vector2i(5, 1), Vector2i(5, 3)]]
	a1.setup_pairs(pairs, previews)
	var f0: Array[bool] = [false]
	var empty_c: Array[Vector2i] = []
	a1.sync_state(f0, empty_c)
	_check(a1.get_triggered_counts() == Vector2i(0, 0), "MechA1 starts 0 triggered, 0 claimed")
	var a1_root := root.get_node_or_null("MechA1Root3D")
	_check(a1_root != null and a1_root.get_node_or_null("A1PreviewOutlineMesh") != null, "MechA1 builds merged outer-contour A1PreviewOutlineMesh")
	var veins_mi := a1_root.get_node_or_null("MyceliumVeinsMesh") as MeshInstance3D if a1_root != null else null
	_check(veins_mi != null and veins_mi.mesh != null and veins_mi.material_override is ShaderMaterial, "MechA1 builds 3D half-tube flowing MyceliumVeinsMesh")
	var f1: Array[bool] = [true]
	var claimed_a1: Array[Vector2i] = [Vector2i(5, 2), Vector2i(4, 2), Vector2i(6, 2)]
	a1.sync_state(f1, claimed_a1)
	_check(a1.get_triggered_counts() == Vector2i(1, 3), "MechA1 transitions to 1 triggered, 3 claimed")
	a1.dispose()

	var mc := MechCView3D.new()
	mc.attach(self, root, Color("#242E38"))
	var keys := [{"cell": Vector2i(1, 1), "key_id": 0}, {"cell": Vector2i(2, 1), "key_id": 0}]
	var doors := [{"cell": Vector2i(5, 5), "key_id": 0, "required_count": 2}]
	var reqs: Array[int] = [2]
	mc.setup_entities(keys, doors, reqs)
	mc.sync_doors([{"collected": 0, "required": 2, "unlocked": false}])
	_check(mc.get_counts() == Vector3i(2, 1, 0), "MechC starts 2 keys, 1 locked, 0 unlocked")
	mc.on_key_collected(Vector2i(1, 1), 0, [], true)
	mc.sync_doors([{"collected": 1, "required": 2, "unlocked": false}])
	_check(mc.get_counts() == Vector3i(1, 1, 0), "MechC partial pickup: 1 key left, still locked")
	mc.on_key_collected(Vector2i(2, 1), 0, [Vector2i(5, 5)], true)
	mc.sync_doors([{"collected": 2, "required": 2, "unlocked": true}])
	_check(mc.get_counts() == Vector3i(0, 0, 1), "MechC full pickup unlocks door to 5-lobe open state")
	mc.dispose()
	remove_child(root)
	root.free()


func _test_all_4_acts_levels_end_to_end() -> void:
	GameManager.automation_run = true
	var cases := [
		{"path": "res://Scenes/Levels/Level_01_move.tscn", "act": 1, "dir": Vector2i.RIGHT},
		{"path": "res://Scenes/Levels/Level_08_ItsRoad.tscn", "act": 2, "dir": Vector2i.RIGHT},
		{"path": "res://Scenes/Levels/Level_10_TriggeredBloomPair.tscn", "act": 3, "dir": Vector2i.RIGHT},
		{"path": "res://Scenes/Levels/Level_12_Door&Keys.tscn", "act": 4, "dir": Vector2i.RIGHT},
	]
	for item: Dictionary in cases:
		var packed := load(str(item["path"])) as PackedScene
		_check(packed != null, "Scene loads: %s" % str(item["path"]).get_file())
		if packed == null:
			continue
		var lvl := packed.instantiate()
		add_child(lvl)
		await get_tree().process_frame
		var stage := lvl.get_node_or_null("Stage3D") as LevelStage3D
		var world2d := lvl.get_node_or_null("World") as Node2D
		_check(stage != null, "Act %d level mounts Stage3D automatically" % int(item["act"]))
		_check(int(lvl.act_id) == int(item["act"]), "Level has expected act_id=%d (got %d)" % [int(item["act"]), int(lvl.act_id)])
		_check(world2d != null and not world2d.visible, "Act %d level hides legacy 2D World" % int(item["act"]))
		lvl.call("_step", item["dir"])
		await get_tree().process_frame
		_check(lvl.state.steps >= 1, "Act %d real _step advances under Stage3D" % int(item["act"]))
		remove_child(lvl)
		lvl.queue_free()
		await get_tree().process_frame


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


func _test_16_random_topologies_stress() -> void:
	var topologies := [
		_make_topology_ring_island(),
		_make_topology_twin_chamber(),
		_make_topology_pocket_corridor(),
		_make_topology_cluster_pillar(),
	]
	for t_idx in range(topologies.size()):
		var topo: Dictionary = topologies[t_idx]
		var t_name: String = str(topo["name"])
		var floor_cells: Array[Vector2i] = []
		floor_cells.assign(topo["floor_cells"])
		var obs_cells: Array[Vector2i] = []
		obs_cells.assign(topo["obstacle_cells"])
		var spawn_cell: Vector2i = topo["spawn"]
		var goal_cell: Vector2i = topo["goal"]
		var food_cells: Array[Vector2i] = []
		food_cells.assign(topo["foods"])
		var board_size: Vector2i = topo["size"]

		for act_id: int in [1, 2, 3, 4]:
			var stage := LevelStage3D.new()
			add_child(stage)
			var stats := stage.setup_stage({
				"act_id": act_id,
				"seed_salt": (t_idx + 1) * 1009 + act_id * 97,
				"floor_cells": floor_cells,
				"obstacle_cells": obs_cells,
				"board_origin": Vector2i.ZERO,
				"board_size": board_size,
				"spawn_cell": spawn_cell,
				"goal_cell": goal_cell,
				"food_cells": food_cells,
				"mech_centers": [],
				"reduced_motion": true,
			})
			var board_root := stage.get_node_or_null("BoardRoot") as Node3D
			var props_stats: Dictionary = stats.get("props", {})
			var ot := board_root.get_node_or_null("OuterTerrainContainer") if board_root != null else null
			var atm := board_root.get_node_or_null("StageAtmosphere3DContainer") if board_root != null else null
			var grade := stage.get_node_or_null("StageColorGradeLayer")
			var label := "Stress[%s/Act%d]" % [t_name, act_id]
			if act_id == 2:
				_check(ot != null and ot.get_node_or_null("AbyssBuildingsMMI") != null, label + " elevated abyss valid")
			else:
				_check(ot != null and ot.get_node_or_null("OuterTerrainMesh") != null, label + " watertight OuterTerrainMesh valid")
			_check(atm != null and atm.get_node_or_null("BotanicalMotesMMI") != null and grade != null, label + " 3D atmosphere & color grade valid")
			_check(int(props_stats.get("prop_count", 0)) > 0 and int(props_stats.get("draw_batches", 0)) <= 8, label + " props within batch budget")

			var trail: Array[Vector2i] = [spawn_cell, spawn_cell + Vector2i.RIGHT]
			stage.sync_player(trail, false, 0.2, true)
			stage.on_rejected_move(Vector2i.UP, true)
			stage.on_food_eaten(food_cells[0], true)
			stage.on_win(true)

			stage.dispose_stage()
			remove_child(stage)
			stage.queue_free()
	await get_tree().process_frame


static func _make_topology_ring_island() -> Dictionary:
	var floor_cells: Array[Vector2i] = []
	for y in range(11):
		for x in range(11):
			# 切掉四角模拟不规则外缘 + 中心 3x3 镂空环岛洞
			if (x == 0 or x == 10) and (y == 0 or y == 10):
				continue
			if x >= 4 and x <= 6 and y >= 4 and y <= 6:
				continue
			floor_cells.append(Vector2i(x, y))
	var obs: Array[Vector2i] = [
		Vector2i(1, 2), Vector2i(2, 2), Vector2i(1, 3), Vector2i(2, 3),
		Vector2i(8, 2), Vector2i(9, 2), Vector2i(8, 8), Vector2i(2, 8),
	]
	return {
		"name": "RingIsland",
		"size": Vector2i(11, 11),
		"floor_cells": floor_cells,
		"obstacle_cells": obs,
		"spawn": Vector2i(1, 5),
		"goal": Vector2i(9, 5),
		"foods": [Vector2i(5, 1), Vector2i(5, 9)],
	}


static func _make_topology_twin_chamber() -> Dictionary:
	var floor_cells: Array[Vector2i] = []
	for y in range(9):
		for x in range(13):
			var in_left := x <= 4 and y >= 1 and y <= 7
			var in_right := x >= 8 and y >= 0 and y <= 8
			var in_bridge := x >= 5 and x <= 7 and (y == 4 or (x == 6 and y == 5))
			if in_left or in_right or in_bridge:
				floor_cells.append(Vector2i(x, y))
	var obs: Array[Vector2i] = [
		Vector2i(1, 2), Vector2i(2, 2), Vector2i(10, 1), Vector2i(11, 1),
		Vector2i(10, 2), Vector2i(11, 2), Vector2i(9, 7), Vector2i(3, 6),
	]
	return {
		"name": "TwinChamber",
		"size": Vector2i(13, 9),
		"floor_cells": floor_cells,
		"obstacle_cells": obs,
		"spawn": Vector2i(1, 4),
		"goal": Vector2i(11, 4),
		"foods": [Vector2i(6, 4)],
	}


static func _make_topology_pocket_corridor() -> Dictionary:
	var floor_cells: Array[Vector2i] = []
	for y in range(10):
		for x in range(12):
			if (x >= 3 and x <= 5 and y >= 3 and y <= 4) or (x >= 8 and y <= 1) or (x <= 2 and y >= 8):
				continue
			floor_cells.append(Vector2i(x, y))
	var obs: Array[Vector2i] = [
		Vector2i(1, 1), Vector2i(2, 1), Vector2i(7, 5), Vector2i(7, 6),
		Vector2i(9, 7), Vector2i(10, 7), Vector2i(4, 8),
	]
	return {
		"name": "PocketCorridor",
		"size": Vector2i(12, 10),
		"floor_cells": floor_cells,
		"obstacle_cells": obs,
		"spawn": Vector2i(0, 2),
		"goal": Vector2i(11, 8),
		"foods": [Vector2i(6, 2), Vector2i(5, 7)],
	}


static func _make_topology_cluster_pillar() -> Dictionary:
	var floor_cells: Array[Vector2i] = []
	for y in range(14):
		for x in range(14):
			if (x >= 3 and x <= 4 and y >= 9 and y <= 10) or (x >= 9 and x <= 10 and y >= 3 and y <= 4):
				continue
			floor_cells.append(Vector2i(x, y))
	var obs: Array[Vector2i] = [
		Vector2i(1, 1), Vector2i(2, 1), Vector2i(1, 2), Vector2i(2, 2),
		Vector2i(6, 2), Vector2i(7, 2), Vector2i(11, 6), Vector2i(11, 7),
		Vector2i(6, 6), Vector2i(7, 6), Vector2i(6, 7), Vector2i(7, 7),
		Vector2i(2, 12), Vector2i(11, 11), Vector2i(12, 11), Vector2i(5, 11),
	]
	return {
		"name": "ClusterPillar",
		"size": Vector2i(14, 14),
		"floor_cells": floor_cells,
		"obstacle_cells": obs,
		"spawn": Vector2i(0, 6),
		"goal": Vector2i(13, 6),
		"foods": [Vector2i(5, 4), Vector2i(8, 10)],
	}


func _test_phase4_scene_themes_and_semantics() -> void:
	_check(SceneTheme3D.ALL_THEME_IDS.size() == 8, "SceneTheme3D defines all 8 sub-scenes")
	for tid: String in SceneTheme3D.ALL_THEME_IDS:
		var th := SceneTheme3D.get_theme(tid)
		_check(str(th.get("id", "")) == tid, "Theme dict matches id: %s" % tid)
		_check(str(th.get("base_type", "")) in ["carved_basin", "elevated_span"], "Theme valid base_type: %s" % tid)
	_check(SceneTheme3D.resolve_theme_id(2, "", "ring_island", 101, "normal", true) == SceneTheme3D.THEME_OVERPASS_DECK,
			"Act 2 RingIsland matches overpass_deck")
	_check(SceneTheme3D.resolve_theme_id(2, "", "cluster_pillar", 101, "normal", true) == SceneTheme3D.THEME_CITY_STREET,
			"Act 2 ClusterPillar matches city_street")
	_check(SceneTheme3D.resolve_theme_id(4, "", "ring_island", 101, "normal", true) == SceneTheme3D.THEME_CORE_SANCTUARY,
			"Act 4 RingIsland matches core_sanctuary")
	_check(SceneTheme3D.resolve_theme_id(4, "", "cluster_pillar", 101, "expert", true) == SceneTheme3D.THEME_CORE_SANCTUARY,
			"Act 4 Expert matches core_sanctuary")
	_check(SceneTheme3D.resolve_theme_id(1, "forest_creek", "", 1, "", false) == SceneTheme3D.THEME_FOREST_CREEK,
			"Explicit scene_theme overrides default")

	# 构造带贴边连片障碍 + 居中 2x2 障碍 + 保护机关格的测试盘面
	var floor_cells: Array[Vector2i] = []
	for y in range(10):
		for x in range(10):
			floor_cells.append(Vector2i(x, y))
	var obs: Array[Vector2i] = [
		Vector2i(0, 0), Vector2i(1, 0), # 贴外缘连片 -> 原语 A 吃边
		Vector2i(4, 4), Vector2i(5, 4), Vector2i(4, 5), Vector2i(5, 5), # 居中 2x2 -> 原语 B 或 C
		Vector2i(7, 7), Vector2i(8, 7), # 含受保护花核格
	]
	var cfg := {
		"floor_cells": floor_cells,
		"obstacle_cells": obs,
		"spawn_cell": Vector2i(0, 5),
		"goal_cell": Vector2i(9, 5),
		"mech_centers": [Vector2i(7, 7)],
		"wilting_cells": [Vector2i(8, 7)],
		"seed_salt": 2026,
	}
	var res_street := BoardSemanticAnalyzer3D.analyze(cfg, SceneTheme3D.get_theme(SceneTheme3D.THEME_CITY_STREET))
	_check((res_street["edge_eroded_cells"] as Array).size() == 2, "Primitive A erodes 2 outer-edge obstacle cells")
	_check((res_street["massing_cells"] as Dictionary).size() == 4, "CityStreet classifies interior 2x2 as Primitive C massing")
	_check((res_street["void_carved_cells"] as Array).is_empty(), "CityStreet avoids carving interior 2x2 into void")
	var excl_street: Dictionary = res_street["excluded_flora_set"]
	_check(not excl_street.has(Vector2i(7, 7)) and not excl_street.has(Vector2i(8, 7)),
			"Protected mech/wilting obstacle cells are never degraded")
	_check(not (res_street["facing_yaws"] as Dictionary).is_empty(), "Semantic analyzer computes obstacle facing_yaws")
	_check(not (res_street["edge_portals"] as Array).is_empty(), "Semantic analyzer detects EdgePortals")

	var res_overpass := BoardSemanticAnalyzer3D.analyze(cfg, SceneTheme3D.get_theme(SceneTheme3D.THEME_OVERPASS_DECK))
	_check((res_overpass["void_carved_cells"] as Array).size() == 4, "OverpassDeck carves interior 2x2 into Primitive B void")
	_check((res_overpass["render_floor_cells"] as Array).size() == 94, "OverpassDeck removes 2 edge + 4 void cells from render floor")

	# 薄半岛防误吃守卫：1 格宽从北缘伸入棋盘内部的隔离墙不得被原语 A 吃成悬崖
	var pen_obs: Array[Vector2i] = [Vector2i(5, 0), Vector2i(5, 1), Vector2i(5, 2)]
	var pen_cfg := {
		"floor_cells": floor_cells,
		"obstacle_cells": pen_obs,
		"spawn_cell": Vector2i(0, 5),
		"goal_cell": Vector2i(9, 5),
		"seed_salt": 2027,
	}
	var res_pen := BoardSemanticAnalyzer3D.analyze(pen_cfg, SceneTheme3D.get_theme(SceneTheme3D.THEME_FOREST_CREEK))
	_check((res_pen["edge_eroded_cells"] as Array).is_empty(), "Thin 1-cell inward peninsula wall is protected from Primitive A erosion")

	# 透视相机下 2.5D 立牌水平朝向必须平行相机平面（zero radial yaw skew）且花瓣悬浮高于机关芽
	var test_root := Node3D.new()
	add_child(test_root)
	var test_cam := Camera3D.new()
	test_cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	test_cam.rotation_degrees = Vector3(-48.0, 0.0, 0.0)
	test_cam.position = Vector3(5.0, 14.0, 18.0)
	test_root.add_child(test_cam)
	test_cam.make_current()
	var sv := Standee25DView.new()
	sv.attach(test_root, test_root, Color("#2A3328"))
	sv.setup_entities(Vector2i(0, 5), Vector2i(10, 5), [Vector2i(4, 4)])
	sv.update_camera_facing(test_cam)
	_check(absf(sv._algee_face.rotation.y) < 0.001 and absf(sv._charlie_face.rotation.y) < 0.001 and absf(sv._goal_face.rotation.y) < 0.001,
			"Standees stay parallel to camera plane under perspective projection (zero radial skew)")
	var petal_node := test_root.get_node_or_null("Petal_4_4") as Node3D
	_check(petal_node != null and petal_node.position.y >= 0.20, "Collectible petal floats clearly above ground/range buds (y>=0.20)")
	sv.dispose()
	remove_child(test_root)
	test_root.free()


func _test_phase4_texture_and_matcap_slots() -> void:
	var missing := Stage3DTextures.load_optional_texture("res://Art3D/Textures/DOES_NOT_EXIST.png")
	_check(missing == null, "Stage3DTextures.load_optional_texture safely returns null when absent")
	var noise := Stage3DTextures.get_seamless_noise_texture()
	var mat := Stage3DMToon.make_material({"outline_width": Stage3DMToon.OUTLINE_PROP})
	Stage3DMToon.set_surface_textures(mat, noise, noise, noise, Color(0.2, 0.3, 0.35, 1.0))
	_check(mat.get_shader_parameter("_MainTex") == noise, "Stage3DMToon binds _MainTex slot")
	_check(mat.get_shader_parameter("_SphereAdd") == noise, "Stage3DMToon binds _SphereAdd MatCap slot")
	Stage3DMToon.set_surface_textures(mat, null)
	_check(mat.get_shader_parameter("_MainTex") == null, "Stage3DMToon clears _MainTex slot cleanly")
	var phase4_tex_paths := [
		"res://Art3D/Textures/TEX_Terrain_Act1_Forest.png",
		"res://Art3D/Textures/TEX_Brush_MossRock.png",
		"res://Art3D/Textures/TEX_Brush_Petal.png",
		"res://Art3D/Textures/TEX_Terrain_Act2_Urban.png",
		"res://Art3D/Textures/TEX_Road_Asphalt.png",
		"res://Art3D/Textures/TEX_Brush_Concrete.png",
		"res://Art3D/Textures/TEX_Terrain_Act3_Metro.png",
		"res://Art3D/Textures/TEX_Brush_RustMetal.png",
		"res://Art3D/Textures/TEX_MatCap_WatercolorGlass.png",
		"res://Art3D/Textures/TEX_Terrain_Act4_Archive.png",
		"res://Art3D/Textures/TEX_Brush_CleanPanel.png",
	]
	for tp: String in phase4_tex_paths:
		var tex := Stage3DTextures.load_optional_texture(tp)
		_check(tex != null and tex.get_width() > 0, "Phase 4 texture loads cleanly: %s" % tp.get_file())


func _test_phase4_all_8_subscenes_setup() -> void:
	var topo := _make_topology_cluster_pillar()
	var stage := LevelStage3D.new()
	add_child(stage)
	for tid: String in SceneTheme3D.ALL_THEME_IDS:
		var th := SceneTheme3D.get_theme(tid)
		var stats := stage.setup_stage({
			"act_id": int(th["act_id"]),
			"scene_theme": tid,
			"floor_cells": topo["floor_cells"],
			"obstacle_cells": topo["obstacle_cells"],
			"board_origin": Vector2i.ZERO,
			"board_size": topo["size"],
			"spawn_cell": topo["spawn"],
			"goal_cell": topo["goal"],
			"food_cells": topo["foods"],
			"mech_centers": [Vector2i(5, 11)],
			"seed_salt": 800 + int(th["act_id"]) * 17,
			"reduced_motion": true,
		})
		_check(str(stats.get("scene_theme", "")) == tid, "LevelStage3D resolved sub-scene: %s" % tid)
		_check(int((stats["board"] as Dictionary).get("floor_tri_count", 0)) > 0, "Sub-scene %s built valid floor" % tid)
		stage.sync_flora([Vector2i(1, 1), Vector2i(4, 4)], [Vector2i(4, 4)], [Vector2i(5, 11)], false, true)
	stage.dispose_stage()
	# 50 次跨全 8 子场景快速切换泄漏守门
	for i in range(50):
		var tid: String = SceneTheme3D.ALL_THEME_IDS[i % SceneTheme3D.ALL_THEME_IDS.size()]
		var th := SceneTheme3D.get_theme(tid)
		stage.setup_stage({
			"act_id": int(th["act_id"]),
			"scene_theme": tid,
			"floor_cells": topo["floor_cells"],
			"obstacle_cells": topo["obstacle_cells"],
			"board_origin": Vector2i.ZERO,
			"board_size": topo["size"],
			"spawn_cell": topo["spawn"],
			"goal_cell": topo["goal"],
			"food_cells": topo["foods"],
			"mech_centers": [Vector2i(5, 11)],
			"seed_salt": 9000 + i,
			"reduced_motion": true,
		})
		stage.sync_flora([Vector2i(1, 1), Vector2i(4, 4)], [Vector2i(4, 4)], [Vector2i(5, 11)], false, true)
		stage.sync_player([topo["spawn"], topo["spawn"] + Vector2i.RIGHT], false, 0.2, true)
		stage.dispose_stage()
	var br := stage.get_node_or_null("BoardRoot")
	var ar := stage.get_node_or_null("ActorRoot")
	_check(br != null and br.get_child_count() == 0, "BoardRoot has 0 residual children after 50 sub-scene switches")
	_check(ar != null and ar.get_child_count() == 0, "ActorRoot has 0 residual children after 50 sub-scene switches")
	remove_child(stage)
	stage.free()
	await get_tree().process_frame


func _test_grow_dots_helper() -> void:
	for n in range(1, 25):
		var caps := GrowDotsHelper.compute_capacities(n)
		var sum := 0
		for c: int in caps:
			sum += c
		_check(caps.size() <= 8 and sum == n, "GrowDotsHelper N=%d sum==N and <=8 slots (got %d slots sum=%d)" % [n, caps.size(), sum])
		for left in range(n, -1, -1):
			var st := GrowDotsHelper.compute_slot_states(left, n)
			var f_arr: Array = st["filled"]
			var f_sum := 0
			for fi: int in f_arr:
				f_sum += fi
			_check(f_sum == n - left, "GrowDotsHelper N=%d left=%d filled sum matches" % [n, left])
			for si in range(caps.size()):
				var tex := GrowDotsHelper.texture_for(caps[si], int(f_arr[si]), bool(st["urgent"]))
				_check(tex != null, "GrowDotsHelper tex non-null for cap=%d f=%d" % [caps[si], int(f_arr[si])])
	_check(GrowDotsHelper.compute_capacities(11) == [2, 2, 2, 1, 1, 1, 1, 1], "GrowDotsHelper N=11 exact [2,2,2,1,1,1,1,1]")
	_check(GrowDotsHelper.compute_capacities(16) == [2, 2, 2, 2, 2, 2, 2, 2], "GrowDotsHelper N=16 exact [2x8]")
	_check(GrowDotsHelper.compute_capacities(17) == [3, 2, 2, 2, 2, 2, 2, 2], "GrowDotsHelper N=17 exact [3,2x7]")
	_check(GrowDotsHelper.compute_capacities(24) == [3, 3, 3, 3, 3, 3, 3, 3], "GrowDotsHelper N=24 exact [3x8]")
	var st11_1 := GrowDotsHelper.compute_slot_states(10, 11)
	_check((st11_1["filled"] as Array)[0] == 1 and int(st11_1["active_slot"]) == 0, "GrowDotsHelper N=11 step 1 half-fills slot 0")
	var st11_2 := GrowDotsHelper.compute_slot_states(9, 11)
	_check((st11_2["filled"] as Array)[0] == 2 and int(st11_2["active_slot"]) == 0, "GrowDotsHelper N=11 step 2 completes slot 0")
	var st30 := GrowDotsHelper.compute_slot_states(1, 30)
	_check((st30["capacities"] as Array).size() == 8 and bool(st30["urgent"]), "GrowDotsHelper N=30 clamps cleanly to 8 slots")


func _test_hint_lane_math() -> void:
	# 同一边 (0,0)-(1,0) 走 3 遍，必须产生 3 条横向分开的平行轨迹
	var cells: Array[Vector2i] = [
		Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0),
	]
	var lane := HintLaneMath.build_lane_points_2d(cells, 1.0, 0.13, 0.20)
	var step_arcs: PackedFloat32Array = lane["step_arc_lengths"]
	_check(step_arcs.size() == cells.size(), "HintLaneMath step_arc_lengths size matches cells")
	var s0 := HintLaneMath.sample_at_arc(lane, step_arcs[1] * 0.5)
	var s1 := HintLaneMath.sample_at_arc(lane, (step_arcs[1] + step_arcs[2]) * 0.5)
	var s2 := HintLaneMath.sample_at_arc(lane, (step_arcs[2] + step_arcs[3]) * 0.5)
	var y0 := (s0["pos"] as Vector2).y
	var y1 := (s1["pos"] as Vector2).y
	var y2 := (s2["pos"] as Vector2).y
	_check(absf(y0 - y1) > 0.08 and absf(y1 - y2) > 0.08 and absf(y0 - y2) > 0.16,
		"HintLaneMath 3-pass edge separates lanes (y=%.3f, %.3f, %.3f)" % [y0, y1, y2])


func _test_hint_3d_view_lifecycle() -> void:
	var root := Node3D.new()
	add_child(root)
	var hv := Hint3DView.new()
	hv.attach(root)
	var frames := [
		{"step": 0, "head": Vector2i(0, 0), "is_cut": false},
		{"step": 1, "head": Vector2i(1, 0), "is_cut": false},
		{"step": 2, "head": Vector2i(2, 0), "is_cut": true, "cut_target": Vector2i(2, 0)},
		{"step": 3, "head": Vector2i(3, 0), "is_cut": false},
	]
	var finished_flag := [false]
	hv.play_timeline({"frames": frames, "total_steps": 3}, false, func(): finished_flag[0] = true)
	_check(hv.is_visible() and hv.get_state_name() == "PLAYING", "Hint3DView enters PLAYING")
	for _i in range(20):
		hv.update(0.1, false)
	_check(hv.get_state_name() == "HOLDING", "Hint3DView transitions to HOLDING after orb finishes")
	_check(not hv.is_orb_visible() and not hv.is_comet_visible(), "Hint3DView fades out orb and comet trail after arrival")
	_check(hv.is_visible(), "Hint3DView keeps faint track visible during HOLD")
	for _i in range(80):
		hv.update(0.1, false)
	_check(not hv.is_visible() and hv.get_state_name() == "IDLE" and finished_flag[0],
		"Hint3DView auto-hides and invokes callback after HOLD+FADE")
	hv.dispose()
	remove_child(root)
	root.free()


func _test_readability_topview_and_minimap() -> void:
	# 1. Props3DView 北侧净空压矮（正北 1 格有可走地板时禁用 tall 且 scale.y 压矮）
	var root := Node3D.new()
	add_child(root)
	var floor_cells: Array[Vector2i] = []
	for y in range(6):
		for x in range(6):
			floor_cells.append(Vector2i(x, y))
	var obs: Array[Vector2i] = [Vector2i(2, 3), Vector2i(3, 3)]
	var props := Props3DView.new()
	var stats := props.build(root, {
		"act_id": 1,
		"floor_cells": floor_cells,
		"obstacle_cells": obs,
		"seed_salt": 77,
	})
	_check(int(stats.get("prop_count", 0)) >= 1, "Readability: Props3DView built with floor_cells")
	_check(int(stats.get("tall_count", -1)) == 0 or int(stats.get("tall_count", 0)) < obs.size(),
		"Readability: Props north of walkable corridor suppress tall props (tall=%d)" % int(stats.get("tall_count", -1)))
	var faded_low := props.update_occlusion([Vector2i(2, 2)])
	_check(faded_low == 0, "Readability: low obstacle stays opaque without occlusion fade (faded=%d)" % faded_low)
	props.dispose(root)
	remove_child(root)
	root.free()

	# 1b. Flora3DView 排除障碍格上的蔓延/开花、支持障碍顶寄生主花序并构建连续藤蔓网
	var flora_root := Node3D.new()
	add_child(flora_root)
	var flora := Flora3DView.new()
	flora.attach(self, flora_root, Color("#1F2D3A"))
	flora.set_excluded_cells({Vector2i(2, 2): true, Vector2i(2, 3): true})
	flora.set_mech_centers([Vector2i(2, 2)])
	flora.set_obstacle_heights({Vector2i(2, 2): 0.72})
	var fut: Array[Vector2i] = [Vector2i(3, 2), Vector2i(2, 3)]
	var nxt: Array[Vector2i] = [Vector2i(1, 2)]
	var clm: Array[Vector2i] = [Vector2i(2, 2), Vector2i(2, 1)]
	flora.sync_mechanisms(fut, nxt, clm, false, false)
	flora.sync_mech_cores([Vector2i(2, 2)], [0], clm)
	var core_hs := flora.get_core_heights()
	_check(core_hs.size() == 1 and core_hs[0] > 0.5, "Flora3DView mounts obstacle-placed core on top_y (y=%.2f)" % (core_hs[0] if not core_hs.is_empty() else -1.0))
	_check(flora.get_vine_vertex_count() > 0, "Flora3DView generates continuous 3D vine network mesh (verts=%d)" % flora.get_vine_vertex_count())
	var vine_node := flora_root.get_node_or_null("FloraVineNetworkMesh") as MeshInstance3D
	var vine_up_tris := 0
	var vine_down_tris := 0
	if vine_node != null and vine_node.mesh != null:
		var arrs := vine_node.mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrs[Mesh.ARRAY_VERTEX]
		for ti in range(0, verts.size(), 3):
			var va := verts[ti]
			var vb := verts[ti + 1]
			var vc := verts[ti + 2]
			if (vc - va).cross(vb - va).y >= 0.0:
				vine_up_tris += 1
			else:
				vine_down_tris += 1
	_check(vine_up_tris > 0 and vine_down_tris == 0, "Flora3DView vine triangles strictly face +Y CW front (up=%d down=%d)" % [vine_up_tris, vine_down_tris])
	var f_range := flora_root.get_node_or_null("FloraRangeMMI") as MultiMeshInstance3D
	_check(f_range != null and f_range.multimesh.instance_count == 1, "Flora3DView excludes obstacle cells from future range")
	var f_claim := flora_root.get_node_or_null("FloraClaimedMMI") as MultiMeshInstance3D
	_check(f_claim != null and f_claim.multimesh.instance_count == 1, "Flora3DView excludes obstacle/core cells from regular claimed blooms")
	flora.dispose()
	remove_child(flora_root)
	flora_root.free()

	# 1c. MechCView3D 前倾带色凹槽 + 底座 N 段弧瓣环（1..5 钥全量验证）
	var mc_root := Node3D.new()
	add_child(mc_root)
	var mc := MechCView3D.new()
	mc.attach(self, mc_root, Color("#1F2D3A"))
	var d_specs: Array = []
	var d_reqs: Array[int] = []
	for req_n in range(1, 6):
		d_specs.append({"cell": Vector2i(req_n, 0), "key_id": (req_n - 1) % 3, "required_count": req_n})
		d_reqs.append(req_n)
	mc.setup_entities([], d_specs, d_reqs)
	var sync_states: Array[Dictionary] = [
		{"collected": 0, "required": 1, "unlocked": false},
		{"collected": 1, "required": 2, "unlocked": false},
		{"collected": 2, "required": 3, "unlocked": false},
		{"collected": 3, "required": 4, "unlocked": false},
		{"collected": 5, "required": 5, "unlocked": true},
	]
	mc.sync_doors(sync_states)
	var door_node_3 := mc_root.get_node_or_null("MechCRoot3D/DoorFig_3") as Node3D
	var arcs_3 := door_node_3.get_node_or_null("GroundArcs") if door_node_3 != null else null
	var socks_3 := door_node_3.get_node_or_null("CrownSockets") if door_node_3 != null else null
	_check(arcs_3 != null and arcs_3.get_child_count() == 4, "MechCView3D builds 4-segment ground arc ring for req=4")
	_check(socks_3 != null and socks_3.get_child_count() == 4, "MechCView3D builds 4 front-facing sockets for req=4")
	mc.dispose()
	remove_child(mc_root)
	mc_root.free()

	# 1d. RatingPanelController 常规态与超载态主行最小宽全程 <= 400px（零底板跳变）
	var hud_scene := load("res://Scenes/UI/LevelHUD.tscn") as PackedScene
	if hud_scene != null:
		var hud := hud_scene.instantiate()
		add_child(hud)
		var rp := hud.get_node_or_null("Root/Overlay/Center/Panel/Content/RatingCard/RatingPanel") as RatingPanelController
		var mr := hud.get_node_or_null("Root/Overlay/Center/Panel/Content/RatingCard/RatingPanel/RatingMainRow") as HBoxContainer
		if rp != null and mr != null:
			rp.reset_panel(true)
			var norm_w := mr.get_combined_minimum_size().x
			_check(norm_w <= 400.5, "RatingMainRow normal min width <= 400px (actual=%.1f)" % norm_w)
			rp._apply_morph_widths(1.0)
			rp._warning_glyphs.visible = true
			var od_w := mr.get_combined_minimum_size().x
			_check(od_w <= 400.5, "RatingMainRow overdrive min width <= 400px (actual=%.1f)" % od_w)
		var hud_typed := hud as LevelHUD
		if hud_typed != null:
			# 1e. TopView 眼睛图标切换 + 小地图顶距自适应
			hud_typed.set_top_view_active(false)
			var icon_norm := (hud_typed.get_node("Root/TopArea/ActionsPanel/Actions/TopViewBtn") as Button).icon
			hud_typed.set_top_view_active(true)
			var icon_act := (hud_typed.get_node("Root/TopArea/ActionsPanel/Actions/TopViewBtn") as Button).icon
			_check(icon_norm != null and icon_act != null and icon_norm != icon_act, "LevelHUD swaps TopView eye icon between normal and active")
			var mm_canvas := hud_typed.get_node("Root/MinimapPanel/VBox/MinimapCanvas") as TacticalMinimapView
			_check(mm_canvas != null and absf(mm_canvas.get_panel_top() - 104.0) < 0.5, "Minimap top offset snaps to 104 on handmade levels")
			hud_typed.set_generated_seed(12345)
			_check(mm_canvas != null and absf(mm_canvas.get_panel_top() - 168.0) < 0.5, "Minimap top offset shifts to 168 when random meta row is visible")
			# 1f. MechBar 第二栏极简计数、隐藏与锁定高亮交互
			var mb := hud_typed.get_node("Root/TopArea/MechBar") as MechHudBarController
			hud_typed.set_mech_summary([])
			_check(mb != null and not mb.visible, "MechBar hides cleanly when level has no mechanics")
			hud_typed.set_mech_summary([
				{"kind": "pink_core", "count": 2, "present": true},
				{"kind": "mech_c_door", "count": 1, "present": true},
			])
			_check(mb != null and mb.visible and mb.get_visible_chip_count() == 2, "MechBar shows only present mechanic chips")
			mb._on_chip_pressed("mech_c_door")
			_check(mb.get_locked_kind() == "mech_c_door" and mb.get_active_kind() == "mech_c_door", "MechBar locks highlight on chip click")
			hud_typed.clear_mech_highlight_lock()
			_check(mb.get_locked_kind().is_empty() and mb.get_active_kind().is_empty(), "MechBar clears locked highlight on step")
		remove_child(hud)
		hud.free()

	# 1g. CellHighlight3D 四面光柱高亮构建与清理
	var hl_root := Node3D.new()
	add_child(hl_root)
	var hl := CellHighlight3D.new()
	hl.attach(hl_root)
	hl.set_highlights([
		{"cell": Vector2i(1, 2), "color": Color("#F06E7B"), "height": 1.2, "base_y": 0.02},
		{"cell": Vector2i(4, 3), "color": Color("#F0B44C"), "height": 1.6, "base_y": 0.02},
	], false)
	_check(hl.get_highlight_count() == 2, "CellHighlight3D builds 4-sided light curtains for 2 cells")
	hl.clear()
	_check(hl.get_highlight_count() == 0, "CellHighlight3D clears cleanly")
	hl.dispose()
	remove_child(hl_root)
	hl_root.free()

	# 1h. 非阻塞底部双角色气泡对话层（阿吉左 / 查理右 + 居中窄气泡 + 折角文件回看）
	var dlg_scene := load("res://Scenes/Dialogue/DialogueOverlay.tscn") as PackedScene
	_check(dlg_scene != null, "DialogueOverlay.tscn loads cleanly")
	if dlg_scene != null:
		var dlg := dlg_scene.instantiate() as DialogueOverlay
		add_child(dlg)
		var root_ctrl := dlg.get_node("Root") as Control
		_check(root_ctrl != null and root_ctrl.mouse_filter == Control.MOUSE_FILTER_IGNORE,
			"DialogueOverlay Root ignores mouse input for non-blocking play")
		dlg.register_story("res://Resources/Dialogue/Story_Level01_Start.json")
		var hist_btn := dlg.get_node("Root/HistoryBtn") as Button
		_check(not dlg.is_dock_visible() and hist_btn.visible,
			"DialogueOverlay.register_story keeps dock hidden and shows HistoryBtn")
		dlg.play("res://Resources/Dialogue/Story_Level01_Start.json")
		_check(dlg.is_dock_visible() and dlg.get_current_line_index() == 0,
			"DialogueOverlay.play opens bottom dock at line 0")
		var algee_tex := (dlg.get_node("Root/BottomDock/AlgeeBtn/AlgeePortrait") as TextureRect).texture
		var charlie_tex := (dlg.get_node("Root/BottomDock/CharlieBtn/CharliePortrait") as TextureRect).texture
		_check(algee_tex != null and charlie_tex != null,
			"DialogueOverlay loads both Algee and Charlie portraits")
		var algee_plate := dlg.get_node("Root/BottomDock/BubbleWrap/AlgeeNameplate") as Control
		var charlie_plate := dlg.get_node("Root/BottomDock/BubbleWrap/CharlieNameplate") as Control
		var skip_btn := dlg.get_node("Root/BottomDock/BubbleWrap/SkipBtn") as Button
		_check(algee_plate.visible and not charlie_plate.visible and skip_btn.anchor_left > 0.5,
			"DialogueOverlay line 0 shows Algee nameplate left and SkipBtn right")
		dlg.advance() # finish typing line 0
		dlg.advance() # go to line 1 (Charlie)
		_check(dlg.get_current_line_index() == 1 and charlie_plate.visible and not algee_plate.visible and skip_btn.anchor_left < 0.5,
			"DialogueOverlay line 1 switches to Charlie nameplate right and SkipBtn left")
		dlg.toggle_history()
		_check(dlg.is_history_open() and dlg.get_history_count() >= 2,
			"DialogueOverlay history drawer opens with recorded lines")
		_check(not dlg.is_dock_visible(),
			"DialogueOverlay hides BottomDock while history drawer is open")
		var log_list := dlg.get_node("Root/HistoryLayer/HistoryCard/VBox/Scroll/LogList") as VBoxContainer
		var checked_body_labels := 0
		for row_wrap: Node in log_list.get_children():
			var row_node := row_wrap.get_child(0) if row_wrap.get_child_count() > 0 else null
			var card_node := row_node.get_child(0) if row_node != null and row_node.get_child_count() > 0 else null
			var inner_node := card_node.get_child(0) if card_node != null and card_node.get_child_count() > 0 else null
			if inner_node != null and inner_node.get_child_count() > 0:
				var body_lbl := inner_node.get_child(inner_node.get_child_count() - 1) as Label
				if body_lbl != null:
					checked_body_labels += 1
					_check(body_lbl.custom_minimum_size.x >= 48.0,
						"DialogueOverlay history bubble body min width >= 48 (got %.1f)" % body_lbl.custom_minimum_size.x)
		_check(checked_body_labels >= 2, "DialogueOverlay renders at least 2 history bubbles")
		dlg.close_history()
		_check(not dlg.is_history_open() and dlg.is_dock_visible(),
			"DialogueOverlay closes history drawer and restores active BottomDock")
		dlg.skip()
		_check(not dlg.is_dock_visible() and hist_btn.visible,
			"DialogueOverlay.skip hides dock and keeps HistoryBtn visible")
		remove_child(dlg)
		dlg.free()

	# 2. 净空辅助静态验证
	var wset := {Vector2i(2, 2): true}
	_check(Props3DView._north_walkable_clearance([Vector2i(2, 3)], wset) == 1, "Readability: clearance=1 directly south of walkable")
	_check(Props3DView._north_walkable_clearance([Vector2i(2, 4)], wset) == 2, "Readability: clearance=2 two south of walkable")
	_check(Props3DView._north_walkable_clearance([Vector2i(0, 0)], wset) == 0, "Readability: clearance=0 when north is clear")

	# 3. 80° 垂直俯视角切换
	var stage := LevelStage3D.new()
	add_child(stage)
	stage.setup_stage({
		"act_id": 1,
		"floor_cells": floor_cells,
		"obstacle_cells": obs,
		"board_origin": Vector2i.ZERO,
		"board_size": Vector2i(6, 6),
		"spawn_cell": Vector2i(0, 0),
		"goal_cell": Vector2i(5, 5),
		"food_cells": [Vector2i(1, 1)],
		"mech_centers": [],
		"seed_salt": 12,
		"reduced_motion": true,
	})
	_check(not stage.is_tactical_view() and is_equal_approx(stage.get_camera_pitch_deg(), 48.0),
		"Readability: default camera pitch is 48 deg")
	var old_rm := SettingsManager.reduced_motion
	SettingsManager.reduced_motion = true
	var tv_on := stage.toggle_tactical_view()
	_check(tv_on and stage.is_tactical_view() and is_equal_approx(stage.get_camera_pitch_deg(), 80.0),
		"Readability: tactical view toggles to 80 deg (got %.1f)" % stage.get_camera_pitch_deg())
	var tv_off := stage.toggle_tactical_view()
	_check(not tv_off and is_equal_approx(stage.get_camera_pitch_deg(), 48.0),
		"Readability: tactical view restores 48 deg")
	SettingsManager.reduced_motion = old_rm
	stage.dispose_stage()
	remove_child(stage)
	stage.free()

	# 4. 2D 战术小地图快照打包与绘制调用（含真实 LevelState）
	var grid := GridSystem.new()
	grid.setup(Vector2i.ZERO, Vector2i(6, 6))
	grid.set_floor_cells(floor_cells)
	grid.add_obstacle(Vector2i(2, 3))
	var spec := LevelSpecAdapter.from_handmade(
		99, "minimap_test", grid,
		Vector2i(0, 0), Vector2i(5, 5),
		[Vector2i(1, 1)], [Vector2i(3, 3)], [0],
		4, 5, 2, 4,
		[Vector2i(1, 2)],
		[{"trigger": Vector2i(3, 1), "center": Vector2i(4, 2), "level": 1}],
		[{"cell": Vector2i(0, 4), "key_id": 0}],
		[{"cell": Vector2i(4, 4), "key_id": 0, "required_count": 1}]
	)
	var real_state := LevelState.new()
	real_state.setup_from_spec(spec)
	real_state.start()
	var snap := TacticalMinimapView.build_snapshot(
		grid, real_state, [Vector2i(1, 2)],
		[{"trigger": Vector2i(3, 1), "center": Vector2i(4, 2), "level": 1}],
		[{"cell": Vector2i(0, 4), "key_id": 0}],
		[{"cell": Vector2i(4, 4), "key_id": 0, "required_count": 1}],
		{Vector2i(0, 4): true},
		[Vector2i(1, 1)]
	)
	_check((snap["floor"] as Array).size() == 36, "Readability: minimap snapshot captures full floor")
	_check((snap["foods"] as Array).size() == 1, "Readability: minimap snapshot captures foods from foods_source")
	_check((snap["mech_claimed"] as Array).size() >= 1, "Readability: minimap snapshot captures claimed mechanism cells")
	_check((snap["trail"] as Array).size() == 1, "Readability: minimap snapshot captures real trail")
	_check((snap["keys"] as Array).is_empty(), "Readability: minimap snapshot filters collected keys")
	_check((snap["doors"] as Array).size() == 1 and (snap["triggered_blooms"] as Array).size() == 1,
		"Readability: minimap snapshot captures A1 and C entities")
	# 5. BotanicalMapRenderer 17 枚图元 SVG 与生态读数校验
	var missing_glyphs: Array[String] = []
	for gk: String in BotanicalMapRenderer.GLYPH_FILES.keys():
		if BotanicalMapRenderer.get_glyph(gk) == null:
			missing_glyphs.append(gk)
	_check(missing_glyphs.is_empty(), "Readability: all 17 MapGlyphs SVGs loaded (missing=%s)" % str(missing_glyphs))
	_check(BotanicalMapRenderer.key_color(1) == MechCView3D.color_for_key_id(1), "Readability: minimap key color matches 3D")
	_check(BotanicalMapRenderer.a1_color(0) == MechA1View3D.color_for_pair(0), "Readability: minimap A1 color matches 3D")
	_check(BotanicalMapRenderer.describe_cell(snap, Vector2i(0, 0)).contains("阿吉"), "Readability: describe_cell head")
	_check(BotanicalMapRenderer.describe_cell(snap, Vector2i(1, 2)).contains("绒冠"), "Readability: describe_cell wilting B")
	_check(BotanicalMapRenderer.describe_cell(snap, Vector2i(3, 1)).contains("菌丝"), "Readability: describe_cell A1 pad")
	_check(BotanicalMapRenderer.describe_cell(snap, Vector2i(4, 4)).contains("无花果"), "Readability: describe_cell C mother")
	_check(BotanicalMapRenderer.describe_cell(snap, Vector2i(2, 3)).contains("障碍"), "Readability: describe_cell obstacle")

	# 6. 导航小地图缩放/复位与 Dev/QA 步进调试隔离
	var mm := TacticalMinimapView.new()
	mm.size = Vector2(240, 240)
	mm.bind_panel_controls({}, false)
	mm.push_live_snapshot(snap, true)
	_check(not mm.is_debug_steps_enabled() and mm.get_history_count() == 0,
		"Readability: release minimap disables debug step history")
	mm.zoom_by(1.5, Vector2(120, 120))
	_check(mm.get_zoom() > 1.2, "Readability: minimap zoom_by increases zoom")
	mm.reset_view()
	_check(is_equal_approx(mm.get_zoom(), 1.0), "Readability: minimap reset_view restores 1.0")
	mm.bind_panel_controls({}, true)
	mm.push_live_snapshot(snap, true)
	var snap2 := snap.duplicate(true)
	snap2["trail"] = [Vector2i(0, 0), Vector2i(1, 0)]
	mm.push_live_snapshot(snap2, false)
	_check(mm.is_debug_steps_enabled() and mm.get_history_count() == 2,
		"Readability: dev/qa minimap records step history")
	mm.free()
