extends Node
## 永久表现快照回归（headless）：固定关卡 / 幕次 / 装饰种子后，校验确定性的
## 盘面与装饰布局。只比对"可观察表现数据"（节点结构+布局属性、瓦片格、装饰运行时
## 快照、规则派生布局），不比对粒子随机数、Tween 中间帧或绝对对象 ID。
##
## 运行：godot --headless --fixed-fps 60 --path . res://tests/core/PresentationSnapshotTests.tscn
## 有意更新基线时在末尾加 -- --update-snapshots（会自动改写 tests/fixtures/presentation_snapshots.json）。
## 本测试不写 user 存档：GameManager.automation_run=true 且所有关卡的故事文本置空。

const FIXTURE_PATH := "res://tests/fixtures/presentation_snapshots.json"
const SNAPSHOT_SCHEMA := 1
const LEVEL_SCENES := [
	"res://Scenes/Levels/Level_01_move.tscn",
	"res://Scenes/Levels/Level_02_petals.tscn",
	"res://Scenes/Levels/Level_03_obstacles.tscn",
	"res://Scenes/Levels/Level_04_GrowingFlowers.tscn",
	"res://Scenes/Levels/Level_05_CounterIt.tscn",
	"res://Scenes/Levels/Level_06_ForbiddenGrowth.tscn",
	"res://Scenes/Levels/Level_07_RingRoad.tscn",
]
## 额外固定（场景, act_id, decor_seed_code）变体：覆盖 2/3/4 幕 + 数字种子与 LOW_PROPS 特殊规则。
const SEED_VARIANTS := [
	{"name": "level_01_act2_seed_424242", "scene": 0, "act_id": 2, "decor_seed_code": "424242"},
	{"name": "level_04_act3_seed_195948557", "scene": 3, "act_id": 3, "decor_seed_code": "195948557"},
	{"name": "level_05_act4_low_props", "scene": 4, "act_id": 4, "decor_seed_code": "LOW_PROPS"},
	{"name": "level_07_act4_fn_seed", "scene": 6, "act_id": 4, "decor_seed_code": "SNAP_2026"},
]
const TILE_LAYER_NAMES := ["Ground", "Obstacles", "MechanismCells", "PlayerCells", "MechRangeLayer", "MechNextLayer"]

var _checks := 0
var _failures: Array[String] = []


func _ready() -> void:
	var gm := get_node("/root/GameManager")
	gm.automation_run = true
	var actual: Dictionary = _build_actual_snapshots()
	var update := "--update-snapshots" in OS.get_cmdline_user_args()
	if update:
		_write_fixture(actual)
		if _failures.is_empty():
			_checks += (actual["cases"] as Dictionary).size()
	else:
		_compare_with_fixture(actual)
	await get_tree().process_frame
	await get_tree().process_frame
	print("=== PresentationSnapshotTests: %d checks passed, %d failed ===" % [_checks, _failures.size()])
	for line: String in _failures:
		printerr("FAIL " + line)
	get_tree().quit(0 if _failures.is_empty() else 1)


func _write_fixture(data: Dictionary) -> void:
	var file := FileAccess.open(FIXTURE_PATH, FileAccess.WRITE)
	if file == null:
		_failures.append("无法写入快照文件 %s" % FIXTURE_PATH)
		return
	file.store_string(JSON.stringify(data, "\t", true, true) + "\n")
	file.close()
	print("[presentation] 已更新快照 %s（%d 个用例）" % [FIXTURE_PATH, (data["cases"] as Dictionary).size()])


func _compare_with_fixture(actual: Dictionary) -> void:
	var text := FileAccess.get_file_as_string(FIXTURE_PATH)
	if text.is_empty():
		_failures.append("快照文件缺失或为空: %s；使用 -- --update-snapshots 生成" % FIXTURE_PATH)
		return
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		_failures.append("快照文件不是 JSON 字典: %s" % FIXTURE_PATH)
		return
	var expected := parsed as Dictionary
	if int(expected.get("schema", -1)) != SNAPSHOT_SCHEMA:
		_failures.append("快照 schema 不匹配: expected=%s actual=%d" % [str(expected.get("schema", null)), SNAPSHOT_SCHEMA])
		return
	_diff("", expected, actual)
	if _failures.is_empty():
		_checks += (actual["cases"] as Dictionary).size()


