class_name DualCameraBackdrop3D
extends RefCounted
## ============================================================================
## DualCameraBackdrop3D — V3 相机投影总控（默认 16° 微缩移轴长焦透视 + 深度雾）
## ----------------------------------------------------------------------------
## 职责：
##   · 默认采用单相机 16° 微缩移轴长焦透视（MODE_NARROW_PERSP）：棋盘格畸变 < 6%、
##     高架桥墩与深渊废城物理自然收束，零额外 SubViewport 内存与渲染开销；
##   · 自动按相机距棋盘距离校准 FOG_MODE_DEPTH 远景深度雾，保证棋盘面 0% 起雾、深渊柔和入雾；
##   · 保留沙盒 [P] 三模式热切换能力（16° 长焦透视 / 双相机分层 / 纯正交），
##     且双相机 SubViewport 仅在切入 MODE_DUAL_ORTHO_BG 时按需懒创建。
## 不负责：
##   · 任何玩法规则或棋盘几何构建。
## 对外入口：attach / is_attached / set_mode / set_backdrop_color / fit / get_mode / get_mode_label / dispose
## ============================================================================

const LAYER_FOREGROUND := 1
const LAYER_BACKGROUND := 2
const LAYER_ALL := 3

const MODE_NARROW_PERSP := 0
const MODE_DUAL_ORTHO_BG := 1
const MODE_PURE_ORTHO := 2

const NARROW_PERSP_FOV_DEG := 16.0
const BG_FOV_DEG := 38.0
const BG_VIEWPORT_SCALE := 0.65

var _host: Node3D = null
var _main_cam: Camera3D = null
var _world_env: WorldEnvironment = null

var _bg_layer: CanvasLayer = null
var _bg_rect: TextureRect = null
var _bg_viewport: SubViewport = null
var _bg_cam: Camera3D = null
var _bg_env: Environment = null

var _mode: int = MODE_NARROW_PERSP
var _bg_color: Color = Color(0.11, 0.145, 0.175, 1.0)


func attach(host: Node3D, main_cam: Camera3D, world_env: WorldEnvironment) -> void:
	dispose()
	_host = host
	_main_cam = main_cam
	_world_env = world_env
	_apply_mode_state()


func is_attached() -> bool:
	return _host != null and is_instance_valid(_host) and _main_cam != null and is_instance_valid(_main_cam)


func set_mode(mode: int) -> void:
	_mode = clampi(mode, MODE_NARROW_PERSP, MODE_PURE_ORTHO)
	_apply_mode_state()


func get_mode() -> int:
	return _mode


func get_mode_label() -> String:
	match _mode:
		MODE_NARROW_PERSP:
			return "16°微缩长焦透视"
		MODE_DUAL_ORTHO_BG:
			return "双相机分层(正交+38°透视背景)"
		_:
			return "纯正交"


func set_backdrop_color(col: Color) -> void:
	_bg_color = col
	if _bg_env != null:
		_bg_env.background_color = col
		_bg_env.fog_light_color = col
	if _world_env != null and _world_env.environment != null:
		_world_env.environment.background_color = col
		_world_env.environment.fog_light_color = col


## 同步主相机、阴影盒与远景深度雾；仅在双相机分层模式下按需同步副 SubViewport。
func fit(
	origin: Vector2i,
	board_size: Vector2i,
	viewport_size: Vector2,
	sun: DirectionalLight3D = null,
	pitch_deg: float = 48.0
) -> void:
	if _main_cam == null:
		return
	var use_ortho := (_mode != MODE_NARROW_PERSP)
	Board3DAssembler.fit_camera(_main_cam, origin, board_size, viewport_size, use_ortho, pitch_deg, NARROW_PERSP_FOV_DEG)
	Board3DAssembler.fit_sun_shadow(sun, origin, board_size, _main_cam)

	if _world_env != null and _world_env.environment != null:
		var env := _world_env.environment
		if _mode == MODE_NARROW_PERSP:
			var dist := _main_cam.position.distance_to(Board3DAssembler.board_center_world(origin, board_size))
			var board_d := float(maxi(board_size.y, 1)) + 2.6
			env.fog_enabled = true
			env.fog_mode = Environment.FOG_MODE_DEPTH
			env.fog_light_color = _bg_color
			env.fog_density = 0.58
			env.fog_depth_curve = 1.35
			# 棋盘区 0% 起雾，二层废城与近景圣殿保持立体层次，远景平滑融入雾色
			env.fog_depth_begin = dist + board_d * 0.48 + 5.8
			env.fog_depth_end = env.fog_depth_begin + 34.0
		else:
			env.fog_enabled = false

	if _mode == MODE_DUAL_ORTHO_BG:
		_ensure_dual_rig()
		if _bg_viewport != null and is_instance_valid(_bg_viewport):
			var bw := clampi(int(roundf(viewport_size.x * BG_VIEWPORT_SCALE)), 320, 1280)
			var bh := clampi(int(roundf(viewport_size.y * BG_VIEWPORT_SCALE)), 180, 720)
			if _bg_viewport.size != Vector2i(bw, bh):
				_bg_viewport.size = Vector2i(bw, bh)
		if _bg_cam != null and is_instance_valid(_bg_cam):
			Board3DAssembler.fit_camera(_bg_cam, origin, board_size, viewport_size, false, pitch_deg, BG_FOV_DEG)
			_bg_cam.cull_mask = LAYER_BACKGROUND


