class_name Hint3DView
extends RefCounted
## ============================================================================
## Hint3DView — V3 3D 空间贴地解法提示路线（1 DrawCall，零坐标偏移）
## ----------------------------------------------------------------------------
## 职责：
##   · 将 A/D/W/S 解法方向串解码为格序列（按当前 head 裁去已走段）；
##   · 沿平滑圆角中心线在 y=0.065 生成发光青蓝细条带 ArrayMesh，清晰引导后续路线。
## 不负责：
##   · 解法求解或提示次数统计（由 Level / LevelOverlayFlow 负责）。
## 对外入口：attach / show_route / hide_route / is_visible / dispose
## ============================================================================

const HINT_Y := 0.065
const HALF_WIDTH := 0.09

var _mesh_node: MeshInstance3D = null
var _mat: StandardMaterial3D = null


func attach(parent: Node3D) -> void:
	dispose()
	if parent == null:
		return
	_mat = StandardMaterial3D.new()
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat.albedo_color = Color(0.271, 0.89, 0.96, 0.82)
	_mesh_node = MeshInstance3D.new()
	_mesh_node.name = "HintRoute3D"
	_mesh_node.material_override = _mat
	_mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh_node.visible = false
	parent.add_child(_mesh_node)


func show_route(route: String, spawn: Vector2i, head: Vector2i = Vector2i(-1, -1)) -> void:
	if _mesh_node == null:
		return
	var cells := _decode_route(route, spawn)
	if head.x >= 0:
		var idx := cells.find(head)
		if idx > 0:
			var sliced: Array[Vector2i] = []
			for i in range(idx, cells.size()):
				sliced.append(cells[i])
			cells = sliced
	if cells.size() < 2:
		hide_route()
		return
	var cl := UmbilicalRibbon3D.build_centerline(cells, HINT_Y)
	_mesh_node.mesh = _build_flat_strip(cl)
	_mesh_node.visible = true


func hide_route() -> void:
	if _mesh_node != null:
		_mesh_node.visible = false


func is_visible() -> bool:
	return _mesh_node != null and _mesh_node.visible


func dispose() -> void:
	if _mesh_node != null and is_instance_valid(_mesh_node):
		if _mesh_node.get_parent() != null:
			_mesh_node.get_parent().remove_child(_mesh_node)
		_mesh_node.queue_free()
	_mesh_node = null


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


static func _build_flat_strip(cl: Dictionary) -> ArrayMesh:
	var points: PackedVector3Array = cl.get("points", PackedVector3Array())
	if points.size() < 2:
		return ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var prev_l := Vector3.ZERO
	var prev_r := Vector3.ZERO
	for i in range(points.size()):
		var t := (points[1] - points[0]) if i == 0 else ((points[i] - points[i - 1]) if i == points.size() - 1 else ((points[i] - points[i - 1]).normalized() + (points[i + 1] - points[i]).normalized()))
		t.y = 0.0
		t = t.normalized() if t.length() > 0.001 else Vector3.RIGHT
		var r := t.cross(Vector3.UP).normalized()
		var lv := points[i] - r * HALF_WIDTH
		var rv := points[i] + r * HALF_WIDTH
		if i > 0:
			st.set_normal(Vector3.UP); st.add_vertex(prev_l)
			st.set_normal(Vector3.UP); st.add_vertex(lv)
			st.set_normal(Vector3.UP); st.add_vertex(rv)
			st.set_normal(Vector3.UP); st.add_vertex(prev_l)
			st.set_normal(Vector3.UP); st.add_vertex(rv)
			st.set_normal(Vector3.UP); st.add_vertex(prev_r)
		prev_l = lv
		prev_r = rv
	var mesh := st.commit()
	return mesh if mesh != null else ArrayMesh.new()
