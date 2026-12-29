class_name EditorConflictController
extends RefCounted
## ============================================================================
## EditorConflictController — 关卡目录体检卡、保存冲突弹窗与修复向导控制器
## ----------------------------------------------------------------------------
## 职责：从 LevelEditor.gd 拆出的纯弹窗/告警流编排器，绑定 LevelEditor.tscn 中
##       已声明的节点（零 UI .new()），负责体检告警刷新、顺延插入、互换编号、
##       改用空号与批量冲突修复向导。
## ============================================================================

var _btn_conflicts: Button
var _audit_summary_lbl: Label
var _conflict_card: PanelContainer
var _conflict_card_title: Label
var _welcome_conflict_list: ItemList
var _save_conflict_dialog: AcceptDialog
var _sc_summary_lbl: Label
var _sc_preview_txt: TextEdit
var _sc_warn_lbl: Label
var _btn_sc_swap: Button
var _btn_sc_free: Button
var _wizard_dialog: ConfirmationDialog
var _opt_wiz_mismatch: OptionButton
var _opt_wiz_dup: OptionButton
var _wiz_preview_txt: TextEdit
var _wiz_warn_lbl: Label

var _cb_open_path: Callable
var _cb_set_status: Callable
var _cb_get_doc: Callable
var _cb_is_has_doc: Callable
var _cb_on_conflict_saved: Callable
var _cb_on_use_free_id: Callable
var _cb_on_wizard_applied: Callable

var _last_scan: Dictionary = {}
var _conflict_dismissed := false
var _pending_save_ctx: Dictionary = {}
var _wizard_plan: Dictionary = {}


func bind(nodes: Dictionary, callbacks: Dictionary) -> void:
	_btn_conflicts = nodes["btn_conflicts"]
	_audit_summary_lbl = nodes["audit_summary_lbl"]
	_conflict_card = nodes["conflict_card"]
	_conflict_card_title = nodes["conflict_card_title"]
	_welcome_conflict_list = nodes["welcome_conflict_list"]
	_save_conflict_dialog = nodes["save_conflict_dialog"]
	_sc_summary_lbl = nodes["sc_summary_lbl"]
	_sc_preview_txt = nodes["sc_preview_txt"]
	_sc_warn_lbl = nodes["sc_warn_lbl"]
	_btn_sc_swap = nodes["btn_sc_swap"]
	_btn_sc_free = nodes["btn_sc_free"]
	_wizard_dialog = nodes["wizard_dialog"]
	_opt_wiz_mismatch = nodes["opt_wiz_mismatch"]
	_opt_wiz_dup = nodes["opt_wiz_dup"]
	_wiz_preview_txt = nodes["wiz_preview_txt"]
	_wiz_warn_lbl = nodes["wiz_warn_lbl"]

	_cb_open_path = callbacks["open_path"]
	_cb_set_status = callbacks["set_status"]
	_cb_get_doc = callbacks["get_doc"]
	_cb_is_has_doc = callbacks["is_has_doc"]
	_cb_on_conflict_saved = callbacks["on_conflict_saved"]
	_cb_on_use_free_id = callbacks["on_use_free_id"]
	_cb_on_wizard_applied = callbacks["on_wizard_applied"]

	_opt_wiz_mismatch.clear()
	_opt_wiz_mismatch.add_item("以文件名序号为准（改 level_id）")
	_opt_wiz_mismatch.add_item("以场景内 level_id 为准（重命名文件）")
	_opt_wiz_dup.clear()
	_opt_wiz_dup.add_item("多余关移至末尾空号（max+1）")
	_opt_wiz_dup.add_item("冲突关顺延插号（后续 +1）")
	_save_conflict_dialog.get_ok_button().visible = false

	_btn_conflicts.pressed.connect(open_conflict_wizard)
	(nodes["btn_open_wizard"] as Button).pressed.connect(open_conflict_wizard)
	(nodes["btn_rescan"] as Button).pressed.connect(run_catalog_audit)
	(nodes["btn_dismiss"] as Button).pressed.connect(func():
		_conflict_dismissed = true
		_conflict_card.visible = false
	)
	_welcome_conflict_list.item_activated.connect(_on_conflict_item_activated)

	(nodes["btn_sc_shift"] as Button).pressed.connect(_on_conflict_shift_pressed)
	_btn_sc_swap.pressed.connect(_on_conflict_swap_pressed)
	_btn_sc_free.pressed.connect(_on_conflict_use_free_pressed)
	(nodes["btn_sc_cancel"] as Button).pressed.connect(func(): _save_conflict_dialog.hide())

	_opt_wiz_mismatch.item_selected.connect(func(_i: int): _refresh_wizard_preview())
	_opt_wiz_dup.item_selected.connect(func(_i: int): _refresh_wizard_preview())
	_wizard_dialog.confirmed.connect(_confirm_conflict_wizard)


