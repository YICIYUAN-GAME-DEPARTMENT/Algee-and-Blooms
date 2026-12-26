extends Node
## 章节与解锁纯数据底座回归（headless）：
##   1. ChapterCatalog 4 幕数据完整性与 next_act_id 边界；
##   2. LevelCatalog 与 GameManager.list_levels() 一致性及旧 .tscn 默认字段兼容；
##   3. 每幕独立蓝花统计、手工首通 +1 / 同种子去重 +1；
##   4. 双重解锁硬条件（全部手工首通 且 蓝花总数 >= unlock_next_cost）与 chapter_unlocked 信号；
##   5. 章内花枝树状解锁（main_tutorial -> branch/random -> finale 防死锁）与测试期全开开关；
##   6. SaveManager 持久化往返（best_steps / handmade_claimed / random_cleared_seeds / unlocked_acts / seen_stories）。
## 运行：godot --headless --path . res://tests/core/ChapterFrameworkTests.tscn

var _passed := 0
var _failed := 0
var _unlocked_signals: Array[int] = []


func _ready() -> void:
	var gm := get_node("/root/GameManager")
	gm.set("automation_run", true)
	EventManager.chapter_unlocked.connect(_on_chapter_unlocked)

	_test_chapter_catalog()
	_test_level_catalog_compat()
	_test_bloom_dedup_and_isolation()
	_test_double_unlock_gate_and_signal()
	_test_branch_tree_and_override()
	_test_persistence_round_trip()
	_test_seen_stories()
	_test_level_select_ui_smoke()

	EventManager.chapter_unlocked.disconnect(_on_chapter_unlocked)
	SaveManager.reset_progress_for_test()
	print("=== ChapterFrameworkTests: %d checks passed, %d failed ===" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)


func _on_chapter_unlocked(act_id: int) -> void:
	_unlocked_signals.append(act_id)


func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("FAIL " + msg)


func _test_chapter_catalog() -> void:
	var ids := ChapterCatalog.chapter_ids()
	_check(ids == [1, 2, 3, 4], "ChapterCatalog 包含 1..4 幕")
	_check(ChapterCatalog.has_chapter(1) and ChapterCatalog.has_chapter(4) and not ChapterCatalog.has_chapter(5),
			"has_chapter 边界")
	_check(ChapterCatalog.next_act_id(1) == 2 and ChapterCatalog.next_act_id(3) == 4 and ChapterCatalog.next_act_id(4) == 0,
			"next_act_id 边界")
	_check(ChapterCatalog.unlock_next_cost(1) > 0 and ChapterCatalog.unlock_next_cost(2) > 0,
			"unlock_next_cost > 0")
	var ch1 := ChapterCatalog.get_chapter(1)
	_check(str(ch1.get("title", "")) == "静默密林", "第 1 幕标题=静默密林")
	var ch4 := ChapterCatalog.get_chapter(4)
	_check("C" in ch4.get("allowed_mechanics", []), "第 4 幕包含机关 C")


func _test_level_catalog_compat() -> void:
	var catalog := LevelCatalog.new()
	var list_a := catalog.list_levels()
	var list_b := GameManager.list_levels()
	_check(list_a.size() >= 10, "扫描到 >=10 个现有关卡（实际 %d）" % list_a.size())
	_check(list_a.size() == list_b.size(), "GameManager.list_levels 与 LevelCatalog 数量一致")
	var has_new_fields := true
	for entry: Dictionary in list_a:
		has_new_fields = has_new_fields and entry.has("act_id") and entry.has("node_role") and entry.has("prereq_level_ids")
	_check(has_new_fields, "旧 .tscn 自动补全 act_id / node_role / prereq_level_ids 默认字段")
	var first_id := int(list_a[0]["id"])
	_check(first_id == 1, "关卡按 level_id 升序排列")


