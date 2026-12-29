class_name EditorLevelCatalogOps
extends RefCounted
## ============================================================================
## EditorLevelCatalogOps — 关卡目录体检、冲突检测、顺延插入与批量修复编排
## ----------------------------------------------------------------------------
## 职责：
##   · 使用 CACHE_MODE_IGNORE 扫描关卡目录，检测 4 类手工/编辑冲突：
##       duplicate_id / duplicate_file_num / id_mismatch / bad_format
##   · 生成纯数据变更计划（不改磁盘）：顺延插入、互换编号、批量冲突修复；
##   · 两阶段临时中转重命名 + 精准文本 patch 根节点 level_id / prereq_level_ids
##     （100% 保留每个文件原 uid、decor_seed_code 与所有子节点 UID）；
##   · 对被回归测试硬编码引用的关卡文件名给出提示。
## 不负责：任何 UI 节点创建或画布交互。
## ============================================================================

const FILENAME_REGEX := "^Level_(\\d{2,})_([A-Za-z0-9_\\-&]+)\\.tscn$"

const TEST_REFS := {
	"Level_01_move.tscn": ["CoreTests.cs", "LevelFlowTests.gd", "PresentationSnapshotTests.gd", "Stage3DFoundationTests.gd"],
	"Level_02_petals.tscn": ["CoreTests.cs", "LevelFlowTests.gd", "PresentationSnapshotTests.gd"],
	"Level_03_obstacles.tscn": ["CoreTests.cs", "LevelFlowTests.gd", "PresentationSnapshotTests.gd"],
	"Level_04_GrowingFlowers.tscn": ["CoreTests.cs", "LevelFlowTests.gd", "PresentationSnapshotTests.gd"],
	"Level_05_CounterIt.tscn": ["CoreTests.cs", "LevelFlowTests.gd", "PresentationSnapshotTests.gd"],
	"Level_06_ForbiddenGrowth.tscn": ["CoreTests.AnchorRegression.cs", "PresentationSnapshotTests.gd"],
	"Level_07_RingRoad.tscn": ["CoreTests.AnchorRegression.cs", "PresentationSnapshotTests.gd"],
	"Level_08_NewBloomButWilting.tscn": ["Stage3DFoundationTests.gd"],
	"Level_09_TriggeredBloomPair.tscn": ["Stage3DFoundationTests.gd"],
	"Level_10_Door&Keys.tscn": ["Stage3DFoundationTests.gd"],
}


