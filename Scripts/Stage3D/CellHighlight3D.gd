class_name CellHighlight3D
extends RefCounted
## ============================================================================
## CellHighlight3D — 3D 机关格四面垂直光柱与底框高亮（1 DrawCall 合批）
## ----------------------------------------------------------------------------
## 职责：
##   · 悬停或锁定左上角第二栏机关芯片时，沿目标格四边升起半透明渐隐光墙 + 亮底框；
##   · 自动兼容放在障碍顶面的寄生主花序（传入 height 覆盖障碍顶面）；
##   · 支持 reduced_motion 静态模式。
## ============================================================================

const DEFAULT_HEIGHT := 1.18
const BASE_Y := 0.018
const FRAME_THICK := 0.062

var _root: Node3D = null
var _mesh_node: MeshInstance3D = null
var _mat: StandardMaterial3D = null
var _count := 0
var _phase := 0.0


func attach(root: Node3D) -> void:
	dispose()
	_root = root
	if _root == null:
		return
	_mat = StandardMaterial3D.new()
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat.vertex_color_use_as_albedo = true
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_mat.render_priority = 6

	_mesh_node = MeshInstance3D.new()
	_mesh_node.name = "CellHighlightsMesh"
	_mesh_node.material_override = _mat
	_mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh_node.visible = false
	_root.add_child(_mesh_node)


## entries: Array[{cell: Vector2i, color: Color, height: float, base_y: float}]
func set_highlights(entries: Array[Dictionary], reduced_motion: bool) -> void:
	if _mesh_node == null:
		return
	if entries.is_empty():
		clear()
		return

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for entry: Dictionary in entries:
		var cell: Vector2i = entry.get("cell", Vector2i.ZERO)
		var col: Color = entry.get("color", Color("#45D8E8"))
		var h: float = maxf(float(entry.get("height", DEFAULT_HEIGHT)), 0.45)
		var y0: float = float(entry.get("base_y", BASE_Y))
		_emit_cell_curtain(st, cell, col, y0, h)

	_mesh_node.mesh = st.commit()
	_mesh_node.visible = true
	_count = entries.size()
	if reduced_motion and _mat != null:
		_mat.albedo_color = Color.WHITE


func clear() -> void:
	_count = 0
	if _mesh_node != null and is_instance_valid(_mesh_node):
		_mesh_node.mesh = null
		_mesh_node.visible = false


func update(delta: float, reduced_motion: bool) -> void:
	if _count <= 0 or _mat == null or _mesh_node == null or not _mesh_node.visible:
		return
	if reduced_motion:
		_mat.albedo_color = Color.WHITE
		return
	_phase += delta * 3.2
	var pulse := 0.84 + 0.16 * sin(_phase)
	_mat.albedo_color = Color(1.0, 1.0, 1.0, pulse)


func get_highlight_count() -> int:
	return _count


func dispose() -> void:
	_count = 0
	_phase = 0.0
	if _mesh_node != null and is_instance_valid(_mesh_node):
		if _mesh_node.get_parent() != null:
			_mesh_node.get_parent().remove_child(_mesh_node)
		_mesh_node.queue_free()
	_mesh_node = null
	_mat = null
	_root = null


static func _emit_cell_curtain(st: SurfaceTool, cell: Vector2i, col: Color, y0: float, height: float) -> void:
	var cx := float(cell.x)
	var cz := float(cell.y)
	var r := 0.47
	var c0 := Vector3(cx - r, y0, cz - r)
	var c1 := Vector3(cx + r, y0, cz - r)
	var c2 := Vector3(cx + r, y0, cz + r)
	var c3 := Vector3(cx - r, y0, cz + r)
	var ym := y0 + height * 0.36
	var yt := y0 + height

	var col_bot := Color(col.r, col.g, col.b, 0.72)
	var col_mid := Color(col.r, col.g, col.b, 0.32)
	var col_top := Color(col.r, col.g, col.b, 0.0)
	var col_rim := Color(minf(col.r + 0.18, 1.0), minf(col.g + 0.18, 1.0), minf(col.b + 0.18, 1.0), 0.94)

	# 4 条边垂直升起的半透明渐隐光墙（两段纵向渐变：底亮 -> 中柔 -> 顶透）
	var corners: Array[Vector3] = [c0, c1, c2, c3]
	for i in range(4):
		var a := corners[i]
		var b := corners[(i + 1) % 4]
		var am := Vector3(a.x, ym, a.z)
		var bm := Vector3(b.x, ym, b.z)
		var at := Vector3(a.x, yt, a.z)
		var bt := Vector3(b.x, yt, b.z)
		_emit_quad(st, a, b, bm, am, col_bot, col_bot, col_mid, col_mid)
		_emit_quad(st, am, bm, bt, at, col_mid, col_mid, col_top, col_top)

	# 底部贴地亮框四边（严格 CW +Y 朝上）
	var fy := y0 + 0.004
	var ri := r - FRAME_THICK
	var ro := r + 0.015
	_emit_up_quad(st, Vector3(cx - ro, fy, cz - ro), Vector3(cx + ro, fy, cz - ro), Vector3(cx + ro, fy, cz - ri), Vector3(cx - ro, fy, cz - ri), col_rim)
	_emit_up_quad(st, Vector3(cx - ro, fy, cz + ri), Vector3(cx + ro, fy, cz + ri), Vector3(cx + ro, fy, cz + ro), Vector3(cx - ro, fy, cz + ro), col_rim)
	_emit_up_quad(st, Vector3(cx - ro, fy, cz - ri), Vector3(cx - ri, fy, cz - ri), Vector3(cx - ri, fy, cz + ri), Vector3(cx - ro, fy, cz + ri), col_rim)
	_emit_up_quad(st, Vector3(cx + ri, fy, cz - ri), Vector3(cx + ro, fy, cz - ri), Vector3(cx + ro, fy, cz + ri), Vector3(cx + ri, fy, cz + ri), col_rim)


static func _emit_quad(
	st: SurfaceTool,
	a: Vector3, b: Vector3, c: Vector3, d: Vector3,
	ca: Color, cb: Color, cc: Color, cd: Color
) -> void:
	st.set_color(ca); st.set_normal(Vector3.UP); st.add_vertex(a)
	st.set_color(cb); st.set_normal(Vector3.UP); st.add_vertex(b)
	st.set_color(cc); st.set_normal(Vector3.UP); st.add_vertex(c)
	st.set_color(ca); st.set_normal(Vector3.UP); st.add_vertex(a)
	st.set_color(cc); st.set_normal(Vector3.UP); st.add_vertex(c)
	st.set_color(cd); st.set_normal(Vector3.UP); st.add_vertex(d)


static func _emit_up_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color) -> void:
	if (c - a).cross(b - a).y >= 0.0:
		_emit_quad(st, a, b, c, d, col, col, col, col)
	else:
		_emit_quad(st, a, d, c, b, col, col, col, col)
