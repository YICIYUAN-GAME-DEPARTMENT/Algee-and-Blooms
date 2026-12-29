class_name BotanicalMapRenderer
extends RefCounted
## ============================================================================
## BotanicalMapRenderer — 世界观统一「手账生态测绘」2D 渲染器（小地图 + 编辑器共用）
## ----------------------------------------------------------------------------
## 视觉原则：
##   · 纯色圆角拼贴方块（格间清晰缝隙，无描边）：可走地板暖象牙白 #FAF5E8，障碍废墟灰 #8C948E；
##   · 暖灰纸底衬 #D6CEBC（编辑器用沉稳底 #2C322E），全套图元对齐 3D 真实色板（MechA1View3D / MechCView3D）；
##   · 17 枚 Art/UI/MapGlyphs/ 炭墨简笔植物生态 SVG，严守零动物红线且保留每类机关本义。
## ============================================================================

const GLYPH_DIR := "res://Art/UI/MapGlyphs/"

const COL_CANVAS_BG := Color("#D6CEBC")
const COL_EDITOR_BG := Color("#2C322E")
const COL_FLOOR := Color("#FAF5E8")
const COL_OBSTACLE := Color("#8C948E")
const COL_PIPE_DARK := Color("#28302E")
const COL_PIPE_CYAN := Color("#45D8E8")
const COL_HOVER := Color("#D95536")
const COL_INK := Color("#28302E")

const A1_COLORS := [Color("#F29E5F"), Color("#A78BFA"), Color("#B5E05A"), Color("#F0C850")]
const KEY_COLORS := [Color("#F0B44C"), Color("#4BC98E"), Color("#A87BF5"), Color("#E86842")]

const GLYPH_FILES := {
	"floor": "GLYPH_TileFloor.svg",
	"obstacle": "GLYPH_TileObstacle.svg",
	"charlie": "GLYPH_Charlie.svg",
	"algee": "GLYPH_Algee.svg",
	"goal": "GLYPH_GoalBlueFlower.svg",
	"petal": "GLYPH_PetalFood.svg",
	"pink_core": "GLYPH_PinkCore.svg",
	"pink_bloom": "GLYPH_PinkBloom.svg",
	"pink_bud": "GLYPH_PinkBud.svg",
	"wilt_intact": "GLYPH_WiltingIntact.svg",
	"wilt_wilted": "GLYPH_WiltingWilted.svg",
	"a1_pad": "GLYPH_A1Pad.svg",
	"a1_bud": "GLYPH_A1Bud.svg",
	"a1_bloom": "GLYPH_A1Bloom.svg",
	"fig_pod": "GLYPH_FigPod.svg",
	"fig_closed": "GLYPH_FigMotherClosed.svg",
	"fig_open": "GLYPH_FigMotherOpen.svg",
}

static var _glyph_cache: Dictionary = {}
static var _floor_sb: StyleBoxFlat = null
static var _obs_sb: StyleBoxFlat = null


static func a1_color(index: int) -> Color:
	return MechA1View3D.color_for_pair(index)


static func key_color(key_id: int) -> Color:
	return MechCView3D.color_for_key_id(key_id)


static func get_glyph(key: String) -> Texture2D:
	if _glyph_cache.has(key):
		return _glyph_cache[key] as Texture2D
	var fname: String = str(GLYPH_FILES.get(key, ""))
	if fname.is_empty():
		return null
	var tex := load(GLYPH_DIR + fname) as Texture2D
	if tex != null:
		_glyph_cache[key] = tex
	return tex


static func _ensure_tile_styleboxes(radius: int) -> void:
	if _floor_sb == null:
		_floor_sb = StyleBoxFlat.new()
		_floor_sb.bg_color = COL_FLOOR
		_floor_sb.anti_aliasing = true
	if _obs_sb == null:
		_obs_sb = StyleBoxFlat.new()
		_obs_sb.bg_color = COL_OBSTACLE
		_obs_sb.anti_aliasing = true
	_floor_sb.set_corner_radius_all(radius)
	_obs_sb.set_corner_radius_all(radius)


