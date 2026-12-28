class_name OvergrownContext3D
extends RefCounted
## ============================================================================
## OvergrownContext3D — 凹坑幕废墟叙事背景、2B 强边界路障与疯长植被合批
## ----------------------------------------------------------------------------
## 职责：
##   · 承载 1B 溪谷远坡高架、2B 强物理边界路障/护栏 + 切尔诺贝利破败街区、
##     3A 地铁隧道与废料垂藤、3B 玻璃温室残肋/碎玻璃与第 4 幕入口、4A 荒废洁净大厅剖面；
##   · 为各幕外围统一生成 1 DrawCall 低模灌木/蕨草簇（OvergrownFoliageMMI），
##     避免平坦死板的混凝土外圈，严守零动物与禁背景大朵珊瑚粉花红线。
## 对外入口：append_creek_foreshadow / append_city_street / append_sunken_metro /
##           append_glass_conservatory / append_archive_hall / build_overgrown_foliage
## ============================================================================

static func append_creek_foreshadow(
	st: SurfaceTool,
	origin: Vector2i,
	board_size: Vector2i,
	heights: Dictionary,
	creek_cells: Dictionary,
	seed_salt: int
) -> void:
	for c_v: Variant in creek_cells.keys():
		if int(creek_cells[c_v]) != 1:
			continue
		var c: Vector2i = c_v as Vector2i
		var h := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xF0A1)
		if h < 0.72:
			var wx := float(c.x) + (h - 0.35) * 0.42
			var wz := float(c.y) + (DecorPreset.hash_01(c.x + 5, c.y, seed_salt ^ 0xF0A2) - 0.5) * 0.32
			_add_quad(st, Vector3(wx - 0.30, 0.105, wz - 0.065), Vector3(wx + 0.30, 0.105, wz - 0.065),
					Vector3(wx + 0.25, 0.105, wz + 0.065), Vector3(wx - 0.25, 0.105, wz + 0.065),
					Vector3.UP, Color("#D8F3F1"))

	var ridge_z := float(origin.y) - 3.3
	var span_w := maxf(float(board_size.x), 7.0)
	var start_x := float(origin.x) + span_w * 0.54
	var pier_step := maxf(span_w * 0.22, 2.15)
	var concrete_col := Color("#7B827E")
	var deck_col := Color("#888E88")
	var vine_col := Color("#3B6135")
	var deck_y := 1.92
	for i in range(3):
		var px := start_x + float(i) * pier_step
		var pz := ridge_z - float(i) * 0.28
		var base_y: float = float(heights.get(Vector2i(int(round(px)), int(round(pz))), 0.45))
		var h := maxf(deck_y - base_y, 1.0)
		_add_box(st, Vector3(px, base_y + h * 0.5, pz), Vector3(0.52, h, 0.48), concrete_col)
		_add_box(st, Vector3(px, deck_y - 0.14, pz), Vector3(0.84, 0.22, 0.68), concrete_col.lightened(0.06))
		_add_box(st, Vector3(px + 0.14, base_y + h * 0.58, pz + 0.26), Vector3(0.22, h * 0.62, 0.10), vine_col)
	var seg_mid_x := start_x + pier_step * 0.65
	var seg_mid_z := ridge_z - 0.18
	_add_box(st, Vector3(seg_mid_x, deck_y + 0.14, seg_mid_z), Vector3(pier_step * 1.44, 0.30, 0.88), deck_col)
	_add_box(st, Vector3(seg_mid_x - 0.25, deck_y + 0.32, seg_mid_z + 0.10), Vector3(pier_step * 0.88, 0.12, 0.74), vine_col)