static func scan_levels(dir_path: String = EditorLevelDoc.LEVELS_DIR) -> Dictionary:
	var entries: Array[Dictionary] = []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return {"entries": entries, "conflicts": [], "next_free_id": 1}

	var rx := RegEx.new()
	rx.compile(FILENAME_REGEX)

	dir.list_dir_begin()
	var fn := dir.get_next()
	while fn != "":
		if not dir.current_is_dir() and fn.begins_with("Level_") and fn.ends_with(".tscn") and fn != "LevelTemplate.tscn":
			var full_path := dir_path.path_join(fn)
			var m := rx.search(fn)
			var format_ok := (m != null)
			var file_num := int(m.get_string(1)) if m != null else -1
			var file_slug := m.get_string(2) if m != null else _fallback_slug_from_name(fn)
			var meta := _read_scene_meta(full_path)
			entries.append({
				"path": full_path,
				"file_name": fn,
				"format_ok": format_ok,
				"file_num": file_num,
				"file_slug": file_slug,
				"level_id": int(meta.get("level_id", 0)),
				"level_name": str(meta.get("level_name", "")),
				"act_id": int(meta.get("act_id", 1)),
				"prereq_level_ids": meta.get("prereq_level_ids", []),
				"decor_seed_code": str(meta.get("decor_seed_code", "")),
				"entity_count": int(meta.get("entity_count", 0)),
				"mtime": FileAccess.get_modified_time(full_path),
			})
		fn = dir.get_next()
	dir.list_dir_end()

	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ia := int(a["level_id"])
		var ib := int(b["level_id"])
		if ia != ib:
			return ia < ib
		return str(a["file_name"]) < str(b["file_name"])
	)

	var conflicts: Array[Dictionary] = []
	var by_id: Dictionary = {}
	var by_fnum: Dictionary = {}
	for e: Dictionary in entries:
		var lid := int(e["level_id"])
		if not by_id.has(lid):
			by_id[lid] = []
		(by_id[lid] as Array).append(e)
		var fnum := int(e["file_num"])
		if fnum > 0:
			if not by_fnum.has(fnum):
				by_fnum[fnum] = []
			(by_fnum[fnum] as Array).append(e)
		if not bool(e["format_ok"]):
			conflicts.append({
				"kind": "bad_format",
				"severity": "warn",
				"message": "命名不规范：%s（应为 Level_00_Suffix.tscn）" % str(e["file_name"]),
				"paths": [str(e["path"])],
				"level_id": lid,
				"file_num": fnum,
			})
		elif fnum > 0 and fnum != lid:
			conflicts.append({
				"kind": "id_mismatch",
				"severity": "warn",
				"message": "编号错位：%s 文件序号=%02d，但场景内 level_id=%d" % [str(e["file_name"]), fnum, lid],
				"paths": [str(e["path"])],
				"level_id": lid,
				"file_num": fnum,
			})

	for lid_k: Variant in by_id.keys():
		var group: Array = by_id[lid_k]
		if group.size() > 1:
			var names: Array[String] = []
			var paths: Array[String] = []
			for ge: Dictionary in group:
				names.append(str(ge["file_name"]))
				paths.append(str(ge["path"]))
			conflicts.append({
				"kind": "duplicate_id",
				"severity": "error",
				"message": "重复 level_id=%d：%s" % [int(lid_k), ", ".join(names)],
				"paths": paths,
				"level_id": int(lid_k),
				"file_num": -1,
			})

	for fn_k: Variant in by_fnum.keys():
		var group: Array = by_fnum[fn_k]
		if group.size() > 1:
			var names: Array[String] = []
			var paths: Array[String] = []
			for ge: Dictionary in group:
				names.append(str(ge["file_name"]))
				paths.append(str(ge["path"]))
			conflicts.append({
				"kind": "duplicate_file_num",
				"severity": "error",
				"message": "重复文件序号=%02d：%s" % [int(fn_k), ", ".join(names)],
				"paths": paths,
				"level_id": -1,
				"file_num": int(fn_k),
			})

	return {
		"entries": entries,
		"conflicts": conflicts,
		"next_free_id": suggest_free_id(entries),
	}


static func suggest_free_id(entries: Array) -> int:
	var max_v := 0
	for e: Dictionary in entries:
		max_v = maxi(max_v, int(e.get("level_id", 0)))
		max_v = maxi(max_v, int(e.get("file_num", 0)))
	return max_v + 1


static func check_save_conflict(
	current_path: String,
	old_id: int,
	target_id: int,
	target_slug: String,
	dir_path: String = EditorLevelDoc.LEVELS_DIR
) -> Dictionary:
	var scan := scan_levels(dir_path)
	var entries: Array[Dictionary] = scan["entries"]
	var target_path := EditorLevelDoc.build_scene_path_in(dir_path, target_id, target_slug)
	var colliding: Array[Dictionary] = []
	for e: Dictionary in entries:
		var ep := str(e["path"])
		if not current_path.is_empty() and ep == current_path:
			continue
		if int(e["level_id"]) == target_id or int(e["file_num"]) == target_id or ep == target_path:
			colliding.append(e)
	var can_swap := false
	var swap_target: Dictionary = {}
	if not current_path.is_empty() and old_id > 0 and colliding.size() == 1:
		var ce: Dictionary = colliding[0]
		if int(ce["level_id"]) != old_id and int(ce["level_id"]) > 0:
			can_swap = true
			swap_target = ce
	var affected_names: Array[String] = []
	if not current_path.is_empty() and current_path != target_path:
		affected_names.append(current_path.get_file())
	for ce: Dictionary in colliding:
		affected_names.append(str(ce["file_name"]))
	return {
		"has_conflict": not colliding.is_empty(),
		"target_path": target_path,
		"colliding": colliding,
		"entries": entries,
		"suggested_free_id": int(scan["next_free_id"]),
		"can_swap": can_swap,
		"swap_target": swap_target,
		"affected_tests": collect_affected_tests(affected_names),
	}


