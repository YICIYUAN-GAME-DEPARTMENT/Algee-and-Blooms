class_name WaterTopology3D
extends RefCounted
## ============================================================================
## WaterTopology3D — 第 3 幕地下连通域 SDF 拓扑水泊与阿吉踩水涟漪系统
## ----------------------------------------------------------------------------
## 职责：
##   · 用低频值噪声 + 邻域平滑聚团，在可走非障碍格上自动生成 2-4 片有机连通水泊
##     （自动避开出生点/终点正格与障碍，贴合地铁低洼处）；
##   · 离线烘焙整盘连续 SDF 场贴图（8px/格，RGB8，R=平滑水岸 SDF / G=北侧高物假倒影 / B=地板硬裁切），
##     整幕所有水泊仅占 1 次 DrawCall，呈现干湿晕圈→泡沫岸线→浅水透底→深水天光反光；
##   · 响应阿吉踩入水泊格，在 Shader 环形缓冲写入 2 组扩散水波纹（遵循 reduced_motion）。
## 不负责：
##   · 任何可走性或玩法规则判定。
## 对外入口：build / on_actor_step / set_reduced_motion / is_puddle_cell
##           get_puddle_cell_count / get_cluster_count / get_shared_materials / dispose
## ============================================================================

const PUDDLE_SHADER := preload("res://Resources/Shaders/V3/WaterPuddle3D.gdshader")
const SUB := 8
const WATER_Y := 0.0068

var _mat: ShaderMaterial = null
var _mesh_node: MeshInstance3D = null
var _puddle_cells: Dictionary = {} # Vector2i -> true
var _cluster_count := 0
var _ripple_slot := 0
var _ripple_0 := Vector4(0.0, 0.0, -100.0, 0.0)
var _ripple_1 := Vector4(0.0, 0.0, -100.0, 0.0)
var _elapsed := 0.0


## 构建连通域水泊 SDF 贴图与单一合批水面网格（1 DrawCall）。
func build(root: Node3D, config: Dictionary) -> Dictionary:
	dispose(root)
	if root == null:
		return {"puddle_cells": 0, "cluster_count": 0}

	var floor_cells: Array[Vector2i] = []
	floor_cells.assign(config.get("floor_cells", []))
	if floor_cells.is_empty():
		return {"puddle_cells": 0, "cluster_count": 0}

	var obstacle_cells: Array[Vector2i] = []
	obstacle_cells.assign(config.get("obstacle_cells", []))
	var origin: Vector2i = config.get("board_origin", Vector2i.ZERO)
	var board_size: Vector2i = config.get("board_size", Vector2i(8, 8))
	var spawn_cell: Vector2i = config.get("spawn_cell", Vector2i(-9999, -9999))
	var goal_cell: Vector2i = config.get("goal_cell", Vector2i(-9999, -9999))
	var seed_salt: int = int(config.get("seed_salt", 1))
	var reduced_motion: bool = bool(config.get("reduced_motion", false))
	var theme: Dictionary = config.get("theme", {})
	var water_style: String = str(theme.get("water_style", "metro"))

	var floor_set: Dictionary = {}
	for c: Vector2i in floor_cells:
		floor_set[c] = true
	var obs_set: Dictionary = {}
	for oc: Vector2i in obstacle_cells:
		obs_set[oc] = true

	_puddle_cells = _select_connected_puddles(floor_cells, floor_set, obs_set, spawn_cell, goal_cell, seed_salt)
	if _puddle_cells.is_empty():
		return {"puddle_cells": 0, "cluster_count": 0}
	_cluster_count = _count_clusters(_puddle_cells)

	var sdf_info := _bake_sdf_texture(origin, board_size, floor_set, obs_set, _puddle_cells)
	_ensure_material(reduced_motion, water_style)
	_mat.set_shader_parameter("sdf_tex", sdf_info["tex"])
	_mat.set_shader_parameter("sdf_origin_world", sdf_info["origin"])
	_mat.set_shader_parameter("sdf_size_world", sdf_info["size"])
	_ripple_0 = Vector4(0.0, 0.0, -100.0, 0.0)
	_ripple_1 = Vector4(0.0, 0.0, -100.0, 0.0)
	_elapsed = 0.0
	_mat.set_shader_parameter("water_time", 0.0)
	_mat.set_shader_parameter("ripple_0", _ripple_0)
	_mat.set_shader_parameter("ripple_1", _ripple_1)

	# 复用贪心合并覆盖全部可走地板（Shader 用 SDF 裁剪），整幕恒为 1 DrawCall
	var rects := Board3DAssembler.greedy_merge_rects(floor_cells)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for r: Rect2i in rects:
		var x0 := float(r.position.x) - 0.5
		var x1 := float(r.end.x) - 0.5
		var z0 := float(r.position.y) - 0.5
		var z1 := float(r.end.y) - 0.5
		_add_top_quad(st, x0, z0, x1, z1, WATER_Y)

	_mesh_node = MeshInstance3D.new()
	_mesh_node.name = "WaterTopologyMesh"
	_mesh_node.mesh = st.commit()
	_mesh_node.material_override = _mat
	_mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(_mesh_node)

	return {
		"puddle_cells": _puddle_cells.size(),
		"cluster_count": _cluster_count,
	}


