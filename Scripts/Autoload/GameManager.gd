extends Node
## ============================================================================
## GameManager  —  全局游戏状态与场景流转 (Autoload)
## ----------------------------------------------------------------------------
## 职责：持有顶层状态机、当前关卡信息、场景切换；玩法细节下沉到关卡。
## 数值配置：balance（Balance.tres）——实现层唯一读取处，脚本勿再硬编码。
## ============================================================================

const BALANCE_PATH := "res://Resources/Config/Balance.tres"
## 关卡目录（与 LevelSelect 一致；LevelTemplate 不算可玩关）
const LEVELS_DIR := "res://Scenes/Levels"

enum State { BOOT, MENU, PLAYING }

var state: State = State.BOOT
## headless 自动化（--generated-smoke）不创建 / 写入玩家 rating 记录。
var automation_run := false

## 全局数值配置（只读使用）
var balance: Balance = null

## 当前运行的关卡（由 LevelSelect 写入；用于重开/结算返回选关）
var current_level_scene := ""
## 下一次场景切换的原因（rating attempt 落盘用）：restart / next / exit；空 = 普通进入。
var _pending_exit_result := ""
## 选关界面路径（结算"回选关"用）
var level_select_scene := "res://Scenes/UI/LevelSelect.tscn"
## 主菜单路径
var main_menu_scene := "res://Scenes/UI/MainMenu.tscn"

# ── 随机关卡（S7）─────────────────────────────────────────────
## 生成模式：关卡由 LevelSpec 运行时重建，不读关卡场景里的手编内容。
const GENERATED_LEVEL_SCENE := "res://Scenes/Levels/LevelTemplate.tscn"
const GENERATION_SERVICE_SCRIPT := "res://Scripts/Algorithms/Generation/GenerationService.cs"
## 生成前先进入加载场景（进度条 + 小游戏）；由 LoadingScreen 分帧驱动生成。
const LOADING_SCENE := "res://Scenes/UI/LoadingScreen.tscn"
## 加载阶段换种子重试的最大次数（生成失败 / 分数低于档位下限时）。
const LOADING_RETRIES := 5

var generated_mode := false
var generated_act_id := 0 # 0 = 主菜单自由随机模式；1..4 = 对应章节随机采集区
var current_chapter_id := 1
var last_played_level_id := 0
var pending_map_relay: Dictionary = {}
var _catalog: LevelCatalog = LevelCatalog.new()
var generated_seed := 0
var generated_decor_code := ""
var generated_tier := "normal"
var generated_spec_json := ""
var generated_route := ""
## v6.1 P3：pending = 生成已放行但规范路线仍在后台求解。
var generated_route_status := "found"
var generated_existence_status := ""
var generated_tmax := 0
var generated_score := 0
var generated_score_tier := ""
var generated_scoring_version := 0
var generated_steps := 0
var generated_tags: Array = []
## 评分 v3 交互特征（H / Deception / Cuts / Contention / L_tight），写入评分记录
var generated_features: Dictionary = {}
## V6 承诺证书（最终生成结果；写入 rating attempt，不改变展示分）
var generated_certificate: Dictionary = {}
var generated_index := 0
var generated_base_tier := "normal"
## 每次成功应用生成结果 +1（供 headless smoke 等待异步加载完成）。
var generated_serial := 0
var generated_obstacle_model := "poisson"
## 默认身体×花海演化生成器（evolution）；其余模型仍可通过参数或命令行 --generator=... 指定。
var generated_generator_model := "evolution"
## 生成模式（v3）：template / free / route_first；requested 是 p_free 策略请求值
var generated_generation_mode := "route_first"
var generated_template_id := "route_first"
var generated_requested_mode := "template"