## 2B 废弃都市街区：三层物理边界提示（隔离墩路障 + 花岗岩路缘栏杆）+ 切尔诺贝利破败藤蔓商铺。
static func append_city_street(
	st: SurfaceTool,
	origin: Vector2i,
	board_size: Vector2i,
	floor_cells: Array[Vector2i],
	street_road_cells: Dictionary,
	south_fg: Dictionary,
	dist_map: Dictionary,
	seed_salt: int
) -> void:
	var board_cx := float(origin.x) + float(maxi(board_size.x, 1)) * 0.5 - 0.5
	var board_cz := float(origin.y) + float(maxi(board_size.y, 1)) * 0.5 - 0.5
	var dash_col := Color("#9E9266")
	var brick_palette := [Color("#6A4B42"), Color("#725B4E"), Color("#5B5B56"), Color("#63524A")]
	var plaster_col := Color("#837F74")
	var roof_dark := Color("#2B3133")
	var win_col := Color("#1E2528")
	var vine_col := Color("#3D5E36")
	var rust_col := Color("#6E4838")
	var moss_col := Color("#405B3A")

	var floor_set: Dictionary = {}
	for fc: Vector2i in floor_cells:
		floor_set[fc] = true

	# 1. 强物理边界提示：沿棋盘每一条暴露边布设路缘石、残破铁栏杆与封路混凝土隔离墩
	_append_street_boundary_barriers(st, floor_cells, floor_set, street_road_cells, seed_salt)

	# 2. 外围延伸道路褪色黄虚线与裂缝苔藓带
	for c_v: Variant in street_road_cells.keys():
		if int(street_road_cells[c_v]) != 1:
			continue
		var c: Vector2i = c_v as Vector2i
		if absf(float(c.x) - board_cx) <= 0.6 and (absi(c.y) % 2 == 0):
			_add_quad(st, Vector3(board_cx - 0.07, 0.032, float(c.y) - 0.30),
					Vector3(board_cx + 0.07, 0.032, float(c.y) - 0.30),
					Vector3(board_cx + 0.07, 0.032, float(c.y) + 0.30),
					Vector3(board_cx - 0.07, 0.032, float(c.y) + 0.30), Vector3.UP, dash_col)
		elif absf(float(c.y) - board_cz) <= 0.6 and (absi(c.x) % 2 == 0):
			_add_quad(st, Vector3(float(c.x) - 0.30, 0.032, board_cz - 0.07),
					Vector3(float(c.x) + 0.30, 0.032, board_cz - 0.07),
					Vector3(float(c.x) + 0.30, 0.032, board_cz + 0.07),
					Vector3(float(c.x) - 0.30, 0.032, board_cz + 0.07), Vector3.UP, dash_col)
		if DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2B99) < 0.36:
			_add_quad(st, Vector3(float(c.x) - 0.42, 0.036, float(c.y) - 0.24),
					Vector3(float(c.x) + 0.32, 0.036, float(c.y) - 0.18),
					Vector3(float(c.x) + 0.38, 0.036, float(c.y) + 0.26),
					Vector3(float(c.x) - 0.35, 0.036, float(c.y) + 0.20), Vector3.UP, moss_col)

	# 3. 切尔诺贝利破败残破沿街建筑（凹陷暗屋顶、剥落砖皮、碎窗洞、垂坠爬山虎、生锈空调箱）
	for c_v: Variant in dist_map.keys():
		var c: Vector2i = c_v as Vector2i
		var d_b: int = int(dist_map[c])
		if d_b < 3 or d_b > 4 or south_fg.has(c):
			continue
		if float(c.y) > board_cz + float(board_size.y) * 0.45 and d_b < 4:
			continue
		if street_road_cells.has(c) and int(street_road_cells[c]) == 1:
			continue
		if (c.x + c.y) % 2 != 0:
			continue
		var h1 := DecorPreset.hash_01(c.x * 13, c.y * 19, seed_salt ^ 0x2B55)
		if h1 > 0.78:
			continue
		var h2 := DecorPreset.hash_01(c.x * 7, c.y * 23, seed_salt ^ 0x2B56)
		var bw := 1.48 + h1 * 0.44
		var bd := 1.38 + h2 * 0.34
		var bh := 1.25 + h1 * 1.15
		var b_col: Color = brick_palette[absi(c.x * 7 + c.y * 11) % brick_palette.size()]
		var cx := float(c.x)
		var cz := float(c.y)
		# 主楼体 + 凹陷坍塌暗屋顶
		_add_box(st, Vector3(cx, bh * 0.5, cz), Vector3(bw, bh, bd), b_col)
		_add_quad(st, Vector3(cx - bw * 0.46, bh + 0.015, cz - bd * 0.46), Vector3(cx + bw * 0.46, bh + 0.015, cz - bd * 0.46),
				Vector3(cx + bw * 0.46, bh + 0.015, cz + bd * 0.46), Vector3(cx - bw * 0.46, bh + 0.015, cz + bd * 0.46), Vector3.UP, roof_dark)
		# 残破女儿墙（故意缺口）
		_add_box(st, Vector3(cx - bw * 0.20, bh + 0.11, cz + bd * 0.45), Vector3(bw * 0.58, 0.22, 0.10), plaster_col)
		_add_box(st, Vector3(cx + bw * 0.22, bh + 0.08, cz - bd * 0.45), Vector3(bw * 0.50, 0.16, 0.10), plaster_col)
		# 剥落抹灰露红砖斑块
		_add_box(st, Vector3(cx + (h2 - 0.5) * bw * 0.35, bh * 0.36, cz + bd * 0.505), Vector3(0.46, 0.38, 0.03), plaster_col)
		# 不对称碎窗与锈蚀空调外机
		_add_box(st, Vector3(cx - bw * 0.24, bh * 0.62, cz + bd * 0.51), Vector3(0.32, 0.38, 0.04), win_col)
		_add_box(st, Vector3(cx + bw * 0.24, bh * 0.56, cz + bd * 0.51), Vector3(0.28, 0.32, 0.04), win_col)
		if h2 < 0.55:
			_add_box(st, Vector3(cx - bw * 0.02, bh * 0.34, cz + bd * 0.54), Vector3(0.24, 0.18, 0.10), rust_col)
		# 屋顶与立面疯狂攀爬的绿藤
		_add_box(st, Vector3(cx + bw * 0.32, bh * 0.54, cz + bd * 0.53), Vector3(0.24, bh * 0.88, 0.07), vine_col)
		_add_box(st, Vector3(cx - bw * 0.18, bh + 0.07, cz - bd * 0.10), Vector3(bw * 0.52, 0.12, bd * 0.46), moss_col)

	# 4. 沿街歪斜破路灯杆与碎石堆
	for side_x: float in [-1.0, 1.0]:
		var lx := board_cx + side_x * (float(board_size.x) * 0.5 + 1.15)
		var lz := board_cz - 1.3
		_add_box(st, Vector3(lx, 0.85, lz), Vector3(0.10, 1.70, 0.10), rust_col)
		_add_box(st, Vector3(lx - side_x * 0.26, 1.66, lz), Vector3(0.56, 0.08, 0.10), rust_col.darkened(0.1))

	# 5. 北侧大道尽头的第 3 幕玻璃温室穹顶预告地标（覆藤破损）
	var dome_z := float(origin.y) - 3.6
	var iron_col := Color("#2C463E")
	var glass_col := Color("#6D9491")
	_add_box(st, Vector3(board_cx, 0.55, dome_z), Vector3(4.2, 1.10, 2.2), glass_col)
	_add_box(st, Vector3(board_cx, 1.16, dome_z), Vector3(4.4, 0.14, 2.4), iron_col)
	_add_box(st, Vector3(board_cx, 1.62, dome_z), Vector3(2.8, 0.80, 1.8), glass_col.lightened(0.06))
	_add_box(st, Vector3(board_cx, 2.15, dome_z), Vector3(1.5, 0.38, 1.2), glass_col.lightened(0.12))
	for rx: float in [-1.6, -0.8, 0.0, 0.8, 1.6]:
		_add_box(st, Vector3(board_cx + rx, 0.62, dome_z + 1.12), Vector3(0.10, 1.24, 0.08), iron_col)
	_add_box(st, Vector3(board_cx - 1.2, 0.92, dome_z + 1.16), Vector3(0.95, 0.72, 0.12), vine_col)
	_add_box(st, Vector3(board_cx + 1.1, 1.48, dome_z + 0.92), Vector3(0.76, 0.52, 0.12), vine_col)


