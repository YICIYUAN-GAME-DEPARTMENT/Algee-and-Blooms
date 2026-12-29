class_name EditorLevelDoc
extends RefCounted
## ============================================================================
## EditorLevelDoc — 可视化关卡编辑器纯数据模型、Undo/Redo 与 .tscn 双向 I/O
## ----------------------------------------------------------------------------
## 职责：
##   · 完整承载 Level.gd 全部自定义 @export 属性、3 层蓝图格集与 7 类实体；
##   · 提供深拷贝撤销/重做栈（80 步）；
##   · 双向读写标准 Scenes/Levels/Level_*.tscn（保留原 uid、不展平嵌套预制体）；
##   · 实时导出 LevelSpecAdapter 供一键求解、3D 实时预览与无损试玩共用。
## ============================================================================

const LEVELS_DIR := "res://Scenes/Levels"
const TS_GROUND := preload("res://Art/Editor/EditorGround.tres")
const TS_OBSTACLE := preload("res://Art/Editor/EditorObstacle.tres")
const TS_WILTING := preload("res://Art/Editor/EditorWilting.tres")
const LEVEL_SCRIPT := preload("res://Scripts/Systems/Level.gd")
const HUD_SCENE := preload("res://Scenes/UI/LevelHUD.tscn")
const SPAWN_SCENE := preload("res://Scenes/Entities/PlayerSpawn.tscn")
const GOAL_SCENE := preload("res://Scenes/Entities/Goal.tscn")
const FOOD_SCENE := preload("res://Scenes/Entities/Food.tscn")
const MECH_SCENE := preload("res://Scenes/Entities/Mechanism.tscn")
const A1_SCENE := preload("res://Scenes/Entities/TriggeredBloomPair.tscn")
const KEY_SCENE := preload("res://Scenes/Entities/Key.tscn")
const DOOR_SCENE := preload("res://Scenes/Entities/Door.tscn")

const MAX_UNDO := 80
const SCENE_THEMES: Array[String] = [
	"auto", "forest_glade", "forest_creek", "overpass_deck", "city_street",
	"sunken_metro", "glass_conservatory", "archive_hall", "core_sanctuary",
]
const NODE_ROLES: Array[String] = ["main_tutorial", "branch", "finale"]

# ── Level.gd 全部自定义导出字段 ──
var scene_path := ""
var file_slug := "Custom"
var is_new_unsaved := true
var dirty := false

var level_id := 11
var level_name := "新关卡"
var map_size := Vector2i(16, 12)
var act_id := 1
var scene_theme := "auto"
var node_role := "branch"
var prereq_level_ids: Array[int] = []
var decor_seed_code := ""

var initial_max_len_override := 0
var food_len_gain_override := 0
var mechanism_max_level_override := 0
var growth_step_interval_override := 0

var story_start := ""
var story_win := ""
var story_fail := ""

# ── 网格层（Vector2i -> true）──
var ground: Dictionary = {}
var obstacles: Dictionary = {}
var wilting: Dictionary = {}

# ── 实体列表 ──
var has_spawn := false
var spawn_cell := Vector2i(1, 3)
var has_goal := false
var goal_cell := Vector2i(8, 3)
var foods: Array[Vector2i] = []
var mechanisms: Array[Dictionary] = [] # {cell: Vector2i, initial_level: int}
var triggered_blooms: Array[Dictionary] = [] # {pad_cell, target_cell, bloom_level, pair_color}
var keys: Array[Dictionary] = [] # {cell, key_id, custom_color}
var doors: Array[Dictionary] = [] # {cell, key_id, required_count, custom_color}

var _undo_stack: Array[Dictionary] = []
var _redo_stack: Array[Dictionary] = []
var last_auto_fixed_obstacles := 0


static func suggest_next_level_id() -> int:
	var max_id := 0
	for path: String in list_level_paths():
		var fn := path.get_file()
		var parts := fn.split("_")
		if parts.size() >= 2 and parts[1].is_valid_int():
			max_id = maxi(max_id, int(parts[1]))
	return max_id + 1