func _test_bloom_dedup_and_isolation() -> void:
	SaveManager.reset_progress_for_test()
	SaveManager.set_unlock_all_override(false)
	var act1_ids: Array[int] = [1, 2, 3]
	var act2_ids: Array[int] = [101, 102]

	var r1 := SaveManager.record_handmade_clear(1, 1, 12, act1_ids)
	_check(int(r1["gained_bloom"]) == 1, "手工关首通 +1 蓝花")
	var r2 := SaveManager.record_handmade_clear(1, 1, 9, act1_ids)
	_check(int(r2["gained_bloom"]) == 0, "同一手工关重复通关不叠加蓝花")
	_check(SaveManager.best_steps_for("level_1") == 9, "重复通关仍刷新更优 best_steps")
	_check(SaveManager.chapter_handmade_blooms(1, act1_ids) == 1, "第 1 幕手工蓝花=1")
	_check(SaveManager.chapter_handmade_blooms(2, act2_ids) == 0, "第 2 幕手工蓝花不受第 1 幕污染")

	var s1 := SaveManager.record_random_clear(1, 4242, act1_ids)
	_check(int(s1["gained_bloom"]) == 1, "随机种子首通 +1 蓝花")
	var s2 := SaveManager.record_random_clear(1, 4242, act1_ids)
	_check(int(s2["gained_bloom"]) == 0, "同幕同随机种子重复通关不叠加")
	var s3 := SaveManager.record_random_clear(1, 4243, act1_ids)
	_check(int(s3["gained_bloom"]) == 1, "同幕不同随机种子 +1 蓝花")
	var s4 := SaveManager.record_random_clear(2, 4242, act2_ids)
	_check(int(s4["gained_bloom"]) == 1, "不同幕相同种子独立计数 +1")
	_check(SaveManager.chapter_random_blooms(1) == 2 and SaveManager.chapter_random_blooms(2) == 1,
			"各幕随机蓝花独立统计")
	_check(SaveManager.chapter_total_blooms(1, act1_ids) == 3, "第 1 幕总蓝花 = 手工1 + 随机2 = 3")


func _test_double_unlock_gate_and_signal() -> void:
	SaveManager.reset_progress_for_test()
	SaveManager.set_unlock_all_override(false)
	_unlocked_signals.clear()
	var act1_ids: Array[int] = [1, 2, 3]
	var cost := ChapterCatalog.unlock_next_cost(1)

	# 仅刷随机种子超过额定蓝花数，但手工关未全首通 -> 不得解锁
	for i in range(cost + 2):
		SaveManager.record_random_clear(1, 1000 + i, act1_ids)
	_check(SaveManager.chapter_total_blooms(1, act1_ids) >= cost, "随机蓝花已达额定数")
	_check(not SaveManager.is_chapter_normally_unlocked(2), "手工关未全首通时不得解锁第 2 幕")
	_check(_unlocked_signals.is_empty(), "未满足双重条件不发 chapter_unlocked 信号")

	# 补齐全部手工关首通 -> 立即解锁第 2 幕并发信号
	SaveManager.record_handmade_clear(1, 1, 5, act1_ids)
	SaveManager.record_handmade_clear(2, 1, 6, act1_ids)
	var last_res := SaveManager.record_handmade_clear(3, 1, 7, act1_ids)
	_check(int(last_res["newly_unlocked_act"]) == 2, "双重条件满足时返回 newly_unlocked_act=2")
	_check(SaveManager.is_chapter_normally_unlocked(2), "第 2 幕已解锁")
	_check(_unlocked_signals == [2], "发射一次 chapter_unlocked(2)")

	# 反例：手工关全首通，但蓝花总数 < unlock_next_cost -> 不得解锁
	SaveManager.reset_progress_for_test()
	_unlocked_signals.clear()
	var act2_ids: Array[int] = [10, 11]
	SaveManager.record_handmade_clear(10, 2, 5, act2_ids)
	SaveManager.record_handmade_clear(11, 2, 6, act2_ids)
	_check(SaveManager.is_chapter_handmade_all_cleared(2, act2_ids), "第 2 幕手工关已全首通")
	_check(not SaveManager.is_chapter_normally_unlocked(3), "蓝花不足额定数时不得解锁第 3 幕")
	_check(_unlocked_signals.is_empty(), "蓝花不足时不发 chapter_unlocked 信号")


