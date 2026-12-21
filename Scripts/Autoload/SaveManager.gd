extends Node
## ============================================================================
## SaveManager  —  进度存档（Autoload）
## ----------------------------------------------------------------------------
## 文件：user://growth_save.cfg（ConfigFile；编辑器 dev 调试态使用临时会话文件 user://dev_session_save.cfg，
##       启动清残留、运行走真实原子写入、退出自删）
## 内容：best_steps { level_key: int }  每关最优步数（> 0 有效；<= 0 视作未通关）
## 当前为"测试期全开"：不做关卡锁定。
## 接口：save_data() / load_data() / record_result(level_key, steps) / best_steps_for(key)
## ============================================================================

const SAVE_PATH := "user://growth_save.cfg"
const DEV_SESSION_SAVE_PATH := "user://dev_session_save.cfg"

var best_steps: Dictionary = {}   # String(level_key) -> int


func _is_ephemeral_dev() -> bool:
	return BuildInfo.is_dev()


func _active_save_path() -> String:
	return DEV_SESSION_SAVE_PATH if _is_ephemeral_dev() else SAVE_PATH


func _remove_dev_session_file() -> void:
	for p: String in [DEV_SESSION_SAVE_PATH, DEV_SESSION_SAVE_PATH + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))


func _ready() -> void:
	if _is_ephemeral_dev():
		_remove_dev_session_file()
		best_steps = {}
		return
	load_data()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and _is_ephemeral_dev():
		_remove_dev_session_file()


func _exit_tree() -> void:
	if _is_ephemeral_dev():
		_remove_dev_session_file()


# ── 读取 / 写入 ───────────────────────────────────────────────
func load_data() -> void:
	best_steps = {}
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


func save_data() -> void:
	var target_path := _active_save_path()
	var tmp_path := target_path + ".tmp"
	var cfg := ConfigFile.new()
	cfg.set_value("progress", "best_steps", best_steps)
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