func update(delta: float, reduced_motion: bool) -> void:
	if _mat == null or _mesh_node == null:
		return
	if not reduced_motion:
		_elapsed += delta
	_mat.set_shader_parameter("water_time", _elapsed)


## 阿吉走格时调用：若落脚在水泊格内则激发扩散水波纹。
func on_actor_step(cell: Vector2i, reduced_motion: bool) -> void:
	if _mat == null or not _puddle_cells.has(cell):
		return
	var wp := Board3DAssembler.cell_to_world(cell, 0.0)
	var data := Vector4(wp.x, wp.z, _elapsed, 0.0 if reduced_motion else 1.0)
	if _ripple_slot == 0:
		_ripple_0 = data
		_mat.set_shader_parameter("ripple_0", _ripple_0)
	else:
		_ripple_1 = data
		_mat.set_shader_parameter("ripple_1", _ripple_1)
	_ripple_slot = 1 - _ripple_slot


func set_reduced_motion(enabled: bool) -> void:
	if _mat != null:
		_mat.set_shader_parameter("reduced_motion", 1.0 if enabled else 0.0)


func is_puddle_cell(cell: Vector2i) -> bool:
	return _puddle_cells.has(cell)


func get_puddle_cell_count() -> int:
	return _puddle_cells.size()


func get_cluster_count() -> int:
	return _cluster_count


func get_shared_materials() -> Array[Material]:
	return [_mat] if _mat != null else []


func dispose(root: Node3D = null) -> void:
	_puddle_cells.clear()
	_cluster_count = 0
	if _mesh_node != null and is_instance_valid(_mesh_node):
		if _mesh_node.get_parent() != null:
			_mesh_node.get_parent().remove_child(_mesh_node)
		_mesh_node.queue_free()
	_mesh_node = null
	if root != null:
		var old := root.get_node_or_null("WaterTopologyMesh")
		if old != null:
			root.remove_child(old)
			old.queue_free()


func _ensure_material(reduced_motion: bool, water_style: String = "metro") -> void:
	if _mat == null:
		_mat = ShaderMaterial.new()
		_mat.shader = PUDDLE_SHADER
		_mat.set_shader_parameter("noise_tex", Stage3DTextures.get_seamless_noise_texture())
	_mat.set_shader_parameter("reduced_motion", 1.0 if reduced_motion else 0.0)
	match water_style:
		"creek":
			# 1B 倒木溪谷：清澈浅青绿山溪水泊 + 暖湿泥岸 + 亮白手绘水沫
			_mat.set_shader_parameter("wet_rim_color", Color(0.18, 0.22, 0.16, 0.42))
			_mat.set_shader_parameter("water_shallow", Color(0.34, 0.67, 0.69, 0.64))
			_mat.set_shader_parameter("water_deep", Color(0.19, 0.48, 0.54, 0.80))
			_mat.set_shader_parameter("sky_sheen", Color(0.84, 0.96, 0.96, 0.95))
			_mat.set_shader_parameter("foam_color", Color(0.92, 0.97, 0.96, 0.92))
		"irrigation":
			# 3B 玻璃温室：温润浅灌溉水洼 + 苔青反光
			_mat.set_shader_parameter("wet_rim_color", Color(0.15, 0.22, 0.19, 0.40))
			_mat.set_shader_parameter("water_shallow", Color(0.28, 0.53, 0.51, 0.56))
			_mat.set_shader_parameter("water_deep", Color(0.16, 0.35, 0.37, 0.74))
			_mat.set_shader_parameter("sky_sheen", Color(0.76, 0.91, 0.88, 0.90))
			_mat.set_shader_parameter("foam_color", Color(0.82, 0.93, 0.90, 0.86))
		_:
			# 3A 沉没地铁：复古蓝灰地下积水
			_mat.set_shader_parameter("wet_rim_color", Color(0.14, 0.21, 0.25, 0.44))
			_mat.set_shader_parameter("water_shallow", Color(0.28, 0.45, 0.52, 0.62))
			_mat.set_shader_parameter("water_deep", Color(0.16, 0.30, 0.38, 0.80))
			_mat.set_shader_parameter("sky_sheen", Color(0.72, 0.88, 0.94, 0.94))
			_mat.set_shader_parameter("foam_color", Color(0.78, 0.91, 0.95, 0.88))


