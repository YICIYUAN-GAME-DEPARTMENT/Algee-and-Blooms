class_name TelemetryStore
extends RefCounted
## ============================================================================
## TelemetryStore — 真 JSONL 遥测存储
## ----------------------------------------------------------------------------
## 按环境隔离存储目录（唯一真源 resolve_dir）：
##   · release（生产）：user://telemetry
##   · dev（编辑器调试）：res://data/telemetry
##   · qa（QA 测试包）：user://telemetry_qa
##   · test（headless / 自动化 / 未知通道）：user://telemetry_test
## 文件名：events-YYYY-MM-DD.jsonl；一行一个合法 JSON；UTC 时间戳；
## 保留 30 天或 50 MB，启动/写入前清理最旧文件。只被 Telemetry 调用。
## ============================================================================

const DIR_PROD := "user://telemetry"
const DIR_DEV := "res://data/telemetry"
const DIR_QA := "user://telemetry_qa"
const DIR_TEST := "user://telemetry_test"
const DIR := DIR_PROD
const EVENT_PREFIX := "events-"
const EVENT_SUFFIX := ".jsonl"
const MAX_AGE_DAYS := 30
const MAX_TOTAL_BYTES := 50 * 1024 * 1024


static func resolve_dir(channel: String, is_test_env: bool = false) -> String:
	if is_test_env:
		return DIR_TEST
	match channel:
		"release":
			return DIR_PROD
		"dev":
			return DIR_DEV
		"qa":
			return DIR_QA
		_:
			return DIR_TEST


static func append(record: Dictionary, base_dir: String = DIR_PROD) -> bool:
	var dir_abs := ProjectSettings.globalize_path(base_dir)
	DirAccess.make_dir_recursive_absolute(dir_abs)
	var path := base_dir.path_join("%s%s%s" % [
		EVENT_PREFIX, Time.get_date_string_from_system(true), EVENT_SUFFIX])
	var f := FileAccess.open(path, FileAccess.READ_WRITE)
	if f == null:
		f = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.seek_end()
	f.store_line(JSON.stringify(record))
	f.flush()
	f.close()
	return true


static func cleanup(base_dir: String = DIR_PROD) -> void:
	var dir := DirAccess.open(base_dir)
	if dir == null:
		return
	var now := Time.get_unix_time_from_system()
	var cutoff := now - float(MAX_AGE_DAYS) * 86400.0
	var paths: Array[String] = []
	var total := 0
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if not dir.current_is_dir() and name.begins_with(EVENT_PREFIX) and name.ends_with(EVENT_SUFFIX):
			var path := base_dir.path_join(name)
			var date_text := name.trim_prefix(EVENT_PREFIX).trim_suffix(EVENT_SUFFIX)
			var stamp := Time.get_unix_time_from_datetime_string(date_text + "T00:00:00")
			if stamp < cutoff:
				DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
			else:
				var f := FileAccess.open(path, FileAccess.READ)
				var size := f.get_length() if f != null else 0
				if f != null:
					f.close()
				total += size
				paths.append(path)
		name = dir.get_next()
	dir.list_dir_end()
	if total <= MAX_TOTAL_BYTES:
		return
	paths.sort()
	for path: String in paths:
		if total <= MAX_TOTAL_BYTES:
			break
		var f := FileAccess.open(path, FileAccess.READ)
		var size := f.get_length() if f != null else 0
		if f != null:
			f.close()
		if DirAccess.remove_absolute(ProjectSettings.globalize_path(path)) == OK:
			total -= size


static func current_path(base_dir: String = DIR_PROD) -> String:
	return base_dir.path_join("%s%s%s" % [
		EVENT_PREFIX, Time.get_date_string_from_system(true), EVENT_SUFFIX])


static func list_files(base_dir: String = DIR_PROD) -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(base_dir)
	if dir == null:
		return out
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if not dir.current_is_dir() and name.begins_with(EVENT_PREFIX) and name.ends_with(EVENT_SUFFIX):
			out.append(base_dir.path_join(name))
		name = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


static func delete_all(base_dir: String = DIR_PROD) -> void:
	var dir := DirAccess.open(base_dir)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if not dir.current_is_dir() and name != ".gitkeep" and name != ".gdignore":
			DirAccess.remove_absolute(ProjectSettings.globalize_path(base_dir.path_join(name)))
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(base_dir))
