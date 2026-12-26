extends Node
## ============================================================================
## SaveManager  —  进度存档（Autoload）
## ----------------------------------------------------------------------------
## 文件：user://growth_save.cfg（ConfigFile；编辑器 dev 调试态使用临时会话文件 user://dev_session_save.cfg，
##       启动清残留、运行走真实原子写入、退出自删）
## 内容：
##   · [progress] best_steps { level_key: int } 每关最优步数（> 0 有效；<= 0 视作未通关）
##   · [chapter_progress] handmade_claimed / random_cleared_seeds / unlocked_acts
##     （蓝花样本口径：每幕独立统计，手工关首通 +1、每个不同随机种子首通 +1；
##       本幕全部手工关首通且蓝花 >= unlock_next_cost 时永久解锁下一幕防倒锁）
##   · [dialogue] seen_stories（story_start / story_fail 首次播放去重）
## 测试期开关：unlock_all_override（dev/QA 默认 true，Release 默认 false）
## ============================================================================

const SAVE_PATH := "user://growth_save.cfg"
const DEV_SESSION_SAVE_PATH := "user://dev_session_save.cfg"

var best_steps: Dictionary = {}              # String(level_key) -> int
var handmade_claimed: Dictionary = {}        # String("level_<id>") -> int(act_id)
var random_cleared_seeds: Dictionary = {}    # int(act_id) -> Dictionary{ String(seed): true }
var unlocked_acts: Array[int] = [1]          # 已永久解锁幕次（防调高门槛时倒锁）
var seen_stories: Dictionary = {}            # String(story_key) -> true
var unlock_all_override := false             # dev/QA 默认全开，可运行时切换模拟真实锁定


func _is_ephemeral_dev() -> bool:
	return BuildInfo.is_dev()


func _active_save_path() -> String:
	return DEV_SESSION_SAVE_PATH if _is_ephemeral_dev() else SAVE_PATH


func _remove_dev_session_file() -> void:
	for p: String in [DEV_SESSION_SAVE_PATH, DEV_SESSION_SAVE_PATH + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))


func _ready() -> void:
	unlock_all_override = BuildInfo.is_dev() or BuildInfo.is_qa()
	if _is_ephemeral_dev():
		_remove_dev_session_file()
		_reset_memory_state()
		return
	load_data()


func _reset_memory_state() -> void:
	best_steps = {}
	handmade_claimed = {}
	random_cleared_seeds = {}
	unlocked_acts = [1]
	seen_stories = {}


## 仅测试场景隔离用：清空内存进度（不写盘，不影响真实档）。
func reset_progress_for_test() -> void:
	_reset_memory_state()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and _is_ephemeral_dev():
		_remove_dev_session_file()


func _exit_tree() -> void:
	if _is_ephemeral_dev():
		_remove_dev_session_file()


# ── 读取 / 写入 ───────────────────────────────────────────────
func load_data() -> void:
	_reset_memory_state()
	var target_path := _active_save_path()
	if not FileAccess.file_exists(target_path):
		return
	var cfg := ConfigFile.new()
	if cfg.load(target_path) != OK:
		return
	var stored: Variant = cfg.get_value("progress", "best_steps", {})
	if stored is Dictionary:
		for k: Variant in (stored as Dictionary).keys():
			var v: int = int((stored as Dictionary)[k])
			if v > 0:
				best_steps[str(k)] = v
	var claimed_raw: Variant = cfg.get_value("chapter_progress", "handmade_claimed", {})
	if claimed_raw is Dictionary:
		for k: Variant in (claimed_raw as Dictionary).keys():
			handmade_claimed[str(k)] = maxi(int((claimed_raw as Dictionary)[k]), 1)
	var seeds_raw: Variant = cfg.get_value("chapter_progress", "random_cleared_seeds", {})
	if seeds_raw is Dictionary:
		for act_key: Variant in (seeds_raw as Dictionary).keys():
			var act_id := int(act_key)
			var seed_map: Variant = (seeds_raw as Dictionary)[act_key]
			if act_id > 0 and seed_map is Dictionary:
				var cleaned: Dictionary = {}
				for s: Variant in (seed_map as Dictionary).keys():
					if bool((seed_map as Dictionary)[s]):
						cleaned[str(s)] = true
				random_cleared_seeds[act_id] = cleaned
	var unlocked_raw: Variant = cfg.get_value("chapter_progress", "unlocked_acts", [1])
	if unlocked_raw is Array:
		for item: Variant in (unlocked_raw as Array):
			var act_id := int(item)
			if act_id >= 1 and not unlocked_acts.has(act_id):
				unlocked_acts.append(act_id)
		unlocked_acts.sort()
	var stories_raw: Variant = cfg.get_value("dialogue", "seen_stories", {})
	if stories_raw is Dictionary:
		for sk: Variant in (stories_raw as Dictionary).keys():
			if bool((stories_raw as Dictionary)[sk]):
				seen_stories[str(sk)] = true


