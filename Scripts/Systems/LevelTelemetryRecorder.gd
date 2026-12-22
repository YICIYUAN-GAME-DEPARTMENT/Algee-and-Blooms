class_name LevelTelemetryRecorder
extends RefCounted
## ============================================================================
## LevelTelemetryRecorder — 遥测评分 attempt / 玩家路线 / 关卡快照（纯数据 helper）
## ----------------------------------------------------------------------------
## 职责：
##   · rating attempt 生命周期：begin → 路线记录 → finalize → submit_rating；
##   · 生成关 spec 解析缓存（供 attempt 上下文复用，避免重复 parse）；
##   · 手编关卡地图快照 build_spec_snapshot（评分训练集字段对齐）。
## 不负责：
##   · 规则判定、得分计算（遥测只记录 Level 传入的结果/步数/提示次数）；
##   · 输入锁、胜负判断（Level 编排）、HUD 显示（Level 按返回值刷新）。
## 边界：仅读写 Telemetry/GameManager 遥测数据，不触碰场景节点。
## ============================================================================

## 遥测 attempt：开局创建，胜负/重开/离开时落盘；提交评分只追加 rating_submitted
var _attempt_id := ""
var _rating_finalized := false
var _rating_started_ms := 0
## 玩家实际走出的方向序列（A/D/W/S，仅 accepted 步；评分记录用）
var _player_route := ""
## 生成关 LevelSpec 适配对象（与 Level / LevelBoardBuilder / RuleState 同一份；由 Level 注入）
var _generated_spec: LevelSpecAdapter = null


## 生成关 build 成功后由 Level 注入同一份 LevelSpec 适配对象。
## 遥测快照由其统一发布，不再手写字段清单或再次 parse 原始 JSON。
func cache_generated_spec(spec: LevelSpecAdapter) -> void:
	_generated_spec = spec


func reset_route() -> void:
	_player_route = ""


## 仅 accepted 步追加方向字符（A/D/W/S）。
func record_move(dir_char: String) -> void:
	_player_route += dir_char


func begin_attempt(level_id: int, level_name: String, generated_active: bool) -> void:
	_rating_finalized = false
	_rating_started_ms = Time.get_ticks_msec()
	_attempt_id = ""
	var started: Dictionary = Telemetry.begin_attempt(
			_rating_attempt_key(level_id, generated_active),
			_build_attempt_context(level_id, level_name, generated_active))
	if not started.is_empty():
		_attempt_id = str(started.get("id", ""))


func _build_attempt_context(level_id: int, level_name: String, generated_active: bool) -> Dictionary:
	var spec: Dictionary = {}
	var spec_hash := ""
	var canonical_route := ""
	var route_status := "none"
	var target_steps := 0
	var algorithm_score := 0
	var generation_mode := "handmade"
	var template_id := ""
	var seed_value := 0
	var tier := "handmade"
	var requested_mode := "handmade"
	var features: Dictionary = {}
	var certificate: Dictionary = {}
	var scoring_version := 0
	if generated_active:
		if _generated_spec == null or not _generated_spec.is_valid():
			_generated_spec = LevelSpecAdapter.from_generated_json(GameManager.generated_spec_json)
		if _generated_spec != null and _generated_spec.is_valid():
			spec = _generated_spec.to_dictionary()
			target_steps = _generated_spec.target_steps()
			# 保持旧 spec_hash 的数值口径（解析后的 Godot JSON 数字为 float），语义仍是同一份 LevelSpec。
			var parsed_for_hash: Variant = JSON.parse_string(_generated_spec.to_json())
			if parsed_for_hash != null:
				spec_hash = "sha256:" + JSON.stringify(parsed_for_hash).sha256_text()
		canonical_route = GameManager.generated_route
		route_status = GameManager.generated_route_status
		algorithm_score = GameManager.generated_score
		generation_mode = GameManager.generated_generation_mode
		template_id = GameManager.generated_template_id
		seed_value = GameManager.generated_seed
		tier = GameManager.generated_tier
		requested_mode = GameManager.generated_requested_mode
		features = GameManager.generated_features
		certificate = GameManager.generated_certificate
		scoring_version = GameManager.generated_scoring_version
	return {
		"mode": "generated" if generated_active else "handmade",
		"level_id": level_id,
		"level_name": level_name,
		"seed": seed_value,
		"tier": tier,
		"generation_mode": generation_mode,
		"template_id": template_id,
		"requested_mode": requested_mode,
		"scoring_version": scoring_version,
		"spec_hash": spec_hash,
		"spec": spec,
		"route": canonical_route,
		"route_status": route_status,
		"target_steps": target_steps,
		"algorithm_score": algorithm_score,
		"algorithm_features": features,
		"certificate": certificate,
	}


func _rating_attempt_key(level_id: int, generated_active: bool) -> String:
	if generated_active:
		return "generated:%d:%s:%d" % [
			GameManager.generated_seed,
			GameManager.generated_tier,
			level_id,
		]
	return "handmade:%d" % level_id


## 是否还有未落盘的 attempt（原 _exit_tree 早退条件：_rating_finalized or _attempt_id.is_empty）。
func can_finalize() -> bool:
	return not _rating_finalized and not _attempt_id.is_empty()


## 在胜利 / 判负 / 重开 / 离开场景时落盘；重复调用只写一次。
func finalize(result: String, steps: int, hint_used_count: int) -> void:
	if _rating_finalized or _attempt_id.is_empty():
		return
	_rating_finalized = true
	Telemetry.end_attempt(_attempt_id, {
		"result": result,
		"completed": result == "win",
		"steps": steps,
		"player_route": _player_route,
		"hint_used": hint_used_count > 0,
		"hint_count": hint_used_count,
		"time_sec": int(round(float(Time.get_ticks_msec() - _rating_started_ms) / 1000.0)),
		"finished_at": Time.get_datetime_string_from_system(true) + "Z",
	})


## 生成路线解算结果回填（原 _process 直接调 Telemetry.route_resolved(_attempt_id, ...)）。
func route_resolved(status: String, route: String) -> void:
	Telemetry.route_resolved(_attempt_id, status, route)


## 评分提交：无 attempt 返回 false（调用方不刷新 HUD 评分记录）；否则落盘并返回 true。
func submit_rating(score: int, confidence: String, notes: String, result_if_open: String,
		steps: int, hint_used_count: int) -> bool:
	if _attempt_id.is_empty():
		return false
	if not _rating_finalized:
		finalize(result_if_open, steps, hint_used_count)
	var safe_notes := notes if (BuildInfo.is_qa() or BuildInfo.is_dev()) else ""
	Telemetry.submit_rating(_attempt_id, score, confidence, safe_notes)
	return true


## 关卡 LevelSpec 快照（手编 / 生成共用同一份适配对象；字段、默认值与 JSON 契约由 C# LevelSpec 定义）。
func build_spec_snapshot(spec: LevelSpecAdapter) -> Dictionary:
	if spec == null or not spec.is_valid():
		push_error("LevelTelemetryRecorder: LevelSpec 无效，无法生成快照")
		return {}
	return spec.to_dictionary()