## 低频噪声 + 细胞自动机平滑聚团，保证水泊呈有机连片池塘而非散落孤立圆点。
static func _select_connected_puddles(
	floor_cells: Array[Vector2i],
	floor_set: Dictionary,
	obs_set: Dictionary,
	spawn_cell: Vector2i,
	goal_cell: Vector2i,
	seed_salt: int
) -> Dictionary:
	var candidates: Array[Vector2i] = []
	var scores: Dictionary = {}
	for c: Vector2i in floor_cells:
		if obs_set.has(c) or c == spawn_cell or c == goal_cell:
			continue
		candidates.append(c)
		var v := DecorPreset.fbm_value_2d(float(c.x) * 0.28, float(c.y) * 0.28, seed_salt ^ 0x3A91C2)
		# 墙角与障碍旁略微积水偏高
		for d: Vector2i in DecorPreset.CARDINAL_DIRS:
			var n := c + d
			if obs_set.has(n) or not floor_set.has(n):
				v += 0.045
		scores[c] = v

	if candidates.is_empty():
		return {}

	# 初选约 28-36% 区域作为水域种子
	var mask: Dictionary = {}
	for c: Vector2i in candidates:
		if float(scores[c]) >= 0.56:
			mask[c] = true

	# 兜底：若种子过少，按得分取最高分格及其 2-3 个可走邻居组成 1 片自然小水泊
	if mask.size() < 2:
		var best_c := candidates[0]
		var best_s := -999.0
		for c: Vector2i in candidates:
			if float(scores[c]) > best_s:
				best_s = float(scores[c])
				best_c = c
		mask[best_c] = true
		for d: Vector2i in DecorPreset.CARDINAL_DIRS:
			var n := best_c + d
			if scores.has(n):
				mask[n] = true
				if mask.size() >= 4:
					break

	# 1 轮细胞自动机连通平滑：填平单格凹坑、抹去孤立 1 格噪点（保留大水泊平滑连通）
	var smoothed: Dictionary = {}
	for c: Vector2i in candidates:
		var adj := 0
		for d: Vector2i in DecorPreset.CARDINAL_DIRS:
			if mask.has(c + d):
				adj += 1
		if mask.has(c):
			if adj >= 1 or mask.size() <= 3:
				smoothed[c] = true
		elif adj >= 3:
			smoothed[c] = true

	return smoothed if not smoothed.is_empty() else mask


static func _count_clusters(cells_set: Dictionary) -> int:
	var visited: Dictionary = {}
	var count := 0
	for k: Variant in cells_set.keys():
		var start: Vector2i = k as Vector2i
		if visited.has(start):
			continue
		count += 1
		var q: Array[Vector2i] = [start]
		visited[start] = true
		var head := 0
		while head < q.size():
			var cur := q[head]
			head += 1
			for d: Vector2i in DecorPreset.CARDINAL_DIRS:
				var nxt := cur + d
				if cells_set.has(nxt) and not visited.has(nxt):
					visited[nxt] = true
					q.append(nxt)
	return count