## 3A 沉没地铁站：漆黑拱形隧道、工字钢梁 + 碎落顶板、锈牌与垂落藤帘。
static func append_sunken_metro(st: SurfaceTool, origin: Vector2i, board_size: Vector2i, seed_salt: int) -> void:
	var board_cx := float(origin.x) + float(maxi(board_size.x, 1)) * 0.5 - 0.5
	var wall_z := float(origin.y) - 1.35
	var arch_concrete := Color("#4C595F")
	var rust_steel := Color("#5D4539")
	var void_col := Color("#0B1115")
	var vine_col := Color("#365938")
	var rubble_col := Color("#555E61")

	var tx := board_cx + float(board_size.x) * 0.18
	_add_box(st, Vector3(tx, 1.35, wall_z - 0.35), Vector3(2.8, 1.85, 0.65), arch_concrete)
	_add_box(st, Vector3(tx, 1.28, wall_z + 0.01), Vector3(2.1, 1.50, 0.08), void_col)
	_add_box(st, Vector3(tx, 2.12, wall_z + 0.04), Vector3(2.6, 0.24, 0.18), arch_concrete.lightened(0.06))
	_add_box(st, Vector3(tx, 2.34, wall_z - 0.18), Vector3(3.1, 0.22, 0.90), arch_concrete)
	# 隧道口垂落的疯长藤帘
	_add_box(st, Vector3(tx - 0.82, 1.86, wall_z + 0.10), Vector3(0.26, 0.78, 0.08), vine_col)
	_add_box(st, Vector3(tx + 0.76, 1.94, wall_z + 0.10), Vector3(0.22, 0.58, 0.08), vine_col)

	var span_w := maxi(board_size.x, 6)
	var x := origin.x + 1
	while x < origin.x + span_w - 1:
		if absf(float(x) - tx) > 1.8:
			_add_box(st, Vector3(float(x), 1.55, wall_z + 0.18), Vector3(0.24, 1.75, 0.22), rust_steel)
			_add_box(st, Vector3(float(x), 2.38, wall_z + 0.02), Vector3(0.28, 0.18, 0.72), rust_steel.lightened(0.08))
			if absi(x) % 2 == 0:
				_add_box(st, Vector3(float(x) + 0.08, 1.20, wall_z + 0.30), Vector3(0.20, 0.65, 0.08), vine_col)
		x += 3
	_add_box(st, Vector3(board_cx, 2.58, wall_z + 0.12), Vector3(float(span_w) + 1.0, 0.14, 0.18), rust_steel)

	# 外围高台上的塌落混凝土顶板、外露钢筋与废弃检票亭残骸
	for i in range(10):
		var h1 := DecorPreset.hash_01(i * 13, 3, seed_salt ^ 0x3A01)
		var side := -1.0 if (i % 2 == 0) else 1.0
		var rx := board_cx + side * (float(span_w) * 0.5 + 1.4 + h1 * 2.2)
		var rz := float(origin.y) + h1 * float(maxi(board_size.y, 6)) - 0.8
		_add_box(st, Vector3(rx, 1.22, rz), Vector3(0.95 + h1 * 0.55, 0.32, 0.82), rubble_col)
		_add_box(st, Vector3(rx + 0.25, 1.38, rz - 0.18), Vector3(0.45, 0.16, 0.38), vine_col)
		if i < 4:
			_add_box(st, Vector3(rx + 0.42, 1.34, rz), Vector3(0.55, 0.06, 0.06), rust_steel)


