class_name EditorIntentController
extends RefCounted
## ============================================================================
## EditorIntentController — 关卡编辑器一键「意图与逃课体检」控制器
## ----------------------------------------------------------------------------
## 负责：调用 C# ExactBfsSolver / CounterfactualRunner（经 LevelState），
##       运行最优解、no_cut、shield_off 与全部适用意图监视器，展示结果并支持
##       将任意最优解或逃课反例路线高亮回 2D 蓝图。
## 不负责：创建 UI 节点（全部由 LevelEditor.tscn 声明）或修改玩法规则。
## ============================================================================

const AUDIT_BUDGET := 2_000_000

const INTENT_LABELS := {
	"must_cut": "必须截断",
	"must_long_cut": "必须大截断(≥2格)",
	"must_shield": "必须身体护路",
	"must_b_preserve": "必须保留B挡花再踩",
	"must_b_body_handoff": "必须B凋谢后身体接替挡花",
	"must_a1_body_hole": "必须A1身体留洞复用",
	"must_a1_precollect": "必须A1触发前先取受封资源",
	"must_locked_door_block": "必须锁门挡花后解锁通过",
	"must_delayed_unlock": "必须延迟开门挡住动态生长再通过",
}

const COL_PROVEN := Color(0.45, 0.90, 0.62, 1.0)
const COL_CHEESE := Color(0.98, 0.56, 0.44, 1.0)
const COL_UNKNOWN := Color(0.95, 0.78, 0.38, 1.0)
const COL_OPTIMAL := Color(0.35, 0.85, 0.92, 1.0)

var _n: Dictionary = {}
var _cb: Dictionary = {}
var _entries: Array[Dictionary] = []
var _selected_idx := -1


func bind(nodes: Dictionary, callbacks: Dictionary) -> void:
	_n = nodes
	_cb = callbacks
	var list := _n.get("list") as ItemList
	if list != null:
		list.item_selected.connect(_on_item_selected)
		list.item_activated.connect(func(idx: int):
			_on_item_selected(idx)
			_on_draw_selected()
		)
	var btn_draw := _n.get("btn_draw") as Button
	if btn_draw != null:
		btn_draw.pressed.connect(_on_draw_selected)
	var btn_clear := _n.get("btn_clear") as Button
	if btn_clear != null:
		btn_clear.pressed.connect(_on_clear_route)
	var btn_rerun := _n.get("btn_rerun") as Button
	if btn_rerun != null:
		btn_rerun.pressed.connect(run_audit)


func run_audit() -> Dictionary:
	if not bool(_cb["is_has_doc"].call()):
		return {}
	_cb["commit_inputs"].call()
	var doc: EditorLevelDoc = _cb["get_doc"].call()
	var spec := doc.to_level_spec(GameManager.balance)
	if spec == null or not spec.is_valid():
		_cb["set_status"].call("意图体检失败：LevelSpec 无效（请检查地板/S/E）")
		return {}

	var st := LevelState.new()
	st.setup_from_spec(spec)
	st.start()

	var t0 := Time.get_ticks_msec()
	_entries.clear()

	# 1. 最优解
	var opt_res := st.solve_astar(AUDIT_BUDGET)
	var opt_status := str(opt_res.get("status", "UNKNOWN"))
	var opt_route := str(opt_res.get("route", "")) if opt_status == "SOLVABLE" else ""
	var opt_steps := int(opt_res.get("steps", -1))
	_entries.append({
		"label": "[%s] 最优解 · %s" % [_short_status(opt_status), ("%d 步" % opt_steps if opt_steps >= 0 else str(opt_res.get("reason", "")))],
		"status": opt_status,
		"route": opt_route,
		"is_cheese": false,
		"color": COL_OPTIMAL if opt_status == "SOLVABLE" else (COL_CHEESE if opt_status == "UNSOLVABLE" else COL_UNKNOWN),
		"detail": "基础 A* 最优解：%s · 状态 %d · %d ms · %s" % [
			opt_status, int(opt_res.get("states", 0)), int(opt_res.get("elapsed_ms", 0)), str(opt_res.get("reason", "")),
		],
	})

	# 2. 硬反事实：no_cut / shield_off
	var cf_no_cut := st.run_counterfactual("no_cut", AUDIT_BUDGET, 0, "")
	_append_cf_entry("禁截断 (no_cut)", cf_no_cut, opt_steps)
	var cf_no_shield := st.run_counterfactual("shield_off", AUDIT_BUDGET, 0, opt_route)
	_append_cf_entry("关身体护盾 (shield_off)", cf_no_shield, opt_steps)

	# 3. 适用意图监视器
	var proven_count := 0
	var cheese_count := 0
	var unknown_count := 0
	var applicable: Array[String] = st.list_applicable_intents()
	for intent_name: String in applicable:
		var r := st.check_intent(intent_name, AUDIT_BUDGET)
		var ist := str(r.get("status", "UNKNOWN"))
		match ist:
			"PROVEN_NECESSARY": proven_count += 1
			"CHEESE_FOUND": cheese_count += 1
			_: unknown_count += 1
		var zh := str(INTENT_LABELS.get(intent_name, intent_name))
		var c_route := str(r.get("counterexample_route", ""))
		var c_steps := int(r.get("counterexample_steps", -1))
		var suffix := ""
		var col := COL_UNKNOWN
		match ist:
			"PROVEN_NECESSARY":
				suffix = "已证必要（无反例）"
				col = COL_PROVEN
			"CHEESE_FOUND":
				suffix = "逃课反例 %d 步" % c_steps
				col = COL_CHEESE
			_:
				suffix = str(r.get("reason", "UNKNOWN"))
				col = COL_UNKNOWN
		_entries.append({
			"label": "[%s] %s (%s) · %s" % [_short_status(ist), zh, intent_name, suffix],
			"status": ist,
			"route": c_route,
			"is_cheese": ist == "CHEESE_FOUND",
			"color": col,
			"detail": "意图 %s (%s)：%s · 状态 %d · 穷尽=%s · %d ms\n%s" % [
				zh, intent_name, ist, int(r.get("states", 0)), str(r.get("exhaustive", false)),
				int(r.get("elapsed_ms", 0)),
				("反例路线(%d步)：%s" % [c_steps, c_route]) if not c_route.is_empty() else str(r.get("reason", "")),
			],
		})

	var dt := Time.get_ticks_msec() - t0
	var summary := "最优：%s · 已证必要 %d · 发现逃课 %d · UNKNOWN %d · %d ms" % [
		("%d步" % opt_steps) if opt_status == "SOLVABLE" else opt_status,
		proven_count, cheese_count, unknown_count, dt,
	]
	_populate_dialog(summary)
	_cb["set_status"].call("意图体检完成 — " + summary)
	return {
		"optimal_status": opt_status,
		"optimal_steps": opt_steps,
		"proven_count": proven_count,
		"cheese_count": cheese_count,
		"unknown_count": unknown_count,
		"elapsed_ms": dt,
	}


