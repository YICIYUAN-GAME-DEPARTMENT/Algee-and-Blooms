extends Node
## ============================================================================
## Telemetry — 同意门控的本地遥测 facade（Autoload）
## ----------------------------------------------------------------------------
## release 默认 UNKNOWN：未同意不写任何事件/不生成 install_id。
## QA 与编辑器 dev 运行期视为 GRANTED，但不把同意状态写入 settings。
## 事件格式见 docs/planning/导出包生产化实施细则.md §5.3。
## ============================================================================

enum Consent { UNKNOWN, GRANTED, DENIED }

const SCHEMA := 3
const CONSENT_VERSION := 1
const INSTALL_ID_FILE := "install_id"

var consent: int = Consent.UNKNOWN
var install_id := ""
var session_id := ""

var _attempt_counters: Dictionary = {}
var _session_started := false


func _is_test_env() -> bool:
	return DisplayServer.get_name() == "headless" or GameManager.automation_run


func storage_dir() -> String:
	return TelemetryStore.resolve_dir(BuildInfo.channel, _is_test_env())


func _ready() -> void:
	session_id = _new_uuid()
	TelemetryStore.cleanup(storage_dir())
	consent = int(SettingsManager.telemetry_consent)
	if (BuildInfo.is_qa() or BuildInfo.is_dev()) and not _is_test_env():
		consent = Consent.GRANTED
	if consent == Consent.GRANTED and not _is_test_env():
		_ensure_install_id()
		_ensure_session_start(false)


func _exit_tree() -> void:
	if consent == Consent.GRANTED and _session_started:
		_write("session_end", {})


func can_collect() -> bool:
	return consent == Consent.GRANTED


func set_consent(state: int, source: String) -> void:
	if BuildInfo.is_qa() or BuildInfo.is_dev() or _is_test_env():
		consent = state
		if state == Consent.GRANTED:
			_ensure_install_id()
			_ensure_session_start(true)
		return
	SettingsManager.set_telemetry_consent(state, CONSENT_VERSION)
	consent = state
	if state == Consent.GRANTED:
		_ensure_install_id()
		_ensure_session_start(true)


func begin_attempt(key: String, ctx: Dictionary) -> Dictionary:
	if not can_collect():
		return {}
	_ensure_install_id()
	_ensure_session_start(true)
	var attempt_id := _new_uuid()
	var index := int(_attempt_counters.get(key, 0)) + 1
	_attempt_counters[key] = index
	var level := ctx.duplicate(true)
	level["attempt_id"] = attempt_id
	level["attempt_index"] = index
	_write("level_start", {}, level)
	return {"id": attempt_id, "index": index}


func route_resolved(attempt_id: String, status: String, route: String) -> void:
	if attempt_id.is_empty() or not can_collect():
		return
	_write("route_resolved", {
		"attempt_id": attempt_id,
		"status": status,
		"route": route,
	})


func end_attempt(attempt_id: String, data: Dictionary) -> void:
	if attempt_id.is_empty() or not can_collect():
		return
	var payload := data.duplicate(true)
	payload["attempt_id"] = attempt_id
	_write("level_end", payload)


func submit_rating(attempt_id: String, score: int, confidence: String, notes: String) -> void:
	if attempt_id.is_empty() or not can_collect():
		return
	_write("rating_submitted", {
		"attempt_id": attempt_id,
		"score": score,
		"confidence": confidence,
		"notes": notes,
		"skipped": score < 0,
	})