static func plan_shift_insert(
	entries: Array,
	current_path: String,
	old_id: int,
	target_id: int,
	target_slug: String,
	dir_path: String = EditorLevelDoc.LEVELS_DIR
) -> Dictionary:
	var renames: Array[Dictionary] = []
	var id_map: Dictionary = {}
	var is_existing := (not current_path.is_empty() and old_id > 0)
	var summary: Array[String] = []
	var test_files: Array[String] = []

	for e: Dictionary in entries:
		var ep := str(e["path"])
		if is_existing and ep == current_path:
			continue
		var lid := int(e["level_id"])
		var new_id := lid
		if not is_existing or old_id == target_id:
			if lid >= target_id or int(e["file_num"]) >= target_id:
				new_id = maxi(lid, int(e["file_num"])) + 1 if lid <= 0 else lid + 1
		elif target_id < old_id:
			if lid >= target_id and lid < old_id:
				new_id = lid + 1
		else:
			if lid > old_id and lid <= target_id:
				new_id = lid - 1
		if new_id != lid:
			id_map[lid] = new_id
			var dst := EditorLevelDoc.build_scene_path_in(dir_path, new_id, str(e["file_slug"]))
			renames.append({
				"src": ep,
				"dst": dst,
				"old_id": lid,
				"new_id": new_id,
				"update_id": true,
			})
			summary.append("顺延：%s (#%d) → %s (#%d)" % [str(e["file_name"]), lid, dst.get_file(), new_id])
			test_files.append(str(e["file_name"]))

	if is_existing and old_id != target_id:
		id_map[old_id] = target_id
		test_files.append(current_path.get_file())

	# Sort renames descending for readability (execution uses 2-phase temp moves anyway)
	renames.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["old_id"]) > int(b["old_id"]))

	var target_dst := EditorLevelDoc.build_scene_path_in(dir_path, target_id, target_slug)
	var release_paths: Array[String] = []
	if is_existing and current_path != target_dst:
		release_paths.append(current_path)

	var prereq_updates := _build_prereq_updates(entries, renames, id_map, current_path)
	for pu: Dictionary in prereq_updates:
		summary.append("前置链联动：%s → prereq=%s" % [str(pu["path"]).get_file(), str(pu["new_prereqs"])])

	var action_tag := "移动插入" if is_existing else "新建插入"
	summary.push_front("%s：当前关 → %s (#%d)" % [action_tag, target_dst.get_file(), target_id])
	return {
		"renames": renames,
		"prereq_updates": prereq_updates,
		"release_paths": release_paths,
		"id_map": id_map,
		"summary_lines": summary,
		"affected_tests": collect_affected_tests(test_files),
	}


static func plan_swap(
	entries: Array,
	current_path: String,
	old_id: int,
	target_entry: Dictionary,
	target_slug: String,
	dir_path: String = EditorLevelDoc.LEVELS_DIR
) -> Dictionary:
	var target_id := int(target_entry["level_id"])
	var t_src := str(target_entry["path"])
	var t_dst := EditorLevelDoc.build_scene_path_in(dir_path, old_id, str(target_entry["file_slug"]))
	var c_dst := EditorLevelDoc.build_scene_path_in(dir_path, target_id, target_slug)
	var renames: Array[Dictionary] = [{
		"src": t_src,
		"dst": t_dst,
		"old_id": target_id,
		"new_id": old_id,
		"update_id": true,
	}]
	var id_map: Dictionary = {old_id: target_id, target_id: old_id}
	var prereq_updates := _build_prereq_updates(entries, renames, id_map, current_path)
	var summary: Array[String] = [
		"互换当前关：%s (#%d) → %s (#%d)" % [current_path.get_file(), old_id, c_dst.get_file(), target_id],
		"互换占用关：%s (#%d) → %s (#%d)" % [t_src.get_file(), target_id, t_dst.get_file(), old_id],
	]
	for pu: Dictionary in prereq_updates:
		summary.append("前置链联动：%s → prereq=%s" % [str(pu["path"]).get_file(), str(pu["new_prereqs"])])
	var release_paths: Array[String] = []
	if current_path != c_dst:
		release_paths.append(current_path)
	return {
		"renames": renames,
		"prereq_updates": prereq_updates,
		"release_paths": release_paths,
		"id_map": id_map,
		"summary_lines": summary,
		"affected_tests": collect_affected_tests([current_path.get_file(), t_src.get_file()]),
	}