func last_scan() -> Dictionary:
	return _last_scan


func next_free_id() -> int:
	return int(_last_scan.get("next_free_id", EditorLevelDoc.suggest_next_level_id()))


func run_catalog_audit() -> Dictionary:
	_last_scan = EditorLevelCatalogOps.scan_levels()
	var entries: Array = _last_scan.get("entries", [])
	var conflicts: Array = _last_scan.get("conflicts", [])
	var count := conflicts.size()
	_btn_conflicts.visible = count > 0
	_btn_conflicts.text = "⚠ 冲突 (%d)" % count
	if count == 0:
		_audit_summary_lbl.add_theme_color_override("font_color", Color(0.55, 0.86, 0.64, 1.0))
		_audit_summary_lbl.text = "已扫描 %d 个手工关卡，编号与文件名全部正常。" % entries.size()
		_conflict_card.visible = false
		_conflict_dismissed = false
	else:
		_audit_summary_lbl.add_theme_color_override("font_color", Color(1.0, 0.80, 0.42, 1.0))
		_audit_summary_lbl.text = "已扫描 %d 个手工关卡，发现 %d 项编号/文件名冲突或错位。" % [entries.size(), count]
		_conflict_card_title.text = "⚠ 检测到 %d 项关卡文件冲突（双击条目可直接打开编辑）" % count
		_welcome_conflict_list.clear()
		for c: Dictionary in conflicts:
			_welcome_conflict_list.add_item(str(c["message"]))
			var paths: Array = c.get("paths", [])
			_welcome_conflict_list.set_item_metadata(_welcome_conflict_list.item_count - 1, paths[0] if not paths.is_empty() else "")
		_conflict_card.visible = not _conflict_dismissed
	if not bool(_cb_is_has_doc.call()):
		_cb_set_status.call(_audit_summary_lbl.text)
	return _last_scan


func open_conflict_wizard() -> void:
	_last_scan = EditorLevelCatalogOps.scan_levels()
	_refresh_wizard_preview()
	_wizard_dialog.popup_centered(Vector2i(760, 480))


func present_save_conflict(chk: Dictionary, old_path: String, old_id: int, target_id: int, target_slug: String) -> void:
	var shift_plan := EditorLevelCatalogOps.plan_shift_insert(chk["entries"], old_path, old_id, target_id, target_slug)
	var swap_plan: Dictionary = {}
	if bool(chk["can_swap"]):
		swap_plan = EditorLevelCatalogOps.plan_swap(chk["entries"], old_path, old_id, chk["swap_target"], target_slug)
	_pending_save_ctx = {
		"target_id": target_id, "target_slug": target_slug, "target_path": str(chk["target_path"]),
		"old_path": old_path, "old_id": old_id, "free_id": int(chk["suggested_free_id"]),
		"shift_plan": shift_plan, "swap_plan": swap_plan,
	}
	var cols: Array = chk["colliding"]
	var names: Array[String] = []
	for ce: Dictionary in cols:
		names.append("%s (#%d)" % [str(ce["file_name"]), int(ce["level_id"])])
	_sc_summary_lbl.text = "目标 #%d (%s) 与以下关卡冲突：%s" % [target_id, str(chk["target_path"]).get_file(), ", ".join(names)]
	var lines: Array = ["【方案 1：顺延插入】"]
	lines.append_array(shift_plan.get("summary_lines", []))
	if not swap_plan.is_empty():
		lines.append("")
		lines.append("【方案 2：互换编号】")
		lines.append_array(swap_plan.get("summary_lines", []))
	_sc_preview_txt.text = "\n".join(lines)
	_btn_sc_swap.visible = not swap_plan.is_empty()
	_btn_sc_free.text = "改用空号 #%d" % int(chk["suggested_free_id"])
	var tests: Array = shift_plan.get("affected_tests", [])
	_sc_warn_lbl.visible = not tests.is_empty()
	if not tests.is_empty():
		_sc_warn_lbl.text = "⚠ 回归测试提醒：顺延或改名将影响受测关卡文件（%s）。" % ", ".join(tests)
	_save_conflict_dialog.popup_centered(Vector2i(720, 440))