static func _bake_sdf_texture(
	origin: Vector2i,
	board_size: Vector2i,
	floor_set: Dictionary,
	obs_set: Dictionary,
	puddle_set: Dictionary
) -> Dictionary:
	var gw := maxi(3, board_size.x + 2)
	var gh := maxi(3, board_size.y + 2)
	var ox := origin.x - 1
	var oy := origin.y - 1
	var tw := mini(gw * SUB, 176)
	var th := mini(gh * SUB, 176)
	var scale_x := float(gw) / float(tw)
	var scale_y := float(gh) / float(th)

	var water_buf := PackedFloat32Array()
	var refl_buf := PackedFloat32Array()
	var floor_buf := PackedFloat32Array()
	water_buf.resize(tw * th)
	refl_buf.resize(tw * th)
	floor_buf.resize(tw * th)

	for py in range(th):
		var wy := float(oy) + (float(py) + 0.5) * scale_y - 0.5
		var cy := int(floor(wy + 0.5))
		for px in range(tw):
			var wx := float(ox) + (float(px) + 0.5) * scale_x - 0.5
			var cx := int(floor(wx + 0.5))
			var c := Vector2i(cx, cy)
			var idx := py * tw + px
			var in_floor := floor_set.has(c) and not obs_set.has(c)
			floor_buf[idx] = 1.0 if in_floor else 0.0
			water_buf[idx] = 1.0 if (in_floor and puddle_set.has(c)) else 0.0
			# 北侧 1-2 格存在障碍或边界墙 → 烘入水面暗色假倒影区
			var has_north_obj := obs_set.has(c + Vector2i.UP) or (not floor_set.has(c + Vector2i.UP))
			var has_north2_obj := obs_set.has(c + Vector2i(0, -2))
			refl_buf[idx] = 0.85 if has_north_obj else (0.40 if has_north2_obj else 0.0)

	# 3 轮可分离 5-tap 高斯平滑 → 丝滑连通有机 metaball 水泊边界
	_blur_separable(water_buf, tw, th, 3)
	_blur_separable(refl_buf, tw, th, 2)
	_blur_separable(floor_buf, tw, th, 1)

	var img := Image.create(tw, th, false, Image.FORMAT_RGB8)
	for py in range(th):
		for px in range(tw):
			var idx := py * tw + px
			img.set_pixel(px, py, Color(
				clampf(water_buf[idx], 0.0, 1.0),
				clampf(refl_buf[idx], 0.0, 1.0),
				clampf(floor_buf[idx], 0.0, 1.0),
				1.0
			))

	return {
		"tex": ImageTexture.create_from_image(img),
		"origin": Vector2(float(ox) - 0.5, float(oy) - 0.5),
		"size": Vector2(float(gw), float(gh)),
	}


static func _blur_separable(buf: PackedFloat32Array, w: int, h: int, passes: int) -> void:
	var tmp := PackedFloat32Array()
	tmp.resize(w * h)
	for _p in range(passes):
		for y in range(h):
			var row := y * w
			for x in range(w):
				tmp[row + x] = (
					buf[row + clampi(x - 2, 0, w - 1)]
					+ buf[row + clampi(x - 1, 0, w - 1)] * 4.0
					+ buf[row + x] * 6.0
					+ buf[row + clampi(x + 1, 0, w - 1)] * 4.0
					+ buf[row + clampi(x + 2, 0, w - 1)]
				) * 0.0625
		for y in range(h):
			var ym2 := clampi(y - 2, 0, h - 1) * w
			var ym1 := clampi(y - 1, 0, h - 1) * w
			var y0 := y * w
			var yp1 := clampi(y + 1, 0, h - 1) * w
			var yp2 := clampi(y + 2, 0, h - 1) * w
			for x in range(w):
				buf[y0 + x] = (
					tmp[ym2 + x]
					+ tmp[ym1 + x] * 4.0
					+ tmp[y0 + x] * 6.0
					+ tmp[yp1 + x] * 4.0
					+ tmp[yp2 + x]
				) * 0.0625


static func _add_top_quad(st: SurfaceTool, x0: float, z0: float, x1: float, z1: float, y: float) -> void:
	st.set_normal(Vector3.UP); st.set_uv(Vector2(x0, z0)); st.add_vertex(Vector3(x0, y, z0))
	st.set_normal(Vector3.UP); st.set_uv(Vector2(x1, z0)); st.add_vertex(Vector3(x1, y, z0))
	st.set_normal(Vector3.UP); st.set_uv(Vector2(x1, z1)); st.add_vertex(Vector3(x1, y, z1))
	st.set_normal(Vector3.UP); st.set_uv(Vector2(x0, z0)); st.add_vertex(Vector3(x0, y, z0))
	st.set_normal(Vector3.UP); st.set_uv(Vector2(x1, z1)); st.add_vertex(Vector3(x1, y, z1))
	st.set_normal(Vector3.UP); st.set_uv(Vector2(x0, z1)); st.add_vertex(Vector3(x0, y, z1))