static func plan_audit_fix(
	scan_res: Dictionary,
	mismatch_mode: String = "by_filename",
	dup_mode: String = "move_to_end",
	dir_path: String = EditorLevelDoc.LEVELS_DIR
) -> Dictionary:
	var src_entries: Array = scan_res.get("entries", [])
	var work: Array[Dictionary] = []
	for e: Dictionary in src_entries:
		var item := e.duplicate(true)
		var fnum := int(item["file_num"])
		var lid := int(item["level_id"])
		if mismatch_mode == "by_filename" and fnum > 0:
			item["target_id"] = fnum
		else:
			item["target_id"] = lid if lid > 0 else maxi(fnum, 1)
		work.append(item)

	# Resolve duplicates deterministically (oldest keeps its slot when move_to_end)
	work.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ta := int(a["target_id"])
		var tb := int(b["target_id"])
		if ta != tb:
			return ta < tb
		var ma := int(a.get("mtime", 0))
		var mb := int(b.get("mtime", 0))
		if ma != mb:
			return ma < mb
		return str(a["file_name"]) < str(b["file_name"])
	)

	if dup_mode == "shift_insert":
		var used_ids: Dictionary = {}
		for i in range(work.size()):
			var tid := int(work[i]["target_id"])
			if used_ids.has(tid):
				# Shift everything after (or at) tid that was already assigned or upcoming
				for j in range(i + 1, work.size()):
					if int(work[j]["target_id"]) >= tid:
						work[j]["target_id"] = int(work[j]["target_id"]) + 1
				work[i]["target_id"] = tid + 1
			used_ids[int(work[i]["target_id"])] = true
	else:
		var used_ids: Dictionary = {}
		var next_id := 1
		for item: Dictionary in work:
			next_id = maxi(next_id, int(item["target_id"]) + 1)
		for item: Dictionary in work:
			var tid := int(item["target_id"])
			if used_ids.has(tid):
				item["target_id"] = next_id
				next_id += 1
			used_ids[int(item["target_id"])] = true

	var renames: Array[Dictionary] = []
	var id_map: Dictionary = {}
	var summary: Array[String] = []
	var test_files: Array[String] = []
	for item: Dictionary in work:
		var old_id := int(item["level_id"])
		var new_id := int(item["target_id"])
		var src := str(item["path"])
		var dst := EditorLevelDoc.build_scene_path_in(dir_path, new_id, str(item["file_slug"]))
		if old_id != new_id:
			# Only record unambiguous 1-to-1 id_map entries for prereq remapping
			if not id_map.has(old_id):
				id_map[old_id] = new_id
		if src != dst or old_id != new_id:
			renames.append({
				"src": src,
				"dst": dst,
				"old_id": old_id,
				"new_id": new_id,
				"update_id": (old_id != new_id),
			})
			var tag := ""
			if src != dst and old_id != new_id:
				tag = "重命名+改ID"
			elif src != dst:
				tag = "重命名"
			else:
				tag = "改 level_id"
			summary.append("[%s] %s (#%d) → %s (#%d)" % [tag, str(item["file_name"]), old_id, dst.get_file(), new_id])
			if src != dst:
				test_files.append(str(item["file_name"]))

	var prereq_updates := _build_prereq_updates(src_entries, renames, id_map, "")
	for pu: Dictionary in prereq_updates:
		summary.append("[前置链联动] %s → prereq=%s" % [str(pu["path"]).get_file(), str(pu["new_prereqs"])])

	if summary.is_empty():
		summary.append("当前目录无需要自动修复的项目。")
	return {
		"renames": renames,
		"prereq_updates": prereq_updates,
		"release_paths": [],
		"id_map": id_map,
		"summary_lines": summary,
		"affected_tests": collect_affected_tests(test_files),
	}