static func draw_board_world(
	canvas: CanvasItem,
	snapshot: Dictionary,
	cell_px: float,
	world_origin_px: Vector2,
	options: Dictionary = {}
) -> void:
	if canvas == null or snapshot.is_empty():
		return
	var gap := maxf(cell_px * 0.055, 1.0)
	var radius := clampi(int(roundf(cell_px * 0.18)), 2, 10)
	_ensure_tile_styleboxes(radius)

	var obs_set: Dictionary = {}
	for oc: Vector2i in snapshot.get("obstacles", []):
		obs_set[oc] = true

	# 1. 圆角纯色无描边拼贴方块（清晰暖纸缝隙，地板象牙白 / 障碍废墟灰）
	for fc: Vector2i in snapshot.get("floor", []):
		var r := Rect2(world_origin_px + Vector2(fc) * cell_px, Vector2(cell_px, cell_px)).grow(-gap)
		canvas.draw_style_box(_obs_sb if obs_set.has(fc) else _floor_sb, r)

	# 2. 常规疯长粉花：预警花苞 / 已占花簇 / 花心
	var mech_core_set: Dictionary = {}
	var mech_centers: Array = snapshot.get("mech_centers", [])
	for mc: Vector2i in mech_centers:
		mech_core_set[mc] = true
	for nc: Vector2i in snapshot.get("mech_next", []):
		if not obs_set.has(nc):
			_draw_glyph_cell(canvas, "pink_bud", nc, cell_px, world_origin_px, 0.88)
	for mc: Vector2i in snapshot.get("mech_claimed", []):
		if not mech_core_set.has(mc) and not obs_set.has(mc):
			_draw_glyph_cell(canvas, "pink_bloom", mc, cell_px, world_origin_px, 0.88)
	var mech_levels: Array = snapshot.get("mech_levels", [])
	var show_levels := bool(options.get("show_mech_levels", false))
	for i in range(mech_centers.size()):
		var c: Vector2i = mech_centers[i]
		_draw_glyph_cell(canvas, "pink_core", c, cell_px, world_origin_px, 0.90)
		if show_levels and i < mech_levels.size() and cell_px >= 28.0:
			var font := ThemeDB.fallback_font
			var lv_str := str(int(mech_levels[i]))
			var pt := world_origin_px + (Vector2(c) + Vector2(0.10, 0.90)) * cell_px
			canvas.draw_string(font, pt, lv_str, HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(int(cell_px * 0.24), 10), COL_INK)

	# 3. 机关 B：绒冠惊羞花（完好 / 凋谢）
	for wc: Vector2i in snapshot.get("wilting_wilted", []):
		_draw_glyph_cell(canvas, "wilt_wilted", wc, cell_px, world_origin_px, 0.84)
	for bc: Vector2i in snapshot.get("wilting_intact", []):
		_draw_glyph_cell(canvas, "wilt_intact", bc, cell_px, world_origin_px, 0.88)

	# 4. 机关 A1：菌丝孢子花（踏板 + 地下菌丝虚脉 + 未触发蕾/已绽放伞，严格同源 3D 配色）
	var a1_list: Array = snapshot.get("triggered_blooms", [])
	for i in range(a1_list.size()):
		var a1: Dictionary = a1_list[i]
		var triggered := bool(a1.get("triggered", false))
		var base_col: Color = a1.get("color", a1_color(i))
		var pad_c: Vector2i = a1.get("trigger", Vector2i.ZERO)
		var tgt_c: Vector2i = a1.get("center", Vector2i.ZERO)
		var pad_ctr := world_origin_px + (Vector2(pad_c) + Vector2(0.5, 0.5)) * cell_px
		var tgt_ctr := world_origin_px + (Vector2(tgt_c) + Vector2(0.5, 0.5)) * cell_px
		if not triggered:
			for pc: Vector2i in a1.get("preview", []):
				var p_ctr := world_origin_px + (Vector2(pc) + Vector2(0.5, 0.5)) * cell_px
				canvas.draw_circle(p_ctr, maxf(cell_px * 0.14, 2.0), Color(base_col.r, base_col.g, base_col.b, 0.42))
			canvas.draw_dashed_line(pad_ctr, tgt_ctr, Color(base_col.r, base_col.g, base_col.b, 0.85),
					maxf(cell_px * 0.06, 1.5), maxf(cell_px * 0.22, 4.0))
			_draw_glyph_cell(canvas, "a1_pad", pad_c, cell_px, world_origin_px, 0.84, base_col)
			_draw_glyph_cell(canvas, "a1_bud", tgt_c, cell_px, world_origin_px, 0.88, base_col)
		else:
			_draw_glyph_cell(canvas, "a1_pad", pad_c, cell_px, world_origin_px, 0.70, Color(base_col.r, base_col.g, base_col.b, 0.40))
			_draw_glyph_cell(canvas, "a1_bloom", tgt_c, cell_px, world_origin_px, 0.90, base_col)

	# 5. 机关 C：共生无花果（深苔绿母囊壳 + 3D 同源组色果眼进度点 + 组色花粉小果）
	for dd: Dictionary in snapshot.get("doors", []):
		var dc: Vector2i = dd.get("cell", Vector2i.ZERO)
		var kid := int(dd.get("key_id", 0))
		var col: Color = dd.get("color", key_color(kid))
		if bool(dd.get("unlocked", false)):
			_draw_glyph_cell(canvas, "fig_open", dc, cell_px, world_origin_px, 0.88, col.lerp(Color.WHITE, 0.35))
		else:
			_draw_glyph_cell(canvas, "fig_closed", dc, cell_px, world_origin_px, 0.90, Color.WHITE)
			var req := maxi(int(dd.get("required_count", 1)), 1)
			var got := int(dd.get("collected_count", 0))
			var dot_r := clampf(cell_px * 0.145, 2.2, 7.0)
			if req == 1:
				var ctr := world_origin_px + (Vector2(dc) + Vector2(0.5, 0.44)) * cell_px
				canvas.draw_circle(ctr, dot_r, col if got >= 1 else col.darkened(0.18))
				canvas.draw_arc(ctr, dot_r, 0.0, TAU, 12, COL_INK, maxf(cell_px * 0.045, 1.0))
			else:
				var sub_r := clampf(cell_px * 0.105, 1.8, 5.2)
				var span := float(req - 1) * (sub_r * 2.2)
				var top_c := world_origin_px + (Vector2(dc) + Vector2(0.5, 0.42)) * cell_px
				for p in range(req):
					var dp := top_c + Vector2(-span * 0.5 + float(p) * sub_r * 2.2, 0.0)
					canvas.draw_circle(dp, sub_r, col.lightened(0.18) if p < got else COL_INK)
					canvas.draw_arc(dp, sub_r, 0.0, TAU, 10, col if p >= got else COL_INK, maxf(cell_px * 0.04, 1.0))
	for kd: Dictionary in snapshot.get("keys", []):
		var kc: Vector2i = kd.get("cell", Vector2i.ZERO)
		var kid := int(kd.get("key_id", 0))
		var col: Color = kd.get("color", key_color(kid))
		_draw_glyph_cell(canvas, "fig_pod", kc, cell_px, world_origin_px, 0.78, col)

	# 6. 散落花瓣与终点蓝花
	for fc: Vector2i in snapshot.get("foods", []):
		_draw_glyph_cell(canvas, "petal", fc, cell_px, world_origin_px, 0.74)
	if bool(snapshot.get("has_goal", true)):
		_draw_glyph_cell(canvas, "goal", snapshot.get("goal", Vector2i.ZERO), cell_px, world_origin_px, 0.90)

	# 7. 供氧脐带、查理（起点）、阿吉（头部）
	var trail: Array = snapshot.get("trail", [])
	if trail.size() >= 2:
		var pts := PackedVector2Array()
		for tc: Vector2i in trail:
			pts.append(world_origin_px + (Vector2(tc) + Vector2(0.5, 0.5)) * cell_px)
		canvas.draw_polyline(pts, COL_PIPE_DARK, maxf(cell_px * 0.28, 3.0), true)
		canvas.draw_polyline(pts, COL_PIPE_CYAN, maxf(cell_px * 0.14, 1.6), true)
	if bool(snapshot.get("has_spawn", true)):
		_draw_glyph_cell(canvas, "charlie", snapshot.get("spawn", Vector2i.ZERO), cell_px, world_origin_px, 0.88)
	if not trail.is_empty():
		_draw_glyph_cell(canvas, "algee", trail[trail.size() - 1], cell_px, world_origin_px, 0.90)

	# 8. 悬停高亮框（圆角朱红密封环色）
	var hover: Vector2i = options.get("hover_cell", Vector2i(-9999, -9999))
	if hover.x != -9999:
		var hr := Rect2(world_origin_px + Vector2(hover) * cell_px, Vector2(cell_px, cell_px)).grow(-gap * 0.5)
		var hsb := StyleBoxFlat.new()
		hsb.draw_center = false
		hsb.border_color = Color(COL_HOVER.r, COL_HOVER.g, COL_HOVER.b, 0.78)
		hsb.set_border_width_all(maxi(int(cell_px * 0.08), 2))
		hsb.set_corner_radius_all(radius)
		hsb.anti_aliasing = true
		canvas.draw_style_box(hsb, hr)