## 人工验收：--generated-play --seed=<n> 复现指定种子。
var _cli_seed := 0
var _generation: RefCounted = null
var _loading_seed := 0
var _loading_tier := "normal"
var _loading_apply_floor := false


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for arg in args:
		if arg == "--build-info":
			_print_build_info()
			get_tree().quit(0)
			return
		if arg.begins_with("--build-info-file="):
			_write_build_info_file(arg.trim_prefix("--build-info-file="))
			get_tree().quit(0)
			return
	_load_balance()
	state = State.MENU
	if BuildInfo.is_qa() or BuildInfo.is_dev():
		for arg in args:
			if arg.begins_with("--generator="):
				generated_generator_model = arg.trim_prefix("--generator=")
			elif arg.begins_with("--model="):
				generated_obstacle_model = arg.trim_prefix("--model=")
			elif arg.begins_with("--tier="):
				generated_tier = arg.trim_prefix("--tier=")
			elif arg.begins_with("--seed="):
				_cli_seed = int(arg.trim_prefix("--seed="))
	if "--generated-smoke" in args and (BuildInfo.is_qa() or BuildInfo.is_dev()):
		automation_run = true
		call_deferred("_run_generated_smoke")
	elif "--generated-play" in args and (BuildInfo.is_qa() or BuildInfo.is_dev()):
		call_deferred("_auto_start_generated_play")


func _print_build_info() -> void:
	if BuildInfo.generator_version == 0:
		_ensure_generation_service()
	print(JSON.stringify(BuildInfo.as_dict()))


func _write_build_info_file(path: String) -> void:
	if BuildInfo.generator_version == 0:
		_ensure_generation_service()
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("GameManager: 无法写 build-info 文件 %s" % path)
		return
	f.store_string(JSON.stringify(BuildInfo.as_dict()))
	f.close()


func _exit_tree() -> void:
	_stop_generated_prefetch()


## 直接进入随机关卡（人工验收入口）：godot --path . -- --generated-play --generator=commitment --tier=expert
func _auto_start_generated_play() -> void:
	await get_tree().process_frame
	if _cli_seed > 0:
		start_generated_level(_cli_seed, generated_tier, true,
				generated_obstacle_model, generated_generator_model)
		return
	start_generated_mode(generated_tier, generated_obstacle_model, generated_generator_model)


func _load_balance() -> void:
	balance = load(BALANCE_PATH) as Balance
	if balance == null:
		push_error("GameManager: 无法加载 Balance.tres (%s)" % BALANCE_PATH)
	# Balance.tres 为静态配置，运行时禁止修改实例


# ── 关卡入口 ───────────────────────────────────────────────────
## LevelSelect 调用：进入指定关卡场景文件
func start_level(scene_path: String, exit_result: String = "") -> void:
	_pending_exit_result = exit_result
	current_level_scene = scene_path
	var entry := _catalog.find_entry_by_path(scene_path)
	if not entry.is_empty():
		current_chapter_id = int(entry.get("act_id", 1))
		last_played_level_id = int(entry.get("id", 0))
	state = State.PLAYING
	change_scene(scene_path)


## 选关大地图读取并清空待播放的「下一关」过场接力信息（方案 ②）。
func consume_map_relay() -> Dictionary:
	if pending_map_relay.is_empty():
		return {}
	var copy := pending_map_relay.duplicate()
	pending_map_relay = {}
	return copy


## Level 退出时调用；返回并清空本次场景切换原因。
func consume_exit_result() -> String:
	var result := _pending_exit_result
	_pending_exit_result = ""
	return result


func restart_level() -> void:
	# 经选关进入时重开指定关卡；若直接 F6 运行某关卡场景（无记录），
	# 回退为重载当前场景自身，保证编辑器调试时按钮也可用。
	_pending_exit_result = "restart"
	var target := current_level_scene
	if target == "":
		var cs := get_tree().current_scene
		if cs != null and cs.scene_file_path != "":
			target = cs.scene_file_path
	if target != "":
		change_scene(target)


