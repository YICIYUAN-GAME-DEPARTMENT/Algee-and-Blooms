class_name ShaderPrewarmer
extends RefCounted
## ============================================================================
## ShaderPrewarmer — V3 共享材质一次性 PSO 预热器
## ----------------------------------------------------------------------------
## 职责：
##   · 在相机前方极小尺度临时挂出一组承载共享 ShaderMaterial 的 quad，
##     触发核显 D3D12/Vulkan/OpenGL 管线预编译，1-2 帧后自动销毁。
## 不负责：
##   · 任何渲染可见效果或玩法逻辑；headless 模式下为空操作。
## 对外入口：warmup(parent, materials)
## ============================================================================


static func warmup(parent: Node3D, materials: Array[Material]) -> void:
	if DisplayServer.get_name() == "headless":
		return
	if parent == null or materials.is_empty():
		return
	var host := Node3D.new()
	host.name = "ShaderWarmupRig"
	var quad := QuadMesh.new()
	quad.size = Vector2(0.01, 0.01)
	var idx := 0
	for mat: Material in materials:
		if mat == null:
			continue
		var mi := MeshInstance3D.new()
		mi.name = "Warm_%d" % idx
		mi.mesh = quad
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = Vector3(float(idx) * 0.002, 0.0, 0.0)
		mi.scale = Vector3(0.001, 0.001, 0.001)
		host.add_child(mi)
		idx += 1
	if idx == 0:
		host.queue_free()
		return
	parent.add_child(host)
	var tree := parent.get_tree()
	if tree == null:
		host.queue_free()
		return
	var cam := parent.get_viewport().get_camera_3d() if parent.get_viewport() != null else null
	if cam != null:
		host.global_position = cam.global_position - cam.global_transform.basis.z * 2.0
	_dispose_after_frames(host, tree)


static func _dispose_after_frames(host: Node3D, tree: SceneTree) -> void:
	await tree.process_frame
	if is_instance_valid(host):
		await tree.process_frame
	if is_instance_valid(host):
		host.queue_free()
