class_name LevelCatalog
extends RefCounted
## ============================================================================
## LevelCatalog — 手工关卡目录扫描与章节查询（从 GameManager 拆分）
## ----------------------------------------------------------------------------
## 负责：扫描 Scenes/Levels/Level_*.tscn（兼容导出 .remap，排除模板），
##       提取 id / name / path / decor_seed_code / act_id / node_role / prereq_level_ids，
##       提供按章筛选、教学/手工 ID 列表与同章下一关解析。
## 不负责：场景切换、存档判定、UI 展示或玩法规则。
## ============================================================================

const LEVELS_DIR := "res://Scenes/Levels"

var _cached_levels: Array[Dictionary] = []
var _cache_valid := false


func invalidate() -> void:
	_cached_levels.clear()
	_cache_valid = false


func list_levels(force_refresh: bool = false) -> Array[Dictionary]:
	if _cache_valid and not force_refresh:
		return _duplicate_entries(_cached_levels)
	var out: Array[Dictionary] = []
	var dir := DirAccess.open(LEVELS_DIR)
	if dir == null:
		return out
	dir.list_dir_begin()
	var fname := dir.get_next()
	while fname != "":
		if not dir.current_is_dir():
			var scene_name := fname.trim_suffix(".remap")
			if scene_name.begins_with("Level_") and scene_name.ends_with(".tscn") \
					and scene_name != "LevelTemplate.tscn":
				var path := LEVELS_DIR.path_join(scene_name)
				var entry := _read_level_entry(path, scene_name)
				if not entry.is_empty():
					out.append(entry)
		fname = dir.get_next()
	dir.list_dir_end()
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["id"]) < int(b["id"]))
	_cached_levels = out
	_cache_valid = true
	return _duplicate_entries(_cached_levels)


func list_levels_in_chapter(act_id: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for entry: Dictionary in list_levels():
		if int(entry["act_id"]) == act_id:
			out.append(entry)
	return out


func handmade_level_ids_in_chapter(act_id: int) -> Array[int]:
	var out: Array[int] = []
	for entry: Dictionary in list_levels_in_chapter(act_id):
		var lid := int(entry["id"])
		if lid > 0:
			out.append(lid)
	return out


func tutorial_level_ids_in_chapter(act_id: int) -> Array[int]:
	var out: Array[int] = []
	for entry: Dictionary in list_levels_in_chapter(act_id):
		if str(entry["node_role"]) == "main_tutorial":
			var lid := int(entry["id"])
			if lid > 0:
				out.append(lid)
	return out


func find_entry_by_path(scene_path: String) -> Dictionary:
	for entry: Dictionary in list_levels():
		if str(entry["path"]) == scene_path:
			return entry
	return {}


## 同章内的下一关场景路径；若为本章最后一关或未找到则返回空串。
func find_next_in_chapter(scene_path: String) -> String:
	var cur := find_entry_by_path(scene_path)
	if cur.is_empty():
		return ""
	var chapter_levels := list_levels_in_chapter(int(cur["act_id"]))
	for i in chapter_levels.size():
		if str(chapter_levels[i]["path"]) == scene_path:
			if i < chapter_levels.size() - 1:
				return str(chapter_levels[i + 1]["path"])
			return ""
	return ""


func _read_level_entry(path: String, scene_name: String) -> Dictionary:
	var ps := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if ps == null:
		return {}
	var root := ps.instantiate()
	var id := int(root.get("level_id")) if root.get("level_id") != null else 0
	var display_name := str(root.get("level_name")) if root.get("level_name") != null else ""
	var decor_code := str(root.get("decor_seed_code")) if root.get("decor_seed_code") != null else ""
	var raw_act: Variant = root.get("act_id")
	var act_id := clampi(int(raw_act), 1, 4) if raw_act != null else 1
	var raw_role: Variant = root.get("node_role")
	var node_role := str(raw_role) if raw_role != null and not str(raw_role).is_empty() else "branch"
	var prereqs: Array[int] = []
	var raw_prereqs: Variant = root.get("prereq_level_ids")
	if raw_prereqs is Array:
		for item: Variant in (raw_prereqs as Array):
			var pid := int(item)
			if pid > 0 and not prereqs.has(pid):
				prereqs.append(pid)
	root.free()
	if display_name.is_empty():
		display_name = scene_name.get_basename().trim_prefix("Level_")
	return {
		"id": id,
		"name": display_name,
		"path": path,
		"decor_seed_code": decor_code,
		"act_id": act_id,
		"node_role": node_role,
		"prereq_level_ids": prereqs,
	}


static func _duplicate_entries(src: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for entry: Dictionary in src:
		var copy := entry.duplicate()
		var prereqs: Array[int] = []
		if entry.has("prereq_level_ids"):
			prereqs.assign(entry["prereq_level_ids"])
		copy["prereq_level_ids"] = prereqs
		out.append(copy)
	return out