# ── 随机关卡（S7）─────────────────────────────────────────────
## 主菜单入口：按所选难度/障碍模型/生成模型起步，接力继续沿难度阶梯升档。
## 默认走身体×花海演化生成器（evolution）；其余模型仍可通过参数或命令行指定。
func start_generated_mode(tier: String = "normal", model: String = "", generator: String = "evolution",
		act_id: int = 0) -> void:
	generated_act_id = act_id if ChapterCatalog.has_chapter(act_id) else 0
	if generated_act_id > 0:
		current_chapter_id = generated_act_id
	generated_base_tier = tier if tier in ["easy", "normal", "hard", "expert"] else "normal"
	if not model.is_empty():
		generated_obstacle_model = model
	if not generator.is_empty():
		generated_generator_model = generator
	generated_index = 0
	start_generated_level(_random_seed(), generated_base_tier)


## 章节内随机采集区入口：绑定 act_id，通关后给对应幕次记 +1 蓝花并切到对应幕次装饰。
func start_chapter_random(act_id: int, tier: String = "normal") -> void:
	if not ChapterCatalog.has_chapter(act_id):
		push_warning("GameManager: 未知章节 act_id=%d" % act_id)
		return
	start_generated_mode(tier, generated_obstacle_model, generated_generator_model, act_id)


## 请求生成一张随机关卡：先进入加载场景，实际生成由 LoadingScreen 分帧驱动。
## reset_progress=true 表示新一轮（主菜单指定种子），会重置接力进度与基准难度。
## require_floor=false 用于玩家指定种子：优先复现该种子，不做档位下限重试。
func start_generated_level(seed_value: int, tier: String = "", reset_progress: bool = false,
		model: String = "", generator: String = "", require_floor: bool = true,
		exit_result: String = "") -> void:
	_pending_exit_result = exit_result
	generated_seed = seed_value
	if not model.is_empty():
		generated_obstacle_model = model
	if not generator.is_empty():
		generated_generator_model = generator
	if not tier.is_empty():
		generated_tier = tier
	if reset_progress:
		generated_index = 0
		generated_base_tier = generated_tier
	_loading_seed = seed_value
	_loading_tier = generated_tier
	_loading_apply_floor = require_floor and not reset_progress
	state = State.PLAYING
	change_scene(LOADING_SCENE)


## LoadingScreen 读取的生成上下文。
func loading_context() -> Dictionary:
	return {
		"seed": _loading_seed,
		"tier": _loading_tier,
		"index": generated_index,
		"act_id": generated_act_id,
		"apply_floor": _loading_apply_floor,
		"retries": LOADING_RETRIES,
		"obstacle_model": generated_obstacle_model,
		"generator_model": generated_generator_model,
	}


## 加载屏复用的生成服务（缓存 / 分帧任务）。
func generation_service() -> RefCounted:
	_ensure_generation_service()
	return _generation


func _ensure_generation_service() -> void:
	if _generation != null:
		return
	_generation = load(GENERATION_SERVICE_SCRIPT).new()
	_generation.call("SetupCache", "", 50)
	BuildInfo.generator_version = int(_generation.call("GetGeneratorVersion"))


## 加载屏判定：结果是否可用（含档位分数下限）。
func generated_data_acceptable(data: Dictionary, tier: String, apply_floor: bool) -> bool:
	return _generated_acceptable(data, tier, apply_floor)


## v6.1 P3：轮询后台规范路线；状态变化时更新 GameManager 缓存字段。
## 返回 {} 表示无变化；status=found/unknown 表示本次刚完成。
func poll_generated_route() -> Dictionary:
	if not generated_mode or _generation == null:
		return {}
	var raw: String = str(_generation.call("PollRoute"))
	if raw.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(raw)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	var data: Dictionary = parsed
	var status := str(data.get("status", "none"))
	if status == "none":
		if generated_route_status == "pending":
			generated_route_status = "unknown"
			return {"status": "unknown", "reason": "后台解未启动"}
		return {}
	if status == generated_route_status:
		return {}
	if status == "found":
		generated_route_status = "found"
		generated_route = str(data.get("route", ""))
		generated_steps = int(data.get("steps", generated_steps))
		var score := int(data.get("score", 0))
		if score > 0:
			generated_score = score
			generated_score_tier = _score_tier(generated_score)
		if BuildInfo.is_qa() or BuildInfo.is_dev():
			print("[Generated] route found steps=%d score=%d elapsed=%dms" % [
				generated_steps, generated_score, int(data.get("elapsed_ms", 0))])
		return data
	if status == "unknown":
		generated_route_status = "unknown"
		generated_route = ""
		if BuildInfo.is_qa() or BuildInfo.is_dev():
			print("[Generated] route unknown: %s" % str(data.get("reason", "")))
		return data
	return {}