## 3B 坍塌玻璃温室：墨绿铁艺玻璃墙骨、倒塌拱肋、碎玻璃与第 4 幕洁白地下入口预告。
static func append_glass_conservatory(st: SurfaceTool, origin: Vector2i, board_size: Vector2i, seed_salt: int) -> void:
	var board_cx := float(origin.x) + float(maxi(board_size.x, 1)) * 0.5 - 0.5
	var wall_z := float(origin.y) - 2.1
	var iron_col := Color("#2B483E")
	var glass_col := Color("#6D9B98")
	var vine_col := Color("#395E38")
	var brick_col := Color("#7C4D40")
	var archive_white := Color("#C2CDCE")
	var archive_door := Color("#233238")
	var span_w := float(maxi(board_size.x, 6))

	for side: float in [-1.0, 1.0]:
		var sx := board_cx + side * (span_w * 0.34)
		_add_box(st, Vector3(sx, 1.32, wall_z), Vector3(span_w * 0.36, 1.28, 0.18), glass_col)
		_add_box(st, Vector3(sx, 1.98, wall_z), Vector3(span_w * 0.38, 0.12, 0.24), iron_col)
		_add_box(st, Vector3(sx, 0.72, wall_z), Vector3(span_w * 0.38, 0.16, 0.26), iron_col)
		for k in range(-1, 2):
			_add_box(st, Vector3(sx + float(k) * (span_w * 0.11), 1.34, wall_z + 0.08), Vector3(0.09, 1.32, 0.10), iron_col)
		_add_box(st, Vector3(sx + side * 0.35, 1.62, wall_z + 0.15), Vector3(0.68, 0.52, 0.10), vine_col)
		_add_box(st, Vector3(sx - side * 0.42, 1.12, wall_z + 0.14), Vector3(0.42, 0.74, 0.08), vine_col)

	# 东西两侧塌落扭曲的温室铁艺拱肋与破红砖花坛
	for i in range(6):
		var side := -1.0 if (i % 2 == 0) else 1.0
		var h1 := DecorPreset.hash_01(i * 11, 5, seed_salt ^ 0x3B02)
		var rx := board_cx + side * (span_w * 0.5 + 1.8 + h1 * 1.6)
		var rz := float(origin.y) + 0.8 + float(i) * 1.15
		_add_box(st, Vector3(rx, 1.18, rz), Vector3(1.15, 0.24, 0.92), brick_col)
		_add_box(st, Vector3(rx, 1.32, rz), Vector3(0.88, 0.16, 0.68), vine_col)
		_add_box(st, Vector3(rx + side * 0.22, 1.48, rz + 0.32), Vector3(0.95, 0.08, 0.08), iron_col)
		_add_quad(st, Vector3(rx - 0.52, 1.12, rz - 0.58), Vector3(rx - 0.22, 1.12, rz - 0.64),
				Vector3(rx - 0.18, 1.12, rz - 0.38), Vector3(rx - 0.48, 1.12, rz - 0.34), Vector3.UP, Color("#8CC2C0"))

	var ex := board_cx
	_add_box(st, Vector3(ex, 1.30, wall_z - 0.10), Vector3(2.2, 1.28, 0.65), archive_white)
	_add_box(st, Vector3(ex, 1.98, wall_z + 0.05), Vector3(2.4, 0.18, 0.85), archive_white.darkened(0.08))
	_add_box(st, Vector3(ex, 1.18, wall_z + 0.24), Vector3(1.22, 0.98, 0.06), archive_door)
	_add_box(st, Vector3(ex - 0.76, 1.20, wall_z + 0.25), Vector3(0.08, 0.24, 0.04), Color("#45D8E8"))
	_add_box(st, Vector3(ex + 0.76, 1.20, wall_z + 0.25), Vector3(0.08, 0.24, 0.04), Color("#45D8E8"))
	_add_box(st, Vector3(ex - 0.92, 1.72, wall_z + 0.36), Vector3(0.55, 0.48, 0.08), vine_col)

	var dx := board_cx + span_w * 0.46
	var dz := wall_z - 1.5
	_add_box(st, Vector3(dx, 1.95, dz), Vector3(2.6, 0.95, 1.6), glass_col.darkened(0.08))
	_add_box(st, Vector3(dx, 2.48, dz), Vector3(1.6, 0.42, 1.1), glass_col)


