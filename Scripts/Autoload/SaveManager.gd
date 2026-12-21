extends Node
## ============================================================================
## SaveManager  —  进度存档（Autoload）
## ----------------------------------------------------------------------------
## 文件：user://growth_save.cfg（ConfigFile；编辑器 dev 调试态仅用会话内存，不读写磁盘）
## 内容：best_steps { level_key: int }  每关最优步数（> 0 有效；<= 0 视作未通关）
## 当前为"测试期全开"：不做关卡锁定。
## 接口：save_data() / load_data() / record_result(level_key, steps) / best_steps_for(key)
## ============================================================================

const SAVE_PATH := "user://growth_save.cfg"

var best_steps: Dictionary = {}   # String(level_key) -> int


func _is_ephemeral_dev() -> bool:
	return BuildInfo.is_dev()


func _ready() -> void:
	if _is_ephemeral_dev():
		best_steps = {}
		return
	load_data()


# ── 读取 / 写入 ───────────────────────────────────────────────
func load_data() -> void:
	best_steps = {}
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) != OK:
		return
	var stored: Variant = cfg.get_value("progress", "best_steps", {})
	if stored is Dictionary:
		for k: Variant in (stored as Dictionary).keys():
			var v: int = int((stored as Dictionary)[k])
			if v > 0:
				best_steps[str(k)] = v


func save_data() -> void:
	if _is_ephemeral_dev():
		return
	var cfg := ConfigFile.new()
	cfg.set_value("progress", "best_steps", best_steps)
	cfg.save(SAVE_PATH)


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