## 应用一次成功生成结果并进入关卡；失败返回 false（不切场景）。
func apply_generated_result(data: Dictionary, seed_value: int) -> bool:
	if not _generated_ok(data):
		return false
	generated_mode = true
	generated_seed = seed_value
	generated_serial += 1
	generated_spec_json = str(data.get("spec_json", ""))
	generated_route = str(data.get("route", ""))
	generated_route_status = str(data.get("route_status", "found"))
	if not generated_route.is_empty():
		generated_route_status = "found"
	elif generated_route_status.is_empty():
		generated_route_status = "unknown"
	generated_existence_status = str(data.get("existence_status", ""))
	generated_tmax = int(data.get("tmax", 0))
	generated_score = int(data.get("score", 0))
	generated_score_tier = str(data.get("score_tier", ""))
	generated_scoring_version = int(data.get("scoring_version", 0))
	if generated_score_tier.is_empty():
		generated_score_tier = _score_tier(generated_score)
	generated_steps = int(data.get("steps", 0))
	generated_obstacle_model = str(data.get("obstacle_model", generated_obstacle_model))
	generated_generator_model = str(data.get("generator_model", generated_generator_model))
	generated_generation_mode = str(data.get("generation_mode", "route_first"))
	generated_template_id = str(data.get("template_id", "route_first"))
	generated_requested_mode = generated_generator_model if generated_generator_model in ["existence", "evolution"] \
			else _requested_mode_for(generated_tier, generated_seed, generated_index)
	generated_tags = data.get("tags", [])
	if typeof(generated_tags) != TYPE_ARRAY:
		generated_tags = []
	var features: Variant = data.get("features", {})
	generated_features = features if typeof(features) == TYPE_DICTIONARY else {}
	var certificate: Variant = data.get("certificate", {})
	generated_certificate = certificate if typeof(certificate) == TYPE_DICTIONARY else {}
	if BuildInfo.is_qa() or BuildInfo.is_dev():
		print("[Generated] seed=%d tier=%s mode=%s/%s model=%s/%s score=%d(%s) steps=%d" % [
			generated_seed, generated_tier, generated_generation_mode, generated_template_id,
			generated_generator_model, generated_obstacle_model,
			generated_score, generated_score_tier, generated_steps])
	current_level_scene = GENERATED_LEVEL_SCENE
	state = State.PLAYING
	change_scene(GENERATED_LEVEL_SCENE)
	if not automation_run:
		_prefetch_next_generated_level()
	return true


func _prefetch_next_generated_level() -> void:
	_ensure_generation_service()
	var next_index := generated_index + 1
	var next_seed := generated_seed + 1
	var next_tier := _tier_for_generated_index(next_index)
	_generation.call("SetObstacleModel", generated_obstacle_model)
	_generation.call("SetGeneratorModel", generated_generator_model)
	_generation.call("SetActId", generated_act_id)
	_generation.call("Prefetch", next_seed, next_tier, next_index)


func _stop_generated_prefetch() -> void:
	if _generation != null:
		_generation.call("StopPrefetch")


## 加载阶段彻底失败：回主菜单，不留下半成品状态。
func fail_generated(message: String) -> void:
	push_error("GameManager: 随机关卡生成失败（%s）" % message)
	generated_mode = false
	back_to_main_menu()


## 障碍模型的中文名（HUD 显示用）。
func generated_model_label() -> String:
	return {
		"blue_noise": "蓝噪声",
		"noise_cluster": "噪声簇",
		"wall_growth": "贴墙生长",
	}.get(generated_obstacle_model, "Poisson 簇")