func export_bundle() -> String:
	var diag_dir := storage_dir().path_join("diagnostics") if (BuildInfo.is_dev() or _is_test_env()) else "user://diagnostics"
	var dir_abs := ProjectSettings.globalize_path(diag_dir)
	DirAccess.make_dir_recursive_absolute(dir_abs)
	var stamp := Time.get_datetime_string_from_system(true).replace(":", "-")
	var path := diag_dir.path_join("diag-%s.zip" % stamp)
	var packer := ZIPPacker.new()
	if packer.open(path) != OK:
		push_warning("Telemetry: 无法创建诊断包 %s" % path)
		return ""
	_add_text(packer, "build_info.json", JSON.stringify(BuildInfo.as_dict()))
	_add_text(packer, "README.txt", "Algee & Blooms diagnostic bundle\nGenerated: %s\n" % _utc_now())
	for log_path: String in _recent_logs(2):
		_add_file(packer, "logs/" + log_path.get_file(), log_path)
	if can_collect():
		for event_path: String in TelemetryStore.list_files(storage_dir()):
			_add_file(packer, "telemetry/" + event_path.get_file(), event_path)
	packer.close()
	return path


func delete_local_data() -> Error:
	TelemetryStore.delete_all(storage_dir())
	if BuildInfo.is_dev() or _is_test_env():
		_delete_dir(storage_dir().path_join("diagnostics"))
	else:
		_delete_dir("user://logs")
		_delete_dir("user://diagnostics")
	install_id = ""
	# 删除后本次进程不再补写 session_end；继续游玩时 begin_attempt 会重新起 session。
	_session_started = false
	return OK


func _ensure_install_id() -> void:
	if not install_id.is_empty():
		return
	var dir := storage_dir()
	var install_id_path := dir.path_join(INSTALL_ID_FILE)
	if FileAccess.file_exists(install_id_path):
		var f := FileAccess.open(install_id_path, FileAccess.READ)
		if f != null:
			install_id = f.get_as_text().strip_edges()
			f.close()
	if install_id.is_empty():
		install_id = _new_uuid()
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
		var f := FileAccess.open(install_id_path, FileAccess.WRITE)
		if f != null:
			f.store_string(install_id)
			f.close()


func _ensure_session_start(mid_session: bool) -> void:
	if _session_started:
		return
	_session_started = true
	_write("session_start", {"started_mid_session": mid_session})


func _write(event: String, data: Dictionary, level: Dictionary = {}) -> void:
	if not can_collect():
		return
	var record := {
		"schema": SCHEMA,
		"event": event,
		"event_id": _new_uuid(),
		"ts": _utc_now(),
		"session_id": session_id,
		"install_id": install_id,
		"build": BuildInfo.as_dict(),
		"data": data,
	}
	if not level.is_empty():
		record["level"] = level
	if not TelemetryStore.append(record, storage_dir()):
		push_warning("Telemetry: 写入事件失败（%s）" % event)


func _recent_logs(count: int) -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open("user://logs")
	if dir == null:
		return out
	dir.list_dir_begin()
	var entry_name := dir.get_next()
	while entry_name != "":
		if not dir.current_is_dir() and entry_name.begins_with("godot") and entry_name.ends_with(".log"):
			out.append("user://logs/" + entry_name)
		entry_name = dir.get_next()
	dir.list_dir_end()
	out.sort()
	out.reverse()
	if out.size() > count:
		out.resize(count)
	return out


func _add_text(packer: ZIPPacker, entry_name: String, text: String) -> void:
	packer.start_file(entry_name)
	packer.write_file(text.to_utf8_buffer())
	packer.close_file()


func _add_file(packer: ZIPPacker, entry_name: String, path: String) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	var data := f.get_buffer(f.get_length())
	f.close()
	packer.start_file(entry_name)
	packer.write_file(data)
	packer.close_file()


func _delete_dir(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry_name := dir.get_next()
	while entry_name != "":
		if dir.current_is_dir():
			_delete_dir(path.path_join(entry_name))
		else:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path.path_join(entry_name)))
		entry_name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _utc_now() -> String:
	return Time.get_datetime_string_from_system(true) + "Z"


func _new_uuid() -> String:
	var bytes := Crypto.new().generate_random_bytes(16)
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	var h := bytes.hex_encode()
	return "%s-%s-%s-%s-%s" % [
		h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20, 12)]
