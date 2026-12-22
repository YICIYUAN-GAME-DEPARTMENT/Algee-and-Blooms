class_name DecorTextures
extends RefCounted
## ============================================================================
## DecorTextures — 装饰层程序化纹理与 Shader 资源缓存工具（无节点依赖）
## ----------------------------------------------------------------------------
## 职责：按 key 缓存并生成白色 1x1、外缘暗垫、椭圆接触阴影、AO 条、终点底光、履带印等 ImageTexture；
##       通过 DecorState.shader_cache 复用 Shader 资源（不重复 load）。
## 不负责：节点创建与摆放、Shader 参数赋值、任何玩法判定。
## ============================================================================

static func load_shader(state: DecorState, path: String) -> Shader:
	if state.shader_cache.has(path):
		var cached: Shader = state.shader_cache[path] as Shader
		if is_instance_valid(cached):
			return cached
	if not ResourceLoader.exists(path):
		return null
	var sh: Shader = load(path) as Shader
	if sh != null:
		state.shader_cache[path] = sh
	return sh


static func white_1x1(state: DecorState) -> ImageTexture:
	if state.tex_cache.has("white_1x1"):
		return state.tex_cache["white_1x1"] as ImageTexture
	var img: Image = Image.create(1, 1, false, Image.FORMAT_RGBA8)
	img.set_pixel(0, 0, Color.WHITE)
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	state.tex_cache["white_1x1"] = tex
	return tex


static func rim_cushion(state: DecorState) -> ImageTexture:
	if state.tex_cache.has("rim_cushion"):
		return state.tex_cache["rim_cushion"] as ImageTexture
	var size: int = 192
	var img: Image = Image.create(size, size, false, Image.FORMAT_RGBA8)
	var half: float = float(size) * 0.5
	var base_col: Color = Color("#142016")
	for y: int in range(size):
		for x: int in range(size):
			var dx: float = (float(x) + 0.5 - half) / half
			var dy: float = (float(y) + 0.5 - half) / half
			var r: float = sqrt(dx * dx + dy * dy)
			var t: float = clampf((r - 0.18) / 0.80, 0.0, 1.0)
			var falloff: float = 1.0 - (t * t * (3.0 - 2.0 * t))
			img.set_pixel(x, y, Color(base_col.r, base_col.g, base_col.b, 0.94 * falloff))
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	state.tex_cache["rim_cushion"] = tex
	return tex


static func oval_shadow(state: DecorState) -> ImageTexture:
	if state.tex_cache.has("oval_shadow"):
		return state.tex_cache["oval_shadow"] as ImageTexture
	var w: int = 64
	var h: int = 32
	var img: Image = Image.create(w, h, false, Image.FORMAT_RGBA8)
	var cx: float = float(w) * 0.5
	var cy: float = float(h) * 0.5
	for y: int in range(h):
		for x: int in range(w):
			var dx: float = (float(x) + 0.5 - cx) / (cx * 0.92)
			var dy: float = (float(y) + 0.5 - cy) / (cy * 0.88)
			var r: float = sqrt(dx * dx + dy * dy)
			var falloff: float = clampf(1.0 - r, 0.0, 1.0)
			falloff = falloff * falloff * (3.0 - 2.0 * falloff)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, 0.34 * falloff))
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	state.tex_cache["oval_shadow"] = tex
	return tex


static func ao_strip(state: DecorState) -> ImageTexture:
	if state.tex_cache.has("ao_strip"):
		return state.tex_cache["ao_strip"] as ImageTexture
	var w: int = GridMetrics.CELL_PX
	var h: int = 24
	var img: Image = Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y: int in range(h):
		var t: float = 1.0 - float(y) / float(h - 1)
		var alpha: float = 0.34 * t * t
		for x: int in range(w):
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, alpha))
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	state.tex_cache["ao_strip"] = tex
	return tex


static func goal_glow(state: DecorState) -> ImageTexture:
	if state.tex_cache.has("goal_glow"):
		return state.tex_cache["goal_glow"] as ImageTexture
	var size: int = 112
	var img: Image = Image.create(size, size, false, Image.FORMAT_RGBA8)
	var half: float = float(size) * 0.5
	for y: int in range(size):
		for x: int in range(size):
			var dx: float = (float(x) + 0.5 - half) / (half * 0.95)
			var dy: float = (float(y) + 0.5 - half) / (half * 0.95)
			var r: float = sqrt(dx * dx + dy * dy)
			var falloff: float = clampf(1.0 - r, 0.0, 1.0)
			falloff = falloff * falloff
			img.set_pixel(x, y, Color(DecorPreset.BIOME_CYAN.r, DecorPreset.BIOME_CYAN.g, DecorPreset.BIOME_CYAN.b, 0.22 * falloff))
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	state.tex_cache["goal_glow"] = tex
	return tex


static func tracks(state: DecorState) -> ImageTexture:
	if state.tex_cache.has("rover_tracks"):
		return state.tex_cache["rover_tracks"] as ImageTexture
	var w: int = 84
	var h: int = 56
	var img: Image = Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(1.0, 1.0, 1.0, 0.0))
	# 两条平行履带印 + 间断齿纹
	var band_ys: Array[int] = [12, 38]
	for by: int in band_ys:
		for x: int in range(6, w - 6):
			var fade_x: float = sin(PI * float(x - 6) / float(w - 12))
			var rib: float = 1.0 if ((x / 5) % 2 == 0) else 0.42
			for dy: int in range(6):
				var edge_y: float = 1.0 - absf(float(dy) - 2.5) / 3.2
				var a: float = clampf(0.24 * fade_x * rib * edge_y, 0.0, 0.26)
				img.set_pixel(x, by + dy, Color(1.0, 1.0, 1.0, a))
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	state.tex_cache["rover_tracks"] = tex
	return tex