## 生成模型的中文名（HUD 显示用）；按实际结果标注模板 / 链式降级。
func generated_generator_label() -> String:
	if generated_generation_mode == "fallback_physarum":
		return "黏菌枝干（模板降级）"
	if generated_generation_mode == "fallback":
		return "经典路线（模板降级）"
	if generated_generation_mode == "template":
		if not generated_template_id.is_empty():
			return "模板机关 %s" % generated_template_id
		return "模板机关"
	if generated_generation_mode == "commitment":
		return "承诺生成 %s" % generated_template_id
	if generated_generation_mode == "existence":
		return "存在性族 %s" % generated_template_id
	if generated_generation_mode == "motif_route":
		return "目的基元 %s" % generated_template_id
	if generated_generation_mode == "evolution":
		if not generated_template_id.is_empty():
			return "花海演化 %s" % generated_template_id
		return "花海演化"
	return {"commitment": "承诺生成", "physarum": "黏菌枝干", "template": "模板机关",
			"motif": "目的基元", "evolution": "花海演化"}.get(
			generated_generator_model, "经典路线")


## 原始分刻度 → 难度档（ScoringVersion 6：扩展 Master 100–149 / Abyss 150+）。
func _score_tier(score: int) -> String:
	if score < 35:
		return "Easy"
	if score < 48:
		return "Normal"
	if score < 60:
		return "Hard"
	if score < 100:
		return "Expert"
	return "Master" if score < 150 else "Abyss"


func generated_score_tier_label() -> String:
	return generated_score_tier if not generated_score_tier.is_empty() else _score_tier(generated_score)


func _generated_ok(data: Dictionary) -> bool:
	return not data.is_empty() and bool(data.get("success", false)) \
			and not str(data.get("spec_json", "")).is_empty()


## 随机接力时按档位设置分数下限；与 BranchScoreSchemes 的档位阈值对齐（Easy<35 / Normal<48 / Hard<60）。
func _score_floor(tier: String) -> int:
	return {"normal": 35, "hard": 48, "expert": 58}.get(tier, 0)


func _generated_acceptable(data: Dictionary, tier: String, apply_floor: bool) -> bool:
	if not _generated_ok(data):
		return false
	# commitment / existence / motif / evolution 不走 v4 分数下限（各自内部已做质量与门控筛选）。
	if str(data.get("generator_model", "")) in ["commitment", "existence", "motif", "evolution"] \
			or str(data.get("generation_mode", "")) in ["commitment", "existence", "motif_route", "evolution"]:
		return true
	if not apply_floor:
		return true
	var score := int(data.get("score", 0))
	var floor_score := _score_floor(tier)
	if score < floor_score:
		if BuildInfo.is_qa() or BuildInfo.is_dev():
			print("[Generated] rejected seed=%d score=%d < floor=%d (%s)" % [
				int(data.get("seed", 0)), score, floor_score, tier])
		return false
	return true


func _random_seed() -> int:
	return int(Time.get_ticks_usec() % 1_000_000_000) + 1


## v3 生成模式策略：模板为主，按 p_free 周期性走自由模式；每 5 关保底 1 次
func _requested_mode_for(tier: String, seed_value: int, index: int) -> String:
	if index % 5 == 4:
		return "free"
	var p_free: float = {
		"easy": 0.10,
		"normal": 0.15,
		"hard": 0.25,
		"expert": 0.30,
	}.get(tier, 0.15)
	var roll := int(abs(hash("%d:%d" % [seed_value, index])) % 1000)
	return "free" if roll < int(p_free * 1000.0) else "template"


## 接力难度曲线：以起始档为基准，每 3 关升一档（最高 expert）。
func _tier_for_generated_index(index: int) -> String:
	var order := ["easy", "normal", "hard", "expert"]
	var base := order.find(generated_base_tier)
	if base < 0:
		base = 1
	var step := 0
	if index >= 13:
		step = 3
	elif index >= 8:
		step = 2
	elif index >= 3:
		step = 1
	return order[mini(base + step, 3)]