func _diff(path: String, expected: Variant, actual: Variant) -> void:
	if expected is Dictionary and actual is Dictionary:
		var exp_dict := expected as Dictionary
		var act_dict := actual as Dictionary
		for key: Variant in exp_dict.keys():
			var next := str(key) if path.is_empty() else "%s.%s" % [path, str(key)]
			if not act_dict.has(key):
				_failures.append("缺字段 %s" % next)
				continue
			_diff(next, exp_dict[key], act_dict[key])
		for key: Variant in act_dict.keys():
			if not exp_dict.has(key):
				_failures.append("多字段 %s" % (str(key) if path.is_empty() else "%s.%s" % [path, str(key)]))
		return
	if expected is Array and actual is Array:
		var exp_arr := expected as Array
		var act_arr := actual as Array
		if exp_arr.size() != act_arr.size():
			_failures.append("%s 长度不一致: expected=%d actual=%d" % [path, exp_arr.size(), act_arr.size()])
			return
		for i: int in range(exp_arr.size()):
			_diff("%s[%d]" % [path, i], exp_arr[i], act_arr[i])
		return
	if not _scalar_equal(expected, actual):
		_failures.append("%s: expected=%s actual=%s" % [path, JSON.stringify(expected), JSON.stringify(actual)])


func _scalar_equal(a: Variant, b: Variant) -> bool:
	if a == null or b == null:
		return a == null and b == null
	if (a is int or a is float) and (b is int or b is float):
		return absf(float(a) - float(b)) < 1e-9
	return str(a) == str(b)


func _build_actual_snapshots() -> Dictionary:
	var cases: Dictionary = {}
	for i: int in range(LEVEL_SCENES.size()):
		var base_path: String = str(LEVEL_SCENES[i])
		var default_id := _file_stem(base_path)
		cases[default_id] = _snapshot_instance(base_path, 1, "")
	for variant: Dictionary in SEED_VARIANTS:
		var vname := str(variant["name"])
		cases[vname] = _snapshot_instance(LEVEL_SCENES[int(variant["scene"])], int(variant["act_id"]), str(variant["decor_seed_code"]))
	return {"schema": SNAPSHOT_SCHEMA, "cases": cases}


func _file_stem(path: String) -> String:
	return path.get_file().get_basename()


func _snapshot_instance(scene_path: String, act_override: int, seed_code: String) -> Dictionary:
	var packed := load(scene_path) as PackedScene
	if packed == null:
		_failures.append("无法加载关卡场景 %s" % scene_path)
		return {}
	var level: Variant = packed.instantiate()
	level.story_start = ""
	level.story_win = ""
	level.story_fail = ""
	level.act_id = act_override
	if not seed_code.is_empty():
		level.decor_seed_code = seed_code
	add_child(level)
	var world := level.get_node("World") as Node2D
	var decorator: LevelDecorator = level._decorator
	var seed_info: Dictionary = LevelDecorator.resolve_decor_seed(level.decor_seed_code,
			level.level_id * 1009 + level.act_id * 97)
	var stage_theme := ""
	if level._stage3d != null:
		stage_theme = str(level._stage3d.get_scene_theme())
	var snap := {
		"scene": scene_path,
		"level_id": int(level.level_id),
		"act_id": int(level.act_id),
		"decor_seed_code": str(level.decor_seed_code),
		"seed_salt": int(seed_info["seed"]),
		"special_rules": _canonical(seed_info["rules"]),
		"stage3d_theme": stage_theme,
		"board": {
			"origin": _xy(level._board_origin),
			"size": _xy(level._board_size),
			"floor_count": (level.grid.floor_cells as Dictionary).size(),
			"obstacle_count": (level.grid.obstacles as Dictionary).size(),
		},
		"state": _state_snapshot(level),
		"views": _views_snapshot(level, world, decorator),
	}
	remove_child(level)
	level.queue_free()
	return snap


func _state_snapshot(level: Variant) -> Dictionary:
	var claimed: Array = level.state.get_claimed_cells()
	var claimed_rows: Array = []
	for c: Variant in claimed:
		claimed_rows.append(_xy(c))
	claimed_rows.sort_custom(_xy_less)
	var foods: Array = []
	for f: Variant in level._initial_food_cells:
		foods.append(_xy(f))
	foods.sort_custom(_xy_less)
	var mechs: Array = []
	for m: Variant in level._mechanisms:
		mechs.append(_xy(m.cell))
	mechs.sort_custom(_xy_less)
	return {
		"steps": int(level.steps),
		"max_len": int(level.max_len),
		"trail": _xy_array(level.state.trail),
		"head": _xy(level.state.head),
		"goal": _xy(level.state.goal_cell),
		"foods_initial": foods,
		"mech_centers": mechs,
		"claimed_cells": claimed_rows,
		"finished": bool(level.finished),
		"_failed": bool(level._failed),
		"_story_active": bool(level._story_active),
	}