func save_data() -> void:
	var target_path := _active_save_path()
	var tmp_path := target_path + ".tmp"
	var cfg := ConfigFile.new()
	cfg.set_value("progress", "best_steps", best_steps)
	cfg.set_value("chapter_progress", "handmade_claimed", handmade_claimed)
	cfg.set_value("chapter_progress", "random_cleared_seeds", random_cleared_seeds)
	cfg.set_value("chapter_progress", "unlocked_acts", unlocked_acts)
	cfg.set_value("dialogue", "seen_stories", seen_stories)
	var err := cfg.save(tmp_path)
	if err != OK:
		push_warning("SaveManager: 写入临时存档失败 %s (%d)" % [tmp_path, err])
		return
	var abs_tmp := ProjectSettings.globalize_path(tmp_path)
	var abs_dst := ProjectSettings.globalize_path(target_path)
	var rerr := DirAccess.rename_absolute(abs_tmp, abs_dst)
	if rerr != OK:
		# Windows 覆盖兜底：若目标文件已存在且 rename 失败，先删再移
		if FileAccess.file_exists(target_path):
			DirAccess.remove_absolute(abs_dst)
		rerr = DirAccess.rename_absolute(abs_tmp, abs_dst)
		if rerr != OK:
			push_warning("SaveManager: 原子替换存档失败 %s (%d)" % [target_path, rerr])


# ── 关卡记录 ─────────────────────────────────────────────────
## 只保留有效且更优（更小）步数（<= 0 忽略，并可覆写历史脏值）
func record_result(level_key: String, steps: int) -> void:
	if steps <= 0:
		return
	var prev: int = best_steps_for(level_key)
	if prev <= 0 or steps < prev:
		best_steps[level_key] = steps
		save_data()


func best_steps_for(level_key: String) -> int:
	var val: int = int(best_steps.get(level_key, -1))
	return val if val > 0 else -1


# ── 测试期全开开关 ────────────────────────────────────────────
func set_unlock_all_override(enabled: bool) -> void:
	unlock_all_override = enabled


func is_unlock_all_active() -> bool:
	return unlock_all_override


# ── 章节 / 蓝花样本 / 解锁判定 ────────────────────────────────
func is_level_cleared(level_id: int) -> bool:
	if level_id <= 0:
		return false
	var key := "level_%d" % level_id
	return best_steps_for(key) > 0 or handmade_claimed.has(key)


func chapter_handmade_blooms(_act_id: int, chapter_handmade_ids: Array[int]) -> int:
	var count := 0
	for lid: int in chapter_handmade_ids:
		if is_level_cleared(lid):
			count += 1
	return count


func chapter_random_blooms(act_id: int) -> int:
	var seed_map: Variant = random_cleared_seeds.get(act_id, {})
	if seed_map is Dictionary:
		return (seed_map as Dictionary).size()
	return 0


func chapter_total_blooms(act_id: int, chapter_handmade_ids: Array[int]) -> int:
	return chapter_handmade_blooms(act_id, chapter_handmade_ids) + chapter_random_blooms(act_id)


func is_chapter_handmade_all_cleared(_act_id: int, chapter_handmade_ids: Array[int]) -> bool:
	if chapter_handmade_ids.is_empty():
		return false
	for lid: int in chapter_handmade_ids:
		if not is_level_cleared(lid):
			return false
	return true


func is_chapter_normally_unlocked(act_id: int) -> bool:
	return act_id <= 1 or unlocked_acts.has(act_id)


func can_enter_chapter(act_id: int) -> bool:
	return unlock_all_override or is_chapter_normally_unlocked(act_id)