func _run_generated_smoke() -> void:
	# 可选参数：--generator=physarum、--model=wall_growth、--tier=expert
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--generator="):
			generated_generator_model = arg.trim_prefix("--generator=")
		elif arg.begins_with("--model="):
			generated_obstacle_model = arg.trim_prefix("--model=")
		elif arg.begins_with("--tier="):
			generated_tier = arg.trim_prefix("--tier=")
	start_generated_level(20261125, generated_tier, true,
		generated_obstacle_model, generated_generator_model)
	for index in range(4):
		# 生成已改为「加载场景 + 分帧」，这里等异步结果：serial 变化且关卡 state 就绪。
		var seen_serial := generated_serial
		var level_state: Variant = null
		var deadline := Time.get_ticks_msec() + 60000
		while Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
			if generated_serial == seen_serial:
				continue
			var scene := get_tree().current_scene
			if scene != null and scene.get("state") != null:
				level_state = scene.get("state")
				break
		if level_state == null:
			push_error("[Smoke] 第 %d 关加载超时或未生成 LevelState" % index)
			get_tree().quit(1)
			return
		# v6.1 存在性模型：等后台规范路线补齐（pending → found/unknown）。
		var route_deadline := Time.get_ticks_msec() + 15000
		while generated_route_status == "pending" and Time.get_ticks_msec() < route_deadline:
			await get_tree().process_frame
			poll_generated_route()
		if generated_route_status != "found" or generated_route.is_empty():
			push_error("[Smoke] 后台规范路线未就绪（status=%s）" % generated_route_status)
			get_tree().quit(1)
			return

		var accepted_all := true
		for ch in generated_route:
			var dir := Vector2i.ZERO
			match ch:
				"A": dir = Vector2i.LEFT
				"D": dir = Vector2i.RIGHT
				"W": dir = Vector2i.UP
				"S": dir = Vector2i.DOWN
			var res: Variant = level_state.call("step", dir)
			if not bool(res.accepted):
				accepted_all = false
				break
		var won: bool = accepted_all and level_state.get("head") == level_state.get("goal_cell")
		print("[Smoke] index=%d seed=%d model=%s/%s score=%d(%s) route_steps=%d accepted=%s won=%s" % [
			index, generated_seed, generated_generator_model, generated_obstacle_model,
			generated_score, generated_score_tier, generated_route.length(), accepted_all, won])
		if not won:
			push_error("[Smoke] 随机关卡规范路线未通关（seed=%d）" % generated_seed)
			get_tree().quit(1)
			return
		if index < 3:
			start_next_level()
	print("[Smoke] done")
	get_tree().quit(0)


func back_to_level_select() -> void:
	_stop_generated_prefetch()
	generated_mode = false
	generated_act_id = 0
	generated_spec_json = ""
	generated_route = ""
	generated_route_status = "found"
	generated_existence_status = ""
	generated_features = {}
	generated_certificate = {}
	generated_scoring_version = 0
	generated_decor_code = ""
	_pending_exit_result = "exit"
	state = State.MENU
	change_scene(level_select_scene)


func back_to_main_menu() -> void:
	_stop_generated_prefetch()
	generated_mode = false
	generated_act_id = 0
	generated_spec_json = ""
	generated_route = ""
	generated_route_status = "found"
	generated_existence_status = ""
	generated_features = {}
	generated_certificate = {}
	generated_scoring_version = 0
	generated_decor_code = ""
	pending_map_relay = {}
	_pending_exit_result = "exit"
	state = State.MENU
	change_scene(main_menu_scene)


# ── 关卡列表 / 章节目录 / 下一关 ──────────────────────────────
## 委托 LevelCatalog 扫描 Scenes/Levels 下的可玩关卡，按 level_id 升序。
func list_levels() -> Array[Dictionary]:
	return _catalog.list_levels()