static func _draw_glyph_cell(
	canvas: CanvasItem,
	key: String,
	cell: Vector2i,
	cell_px: float,
	world_origin_px: Vector2,
	scale: float,
	tint: Color = Color.WHITE
) -> void:
	var tex := get_glyph(key)
	var pad := cell_px * (1.0 - scale) * 0.5
	var rect := Rect2(world_origin_px + Vector2(cell) * cell_px + Vector2(pad, pad), Vector2.ONE * (cell_px * scale))
	if tex != null:
		canvas.draw_texture_rect(tex, rect, false, tint)
	else:
		canvas.draw_rect(rect, tint, true)


## 将 EditorLevelDoc 直接转换为与小地图完全同构的生态快照字典（严格对齐 3D 组色）。
static func build_editor_snapshot(doc: EditorLevelDoc) -> Dictionary:
	if doc == null:
		return {}
	var floors: Array[Vector2i] = []
	for k: Variant in doc.ground.keys():
		floors.append(k as Vector2i)
	var obstacles: Array[Vector2i] = []
	for k: Variant in doc.obstacles.keys():
		obstacles.append(k as Vector2i)
	var wilting: Array[Vector2i] = []
	for k: Variant in doc.wilting.keys():
		wilting.append(k as Vector2i)
	var mech_centers: Array[Vector2i] = []
	var mech_levels: Array[int] = []
	for md: Dictionary in doc.mechanisms:
		mech_centers.append(md["cell"])
		mech_levels.append(int(md.get("initial_level", 0)))
	var a1_items: Array = []
	for i in range(doc.triggered_blooms.size()):
		var td: Dictionary = doc.triggered_blooms[i]
		var center: Vector2i = td["target_cell"]
		var lv := int(td.get("bloom_level", 1))
		var preview: Array[Vector2i] = []
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				if MechanicShapes.cover_level(Vector2i(dx, dy)) <= lv:
					var c := center + Vector2i(dx, dy)
					if doc.ground.has(c) and not doc.obstacles.has(c):
						preview.append(c)
		a1_items.append({
			"trigger": td["pad_cell"],
			"center": center,
			"triggered": false,
			"preview": preview,
			"color": td.get("pair_color", a1_color(i)),
		})
	var key_items: Array = []
	for kd: Dictionary in doc.keys:
		var custom_c: Color = kd.get("custom_color", Color(0, 0, 0, 0))
		var kid := int(kd.get("key_id", 0))
		key_items.append({
			"cell": kd["cell"],
			"key_id": kid,
			"color": custom_c if custom_c.a > 0.01 else key_color(kid),
		})
	var door_items: Array = []
	for dd: Dictionary in doc.doors:
		var custom_c: Color = dd.get("custom_color", Color(0, 0, 0, 0))
		var kid := int(dd.get("key_id", 0))
		door_items.append({
			"cell": dd["cell"],
			"key_id": kid,
			"required_count": int(dd.get("required_count", 1)),
			"collected_count": 0,
			"unlocked": false,
			"color": custom_c if custom_c.a > 0.01 else key_color(kid),
		})
	var b := doc.compute_bounds()
	return {
		"origin": b[0], "size": b[1],
		"floor": floors, "obstacles": obstacles,
		"has_spawn": doc.has_spawn, "spawn": doc.spawn_cell,
		"has_goal": doc.has_goal, "goal": doc.goal_cell,
		"foods": doc.foods.duplicate(), "trail": [],
		"mech_centers": mech_centers, "mech_levels": mech_levels,
		"mech_claimed": [], "mech_next": [],
		"wilting_intact": wilting, "wilting_wilted": [],
		"triggered_blooms": a1_items, "keys": key_items, "doors": door_items,
	}