func dispose() -> void:
	if _bg_layer != null and is_instance_valid(_bg_layer):
		if _bg_layer.get_parent() != null:
			_bg_layer.get_parent().remove_child(_bg_layer)
		_bg_layer.free()
	_bg_layer = null
	_bg_rect = null

	if _bg_viewport != null and is_instance_valid(_bg_viewport):
		if _bg_viewport.get_parent() != null:
			_bg_viewport.get_parent().remove_child(_bg_viewport)
		_bg_viewport.free()
	_bg_viewport = null
	_bg_cam = null
	_bg_env = null
	_host = null
	_main_cam = null
	_world_env = null


func _ensure_dual_rig() -> void:
	if _bg_viewport != null and is_instance_valid(_bg_viewport):
		return
	if _host == null or not is_instance_valid(_host):
		return

	_bg_env = Environment.new()
	_bg_env.background_mode = Environment.BG_COLOR
	_bg_env.background_color = _bg_color
	_bg_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_bg_env.ambient_light_color = Color(0.76, 0.80, 0.82, 1.0)
	_bg_env.ambient_light_energy = 0.25
	_bg_env.fog_enabled = true
	_bg_env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	_bg_env.fog_light_color = _bg_color
	_bg_env.fog_density = 0.017

	_bg_viewport = SubViewport.new()
	_bg_viewport.name = "BgPerspectiveViewport"
	_bg_viewport.own_world_3d = false
	_bg_viewport.transparent_bg = false
	_bg_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_bg_viewport.positional_shadow_atlas_size = 0
	_bg_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_bg_viewport.size = Vector2i(832, 468)
	_host.add_child(_bg_viewport)

	_bg_cam = Camera3D.new()
	_bg_cam.name = "BgPerspectiveCam"
	_bg_cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	_bg_cam.fov = BG_FOV_DEG
	_bg_cam.near = 0.8
	_bg_cam.far = 160.0
	_bg_cam.cull_mask = LAYER_BACKGROUND
	_bg_cam.environment = _bg_env
	_bg_cam.current = true
	_bg_viewport.add_child(_bg_cam)

	_bg_layer = CanvasLayer.new()
	_bg_layer.name = "BgPerspectiveLayer"
	_bg_layer.layer = -5
	_bg_rect = TextureRect.new()
	_bg_rect.name = "BgPerspectiveRect"
	_bg_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bg_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_rect.texture = _bg_viewport.get_texture()
	_bg_layer.add_child(_bg_rect)
	_host.add_child(_bg_layer)


func _apply_mode_state() -> void:
	var dual := (_mode == MODE_DUAL_ORTHO_BG)
	if dual:
		_ensure_dual_rig()
	if _main_cam != null and is_instance_valid(_main_cam):
		_main_cam.cull_mask = LAYER_FOREGROUND if dual else LAYER_ALL
	if _world_env != null and _world_env.environment != null:
		if dual:
			_world_env.environment.background_mode = Environment.BG_CANVAS
			_world_env.environment.background_canvas_max_layer = -1
		else:
			_world_env.environment.background_mode = Environment.BG_COLOR
			_world_env.environment.background_color = _bg_color
	if _bg_layer != null and is_instance_valid(_bg_layer):
		_bg_layer.visible = dual
	if _bg_viewport != null and is_instance_valid(_bg_viewport):
		_bg_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if dual else SubViewport.UPDATE_DISABLED