func list_chapters() -> Array[Dictionary]:
	return ChapterCatalog.all_chapters()


func list_levels_in_chapter(act_id: int) -> Array[Dictionary]:
	return _catalog.list_levels_in_chapter(act_id)


func handmade_level_ids_in_chapter(act_id: int) -> Array[int]:
	return _catalog.handmade_level_ids_in_chapter(act_id)


func tutorial_level_ids_in_chapter(act_id: int) -> Array[int]:
	return _catalog.tutorial_level_ids_in_chapter(act_id)


## "下一关"：生成模式沿 seed+1 接力并按局数升档；手编关卡优先走同章下一位。
func start_next_level() -> void:
	if generated_mode:
		generated_index += 1
		start_generated_level(generated_seed + 1, _tier_for_generated_index(generated_index),
				false, "", "", true, "next")
		return
	var cs := get_tree().current_scene
	var cur := cs.scene_file_path if cs != null else ""
	var cur_entry := _catalog.find_entry_by_path(cur)
	var next_path := _catalog.find_next_in_chapter(cur)
	if next_path.is_empty():
		back_to_level_select()
		return
	if automation_run or DisplayServer.get_name() == "headless" or _is_reduced_motion():
		start_level(next_path, "next")
		return
	var next_entry := _catalog.find_entry_by_path(next_path)
	var act_id := int(cur_entry.get("act_id", current_chapter_id))
	pending_map_relay = {
		"from_id": int(cur_entry.get("id", 0)),
		"to_id": int(next_entry.get("id", 0)),
		"to_path": next_path,
		"act_id": act_id,
	}
	current_chapter_id = act_id
	_pending_exit_result = "next"
	state = State.MENU
	change_scene(level_select_scene)


## 特殊种子辨认码路由：匹配手工关（LEVEL_01 / LEVEL_1 / LEVEL1 / 关卡 decor_seed_code），绝不劫持纯数字种子。
func resolve_special_level_code(seed_code: String) -> String:
	var code := seed_code.strip_edges().to_upper()
	if code.is_empty() or code.is_valid_int():
		return ""
	for entry: Dictionary in list_levels():
		var lid := int(entry.get("id", 0))
		var dc := str(entry.get("decor_seed_code", "")).strip_edges().to_upper()
		if (not dc.is_empty() and code == dc) \
				or code == ("LEVEL_%d" % lid) \
				or code == ("LEVEL%d" % lid) \
				or code == ("LEVEL_%02d" % lid):
			return str(entry.get("path", ""))
	return ""


## 结算 / 暂停界面的"下一关"（支持辨认码）：
##   - 命中手工关辨认码（LEVEL_01~07 等）→ 直接切到对应手工关
##   - 留空 → 随机
##   - 纯数字 → 原样作为随机种子复现
##   - 英文词 / 特殊装饰预设（如 CLEAR_VIEW）→ FNV-1a 确定性哈希为随机种子并保留预设装饰码
func start_next_level_with_code(tier: String = "", seed_code: String = "") -> void:
	var raw := seed_code.strip_edges()
	var special_path := resolve_special_level_code(raw)
	if not special_path.is_empty():
		_stop_generated_prefetch()
		generated_mode = false
		generated_spec_json = ""
		generated_route = ""
		generated_route_status = "found"
		generated_existence_status = ""
		generated_features = {}
		generated_certificate = {}
		generated_scoring_version = 0
		generated_decor_code = ""
		start_level(special_path, "next")
		return
	if raw.is_empty():
		generated_decor_code = ""
		start_next_level_with(tier, 0)
		return
	if raw.is_valid_int():
		generated_decor_code = ""
		start_next_level_with(tier, maxi(int(raw), 0))
		return
	var norm := raw.to_upper()
	generated_decor_code = norm if LevelDecorator.SPECIAL_SEED_PRESETS.has(norm) else ""
	var hashed := LevelDecorator.fnv1a_32("SEED:" + norm)
	start_next_level_with(tier, hashed)