func _test_branch_tree_and_override() -> void:
	SaveManager.reset_progress_for_test()
	SaveManager.set_unlock_all_override(false)
	var cost := ChapterCatalog.unlock_next_cost(1)
	var ch_ids: Array[int] = [1, 2, 3, 4]
	var tut_ids: Array[int] = [1, 2]
	var e1 := {"id": 1, "act_id": 1, "node_role": "main_tutorial", "prereq_level_ids": []}
	var e2 := {"id": 2, "act_id": 1, "node_role": "main_tutorial", "prereq_level_ids": [1]}
	var e3 := {"id": 3, "act_id": 1, "node_role": "branch", "prereq_level_ids": [2]}
	var ef := {"id": 4, "act_id": 1, "node_role": "finale", "prereq_level_ids": [2]}

	_check(SaveManager.can_enter_level(e1, ch_ids), "教学 1 可直接进入")
	_check(not SaveManager.can_enter_level(e2, ch_ids), "前置未通时教学 2 锁定")
	_check(not SaveManager.is_chapter_random_unlocked(1, tut_ids), "主干未全通时随机采集区锁定")
	_check(not SaveManager.can_enter_chapter(2), "真实模式下第 2 幕锁定")

	SaveManager.record_handmade_clear(1, 1, 4, ch_ids)
	_check(SaveManager.can_enter_level(e2, ch_ids), "通教学 1 后教学 2 开放")
	SaveManager.record_handmade_clear(2, 1, 5, ch_ids)
	_check(SaveManager.can_enter_level(e3, ch_ids), "通教学 2 后支线开放")
	_check(SaveManager.is_chapter_random_unlocked(1, tut_ids), "主干全通后随机采集区开放")
	_check(not SaveManager.can_enter_level(ef, ch_ids), "蓝花不足 cost-1 时 finale 仍锁定")

	# 补到恰好 cost-1 朵（不含 finale 自身）-> finale 开放防死锁
	var need_random := maxi(cost - 1 - SaveManager.chapter_total_blooms(1, ch_ids), 0)
	for i in range(need_random):
		SaveManager.record_random_clear(1, 9000 + i, ch_ids)
	_check(SaveManager.can_enter_level(ef, ch_ids), "除 finale 外蓝花达标后 finale 开放（无死锁）")

	# 测试期全开开关：允许进入第 2 幕，但真实解锁状态仍为 false
	SaveManager.set_unlock_all_override(true)
	_check(SaveManager.can_enter_chapter(2), "unlock_all_override=true 时可进入第 2 幕")
	_check(not SaveManager.is_chapter_normally_unlocked(2), "unlock_all_override 不污染真实解锁判定")
	SaveManager.set_unlock_all_override(false)


func _test_persistence_round_trip() -> void:
	SaveManager.reset_progress_for_test()
	SaveManager.set_unlock_all_override(false)
	var ids: Array[int] = [1, 2]
	SaveManager.record_handmade_clear(1, 1, 11, ids)
	SaveManager.record_handmade_clear(2, 1, 13, ids)
	for i in range(ChapterCatalog.unlock_next_cost(1)):
		SaveManager.record_random_clear(1, 777 + i, ids)
	SaveManager.mark_story_seen("start:1:test.json")
	SaveManager.save_data()

	SaveManager.reset_progress_for_test()
	_check(SaveManager.best_steps_for("level_1") == -1 and not SaveManager.is_chapter_normally_unlocked(2),
			"清空内存后状态为空")
	SaveManager.load_data()
	_check(SaveManager.best_steps_for("level_1") == 11 and SaveManager.best_steps_for("level_2") == 13,
			"load_data 还原 best_steps")
	_check(SaveManager.chapter_handmade_blooms(1, ids) == 2, "load_data 还原 handmade_claimed")
	_check(SaveManager.chapter_random_blooms(1) == ChapterCatalog.unlock_next_cost(1),
			"load_data 还原 random_cleared_seeds")
	_check(SaveManager.is_chapter_normally_unlocked(2), "load_data 还原 unlocked_acts（防倒锁）")
	_check(SaveManager.has_seen_story("start:1:test.json"), "load_data 还原 seen_stories")


func _test_seen_stories() -> void:
	SaveManager.reset_progress_for_test()
	_check(not SaveManager.has_seen_story("start:1:a.json"), "未读剧情返回 false")
	SaveManager.mark_story_seen("start:1:a.json")
	_check(SaveManager.has_seen_story("start:1:a.json"), "标记后返回 true")