## 4A 地下档案厅：建筑解剖剖面风 + 荒废数十年的盘根、塌落吊顶板与倾倒机柜。
static func append_archive_hall(st: SurfaceTool, origin: Vector2i, board_size: Vector2i, seed_salt: int) -> void:
	var board_cx := float(origin.x) + float(maxi(board_size.x, 1)) * 0.5 - 0.5
	var wall_z := float(origin.y) - 1.35
	var span_w := float(maxi(board_size.x, 6))
	var panel_col := Color("#BEC7C7")
	var strip_col := Color("#53C8DA")
	var win_frame := Color("#535F65")
	var win_glass := Color("#2B444E")
	var rock_col := Color("#4D4035")
	var root_col := Color("#3E4B35")
	var cable_col := Color("#262D32")

	_add_box(st, Vector3(board_cx, 1.48, wall_z - 0.16), Vector3(span_w + 1.8, 1.05, 0.28), panel_col)
	_add_box(st, Vector3(board_cx, 1.96, wall_z + 0.01), Vector3(span_w + 1.6, 0.07, 0.06), strip_col)
	for side: float in [-1.0, 1.0]:
		var wx := board_cx + side * (span_w * 0.30)
		_add_box(st, Vector3(wx, 1.46, wall_z + 0.01), Vector3(1.9, 0.62, 0.08), win_frame)
		_add_box(st, Vector3(wx, 1.46, wall_z + 0.05), Vector3(1.66, 0.44, 0.04), win_glass)
		# 从墙缝钻出的老根与垂落线缆
		_add_box(st, Vector3(wx + side * 0.92, 1.42, wall_z + 0.08), Vector3(0.24, 0.86, 0.10), root_col)
		_add_box(st, Vector3(wx - side * 0.65, 1.72, wall_z + 0.09), Vector3(0.06, 0.56, 0.06), cable_col)

	for i in range(10):
		var rx := float(origin.x) - 1.5 + float(i) * (span_w + 3.0) / 9.0
		var h_r := DecorPreset.hash_01(i * 17, origin.y, seed_salt ^ 0x4A01)
		var rz := wall_z - 1.35 - h_r * 0.85
		var rh := 1.05 + h_r * 0.72
		_add_box(st, Vector3(rx, 1.2 + rh * 0.5, rz), Vector3(1.35 + h_r * 0.65, rh, 1.05), rock_col.darkened(h_r * 0.14))

	# 外围高台散落的跌落白色吊顶板与暗绿苔斑
	for i in range(8):
		var side := -1.0 if (i % 2 == 0) else 1.0
		var h1 := DecorPreset.hash_01(i * 19, 7, seed_salt ^ 0x4A21)
		var px := board_cx + side * (span_w * 0.5 + 1.4 + h1 * 1.8)
		var pz := float(origin.y) + h1 * float(maxi(board_size.y, 6)) - 0.5
		_add_box(st, Vector3(px, 1.30, pz), Vector3(0.86, 0.12, 0.72), panel_col.darkened(0.08))
		_add_box(st, Vector3(px + 0.18, 1.36, pz + 0.12), Vector3(0.38, 0.10, 0.34), root_col)