## 结算 / 暂停界面的"下一关"：可指定下一关难度与种子（seed<=0 = 随机）。
## 手编关卡忽略难度 / 种子，仍按列表下一位；指定种子时优先复现、不做档位下限重试。
func start_next_level_with(tier: String = "", seed_value: int = 0) -> void:
	if not generated_mode:
		start_next_level()
		return
	generated_index += 1
	generated_tier = tier if tier in ["easy", "normal", "hard", "expert"] \
			else _tier_for_generated_index(generated_index)
	var explicit_seed := seed_value > 0
	start_generated_level(seed_value if explicit_seed else _random_seed(), generated_tier,
			false, "", "", not explicit_seed, "next")


# ── 场景流转（含方案 A 孔版网点波浪转场）────────────────────
const TRANSITION_SCENE := preload("res://Scenes/UI/SceneTransition.tscn")
var _transition_layer: CanvasLayer = null
var _transitioning := false
var _transition_in_fade_out := false
var _transition_target := ""
var _transition_seq := 0
var _transition_tween: Tween = null


func _is_reduced_motion() -> bool:
	var sm := get_node_or_null("/root/SettingsManager")
	if sm == null:
		return false
	var v: Variant = sm.get("reduced_motion")
	return v != null and bool(v)


func _ensure_transition_layer() -> ColorRect:
	if _transition_layer == null or not is_instance_valid(_transition_layer):
		_transition_layer = TRANSITION_SCENE.instantiate() as CanvasLayer
		add_child(_transition_layer)
	return _transition_layer.get_node("Overlay") as ColorRect


func change_scene(target_path: String) -> void:
	if automation_run or DisplayServer.get_name() == "headless":
		get_tree().change_scene_to_file(target_path)
		return
	if _transitioning and not _transition_in_fade_out:
		_transition_target = target_path
		return
	_start_scene_transition(target_path)


func _start_scene_transition(target_path: String) -> void:
	_transition_seq += 1
	var my_seq := _transition_seq
	if is_instance_valid(_transition_tween):
		_transition_tween.kill()
		_transition_tween = null
	_transitioning = true
	_transition_in_fade_out = false
	_transition_target = target_path
	var overlay := _ensure_transition_layer()
	var mat := overlay.material as ShaderMaterial
	if mat == null:
		get_tree().change_scene_to_file(_transition_target)
		_transitioning = false
		return
	var rm := _is_reduced_motion()
	var dur := 0.16 if rm else 0.28
	var cur_prog := clampf(float(mat.get_shader_parameter("progress")), 0.0, 1.0)
	mat.set_shader_parameter("reduced_motion", 1.0 if rm else 0.0)
	mat.set_shader_parameter("invert", 0.0)
	mat.set_shader_parameter("progress", cur_prog)
	if cur_prog < 0.999:
		var tw_in := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
		_transition_tween = tw_in
		tw_in.tween_property(mat, "shader_parameter/progress", 1.0, maxf(dur * (1.0 - cur_prog), 0.01)) \
				.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
		tw_in.tween_callback(_finish_transition_in.bind(my_seq, mat, dur))
	else:
		_finish_transition_in(my_seq, mat, dur)


func _finish_transition_in(my_seq: int, mat: ShaderMaterial, dur: float) -> void:
	if my_seq != _transition_seq:
		return
	_transition_tween = null
	_transition_in_fade_out = true
	get_tree().change_scene_to_file(_transition_target)
	await get_tree().process_frame
	if my_seq != _transition_seq:
		return
	mat.set_shader_parameter("invert", 1.0)
	mat.set_shader_parameter("progress", 1.0)
	var tw_out := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_transition_tween = tw_out
	tw_out.tween_property(mat, "shader_parameter/progress", 0.0, dur) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw_out.tween_callback(_finish_transition_out.bind(my_seq))


func _finish_transition_out(my_seq: int) -> void:
	if my_seq != _transition_seq:
		return
	_transition_tween = null
	_transition_in_fade_out = false
	_transitioning = false
