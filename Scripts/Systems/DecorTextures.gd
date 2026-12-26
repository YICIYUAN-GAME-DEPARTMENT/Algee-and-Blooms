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


## ── 第 2 幕原型占位纹理（仅在正式 PNG 尚未落位时使用，阶段 2/3/4 替换后自动退场）──

static func prototype_asphalt(state: DecorState) -> ImageTexture:
	if state.tex_cache.has("proto_asphalt"):
		return state.tex_cache["proto_asphalt"] as ImageTexture
	var size: int = 256
	var img: Image = Image.create(size, size, false, Image.FORMAT_RGBA8)
	var base: Color = Color("#8E9290")  # ~57% 灰度：与方砖(71%)与障碍(30-45%)拉出清晰三层明度
	for y: int in range(size):
		for x: int in range(size):
			var u: float = float(x) / float(size)
			var v: float = float(y) / float(size)
			# 周期噪声保证四方连续零接缝
			var n1: float = sin(u * TAU * 3.0 + cos(v * TAU * 2.0) * 0.9) * 0.5 + 0.5
			var n2: float = sin(v * TAU * 5.0 - sin(u * TAU * 4.0) * 0.7) * 0.5 + 0.5
			var speck: float = DecorPreset.hash_01(x, y, 0xA574A17) - 0.5
			var aggregate: float = (n1 * 0.5 + n2 * 0.5 - 0.5) * 0.055 + speck * 0.045
			var c: float = clampf(base.r + aggregate, 0.44, 0.68)
			img.set_pixel(x, y, Color(c - 0.006, c, c + 0.008, 1.0))
	# 少量细微斜向裂纹（保持低对比，不抢棋盘可读性）
	var ink: Color = Color("#4B504F")
	for i: int in range(0, 72):
		var cx: int = posmod(26 + i + int(round(sin(float(i) * 0.24) * 5.0)), size)
		var cy: int = posmod(48 + int(float(i) * 0.75) + int(round(cos(float(i) * 0.19) * 4.0)), size)
		img.set_pixel(cx, cy, ink)
	for i: int in range(0, 56):
		var cx: int = posmod(150 + int(float(i) * 0.65) + int(round(cos(float(i) * 0.28) * 4.0)), size)
		var cy: int = posmod(160 + i, size)
		img.set_pixel(cx, cy, ink)
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	state.tex_cache["proto_asphalt"] = tex
	return tex


static func prototype_curb(state: DecorState) -> ImageTexture:
	if state.tex_cache.has("proto_curb"):
		return state.tex_cache["proto_curb"] as ImageTexture
	var w: int = 128
	var h: int = 32
	var img: Image = Image.create(w, h, false, Image.FORMAT_RGBA8)
	var ink: Color = Color("#39403E")
	for y: int in range(h):
		var t: float = float(y) / float(h - 1)  # 0=靠近柏油内侧立面, 1=靠近方砖外侧顶面
		var shade: float = lerpf(0.60, 0.80, smoothstep(0.0, 0.45, t))
		if t > 0.78:
			shade -= (t - 0.78) * 0.25
		for x: int in range(w):
			var grit: float = (DecorPreset.hash_01(x, y, 0xC02B11) - 0.5) * 0.035
			var r: float = clampf(shade + grit + 0.012, 0.0, 1.0)
			var g: float = clampf(shade + grit + 0.008, 0.0, 1.0)
			var b: float = clampf(shade + grit - 0.010, 0.0, 1.0)
			img.set_pixel(x, y, Color(r, g, b, 1.0))
	# 横向每 64px 一道水泥路沿石切缝
	for jx: int in [0, 64]:
		for y: int in range(h):
			img.set_pixel(jx, y, ink)
			if jx + 1 < w:
				var c: Color = img.get_pixel(jx + 1, y)
				img.set_pixel(jx + 1, y, c.darkened(0.18))
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	state.tex_cache["proto_curb"] = tex
	return tex


static func prototype_elevated_rim(state: DecorState, kind: String) -> ImageTexture:
	var cache_key: String = "proto_rim_" + kind
	if state.tex_cache.has(cache_key):
		return state.tex_cache[cache_key] as ImageTexture

	var img: Image
	if kind == "pier":
		var w: int = 96
		var h: int = 160
		img = Image.create(w, h, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		for y: int in range(0, h):
			var fade_b: float = 1.0 - smoothstep(float(h) * 0.45, float(h - 1), float(y))
			for x: int in range(20, 76):
				var side_t: float = float(x - 20) / 56.0
				var lit: float = 0.28 if side_t < 0.62 else 0.19
				if x == 20 or x == 75 or (x == 55 and y < h - 20):
					lit = 0.10
				img.set_pixel(x, y, Color(lit * 0.96, lit, lit * 1.02, fade_b))
	elif kind == "underpass_hole":
		var s: int = 128
		img = Image.create(s, s, false, Image.FORMAT_RGBA8)
		img.fill(Color("#1A1F21"))
		# 下层昏暗路面标线剪影
		for y: int in range(0, s):
			for x: int in range(0, s):
				if abs(y - 64) < 3 and ((x / 18) % 2 == 0):
					img.set_pixel(x, y, Color("#353C3E"))
				elif y < 18 or x < 12 or x > s - 12:
					img.set_pixel(x, y, Color("#111517"))
	elif kind == "ramp":
		var w: int = 220
		var h: int = 110
		img = Image.create(w, h, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		for y: int in range(18, 92):
			for x: int in range(12, w - 12):
				var skew: float = (float(x) - float(w) * 0.5) * 0.22
				var ry: float = float(y) - 55.0 - skew
				if absf(ry) < 26.0:
					var edge: bool = absf(ry) > 22.0
					var col: Color = Color("#181D1F") if edge else Color("#2B3132")
					if absf(ry) < 2.2 and ((x / 16) % 2 == 0):
						col = Color("#464D4D")
					img.set_pixel(x, y, col)
	elif kind == "rooftop":
		var w: int = 176
		var h: int = 148
		img = Image.create(w, h, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		for y: int in range(16, 132):
			for x: int in range(18, 158):
				var rim: bool = (x < 24 or x > 151 or y < 22 or y > 125)
				var col: Color = Color("#1F2426") if rim else Color("#2A3031")
				if x > 44 and x < 92 and y > 40 and y < 74:
					col = Color("#202628")
				img.set_pixel(x, y, col)
	else:
		# "lower_canopy": 街面探出的深墨绿爬藤树冠剪影（无动物）
		var s: int = 144
		img = Image.create(s, s, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		var blobs: Array[Vector3] = [
			Vector3(72, 72, 42), Vector3(44, 82, 28), Vector3(102, 78, 30),
			Vector3(58, 48, 28), Vector3(92, 50, 26),
		]
		for y: int in range(s):
			for x: int in range(s):
				var hit: bool = false
				var lit: float = 0.0
				for b: Vector3 in blobs:
					var d: float = Vector2(float(x) - b.x, float(y) - b.y).length() / b.z
					if d < 1.0:
						hit = true
						lit = maxf(lit, 1.0 - d)
				if hit:
					var g_val: float = lerpf(0.14, 0.27, lit)
					img.set_pixel(x, y, Color(g_val * 0.72, g_val, g_val * 0.76, 1.0))

	var tex: ImageTexture = ImageTexture.create_from_image(img)
	state.tex_cache[cache_key] = tex
	return tex