## 为 2B / 3A / 3B / 4A 外围生成 1 DrawCall 疯长低矮灌木蕨草簇（绝不挡南侧可走格）。
static func build_overgrown_foliage(
	container: Node3D,
	act_id: int,
	theme_id: String,
	heights: Dictionary,
	dist_map: Dictionary,
	south_fg: Dictionary,
	skip_cells: Dictionary,
	scenery_mat: Material,
	seed_salt: int
) -> int:
	if act_id == 1:
		return 0
	var density := 0.24
	var min_d := 1
	var palette: Array[Color] = [Color("#435E3A"), Color("#526E44"), Color("#364D34")]
	match theme_id:
		SceneTheme3D.THEME_CITY_STREET:
			density = 0.40; min_d = 1
			palette = [Color("#4D6E42"), Color("#5D804D"), Color("#3F5D3A")]
		SceneTheme3D.THEME_GLASS_CONSERVATORY:
			density = 0.44; min_d = 1
			palette = [Color("#426946"), Color("#537E52"), Color("#36593D")]
		SceneTheme3D.THEME_SUNKEN_METRO:
			density = 0.28; min_d = 2
			palette = [Color("#3E5D46"), Color("#4C6E52"), Color("#344F3E")]
		SceneTheme3D.THEME_ARCHIVE_HALL:
			density = 0.14; min_d = 2
			palette = [Color("#425A3C"), Color("#516B46"), Color("#374C33")]

	var items: Array[Dictionary] = []
	for c_v: Variant in heights.keys():
		var c: Vector2i = c_v as Vector2i
		if skip_cells.has(c):
			continue
		var d_b: int = int(dist_map.get(c, 5))
		if d_b < min_d or d_b > 5:
			continue
		if south_fg.has(c) and d_b <= 1:
			continue
		var cluster := DecorPreset.fbm_value_2d(float(c.x) * 0.45, float(c.y) * 0.45, seed_salt ^ 0xC105)
		var r := DecorPreset.hash_01(c.x * 11, c.y * 17, seed_salt ^ 0xF011)
		# 让灌木自然簇生于墙脚/碎石带/树旁，而非均匀散点
		if cluster < 0.38 or r >= density:
			continue
		var h: float = float(heights[c])
		var jx := (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xF012) - 0.5) * 0.48
		var jz := (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xF013) - 0.5) * 0.48
		var sc := (0.64 + r * 0.58) if south_fg.has(c) else (0.76 + r * 0.72)
		items.append({
			"pos": Vector3(float(c.x) + jx, h - 0.02, float(c.y) + jz),
			"yaw": r * TAU,
			"scale": Vector3(sc, sc * (0.62 if south_fg.has(c) else 0.88), sc),
			"color": palette[absi(c.x * 3 + c.y * 7) % palette.size()],
		})
	if items.is_empty():
		return 0

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _build_bush_clump_mesh()
	mm.instance_count = items.size()
	for i in range(items.size()):
		var it: Dictionary = items[i]
		mm.set_instance_transform(i, Transform3D(Basis.from_euler(Vector3(0.0, float(it["yaw"]), 0.0)).scaled(it["scale"]), it["pos"]))
		mm.set_instance_color(i, it["color"])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "OvergrownFoliageMMI"
	mmi.multimesh = mm
	mmi.material_override = scenery_mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	container.add_child(mmi)
	return items.size()