func _on_conflict_item_activated(idx: int) -> void:
	var path := str(_welcome_conflict_list.get_item_metadata(idx))
	if not path.is_empty():
		_cb_open_path.call(path)


func _refresh_wizard_preview() -> void:
	var mm := "by_filename" if _opt_wiz_mismatch.selected == 0 else "by_level_id"
	var dm := "move_to_end" if _opt_wiz_dup.selected == 0 else "shift_insert"
	_wizard_plan = EditorLevelCatalogOps.plan_audit_fix(_last_scan, mm, dm)
	var lines: Array = _wizard_plan.get("summary_lines", [])
	_wiz_preview_txt.text = "\n".join(lines)
	var tests: Array = _wizard_plan.get("affected_tests", [])
	_wiz_warn_lbl.visible = not tests.is_empty()
	if not tests.is_empty():
		_wiz_warn_lbl.text = "⚠ 注意：本次文件名变动涉及自动化回归测试引用的关卡（%s）。仅改 level_id 不改文件名不影响测试路径。" % ", ".join(tests)
	_wizard_dialog.get_ok_button().disabled = (_wizard_plan.get("renames", []) as Array).is_empty() and (_wizard_plan.get("prereq_updates", []) as Array).is_empty()


func _confirm_conflict_wizard() -> void:
	var err := EditorLevelCatalogOps.execute_plan(_wizard_plan)
	if not err.is_empty():
		_cb_set_status.call("冲突修复失败：" + err)
		return
	var renames: Array = _wizard_plan.get("renames", [])
	_cb_on_wizard_applied.call(renames)
	_conflict_dismissed = false
	run_catalog_audit()
	_cb_set_status.call("冲突修复完成：已同步 %d 个关卡文件。" % renames.size())


func _on_conflict_shift_pressed() -> void:
	_apply_save_conflict_plan("shift_plan", "顺延插入", true)


func _on_conflict_swap_pressed() -> void:
	_apply_save_conflict_plan("swap_plan", "互换编号", false)


func _apply_save_conflict_plan(plan_key: String, label: String, cleanup_old: bool) -> void:
	_save_conflict_dialog.hide()
	var old_path := str(_pending_save_ctx["old_path"])
	var target_path := str(_pending_save_ctx["target_path"])
	var target_id := int(_pending_save_ctx["target_id"])
	var saved_uid := EditorLevelDoc._extract_header_uid(old_path) if (not old_path.is_empty() and FileAccess.file_exists(old_path)) else ""
	var err := EditorLevelCatalogOps.execute_plan(_pending_save_ctx[plan_key])
	if not err.is_empty():
		_cb_set_status.call("%s失败：%s" % [label, err])
		return
	var doc: EditorLevelDoc = _cb_get_doc.call()
	var serr := doc.save_to_tscn(target_path)
	if not serr.is_empty():
		_cb_set_status.call("保存当前关失败：" + serr)
		return
	if not saved_uid.is_empty():
		EditorLevelDoc._restore_header_uid(target_path, saved_uid)
	if cleanup_old and not old_path.is_empty() and old_path != target_path and FileAccess.file_exists(old_path):
		EditorLevelCatalogOps.cleanup_old_scene_file(old_path, target_path)
	run_catalog_audit()
	_cb_on_conflict_saved.call(target_id, target_path, "已%s并保存：%s" % [label, target_path])


func _on_conflict_use_free_pressed() -> void:
	_save_conflict_dialog.hide()
	_cb_on_use_free_id.call(int(_pending_save_ctx["free_id"]), str(_pending_save_ctx["target_slug"]))