static func execute_plan(plan: Dictionary) -> String:
	var renames: Array = plan.get("renames", [])
	var prereq_updates: Array = plan.get("prereq_updates", [])
	var release_paths: Array = plan.get("release_paths", [])

	# Build lookup: final dst path -> new prereq list
	var prereq_by_path: Dictionary = {}
	for pu: Dictionary in prereq_updates:
		prereq_by_path[str(pu["path"])] = pu["new_prereqs"]

	# Phase 1: move all files whose src != dst to unique temporary paths
	var staged: Array[Dictionary] = []
	var stamp := Time.get_ticks_usec()
	for i in range(renames.size()):
		var item: Dictionary = renames[i]
		var src := str(item["src"])
		var dst := str(item["dst"])
		if src == dst:
			staged.append({"tmp": src, "dst": dst, "moved": false, "item": item})
			continue
		var tmp := "%s.__reloc_tmp_%d_%d__" % [src, stamp, i]
		var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(src), ProjectSettings.globalize_path(tmp))
		if err != OK:
			# Roll back already moved temp files
			for prev: Dictionary in staged:
				if bool(prev["moved"]):
					var pitem: Dictionary = prev["item"]
					DirAccess.rename_absolute(ProjectSettings.globalize_path(str(prev["tmp"])), ProjectSettings.globalize_path(str(pitem["src"])))
			return "暂存重命名失败（%s → %s, err=%d）" % [src.get_file(), tmp.get_file(), err]
		var src_uid := src + ".uid"
		var tmp_uid := tmp + ".uid"
		var had_uid := FileAccess.file_exists(src_uid)
		if had_uid:
			DirAccess.rename_absolute(ProjectSettings.globalize_path(src_uid), ProjectSettings.globalize_path(tmp_uid))
		staged.append({"tmp": tmp, "dst": dst, "moved": true, "had_uid": had_uid, "item": item})

	# Release caller's old scene file if another shifted level will occupy its filename
	for rp_v: Variant in release_paths:
		var rp := str(rp_v)
		if not rp.is_empty() and FileAccess.file_exists(rp):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(rp))
		var rp_uid := rp + ".uid"
		if FileAccess.file_exists(rp_uid):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(rp_uid))

	# Phase 2: move temp files to final destination and patch metadata in place
	var touched_paths: Dictionary = {}
	for entry: Dictionary in staged:
		var tmp := str(entry["tmp"])
		var dst := str(entry["dst"])
		var item: Dictionary = entry["item"]
		if bool(entry["moved"]):
			if FileAccess.file_exists(dst):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(dst))
			var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(dst))
			if err != OK:
				return "写入目标文件失败（%s, err=%d）" % [dst.get_file(), err]
			if bool(entry.get("had_uid", false)):
				var dst_uid := dst + ".uid"
				if FileAccess.file_exists(dst_uid):
					DirAccess.remove_absolute(ProjectSettings.globalize_path(dst_uid))
				DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp + ".uid"), ProjectSettings.globalize_path(dst_uid))
		var do_id := bool(item.get("update_id", false))
		var do_pre := prereq_by_path.has(dst)
		if do_id or do_pre:
			var perr := _patch_tscn_root_meta(dst, int(item.get("new_id", 0)), prereq_by_path.get(dst, []), do_id, do_pre)
			if not perr.is_empty():
				return perr
		touched_paths[dst] = true

	# Phase 3: apply prereq_updates on unrenamed files
	for pu: Dictionary in prereq_updates:
		var pp := str(pu["path"])
		if touched_paths.has(pp):
			continue
		if FileAccess.file_exists(pp):
			var perr := _patch_tscn_root_meta(pp, 0, pu["new_prereqs"], false, true)
			if not perr.is_empty():
				return perr

	if GameManager != null and GameManager._catalog != null:
		GameManager._catalog.invalidate()
	return ""


static func patch_prereqs_for_id_change(
	old_id: int,
	new_id: int,
	exclude_path: String = "",
	dir_path: String = EditorLevelDoc.LEVELS_DIR
) -> int:
	if old_id <= 0 or new_id <= 0 or old_id == new_id:
		return 0
	var scan := scan_levels(dir_path)
	var id_map := {old_id: new_id}
	var updates := _build_prereq_updates(scan["entries"], [], id_map, exclude_path)
	var changed := 0
	for pu: Dictionary in updates:
		var err := _patch_tscn_root_meta(str(pu["path"]), 0, pu["new_prereqs"], false, true)
		if err.is_empty():
			changed += 1
	if changed > 0 and GameManager != null and GameManager._catalog != null:
		GameManager._catalog.invalidate()
	return changed


static func cleanup_old_scene_file(old_path: String, new_path: String) -> void:
	if old_path.is_empty() or old_path == new_path:
		return
	if not FileAccess.file_exists(new_path):
		return
	if FileAccess.file_exists(old_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(old_path))
	var old_uid := old_path + ".uid"
	if FileAccess.file_exists(old_uid):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(old_uid))
	if GameManager != null and GameManager._catalog != null:
		GameManager._catalog.invalidate()


static func collect_affected_tests(file_names: Array) -> Array[String]:
	var test_set: Dictionary = {}
	for fn_v: Variant in file_names:
		var fn := str(fn_v)
		if TEST_REFS.has(fn):
			for t: String in TEST_REFS[fn]:
				test_set[t] = true
	var out: Array[String] = []
	for k: Variant in test_set.keys():
		out.append(str(k))
	out.sort()
	return out