## 2B 强物理边界层：公路口放斜置混凝土隔离墩/警示路障，人行道放花岗岩路缘石与残破铁栏。
static func _append_street_boundary_barriers(
	st: SurfaceTool,
	floor_cells: Array[Vector2i],
	floor_set: Dictionary,
	street_road_cells: Dictionary,
	seed_salt: int
) -> void:
	var curb_col := Color("#4B4E4B")
	var barrier_col := Color("#8B8D86")
	var hazard_col := Color("#A85B40")
	var rail_col := Color("#4E4239")
	var weed_col := Color("#415D38")

	var dirs := [
		{"d": Vector2i.UP,    "rot": 0.0,      "h_mul": 1.0},
		{"d": Vector2i.DOWN,  "rot": 0.0,      "h_mul": 0.62},
		{"d": Vector2i.LEFT,  "rot": PI * 0.5, "h_mul": 0.92},
		{"d": Vector2i.RIGHT, "rot": PI * 0.5, "h_mul": 0.92},
	]
	for fc: Vector2i in floor_cells:
		for info: Dictionary in dirs:
			var dv: Vector2i = info["d"]
			var nc := fc + dv
			if floor_set.has(nc):
				continue
			var is_road_exit := (int(street_road_cells.get(nc, 0)) == 1)
			var h_mul: float = float(info["h_mul"])
			var cx := float(fc.x) + float(dv.x) * 0.64
			var cz := float(fc.y) + float(dv.y) * 0.64
			var r := DecorPreset.hash_01(nc.x * 7, nc.y * 13, seed_salt ^ 0xB412)
			var horizontal := (dv.y != 0)
			if is_road_exit:
				# 公路断口：混凝土泽西隔离墩 + 暗橙警示横条（明确告知不可走出边界！）
				var bw := 0.84 if horizontal else 0.24
				var bd := 0.24 if horizontal else 0.84
				var bh := 0.36 * h_mul
				_add_box(st, Vector3(cx, 0.03 + bh * 0.5, cz), Vector3(bw, bh, bd), barrier_col)
				_add_box(st, Vector3(cx, 0.03 + bh * 0.84, cz), Vector3(bw * 0.88, 0.08, bd * 0.92), hazard_col)
				if r < 0.65:
					_add_box(st, Vector3(cx + float(dv.x) * 0.14, 0.12, cz + float(dv.y) * 0.14), Vector3(0.32, 0.18, 0.30), weed_col)
			else:
				# 人行道外沿：连续暗灰花岗岩路缘石 + 间歇残破生锈栏杆立柱与丛草
				var cw := 1.02 if horizontal else 0.18
				var cd := 0.18 if horizontal else 1.02
				var ch := 0.16 * h_mul
				_add_box(st, Vector3(cx, 0.03 + ch * 0.5, cz), Vector3(cw, ch, cd), curb_col)
				if r < 0.52:
					var px := float(fc.x) + float(dv.x) * 0.64
					var pz := float(fc.y) + float(dv.y) * 0.64
					_add_box(st, Vector3(px, 0.03 + 0.34 * h_mul * 0.5, pz), Vector3(0.08, 0.34 * h_mul, 0.08), rail_col)
					if r < 0.26:
						_add_box(st, Vector3(px, 0.03 + 0.26 * h_mul, pz), Vector3(0.76 if horizontal else 0.06, 0.05, 0.06 if horizontal else 0.76), rail_col)
				if r > 0.58:
					_add_box(st, Vector3(cx + float(dv.x) * 0.14, 0.10, cz + float(dv.y) * 0.14), Vector3(0.36, 0.16, 0.32), weed_col)


## 手绘低多边形有机灌木/蕨草簇（3 枚交错压扁多面体叶冠 + UV2 平滑描边法线）。
static func _build_bush_clump_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_leaf_dome(st, Vector3(0.0, 0.14, 0.0), Vector3(0.32, 0.22, 0.28), 6, Color(1.0, 1.0, 0.94, 1.0), Color(0.70, 0.78, 0.68, 1.0))
	_add_leaf_dome(st, Vector3(-0.20, 0.10, 0.11), Vector3(0.22, 0.16, 0.21), 5, Color(0.90, 0.96, 0.86, 1.0), Color(0.64, 0.72, 0.64, 1.0))
	_add_leaf_dome(st, Vector3(0.19, 0.11, -0.09), Vector3(0.24, 0.18, 0.20), 5, Color(0.95, 1.0, 0.90, 1.0), Color(0.66, 0.74, 0.66, 1.0))
	var mesh := st.commit()
	return Board3DAssembler._bake_mesh_uv2_smooth_normals(mesh, true)