## 查理生态测绘仪风格的单格中文读数（用于 tooltip，零常驻文字）。
static func describe_cell(snapshot: Dictionary, cell: Vector2i) -> String:
	if snapshot.is_empty():
		return ""
	var prefix := "(%d,%d) " % [cell.x, cell.y]
	var trail: Array = snapshot.get("trail", [])
	if not trail.is_empty() and trail[trail.size() - 1] == cell:
		return prefix + "阿吉 · 当前所在"
	if bool(snapshot.get("has_spawn", true)) and snapshot.get("spawn", Vector2i(-999, -999)) == cell:
		return prefix + "查理 · 维生锚点"
	if bool(snapshot.get("has_goal", true)) and snapshot.get("goal", Vector2i(-999, -999)) == cell:
		return prefix + "终点蓝花 · 采集目标"
	for fc: Vector2i in snapshot.get("foods", []):
		if fc == cell:
			return prefix + "散落花瓣 · 延长管道"
	for dd: Dictionary in snapshot.get("doors", []):
		if dd.get("cell", Vector2i(-999, -999)) == cell:
			if bool(dd.get("unlocked", false)):
				return prefix + "无花果母囊 · 已授粉敞开"
			return prefix + "无花果母囊 · 进度 %d/%d" % [int(dd.get("collected_count", 0)), maxi(int(dd.get("required_count", 1)), 1)]
	for kd: Dictionary in snapshot.get("keys", []):
		if kd.get("cell", Vector2i(-999, -999)) == cell:
			return prefix + "花粉小果 · 组 %d" % int(kd.get("key_id", 0))
	for a1: Dictionary in snapshot.get("triggered_blooms", []):
		if a1.get("trigger", Vector2i(-999, -999)) == cell:
			return prefix + ("菌丝踏板 · 已触发" if bool(a1.get("triggered", false)) else "菌丝踏板 · 踩踏联动绽放")
		if a1.get("center", Vector2i(-999, -999)) == cell:
			return prefix + ("菌丝孢子花 · 已绽放" if bool(a1.get("triggered", false)) else "菌丝孢子花 · 待触发")
	for bc: Vector2i in snapshot.get("wilting_intact", []):
		if bc == cell:
			return prefix + "绒冠惊羞花 · 完好（挡花）"
	for wc: Vector2i in snapshot.get("wilting_wilted", []):
		if wc == cell:
			return prefix + "绒冠惊羞花 · 已凋谢"
	for mc: Vector2i in snapshot.get("mech_centers", []):
		if mc == cell:
			return prefix + "疯长粉花核心"
	for oc: Vector2i in snapshot.get("obstacles", []):
		if oc == cell:
			return prefix + "无机障碍 · 不可通行"
	for mc: Vector2i in snapshot.get("mech_claimed", []):
		if mc == cell:
			return prefix + "疯长粉花 · 不可通行"
	for nc: Vector2i in snapshot.get("mech_next", []):
		if nc == cell:
			return prefix + "粉花预警 · 下轮蔓延"
	for fc: Vector2i in snapshot.get("floor", []):
		if fc == cell:
			return prefix + "可通行地面"
	return prefix + "虚空边界"
