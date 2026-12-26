class_name Stage3DMeshLib
extends RefCounted
## ============================================================================
## Stage3DMeshLib — V3 .glb 低模网格缓存提取器（零重复实例化 / 缺失安全回退）
## ----------------------------------------------------------------------------
## 职责：
##   · 从 Godot 导入的 .glb PackedScene 中提取首个 MeshInstance3D.mesh 并按路径缓存；
##   · 资源缺失或加载失败时安全返回调用方提供的回退 Mesh，防止场景崩溃。
## 不负责：
##   · 材质绑定或场景节点挂载。
## 对外入口：get_mesh(glb_path, fallback_mesh) / clear_cache()
## ============================================================================

static var _mesh_cache: Dictionary = {}


static func get_mesh(glb_path: String, fallback_mesh: Mesh = null) -> Mesh:
	if not glb_path.is_empty() and _mesh_cache.has(glb_path):
		return _mesh_cache[glb_path] as Mesh
	if not glb_path.is_empty() and ResourceLoader.exists(glb_path):
		var res := load(glb_path)
		var extracted: Mesh = null
		if res is Mesh:
			extracted = res as Mesh
		elif res is PackedScene:
			var inst := (res as PackedScene).instantiate()
			if inst != null:
				extracted = _find_first_mesh(inst)
				inst.free()
		if extracted != null:
			_mesh_cache[glb_path] = extracted
			return extracted
		push_warning("Stage3DMeshLib: 无法从 %s 提取 Mesh，回退占位网格" % glb_path)
	return fallback_mesh


static func clear_cache() -> void:
	_mesh_cache.clear()


static func _find_first_mesh(node: Node) -> Mesh:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			return mi.mesh
	for child in node.get_children():
		var found := _find_first_mesh(child)
		if found != null:
			return found
	return null