func _test_level_select_ui_smoke() -> void:
	SaveManager.reset_progress_for_test()
	SaveManager.set_unlock_all_override(true)
	GameManager.current_chapter_id = 1
	GameManager.last_played_level_id = 0
	GameManager.pending_map_relay = {"from_id": 1, "to_id": 2, "to_path": "res://Scenes/Levels/Level_02_xxx.tscn", "act_id": 1}
	var consumed := GameManager.consume_map_relay()
	_check(int(consumed.get("from_id", 0)) == 1 and int(consumed.get("to_id", 0)) == 2,
			"consume_map_relay 返回待播接力信息")
	_check(GameManager.consume_map_relay().is_empty(), "consume_map_relay 读取后立即清空")

	var ps := load("res://Scenes/UI/LevelSelect.tscn") as PackedScene
	_check(ps != null, "LevelSelect.tscn 可正常加载")
	if ps == null:
		return
	var ui := ps.instantiate() as Control
	add_child(ui)

	var map_tex := ui.get_node("Frame/Layout/MapBorder/MapClip/MapCanvas/MapTexture") as TextureRect
	var map_act_title := ui.get_node("Frame/Layout/MapBorder/MapClip/MapActTitle") as Label
	var paths_layer := ui.get_node("Frame/Layout/MapBorder/MapClip/MapCanvas/PathsLayer") as Node2D
	var landmarks_layer := ui.get_node("Frame/Layout/MapBorder/MapClip/MapCanvas/LandmarksLayer") as Control
	var zone_drawer := ui.get_node("Frame/Layout/MapBorder/MapClip/ZoneDrawer") as PanelContainer
	var bloom_label := ui.get_node("Frame/Layout/Header/BloomPill/Row/BloomLabel") as Label
	var survey_popup := ui.get_node("SurveyPopup") as ColorRect

	var act1_levels := GameManager.list_levels_in_chapter(1)
	_check(int(ui.get("_current_act")) == 1, "LevelSelect 默认进入第 1 幕")
	_check(map_act_title.text.contains("第 1 幕"), "地图内标题显示第 1 幕")
	_check(map_tex.texture != null, "第 1 幕大地图贴图已挂载")
	_check(paths_layer.get_child_count() == 3,
			"第 1 幕 3 条贴合小径 Path2D 路线已渲染（实际 %d）" % paths_layer.get_child_count())
	_check(landmarks_layer.get_child_count() == 5,
			"第 1 幕加载全部 5 块 PS 地标抠图（实际 %d）" % landmarks_layer.get_child_count())

	var zone_btns: Dictionary = ui.get("_zone_buttons")
	var total_distributed := 0
	for zid: String in zone_btns.keys():
		var zb := zone_btns[zid] as MapLandmarkButton
		if zb != null and not zb.is_survey:
			total_distributed += zb.levels.size()
	_check(total_distributed == act1_levels.size(),
			"全部手工关已均匀分配到第 1 幕区域地标（实际 %d，期望 %d）" % [total_distributed, act1_levels.size()])

	# 打开多关区域的关卡气泡抽屉并关闭
	var camp_btn := zone_btns.get("zone_01_camp") as MapLandmarkButton
	_check(camp_btn != null and camp_btn.levels.size() >= 2, "zone_01_camp 挂载多关")
	if camp_btn != null:
		ui.call("_open_zone_drawer", camp_btn)
		_check(zone_drawer.visible, "打开区域关卡气泡抽屉 ZoneDrawer")
		ui.call("_close_zone_drawer")
		_check(not zone_drawer.visible, "关闭区域关卡气泡抽屉 ZoneDrawer")

	# 记录 1 朵手工首通 + 1 朵随机探索后刷新第 1 幕，核对蓝花计数
	var act1_ids := GameManager.handmade_level_ids_in_chapter(1)
	SaveManager.record_handmade_clear(1, 1, 10, act1_ids)
	SaveManager.record_random_clear(1, 12345, act1_ids)
	ui.call("_select_chapter", 1)
	_check(bloom_label.text == "2 / %d" % ChapterCatalog.unlock_next_cost(1),
			"BloomLabel 显示 2 / %d（实际 %s）" % [ChapterCatalog.unlock_next_cost(1), bloom_label.text])

	# unlock_all_override=true 时可通过框内页码点切换第 1..4 幕
	for act_id in [2, 3, 4]:
		ui.call("_on_dot_pressed", act_id)
		_check(int(ui.get("_current_act")) == act_id, "测试全开下可切换至第 %d 幕" % act_id)
		_check(map_tex.texture != null, "第 %d 幕大地图贴图非空" % act_id)

	# 关闭全开开关后，未解锁第 2 幕点击被拦截
	SaveManager.set_unlock_all_override(false)
	ui.call("_select_chapter", 1)
	ui.call("_on_dot_pressed", 2)
	_check(int(ui.get("_current_act")) == 1, "真实锁定状态下点击未解锁第 2 幕不会切幕")

	# 探索区弹窗开关
	ui.call("_open_survey_popup")
	_check(survey_popup.visible, "打开探索区难度弹窗")
	ui.call("_close_survey_popup")
	_check(not survey_popup.visible, "关闭探索区难度弹窗")

	remove_child(ui)
	ui.queue_free()
	SaveManager.set_unlock_all_override(BuildInfo.is_dev() or BuildInfo.is_qa())
	_check(not SaveManager.has_seen_story("start:1:b.json"), "其他剧情不受影响")
	_check(not SaveManager.has_seen_story(""), "空 key 始终返回 false")