static func _build_prereq_updates(entries: Array, renames: Array, id_map: Dictionary, exclude_src: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if id_map.is_empty():
		return out
	var rename_dst: Dictionary = {}
	for r: Dictionary in renames:
		rename_dst[str(r["src"])] = str(r["dst"])
	for e: Dictionary in entries:
		var ep := str(e["path"])
		if not exclude_src.is_empty() and ep == exclude_src:
			continue
		var raw_pre: Array = e.get("prereq_level_ids", [])
		if raw_pre.is_empty():
			continue
		var changed := false
		var mapped: Array[int] = []
		for pid_v: Variant in raw_pre:
			var pid := int(pid_v)
			if id_map.has(pid):
				pid = int(id_map[pid])
				changed = true
			if not mapped.has(pid):
				mapped.append(pid)
		if changed:
			out.append({
				"path": str(rename_dst.get(ep, ep)),
				"new_prereqs": mapped,
			})
	return out


static func _read_scene_meta(path: String) -> Dictionary:
	var ps := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if ps == null:
		return {}
	var root := ps.instantiate()
	if root == null:
		return {}
	var pre: Array[int] = []
	var raw_pre: Variant = root.get("prereq_level_ids")
	if raw_pre is Array:
		for pid: Variant in raw_pre:
			pre.append(int(pid))
	var er := root.get_node_or_null("World/EntityRoot")
	var ent_count := er.get_child_count() if er != null else 0
	var out := {
		"level_id": int(root.get("level_id")) if root.get("level_id") != null else 0,
		"level_name": str(root.get("level_name")) if root.get("level_name") != null else "",
		"act_id": clampi(int(root.get("act_id")), 1, 4) if root.get("act_id") != null else 1,
		"prereq_level_ids": pre,
		"decor_seed_code": str(root.get("decor_seed_code")) if root.get("decor_seed_code") != null else "",
		"entity_count": ent_count,
	}
	root.free()
	return out


static func _fallback_slug_from_name(fn: String) -> String:
	var base := fn.get_basename()
	var parts := base.split("_", true, 2)
	if parts.size() >= 3:
		return EditorLevelDoc.sanitize_slug(parts[2])
	if parts.size() == 2 and not parts[1].is_valid_int():
		return EditorLevelDoc.sanitize_slug(parts[1])
	return "Custom"


static func _patch_tscn_root_meta(
	path: String,
	new_id: int,
	new_prereqs: Array,
	update_id: bool,
	update_prereqs: bool
) -> String:
	var txt := FileAccess.get_file_as_string(path)
	if txt.is_empty():
		return "无法读取场景文件：%s" % path
	var lines := txt.split("\n")
	var root_start := -1
	var root_end := lines.size()
	for i in range(lines.size()):
		var stripped := lines[i].strip_edges()
		if stripped.begins_with("[node ") and stripped.contains('name="Level"'):
			root_start = i
			continue
		if root_start >= 0 and stripped.begins_with("["):
			root_end = i
			break
	if root_start < 0:
		return "场景文件缺少 Level 根节点：%s" % path

	var id_idx := -1
	var pre_idx := -1
	var script_idx := root_start
	for i in range(root_start + 1, root_end):
		var s := lines[i].strip_edges()
		if s.begins_with("script ="):
			script_idx = i
		elif s.begins_with("level_id ="):
			id_idx = i
		elif s.begins_with("prereq_level_ids ="):
			pre_idx = i

	if update_id:
		var id_line := "level_id = %d" % new_id
		if id_idx >= 0:
			lines[id_idx] = id_line
		else:
			lines.insert(script_idx + 1, id_line)
			if pre_idx > script_idx:
				pre_idx += 1

	if update_prereqs:
		var parts: Array[String] = []
		for pv: Variant in new_prereqs:
			parts.append(str(int(pv)))
		var pre_line := "prereq_level_ids = Array[int]([%s])" % ", ".join(parts)
		if pre_idx >= 0:
			lines[pre_idx] = pre_line
		elif not parts.is_empty():
			lines.insert(script_idx + 1, pre_line)

	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return "无法写入场景文件：%s" % path
	f.store_string("\n".join(lines))
	f.close()
	return ""