static func list_level_paths() -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(LEVELS_DIR)
	if dir == null:
		return out
	dir.list_dir_begin()
	var fn := dir.get_next()
	while fn != "":
		if not dir.current_is_dir() and fn.begins_with("Level_") and fn.ends_with(".tscn") and fn != "LevelTemplate.tscn":
			out.append(LEVELS_DIR.path_join(fn))
		fn = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


static func list_dialogue_paths() -> Array[String]:
	var out: Array[String] = [""]
	var dir := DirAccess.open("res://Resources/Dialogue")
	if dir == null:
		return out
	dir.list_dir_begin()
	var fn := dir.get_next()
	while fn != "":
		if not dir.current_is_dir() and fn.begins_with("Story_") and fn.ends_with(".json"):
			out.append("res://Resources/Dialogue/".path_join(fn))
		fn = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


static func sanitize_slug(raw: String) -> String:
	var clean := ""
	for i in range(raw.length()):
		var ch := raw.substr(i, 1)
		if (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch == "_" or ch == "-" or ch == "&":
			clean += ch
	return clean if not clean.is_empty() else "Custom"


static func build_scene_path_in(dir_path: String, id: int, slug: String) -> String:
	return "%s/Level_%02d_%s.tscn" % [dir_path, maxi(id, 1), sanitize_slug(slug)]


static func build_scene_path(id: int, slug: String) -> String:
	return build_scene_path_in(LEVELS_DIR, id, slug)


func reset_new_blank(suggested_id: int = -1) -> void:
	_undo_stack.clear()
	_redo_stack.clear()
	level_id = suggested_id if suggested_id > 0 else suggest_next_level_id()
	level_name = "新关卡"
	file_slug = "Custom"
	scene_path = ""
	is_new_unsaved = true
	dirty = false
	map_size = Vector2i(10, 7)
	act_id = 1
	scene_theme = "auto"
	node_role = "branch"
	prereq_level_ids.clear()
	decor_seed_code = "LEVEL_%02d" % level_id
	initial_max_len_override = 10
	food_len_gain_override = 0
	mechanism_max_level_override = 0
	growth_step_interval_override = 0
	story_start = ""
	story_win = ""
	story_fail = ""
	ground.clear()
	obstacles.clear()
	wilting.clear()
	for y in range(7):
		for x in range(10):
			ground[Vector2i(x, y)] = true
	has_spawn = true
	spawn_cell = Vector2i(1, 3)
	has_goal = true
	goal_cell = Vector2i(8, 3)
	foods.clear()
	mechanisms.clear()
	triggered_blooms.clear()
	keys.clear()
	doors.clear()


func snapshot() -> Dictionary:
	return {
		"ground": ground.duplicate(true),
		"obstacles": obstacles.duplicate(true),
		"wilting": wilting.duplicate(true),
		"has_spawn": has_spawn,
		"spawn_cell": spawn_cell,
		"has_goal": has_goal,
		"goal_cell": goal_cell,
		"foods": foods.duplicate(),
		"mechanisms": mechanisms.duplicate(true),
		"triggered_blooms": triggered_blooms.duplicate(true),
		"keys": keys.duplicate(true),
		"doors": doors.duplicate(true),
	}


func restore_snapshot(s: Dictionary) -> void:
	ground = (s["ground"] as Dictionary).duplicate(true)
	obstacles = (s["obstacles"] as Dictionary).duplicate(true)
	wilting = (s["wilting"] as Dictionary).duplicate(true)
	has_spawn = bool(s["has_spawn"])
	spawn_cell = s["spawn_cell"]
	has_goal = bool(s["has_goal"])
	goal_cell = s["goal_cell"]
	foods.assign(s["foods"])
	mechanisms = (s["mechanisms"] as Array).duplicate(true)
	triggered_blooms = (s["triggered_blooms"] as Array).duplicate(true)
	keys = (s["keys"] as Array).duplicate(true)
	doors = (s["doors"] as Array).duplicate(true)


func push_undo() -> void:
	_undo_stack.append(snapshot())
	if _undo_stack.size() > MAX_UNDO:
		_undo_stack.pop_front()
	_redo_stack.clear()
	dirty = true


func can_undo() -> bool:
	return not _undo_stack.is_empty()


func can_redo() -> bool:
	return not _redo_stack.is_empty()


func undo() -> bool:
	if _undo_stack.is_empty():
		return false
	_redo_stack.append(snapshot())
	restore_snapshot(_undo_stack.pop_back())
	dirty = true
	return true


func redo() -> bool:
	if _redo_stack.is_empty():
		return false
	_undo_stack.append(snapshot())
	restore_snapshot(_redo_stack.pop_back())
	dirty = true
	return true


func enforce_obstacle_ground_invariant() -> int:
	var fixed := 0
	for k: Variant in obstacles.keys():
		var c := k as Vector2i
		if not ground.has(c):
			ground[c] = true
			fixed += 1
		if wilting.has(c):
			wilting.erase(c)
	return fixed


func describe_cell_terrain(cell: Vector2i) -> String:
	var has_g := ground.has(cell)
	var has_o := obstacles.has(cell)
	var has_w := wilting.has(cell)
	if has_o:
		return "障碍 (含底板)" if has_g else "障碍 (无底板·将补齐)"
	if has_g and has_w:
		return "地板 + 凋谢花 B"
	if has_g:
		return "地板"
	if has_w:
		return "凋谢花 B"
	return "空"


func list_entities_at_cell(cell: Vector2i) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if has_spawn and spawn_cell == cell:
		out.append({"type": "spawn", "index": 0, "label": "出生点 (S)"})
	if has_goal and goal_cell == cell:
		out.append({"type": "goal", "index": 0, "label": "终点 (E)"})
	for i in range(doors.size()):
		var dd: Dictionary = doors[i]
		if dd["cell"] == cell:
			var req := int(dd.get("required_count", 1))
			var req_txt := "ALL" if req <= 0 else ("×%d" % req)
			out.append({"type": "door", "index": i, "label": "门 D (#%d · %s)" % [int(dd.get("key_id", 0)), req_txt]})
	for i in range(keys.size()):
		var kd: Dictionary = keys[i]
		if kd["cell"] == cell:
			out.append({"type": "key", "index": i, "label": "钥匙 K (#%d)" % int(kd.get("key_id", 0))})
	for i in range(triggered_blooms.size()):
		var td: Dictionary = triggered_blooms[i]
		var lv := int(td.get("bloom_level", 1))
		if td["pad_cell"] == cell:
			out.append({"type": "a1", "index": i, "part": "pad", "label": "触发对 A1 · 触发垫 (lv=%d)" % lv})
		if td["target_cell"] == cell:
			out.append({"type": "a1", "index": i, "part": "target", "label": "触发对 A1 · 落点 (lv=%d)" % lv})
	for i in range(mechanisms.size()):
		var md: Dictionary = mechanisms[i]
		if md["cell"] == cell:
			out.append({"type": "mech", "index": i, "label": "粉花核心 (lv=%d)" % int(md.get("initial_level", 0))})
	for i in range(foods.size()):
		if foods[i] == cell:
			out.append({"type": "food", "index": i, "label": "花瓣 (+L)"})
	return out


func load_from_tscn(path: String) -> String:
	var ps := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if ps == null:
		return "无法加载场景：%s" % path
	var root := ps.instantiate()
	if root == null:
		return "无法实例化场景：%s" % path

	_undo_stack.clear()
	_redo_stack.clear()
	scene_path = path
	is_new_unsaved = false
	dirty = false

	var base := path.get_file().get_basename()
	var parts := base.split("_", true, 2)
	file_slug = parts[2] if parts.size() >= 3 else "Custom"

	level_id = int(root.get("level_id"))
	level_name = str(root.get("level_name"))
	map_size = root.get("map_size")
	act_id = clampi(int(root.get("act_id")), 1, 4)
	scene_theme = str(root.get("scene_theme"))
	if scene_theme.is_empty():
		scene_theme = "auto"
	node_role = str(root.get("node_role"))
	if node_role not in NODE_ROLES:
		node_role = "branch"
	prereq_level_ids.clear()
	var raw_pre: Variant = root.get("prereq_level_ids")
	if raw_pre is Array:
		for pid: Variant in raw_pre:
			prereq_level_ids.append(int(pid))
	decor_seed_code = str(root.get("decor_seed_code"))
	initial_max_len_override = int(root.get("initial_max_len_override"))
	food_len_gain_override = int(root.get("food_len_gain_override"))
	mechanism_max_level_override = int(root.get("mechanism_max_level_override"))
	growth_step_interval_override = int(root.get("growth_step_interval_override"))
	story_start = str(root.get("story_start"))
	story_win = str(root.get("story_win"))
	story_fail = str(root.get("story_fail"))

	ground.clear()
	obstacles.clear()
	wilting.clear()
	var g_layer := root.get_node_or_null("World/Ground") as TileMapLayer
	if g_layer != null:
		for c: Vector2i in g_layer.get_used_cells():
			ground[c] = true
	var o_layer := root.get_node_or_null("World/Obstacles") as TileMapLayer
	if o_layer != null:
		for c: Vector2i in o_layer.get_used_cells():
			obstacles[c] = true
	var w_layer := root.get_node_or_null("World/WiltingBlooms") as TileMapLayer
	if w_layer != null:
		for c: Vector2i in w_layer.get_used_cells():
			wilting[c] = true

	has_spawn = false
	has_goal = false
	foods.clear()
	mechanisms.clear()
	triggered_blooms.clear()
	keys.clear()
	doors.clear()
	var er := root.get_node_or_null("World/EntityRoot")
	if er != null:
		for ch: Node in er.get_children():
			if ch is PlayerSpawn:
				has_spawn = true; spawn_cell = ch.cell
			elif ch is Goal:
				has_goal = true; goal_cell = ch.cell
			elif ch is Food:
				foods.append(ch.cell)
			elif ch is Mechanism:
				mechanisms.append({"cell": ch.cell, "initial_level": ch.initial_level})
			elif ch is TriggeredBloomPair:
				triggered_blooms.append({
					"pad_cell": ch.pad_cell,
					"target_cell": ch.target_cell,
					"bloom_level": ch.bloom_level,
					"pair_color": ch.pair_color,
				})
			elif ch is KeyEntity:
				keys.append({"cell": ch.cell, "key_id": ch.key_id, "custom_color": ch.custom_color})
			elif ch is DoorEntity:
				doors.append({
					"cell": ch.cell,
					"key_id": ch.key_id,
					"required_count": ch.required_count,
					"custom_color": ch.custom_color,
				})
	root.free()
	last_auto_fixed_obstacles = enforce_obstacle_ground_invariant()
	if last_auto_fixed_obstacles > 0:
		dirty = true
	return ""


func save_to_tscn(target_path: String, preserve_uid_from: String = "") -> String:
	if not has_spawn or not has_goal:
		return "关卡必须至少包含一个出生点 (S) 和一个终点 (E)！"
	enforce_obstacle_ground_invariant()
	var uid_source := preserve_uid_from if (not preserve_uid_from.is_empty() and FileAccess.file_exists(preserve_uid_from)) else target_path
	var orig_uid := _extract_header_uid(uid_source) if FileAccess.file_exists(uid_source) else ""

	var root := Node2D.new()
	root.name = "Level"
	root.set_script(LEVEL_SCRIPT)
	root.set("level_id", level_id)
	root.set("level_name", level_name)
	root.set("map_size", map_size)
	root.set("act_id", act_id)
	root.set("scene_theme", scene_theme)
	root.set("node_role", node_role)
	root.set("prereq_level_ids", prereq_level_ids.duplicate())
	root.set("decor_seed_code", decor_seed_code)
	root.set("initial_max_len_override", initial_max_len_override)
	root.set("food_len_gain_override", food_len_gain_override)
	root.set("mechanism_max_level_override", mechanism_max_level_override)
	root.set("growth_step_interval_override", growth_step_interval_override)
	root.set("story_start", story_start)
	root.set("story_win", story_win)
	root.set("story_fail", story_fail)

	var world := Node2D.new()
	world.name = "World"
	root.add_child(world)
	world.owner = root

	var g_layer := TileMapLayer.new()
	g_layer.name = "Ground"
	g_layer.tile_set = TS_GROUND
	for c_v: Variant in ground.keys():
		g_layer.set_cell(c_v as Vector2i, 0, Vector2i.ZERO)
	world.add_child(g_layer)
	g_layer.owner = root

	var o_layer := TileMapLayer.new()
	o_layer.name = "Obstacles"
	o_layer.tile_set = TS_OBSTACLE
	for c_v: Variant in obstacles.keys():
		o_layer.set_cell(c_v as Vector2i, 0, Vector2i.ZERO)
	world.add_child(o_layer)
	o_layer.owner = root

	var w_layer := TileMapLayer.new()
	w_layer.name = "WiltingBlooms"
	w_layer.tile_set = TS_WILTING
	for c_v: Variant in wilting.keys():
		w_layer.set_cell(c_v as Vector2i, 0, Vector2i.ZERO)
	world.add_child(w_layer)
	w_layer.owner = root

	var er := Node2D.new()
	er.name = "EntityRoot"
	world.add_child(er)
	er.owner = root

	var sp := SPAWN_SCENE.instantiate() as PlayerSpawn
	sp.name = "PlayerSpawn"
	sp.cell = spawn_cell
	sp.position = GridMetrics.cell_center(spawn_cell)
	er.add_child(sp); sp.owner = root

	var gl := GOAL_SCENE.instantiate() as Goal
	gl.name = "Goal"
	gl.cell = goal_cell
	gl.position = GridMetrics.cell_center(goal_cell)
	er.add_child(gl); gl.owner = root

	for i in range(foods.size()):
		var fn := FOOD_SCENE.instantiate() as Food
		fn.name = "Food_%d" % (i + 1)
		fn.cell = foods[i]
		fn.position = GridMetrics.cell_center(foods[i])
		er.add_child(fn); fn.owner = root

	for i in range(mechanisms.size()):
		var md: Dictionary = mechanisms[i]
		var mc: Vector2i = md["cell"]
		var mn := MECH_SCENE.instantiate() as Mechanism
		mn.name = "Mechanism_%d" % (i + 1)
		mn.cell = mc
		mn.position = GridMetrics.cell_center(mc)
		mn.initial_level = int(md.get("initial_level", 0))
		er.add_child(mn); mn.owner = root

	for i in range(triggered_blooms.size()):
		var td: Dictionary = triggered_blooms[i]
		var tn := A1_SCENE.instantiate() as TriggeredBloomPair
		tn.name = "TriggeredBloomPair_%d" % (i + 1)
		tn.pad_cell = td["pad_cell"]
		tn.target_cell = td["target_cell"]
		tn.bloom_level = int(td.get("bloom_level", 1))
		tn.pair_color = td.get("pair_color", Color(0.95, 0.56, 0.32, 1.0))
		er.add_child(tn); tn.owner = root

	for i in range(keys.size()):
		var kd: Dictionary = keys[i]
		var kc: Vector2i = kd["cell"]
		var kn := KEY_SCENE.instantiate() as KeyEntity
		kn.name = "Key_%d" % (i + 1)
		kn.cell = kc
		kn.position = GridMetrics.cell_center(kc)
		kn.key_id = int(kd.get("key_id", 0))
		kn.custom_color = kd.get("custom_color", Color(0, 0, 0, 0))
		er.add_child(kn); kn.owner = root

	for i in range(doors.size()):
		var dd: Dictionary = doors[i]
		var dc: Vector2i = dd["cell"]
		var dn := DOOR_SCENE.instantiate() as DoorEntity
		dn.name = "Door_%d" % (i + 1)
		dn.cell = dc
		dn.position = GridMetrics.cell_center(dc)
		dn.key_id = int(dd.get("key_id", 0))
		dn.required_count = int(dd.get("required_count", 1))
		dn.custom_color = dd.get("custom_color", Color(0, 0, 0, 0))
		er.add_child(dn); dn.owner = root

	var hud := HUD_SCENE.instantiate()
	hud.name = "LevelHUD"
	root.add_child(hud); hud.owner = root

	var ps := PackedScene.new()
	var err := ps.pack(root)
	if err != OK:
		root.free()
		return "打包场景失败（err=%d）" % err
	err = ResourceSaver.save(ps, target_path)
	root.free()
	if err != OK:
		return "保存场景失败（err=%d）" % err
	_restore_header_uid(target_path, orig_uid)

	scene_path = target_path
	is_new_unsaved = false
	dirty = false
	if GameManager != null and GameManager._catalog != null:
		GameManager._catalog.invalidate()
	return ""


func compute_bounds() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for k: Variant in ground.keys():
		cells.append(k as Vector2i)
	for k: Variant in obstacles.keys():
		cells.append(k as Vector2i)
	for k: Variant in wilting.keys():
		cells.append(k as Vector2i)
	if has_spawn:
		cells.append(spawn_cell)
	if has_goal:
		cells.append(goal_cell)
	for f: Vector2i in foods:
		cells.append(f)
	for m: Dictionary in mechanisms:
		cells.append(m["cell"])
	for tb: Dictionary in triggered_blooms:
		cells.append(tb["pad_cell"]); cells.append(tb["target_cell"])
	for kd: Dictionary in keys:
		cells.append(kd["cell"])
	for dd: Dictionary in doors:
		cells.append(dd["cell"])
	if cells.is_empty():
		return [Vector2i.ZERO, map_size]
	var min_c := cells[0]
	var max_c := cells[0]
	for c: Vector2i in cells:
		min_c = Vector2i(mini(min_c.x, c.x), mini(min_c.y, c.y))
		max_c = Vector2i(maxi(max_c.x, c.x), maxi(max_c.y, c.y))
	return [min_c, max_c - min_c + Vector2i.ONE]


func to_level_spec(balance: Balance) -> LevelSpecAdapter:
	if not has_spawn or not has_goal:
		return null
	enforce_obstacle_ground_invariant()
	var bounds := compute_bounds()
	var grid := GridSystem.new()
	grid.setup(bounds[0], bounds[1])
	var floor_arr: Array[Vector2i] = []
	for k: Variant in ground.keys():
		floor_arr.append(k as Vector2i)
	grid.set_floor_cells(floor_arr)
	for k: Variant in obstacles.keys():
		grid.add_obstacle(k as Vector2i)
	grid.goal_cell = goal_cell

	var m_centers: Array[Vector2i] = []
	var m_levels: Array[int] = []
	for md: Dictionary in mechanisms:
		m_centers.append(md["cell"])
		m_levels.append(int(md.get("initial_level", 0)))
	var w_cells: Array[Vector2i] = []
	for k: Variant in wilting.keys():
		w_cells.append(k as Vector2i)
	var tb_specs: Array = []
	for td: Dictionary in triggered_blooms:
		tb_specs.append({"trigger": td["pad_cell"], "center": td["target_cell"], "level": int(td.get("bloom_level", 1))})
	var k_specs: Array = []
	for kd: Dictionary in keys:
		k_specs.append({"cell": kd["cell"], "key_id": int(kd.get("key_id", 0))})
	var d_specs: Array = []
	for dd: Dictionary in doors:
		d_specs.append({"cell": dd["cell"], "key_id": int(dd.get("key_id", 0)), "required_count": int(dd.get("required_count", 1))})

	var cap := balance.mechanism_max_level if mechanism_max_level_override <= 0 else mechanism_max_level_override
	var init_l := balance.initial_max_len if initial_max_len_override <= 0 else initial_max_len_override
	var interval := balance.growth_step_interval if growth_step_interval_override <= 0 else growth_step_interval_override
	var gain := balance.food_len_gain if food_len_gain_override <= 0 else food_len_gain_override
	return LevelSpecAdapter.from_handmade(level_id, level_name, grid, spawn_cell, goal_cell,
			foods, m_centers, m_levels, init_l, interval, gain, cap, w_cells, tb_specs, k_specs, d_specs)


static func _extract_header_uid(path: String) -> String:
	var txt := FileAccess.get_file_as_string(path)
	var first_line := txt.split("\n", true, 1)[0]
	var rx := RegEx.new()
	rx.compile('uid="([^"]+)"')
	var m := rx.search(first_line)
	return m.get_string(1) if m != null else ""


static func _restore_header_uid(path: String, orig_uid: String) -> void:
	if orig_uid.is_empty():
		return
	var txt := FileAccess.get_file_as_string(path)
	var nl := txt.find("\n")
	if nl < 0:
		return
	var first := txt.substr(0, nl)
	var rest := txt.substr(nl)
	if first.contains("uid="):
		var rx := RegEx.new()
		rx.compile('uid="[^"]+"')
		first = rx.sub(first, 'uid="%s"' % orig_uid)
	else:
		first = first.trim_suffix("]") + ' uid="%s"]' % orig_uid
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(first + rest)
		f.close()
