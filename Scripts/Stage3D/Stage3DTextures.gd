class_name Stage3DTextures
extends RefCounted
## ============================================================================
## Stage3DTextures — V3 程序化共享纹理缓存（零外部依赖 / 零实时 FBM）
## ----------------------------------------------------------------------------
## 职责：
##   · 进程级缓存并按需生成三张共享轻量纹理：
##     1. 256×256 四方连续噪声图（R=水彩低频云团 / G=中频雾斑 / B=细纸纤维）；
##     2. 128×128 查理三面切角方盒局部法线图（顶 / 左 / 前干净分界）；
##     3. 128×128 灰模三通道结构占位图（R=AO / G=棱边曲率磨白 / B=顶底接地渐变）。
## 不负责：
##   · 外部贴图导入或玩法数据。
## 对外入口：get_seamless_noise_texture / get_charlie_box_normal_texture / get_default_prop_struct_texture / load_optional_texture / clear_cache
## ============================================================================

static var _cache: Dictionary = {}


static func get_seamless_noise_texture() -> ImageTexture:
	if _cache.has("seamless_noise"):
		return _cache["seamless_noise"] as ImageTexture
	var size := 256
	var img := Image.create(size, size, true, Image.FORMAT_RGB8)
	for y in range(size):
		var v := float(y) / float(size)
		for x in range(size):
			var u := float(x) / float(size)
			var low := 0.65 * _tileable_value_noise(u, v, 4, 101) \
					+ 0.35 * _tileable_value_noise(u, v, 8, 211)
			var mid := 0.60 * _tileable_value_noise(u, v, 6, 307) \
					+ 0.40 * _tileable_value_noise(u, v, 14, 401)
			var fine := 0.55 * _tileable_value_noise(u, v, 32, 509) \
					+ 0.45 * _hash_01(x, y, 613)
			img.set_pixel(x, y, Color(clampf(low, 0.0, 1.0), clampf(mid, 0.0, 1.0), clampf(fine, 0.0, 1.0)))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache["seamless_noise"] = tex
	return tex


## 极简三面切角方盒法线图（切线/局部平面 XY 对齐查理固定视角，绝不随帧抖动）。
static func get_charlie_box_normal_texture() -> ImageTexture:
	if _cache.has("charlie_normal"):
		return _cache["charlie_normal"] as ImageTexture
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var n_top := Vector3(0.0, 0.78, 0.625).normalized()
	var n_left := Vector3(-0.52, 0.34, 0.78).normalized()
	var n_front := Vector3(0.14, 0.28, 0.95).normalized()
	for y in range(size):
		var v := float(y) / float(size - 1)
		for x in range(size):
			var u := float(x) / float(size - 1)
			# 顶部 CRT/提手面占上部 ~34%，左侧面占左部 ~32%，其余为前斜面，4px 柔化过渡
			var top_w := 1.0 - smoothstep_local(0.30, 0.38, v)
			var left_w := (1.0 - smoothstep_local(0.28, 0.36, u)) * (1.0 - top_w)
			var front_w := maxf(0.0, 1.0 - top_w - left_w)
			var n := (n_top * top_w + n_left * left_w + n_front * front_w).normalized()
			img.set_pixel(x, y, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5))
	var tex := ImageTexture.create_from_image(img)
	_cache["charlie_normal"] = tex
	return tex


## 灰模阶段三通道结构占位图（R=缝隙 AO，G=棱边曲率磨白，B=顶底接地渐变）。
static func get_default_prop_struct_texture() -> ImageTexture:
	if _cache.has("prop_struct"):
		return _cache["prop_struct"] as ImageTexture
	var size := 128
	var img := Image.create(size, size, true, Image.FORMAT_RGB8)
	for y in range(size):
		var v := float(y) / float(size - 1)
		for x in range(size):
			var u := float(x) / float(size - 1)
			var edge_d := minf(minf(u, 1.0 - u), minf(v, 1.0 - v))
			var ao := lerpf(0.76, 1.0, smoothstep_local(0.0, 0.16, edge_d))
			var curvature := 1.0 - smoothstep_local(0.01, 0.08, edge_d)
			var height_grad := clampf(1.0 - v * 0.85, 0.15, 1.0)
			img.set_pixel(x, y, Color(ao, curvature * 0.65, height_grad))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache["prop_struct"] = tex
	return tex


## 安全按需加载外部水彩贴图 / MatCap（不存在时缓存缺失态并返回 null，由着色器自动回退程序化底纹）。
static func load_optional_texture(res_path: String) -> Texture2D:
	if res_path.is_empty():
		return null
	var cache_key := "ext:" + res_path
	if _cache.has(cache_key):
		return _cache[cache_key] as Texture2D
	if not ResourceLoader.exists(res_path):
		_cache[cache_key] = null
		return null
	var loaded := load(res_path) as Texture2D
	_cache[cache_key] = loaded
	return loaded


static func clear_cache() -> void:
	_cache.clear()


static func smoothstep_local(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / maxf(edge1 - edge0, 0.0001), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func _hash_01(ix: int, iy: int, salt: int) -> float:
	var h: int = (ix * 374761393) ^ (iy * 668265263) ^ (salt * 1442695041)
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return float(h & 0x7fffffff) / 2147483647.0


static func _tileable_value_noise(u: float, v: float, period: int, salt: int) -> float:
	var fx := u * float(period)
	var fy := v * float(period)
	var ix := int(floor(fx))
	var iy := int(floor(fy))
	var tx := fx - float(ix)
	var ty := fy - float(iy)
	tx = tx * tx * (3.0 - 2.0 * tx)
	ty = ty * ty * (3.0 - 2.0 * ty)
	var x0 := posmod(ix, period)
	var x1 := posmod(ix + 1, period)
	var y0 := posmod(iy, period)
	var y1 := posmod(iy + 1, period)
	var a := _hash_01(x0, y0, salt)
	var b := _hash_01(x1, y0, salt)
	var c := _hash_01(x0, y1, salt)
	var d := _hash_01(x1, y1, salt)
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), ty)