func _views_snapshot(level: Variant, world: Node2D, decorator: LevelDecorator) -> Dictionary:
	var layers: Dictionary = {}
	for layer_name: String in TILE_LAYER_NAMES:
		var layer := world.get_node_or_null(layer_name) as TileMapLayer
		if layer == null:
			layers[layer_name] = {"present": false}
			continue
		var rows := _tile_rows(layer)
		layers[layer_name] = {"present": true, "count": rows.size(), "digest": _sha(rows)}
	var decal_dir: Dictionary = {}
	var prop_dir: Dictionary = {}
	for item: Dictionary in decorator.decal_placements:
		decal_dir[str(item.get("cell", ""))] = item
	for item: Dictionary in decorator.matched_prop_slots:
		prop_dir[str(item.get("origin_cell", ""))] = item
	var deco := {
		"grass_splat_active": bool(decorator.grass_splat_active),
		"props_only_obstacles_active": bool(decorator.props_only_obstacles_active),
		"outskirt_rim_count": int(decorator.outskirt_rim_count),
		"path_blend_cell_count": decorator.path_blend_cells.size(),
		"path_blend_cells_digest": _sha(decorator.path_blend_cells),
		"decal_placement_count": decorator.decal_placements.size(),
		"decal_placements_digest": _sha(decorator.decal_placements),
		"matched_prop_slot_count": decorator.matched_prop_slots.size(),
		"matched_prop_slots_digest": _sha(decorator.matched_prop_slots),
	}
	_category_counts.clear()
	_tally_node_classes(level)
	return {
		"head": _sprite_summary(level._head_sprite),
		"tail": _sprite_summary(level._tail_sprite),
		"hud_visible": bool(level._hud.visible),
		"node_count": _count_nodes(level),
		"world_node_digest": _sha(_node_signature(world)),
		"node_class_counts": _category_counts.duplicate(),
		"layers": layers,
		"decorator": deco,
	}


func _count_nodes(node: Node) -> int:
	var n := 1
	for child: Node in node.get_children():
		n += _count_nodes(child)
	return n


var _category_counts: Dictionary = {}


func _tally_node_classes(node: Node) -> void:
	var cls: String = node.get_class()
	_category_counts[cls] = int(_category_counts.get(cls, 0)) + 1
	for child: Node in node.get_children():
		_tally_node_classes(child)


func _sprite_summary(sprite: Sprite2D) -> Dictionary:
	if sprite == null:
		return {"present": false}
	return {
		"present": true,
		"visible": bool(sprite.visible),
		"position": _vec(sprite.position),
		"frame_coords": [int(sprite.frame_coords.x), int(sprite.frame_coords.y)],
		"flip_h": bool(sprite.flip_h),
		"z_index": int(sprite.z_index),
	}


func _tile_rows(layer: TileMapLayer) -> Array:
	var cells: Array = layer.get_used_cells()
	cells.sort_custom(_cell_sort_less)
	var rows: Array = []
	for c: Vector2i in cells:
		var atlas: Vector2i = layer.get_cell_atlas_coords(c)
		rows.append([c.x, c.y, int(layer.get_cell_source_id(c)), atlas.x, atlas.y, int(layer.get_cell_alternative_tile(c))])
	return rows


func _node_signature(node: Node) -> String:
	var parts: Array[String] = [
		"name=" + _normal_name(node.name),
		"class=" + node.get_class(),
		"child_count=%d" % node.get_child_count(),
	]
	if node is CanvasLayer:
		parts.append("layer=%d" % (node as CanvasLayer).layer)
	if node is Node2D:
		var n2 := node as Node2D
		parts.append("pos=" + _vec(n2.position))
		parts.append("rot=" + _float_text(n2.rotation))
		parts.append("scale=" + _vec(n2.scale))
		parts.append("skew=" + _float_text(n2.skew))
		parts.append("z_index=%d" % n2.z_index)
		parts.append("z_as_relative=%s" % str(n2.z_as_relative))
		parts.append("y_sort_enabled=%s" % str(n2.y_sort_enabled))
	if node is CanvasItem:
		var ci := node as CanvasItem
		parts.append("visible=%s" % str(ci.visible))
		parts.append("modulate=" + ci.modulate.to_html(true))
		parts.append("self_modulate=" + ci.self_modulate.to_html(true))
		parts.append("show_behind_parent=%s" % str(ci.show_behind_parent))
		parts.append("light_mask=%d" % ci.light_mask)
		parts.append("material=" + _resource_key(ci.material))
	if node is Sprite2D:
		var sp := node as Sprite2D
		parts.append("texture=" + _texture_key(sp.texture))
		parts.append("offset=" + _vec(sp.offset))
		parts.append("flip_h=%s flip_v=%s" % [str(sp.flip_h), str(sp.flip_v)])
		parts.append("region_enabled=%s region_rect=%s" % [str(sp.region_enabled), str(sp.region_rect)])
		parts.append("hframes=%d vframes=%d frame=%d" % [sp.hframes, sp.vframes, sp.frame])
	if node is TileMapLayer:
		var layer := node as TileMapLayer
		parts.append("tile_set=" + _resource_key(layer.tile_set))
		var rows := _tile_rows(layer)
		parts.append("tiles_digest=" + _sha(rows))
	if node is Label:
		parts.append("text=" + (node as Label).text)
	if node is CPUParticles2D:
		var particles := node as CPUParticles2D
		parts.append("amount=%d lifetime=%s emitting=%s" % [particles.amount, _float_text(particles.lifetime), str(particles.emitting)])
		parts.append("pos=" + _vec(particles.position) + " z=" + str(particles.z_index))
	var child_sigs: Array[String] = []
	for child: Node in node.get_children():
		child_sigs.append(_node_signature(child))
	parts.append("kids=[" + "|".join(child_sigs) + "]")
	return "(" + "|".join(parts) + ")"