static func _add_leaf_dome(st: SurfaceTool, center: Vector3, radii: Vector3, segs: int, top_col: Color, bot_col: Color) -> void:
	var apex := center + Vector3(0.0, radii.y, 0.0)
	var mid_y := center.y + radii.y * 0.18
	var bot_y := center.y - radii.y * 0.55
	var mid_col := bot_col.lerp(top_col, 0.68)
	for i in range(segs):
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var wob0 := 0.88 + 0.20 * sin(a0 * 3.0 + center.x * 5.0)
		var wob1 := 0.88 + 0.20 * sin(a1 * 3.0 + center.x * 5.0)
		var m0 := Vector3(center.x + cos(a0) * radii.x * wob0, mid_y, center.z + sin(a0) * radii.z * wob0)
		var m1 := Vector3(center.x + cos(a1) * radii.x * wob1, mid_y, center.z + sin(a1) * radii.z * wob1)
		var b0 := Vector3(center.x + cos(a0) * radii.x * 0.68, bot_y, center.z + sin(a0) * radii.z * 0.68)
		var b1 := Vector3(center.x + cos(a1) * radii.x * 0.68, bot_y, center.z + sin(a1) * radii.z * 0.68)
		var p1 := m1
		var p2 := m0
		var n_top := (m0 - apex).cross(m1 - apex).normalized()
		if n_top.y < 0.0:
			n_top = -n_top
		# Godot 4 默认顺时针 (CW) 为正面：(p2 - apex) × (p1 - apex) 与外法线同向
		if (p2 - apex).cross(p1 - apex).dot(n_top) < 0.0:
			p1 = m0
			p2 = m1
		st.set_color(top_col); st.set_normal(n_top); st.set_uv(Vector2(0.5, 0.0)); st.add_vertex(apex)
		st.set_color(mid_col); st.set_normal(n_top); st.set_uv(Vector2(1.0, 0.6)); st.add_vertex(p1)
		st.set_color(mid_col); st.set_normal(n_top); st.set_uv(Vector2(0.0, 0.6)); st.add_vertex(p2)
		var n_side := ((m0 + m1) * 0.5 - center).normalized()
		_add_quad(st, m0, m1, b1, b0, n_side, mid_col.lerp(bot_col, 0.40))


static func _add_box(st: SurfaceTool, center: Vector3, size: Vector3, col: Color) -> void:
	var h := size * 0.5
	var x0 := center.x - h.x; var x1 := center.x + h.x
	var y0 := center.y - h.y; var y1 := center.y + h.y
	var z0 := center.z - h.z; var z1 := center.z + h.z
	_add_quad(st, Vector3(x0, y1, z0), Vector3(x1, y1, z0), Vector3(x1, y1, z1), Vector3(x0, y1, z1), Vector3.UP, col)
	var side := col.darkened(0.14)
	_add_quad(st, Vector3(x0, y1, z1), Vector3(x1, y1, z1), Vector3(x1, y0, z1), Vector3(x0, y0, z1), Vector3.BACK, side)
	_add_quad(st, Vector3(x1, y1, z0), Vector3(x0, y1, z0), Vector3(x0, y0, z0), Vector3(x1, y0, z0), Vector3.FORWARD, side)
	_add_quad(st, Vector3(x0, y1, z0), Vector3(x0, y1, z1), Vector3(x0, y0, z1), Vector3(x0, y0, z0), Vector3.LEFT, side)
	_add_quad(st, Vector3(x1, y1, z1), Vector3(x1, y1, z0), Vector3(x1, y0, z0), Vector3(x1, y0, z1), Vector3.RIGHT, side)


static func _add_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, out_n: Vector3, col: Color) -> void:
	var n := out_n.normalized()
	var pb := b
	var pd := d
	if (c - a).cross(pb - a).dot(n) < 0.0:
		pb = d
		pd = b
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(0, 0)); st.add_vertex(a)
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(1, 0)); st.add_vertex(pb)
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(1, 1)); st.add_vertex(c)
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(0, 0)); st.add_vertex(a)
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(1, 1)); st.add_vertex(c)
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(0, 1)); st.add_vertex(pd)