func _append_cf_entry(title: String, r: Dictionary, opt_steps: int) -> void:
	var st_name := str(r.get("status", "UNKNOWN"))
	var route := str(r.get("route", "")) if st_name == "SOLVABLE" else ""
	var steps := int(r.get("steps", -1))
	var col := COL_UNKNOWN
	var note := ""
	match st_name:
		"UNSOLVABLE":
			col = COL_PROVEN
			note = "不可解（严格必要）"
		"SOLVABLE":
			col = COL_CHEESE if (opt_steps < 0 or steps <= opt_steps + 4) else COL_UNKNOWN
			note = "仍可解 %d 步" % steps
		_:
			col = COL_UNKNOWN
			note = str(r.get("reason", "UNKNOWN"))
	_entries.append({
		"label": "[%s] %s · %s" % [_short_status(st_name), title, note],
		"status": st_name,
		"route": route,
		"is_cheese": st_name == "SOLVABLE",
		"color": col,
		"detail": "反事实 %s：%s · 状态 %d · 穷尽=%s · %d ms\n%s" % [
			title, st_name, int(r.get("states", 0)), str(r.get("exhaustive", false)),
			int(r.get("elapsed_ms", 0)),
			("替代路线(%d步)：%s" % [steps, route]) if not route.is_empty() else str(r.get("reason", "")),
		],
	})


func _populate_dialog(summary: String) -> void:
	var summary_lbl := _n.get("summary_lbl") as Label
	if summary_lbl != null:
		summary_lbl.text = summary
	var list := _n.get("list") as ItemList
	if list == null:
		return
	list.clear()
	var pick_idx := 0
	var picked_cheese := false
	for i in range(_entries.size()):
		var e: Dictionary = _entries[i]
		list.add_item(str(e["label"]))
		list.set_item_custom_fg_color(i, e["color"] as Color)
		if not picked_cheese and bool(e["is_cheese"]) and not str(e["route"]).is_empty():
			pick_idx = i
			picked_cheese = true
	if not _entries.is_empty():
		list.select(pick_idx)
		_on_item_selected(pick_idx)
	var dlg := _n.get("dialog") as AcceptDialog
	if dlg != null and DisplayServer.get_name() != "headless":
		dlg.popup_centered()


func _on_item_selected(idx: int) -> void:
	_selected_idx = idx
	var detail_lbl := _n.get("detail_lbl") as Label
	var btn_draw := _n.get("btn_draw") as Button
	if idx < 0 or idx >= _entries.size():
		if detail_lbl != null: detail_lbl.text = ""
		if btn_draw != null: btn_draw.disabled = true
		return
	var e: Dictionary = _entries[idx]
	if detail_lbl != null:
		detail_lbl.text = str(e["detail"])
	if btn_draw != null:
		btn_draw.disabled = str(e["route"]).is_empty()


func _on_draw_selected() -> void:
	if _selected_idx < 0 or _selected_idx >= _entries.size():
		return
	var e: Dictionary = _entries[_selected_idx]
	var route := str(e["route"])
	if route.is_empty():
		return
	var is_cheese := bool(e["is_cheese"])
	_cb["show_route"].call(route, is_cheese)
	_cb["set_status"].call("%s（%d 步已画在蓝图上）" % [
		"逃课/替代路线" if is_cheese else "最优路线", route.length(),
	])


func _on_clear_route() -> void:
	_cb["show_route"].call("", false)
	_cb["set_status"].call("已清除蓝图路线叠加")


static func _short_status(st: String) -> String:
	match st:
		"PROVEN_NECESSARY": return "必要"
		"UNSOLVABLE": return "无解"
		"CHEESE_FOUND": return "逃课"
		"SOLVABLE": return "可解"
		"MODEL_ERROR": return "异常"
		_: return "未知"