func is_chapter_random_unlocked(act_id: int, tutorial_level_ids: Array[int]) -> bool:
	if unlock_all_override:
		return true
	if not is_chapter_normally_unlocked(act_id):
		return false
	for lid: int in tutorial_level_ids:
		if not is_level_cleared(lid):
			return false
	return true


func can_enter_level(entry: Dictionary, chapter_handmade_ids: Array[int]) -> bool:
	if unlock_all_override:
		return true
	var act_id := int(entry.get("act_id", 1))
	if not is_chapter_normally_unlocked(act_id):
		return false
	var raw_prereqs: Variant = entry.get("prereq_level_ids", [])
	if raw_prereqs is Array:
		for item: Variant in (raw_prereqs as Array):
			if not is_level_cleared(int(item)):
				return false
	if str(entry.get("node_role", "branch")) == "finale":
		# finale 自身也计入 1 朵手工首通蓝花，进入前仅要求其余来源已达 (cost - 1)，防止循环死锁
		var need_before_finale := maxi(ChapterCatalog.unlock_next_cost(act_id) - 1, 0)
		if chapter_total_blooms(act_id, chapter_handmade_ids) < need_before_finale:
			return false
	return true


## 评估当前幕是否满足双重解锁条件（本幕全部手工关首通 且 蓝花总数 >= unlock_next_cost）。
## 新解锁下一幕时持久化并发射 EventManager.chapter_unlocked，返回新解锁的 act_id（否则 0）。
func evaluate_chapter_unlock(act_id: int, chapter_handmade_ids: Array[int]) -> int:
	var next_act := ChapterCatalog.next_act_id(act_id)
	if next_act <= 0 or unlocked_acts.has(next_act):
		return 0
	var need := ChapterCatalog.unlock_next_cost(act_id)
	if not is_chapter_handmade_all_cleared(act_id, chapter_handmade_ids):
		return 0
	if chapter_total_blooms(act_id, chapter_handmade_ids) < need:
		return 0
	unlocked_acts.append(next_act)
	unlocked_acts.sort()
	save_data()
	EventManager.chapter_unlocked.emit(next_act)
	return next_act


## 记录手工关通关：更新更优步数、首次通关固定 +1 朵蓝花（重复不叠加）、评估下一幕解锁。
func record_handmade_clear(level_id: int, act_id: int, steps: int,
		chapter_handmade_ids: Array[int] = []) -> Dictionary:
	var key := "level_%d" % level_id
	var gained := 0
	var dirty := false
	if steps > 0:
		var prev := best_steps_for(key)
		if prev <= 0 or steps < prev:
			best_steps[key] = steps
			dirty = true
	if level_id > 0 and not handmade_claimed.has(key):
		handmade_claimed[key] = maxi(act_id, 1)
		gained = 1
		dirty = true
	if dirty:
		save_data()
	var unlocked := evaluate_chapter_unlock(act_id, chapter_handmade_ids)
	return {"gained_bloom": gained, "newly_unlocked_act": unlocked}


## 记录本章随机采集关通关：同幕同种子去重，首次固定 +1 朵蓝花、评估下一幕解锁。
func record_random_clear(act_id: int, seed_value: int,
		chapter_handmade_ids: Array[int] = []) -> Dictionary:
	if act_id <= 0 or seed_value <= 0:
		return {"gained_bloom": 0, "newly_unlocked_act": 0}
	var seed_key := str(seed_value)
	var seed_map: Dictionary = {}
	if random_cleared_seeds.has(act_id) and random_cleared_seeds[act_id] is Dictionary:
		seed_map = random_cleared_seeds[act_id]
	var gained := 0
	if not seed_map.has(seed_key):
		seed_map[seed_key] = true
		random_cleared_seeds[act_id] = seed_map
		gained = 1
		save_data()
	var unlocked := evaluate_chapter_unlock(act_id, chapter_handmade_ids)
	return {"gained_bloom": gained, "newly_unlocked_act": unlocked}


# ── 剧情首次播放去重 ─────────────────────────────────────────
func has_seen_story(story_key: String) -> bool:
	if story_key.is_empty():
		return false
	return bool(seen_stories.get(story_key, false))


func mark_story_seen(story_key: String) -> void:
	if story_key.is_empty() or bool(seen_stories.get(story_key, false)):
		return
	seen_stories[story_key] = true
	save_data()