func _normal_name(name: StringName) -> String:
	var text := str(name)
	if text.begins_with("@"):
		return "@auto"
	return text


func _resource_key(res: Resource) -> String:
	if res == null:
		return "null"
	if res is ShaderMaterial:
		var shader := (res as ShaderMaterial).shader
		if shader != null:
			return "ShaderMaterial:" + _resource_key(shader)
	var path := res.resource_path
	if not path.is_empty():
		return path
	if res is Texture2D:
		return _texture_key(res as Texture2D)
	return "<generated:%s>" % res.get_class()


func _texture_key(tex: Texture2D) -> String:
	if tex == null:
		return "null"
	if not tex.resource_path.is_empty():
		return "res:" + tex.resource_path
	var img := tex.get_image()
	if img == null:
		return "<generated:%s>" % tex.get_class()
	return "img:%d:%d:%d:%s" % [img.get_width(), img.get_height(), img.get_format(), img.get_data().hex_encode().sha256_text()]


func _xy(v: Variant) -> Array:
	var c := v as Vector2i
	return [c.x, c.y]


func _vec(v: Vector2) -> String:
	return "(%s, %s)" % [_float_text(v.x), _float_text(v.y)]


func _float_text(v: float) -> String:
	return "%.4f" % v


func _xy_array(arr: Array) -> Array:
	var out: Array = []
	for v: Variant in arr:
		out.append(_xy(v))
	return out


func _xy_less(a: Variant, b: Variant) -> bool:
	var av := a as Array
	var bv := b as Array
	if int(av[0]) != int(bv[0]):
		return int(av[0]) < int(bv[0])
	return int(av[1]) < int(bv[1])


func _cell_sort_less(a: Vector2i, b: Vector2i) -> bool:
	if a.x != b.x:
		return a.x < b.x
	return a.y < b.y


func _sha(value: Variant) -> String:
	return JSON.stringify(_canonical(value), "", true, true).sha256_text()


func _canonical(value: Variant) -> Variant:
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING:
			return value
		TYPE_STRING_NAME:
			return str(value)
		TYPE_VECTOR2:
			var v2 := value as Vector2
			return [_float_text(v2.x), _float_text(v2.y)]
		TYPE_VECTOR2I:
			return _xy(value)
		TYPE_COLOR:
			var col := value as Color
			return _float_text(col.r) + "," + _float_text(col.g) + "," + _float_text(col.b) + "," + _float_text(col.a)
		TYPE_RECT2:
			var rect := value as Rect2
			return [_float_text(rect.position.x), _float_text(rect.position.y), _float_text(rect.size.x), _float_text(rect.size.y)]
		TYPE_ARRAY, TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_STRING_ARRAY, TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_VECTOR3_ARRAY, TYPE_PACKED_COLOR_ARRAY:
			var out: Array = []
			for item: Variant in value:
				out.append(_canonical(item))
			return out
		TYPE_DICTIONARY:
			var src := value as Dictionary
			var keys: Array = []
			for k: Variant in src.keys():
				keys.append(str(k))
			keys.sort()
			var out_dict: Dictionary = {}
			for k: Variant in src.keys():
				out_dict[str(k)] = _canonical(src[k])
			return out_dict
		TYPE_OBJECT:
			if value == null:
				return null
			if value is Resource:
				return {"$resource": _resource_key(value as Resource)}
			if value is Node:
				return {"$node": str((value as Node).get_path())}
			return {"$object": (value as Object).get_class()}
		TYPE_VECTOR3:
			var v3 := value as Vector3
			return [_float_text(v3.x), _float_text(v3.y), _float_text(v3.z)]
		_:
			return var_to_str(value)
