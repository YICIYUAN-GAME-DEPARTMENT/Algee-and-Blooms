extends Control
## ============================================================================
## LevelEditor — F6 可视化关卡编辑器（全声明式 .tscn 场景树 + 单一蓝图源）
## ----------------------------------------------------------------------------
## 全部 UI 节点在 tools/LevelEditor.tscn 中声明；本脚本零 Button/Label/Container.new()，
## 负责 @onready 绑定、空工作台与冲突体检、选中格检查器、3D 预览、一键求解与实玩闭环。
## ============================================================================

const LEVEL_TEMPLATE := preload("res://Scenes/Levels/LevelTemplate.tscn")

var _doc := EditorLevelDoc.new()
var _has_doc := false
var _doc_loaded_id := 0
var _dialogues: Array[String] = []
var _meta_purpose := "save" # "new" | "save" | "save_as"
var _suppress_ui := false
var _selected_ent: Dictionary = {}
var _cell_entities: Array = []
var _preview_stage: LevelStage3D = null
var _playtest_level: Node = null

var _conflicts := EditorConflictController.new()
var _intent_audit := EditorIntentController.new()
var _route_playback := EditorRoutePlaybackController.new()

@onready var _bg: ColorRect = $Bg
@onready var _main_vbox: VBoxContainer = $MainVBox
@onready var _title_label: Label = $MainVBox/TopBar/TitleLabel
@onready var _status_label: Label = $MainVBox/StatusLabel
@onready var _btn_save: Button = $MainVBox/TopBar/BtnSave
@onready var _btn_save_as: Button = $MainVBox/TopBar/BtnSaveAs
@onready var _btn_close: Button = $MainVBox/TopBar/BtnCloseLevel
@onready var _btn_undo: Button = $MainVBox/TopBar/BtnUndo
@onready var _btn_redo: Button = $MainVBox/TopBar/BtnRedo
@onready var _btn_fit: Button = $MainVBox/TopBar/BtnFit
@onready var _btn_3d: Button = $MainVBox/TopBar/BtnPreview3D
@onready var _btn_solve: Button = $MainVBox/TopBar/BtnSolve
@onready var _btn_intent_audit: Button = $MainVBox/TopBar/BtnIntentAudit
@onready var _btn_playtest: Button = $MainVBox/TopBar/BtnPlaytest
@onready var _btn_conflicts: Button = $MainVBox/TopBar/BtnConflicts

@onready var _spin_key_id: SpinBox = $MainVBox/BodyHBox/LeftPanel/ToolVBox/SpinKeyId
@onready var _welcome_pane: CenterContainer = $MainVBox/BodyHBox/CenterStage/WelcomePane
@onready var _canvas: EditorCanvas2D = $MainVBox/BodyHBox/CenterStage/BlueprintViewportContainer
@onready var _preview_root: SubViewportContainer = $MainVBox/BodyHBox/CenterStage/Preview3DContainer
@onready var _preview_vp: SubViewport = $MainVBox/BodyHBox/CenterStage/Preview3DContainer/Preview3DViewport

@onready var _ent_empty_lbl: Label = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/EntityEmptyLabel
@onready var _cell_terrain_lbl: Label = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/CellTerrainLabel
@onready var _cell_ent_list: ItemList = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/CellEntityList
@onready var _ent_info_lbl: Label = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/EntityInfoLabel
@onready var _mech_box: VBoxContainer = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/MechPropsBox
@onready var _a1_box: VBoxContainer = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/A1PropsBox
@onready var _key_box: VBoxContainer = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/KeyPropsBox
@onready var _door_box: VBoxContainer = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/DoorPropsBox
@onready var _btn_del_ent: Button = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/BtnDeleteEntity

@onready var _spin_mech_lv: SpinBox = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/MechPropsBox/RowInitLevel/SpinMechInitLevel
@onready var _spin_a1_lv: SpinBox = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/A1PropsBox/RowA1Level/SpinA1Level
@onready var _col_a1: ColorPickerButton = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/A1PropsBox/RowA1Color/ColorA1
@onready var _spin_ent_key_id: SpinBox = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/KeyPropsBox/RowKeyId/SpinEntKeyId
@onready var _col_key: ColorPickerButton = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/KeyPropsBox/RowKeyColor/ColorKey
@onready var _spin_door_key_id: SpinBox = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/DoorPropsBox/RowDoorKeyId/SpinDoorKeyId
@onready var _spin_door_req: SpinBox = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/DoorPropsBox/RowDoorReq/SpinDoorReq
@onready var _col_door: ColorPickerButton = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/DoorPropsBox/RowDoorColor/ColorDoor

@onready var _spin_id: SpinBox = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowLevelId/SpinLevelId
@onready var _line_name: LineEdit = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowLevelName/LineLevelName
@onready var _line_slug: LineEdit = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowFileSlug/LineFileSlug
@onready var _spin_w: SpinBox = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowMapW/SpinMapW
@onready var _spin_h: SpinBox = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowMapH/SpinMapH
@onready var _spin_act: SpinBox = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowActId/SpinActId
@onready var _opt_theme: OptionButton = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowSceneTheme/OptSceneTheme
@onready var _opt_role: OptionButton = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowNodeRole/OptNodeRole
@onready var _line_prereq: LineEdit = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowPrereq/LinePrereq
@onready var _line_seed: LineEdit = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowDecorSeed/LineDecorSeed
@onready var _spin_init_len: SpinBox = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowInitLen/SpinInitLen
@onready var _spin_food_gain: SpinBox = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowFoodGain/SpinFoodGain
@onready var _spin_mech_cap: SpinBox = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowMechCap/SpinMechCap
@onready var _spin_growth_iv: SpinBox = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowGrowthIv/SpinGrowthIv
@onready var _opt_story_start: OptionButton = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowStoryStart/OptStoryStart
@onready var _opt_story_win: OptionButton = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowStoryWin/OptStoryWin
@onready var _opt_story_fail: OptionButton = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/RowStoryFail/OptStoryFail

@onready var _playtest_layer: CanvasLayer = $PlaytestLayer
@onready var _btn_back: Button = $PlaytestLayer/BtnBackFromPlaytest
@onready var _open_dialog: AcceptDialog = $OpenLevelDialog
@onready var _open_list: ItemList = $OpenLevelDialog/OpenLevelList
@onready var _meta_dialog: ConfirmationDialog = $MetaDialog
@onready var _spin_meta_id: SpinBox = $MetaDialog/MetaVBox/RowMetaId/SpinMetaId
@onready var _line_meta_name: LineEdit = $MetaDialog/MetaVBox/RowMetaName/LineMetaName
@onready var _line_meta_slug: LineEdit = $MetaDialog/MetaVBox/RowMetaSlug/LineMetaSlug
@onready var _spin_meta_act: SpinBox = $MetaDialog/MetaVBox/RowMetaAct/SpinMetaAct
@onready var _opt_meta_theme: OptionButton = $MetaDialog/MetaVBox/RowMetaTheme/OptMetaTheme
@onready var _opt_meta_role: OptionButton = $MetaDialog/MetaVBox/RowMetaRole/OptMetaRole
@onready var _meta_preview_lbl: Label = $MetaDialog/MetaVBox/MetaPreviewLabel

@onready var _close_confirm_dialog: ConfirmationDialog = $CloseConfirmDialog

var _tool_buttons: Array[Button] = []


func _ready() -> void:
	_populate_options()
	_wire_signals()
	_bind_conflict_controller()
	_bind_intent_controller()
	_route_playback.bind($MainVBox/BodyHBox/CenterStage/RoutePlaybackBar, _canvas)
	_set_workspace_active(false)
	_conflicts.run_catalog_audit()
	_update_header()


func _process(delta: float) -> void:
	_route_playback.update(delta)


func _bind_conflict_controller() -> void:
	var wbox := $MainVBox/BodyHBox/CenterStage/WelcomePane/WelcomeCard/WelcomeVBox
	var cbox := wbox.get_node("ConflictCard/ConflictVBox")
	var sc_box := $SaveConflictDialog/SaveConflictVBox
	var w_box := $ConflictWizardDialog/WizardVBox
	_conflicts.bind({
		"btn_conflicts": _btn_conflicts,
		"audit_summary_lbl": wbox.get_node("AuditSummaryLabel"),
		"conflict_card": wbox.get_node("ConflictCard"),
		"conflict_card_title": cbox.get_node("ConflictCardTitle"),
		"welcome_conflict_list": cbox.get_node("WelcomeConflictList"),
		"btn_open_wizard": cbox.get_node("ConflictBtnRow/BtnOpenConflictWizard"),
		"btn_rescan": cbox.get_node("ConflictBtnRow/BtnRescanConflicts"),
		"btn_dismiss": cbox.get_node("ConflictBtnRow/BtnDismissConflict"),
		"save_conflict_dialog": $SaveConflictDialog,
		"sc_summary_lbl": sc_box.get_node("SaveConflictSummaryLabel"),
		"sc_preview_txt": sc_box.get_node("SaveConflictPreviewText"),
		"sc_warn_lbl": sc_box.get_node("SaveConflictWarnLabel"),
		"btn_sc_shift": sc_box.get_node("SaveConflictBtnRow/BtnConflictShift"),
		"btn_sc_swap": sc_box.get_node("SaveConflictBtnRow/BtnConflictSwap"),
		"btn_sc_free": sc_box.get_node("SaveConflictBtnRow/BtnConflictUseFree"),
		"btn_sc_cancel": sc_box.get_node("SaveConflictBtnRow/BtnConflictCancel"),
		"wizard_dialog": $ConflictWizardDialog,
		"opt_wiz_mismatch": w_box.get_node("RowMismatch/OptWizardMismatch"),
		"opt_wiz_dup": w_box.get_node("RowDup/OptWizardDup"),
		"wiz_preview_txt": w_box.get_node("WizardPreviewText"),
		"wiz_warn_lbl": w_box.get_node("WizardWarnLabel"),
	}, {
		"open_path": _open_level_path,
		"set_status": _set_status,
		"get_doc": func(): return _doc,
		"is_has_doc": func(): return _has_doc,
		"on_conflict_saved": func(target_id: int, _target_path: String, msg: String):
			_doc_loaded_id = target_id
			_sync_level_inspector(); _update_header(); _set_status(msg),
		"on_use_free_id": func(free_id: int, target_slug: String):
			_doc.level_id = free_id
			_sync_level_inspector()
			_attempt_save_doc(free_id, target_slug),
		"on_wizard_applied": func(renames: Array):
			if _has_doc and not _doc.scene_path.is_empty():
				for r: Dictionary in renames:
					if str(r["src"]) == _doc.scene_path:
						_open_level_path(str(r["dst"]))
						break,
	})


func _bind_intent_controller() -> void:
	var ibox := $IntentAuditDialog/IntentAuditVBox
	_intent_audit.bind({
		"dialog": $IntentAuditDialog,
		"summary_lbl": ibox.get_node("IntentSummaryLabel"),
		"list": ibox.get_node("IntentResultList"),
		"detail_lbl": ibox.get_node("IntentDetailLabel"),
		"btn_draw": ibox.get_node("IntentBtnRow/BtnDrawSelectedRoute"),
		"btn_clear": ibox.get_node("IntentBtnRow/BtnClearRoute"),
		"btn_rerun": ibox.get_node("IntentBtnRow/BtnRerunIntent"),
	}, {
		"commit_inputs": _commit_inspector_spinboxes,
		"get_doc": func(): return _doc,
		"is_has_doc": func(): return _has_doc,
		"show_route": func(route: String, is_cheese: bool):
			if not route.is_empty() and _btn_3d.button_pressed:
				_btn_3d.button_pressed = false; _on_toggle_3d_preview()
			_route_playback.show_route(_doc.to_level_spec(GameManager.balance) if _has_doc else null, route, is_cheese),
		"set_status": _set_status,
	})


func _populate_options() -> void:
	for opt: OptionButton in [_opt_theme, _opt_meta_theme]:
		opt.clear()
		for t: String in EditorLevelDoc.SCENE_THEMES: opt.add_item(t)
	for opt: OptionButton in [_opt_role, _opt_meta_role]:
		opt.clear()
		for r: String in EditorLevelDoc.NODE_ROLES: opt.add_item(r)
	_dialogues = EditorLevelDoc.list_dialogue_paths()
	for opt: OptionButton in [_opt_story_start, _opt_story_win, _opt_story_fail]:
		opt.clear()
		for p: String in _dialogues:
			opt.add_item("(无)" if p.is_empty() else p.get_file())
	_meta_dialog.add_button("先画图，保存时再填", true, "skip_to_draw")


func _wire_signals() -> void:
	$MainVBox/TopBar/BtnNew.pressed.connect(_on_new_pressed)
	$MainVBox/TopBar/BtnOpen.pressed.connect(_on_open_pressed)
	_btn_save.pressed.connect(_on_save_pressed)
	_btn_save_as.pressed.connect(_on_save_as_pressed)
	_btn_close.pressed.connect(_on_close_level_pressed)
	_btn_undo.pressed.connect(_on_undo_pressed)
	_btn_redo.pressed.connect(_on_redo_pressed)
	_btn_fit.pressed.connect(func(): if _has_doc: _canvas.fit_view())
	_btn_3d.pressed.connect(_on_toggle_3d_preview)
	_btn_solve.pressed.connect(_on_solve_pressed)
	_btn_intent_audit.pressed.connect(func(): _intent_audit.run_audit())
	_btn_playtest.pressed.connect(_on_playtest_pressed)
	_btn_back.pressed.connect(_close_playtest)

	$MainVBox/BodyHBox/CenterStage/WelcomePane/WelcomeCard/WelcomeVBox/WelcomeActions/BtnWelcomeNew.pressed.connect(_on_new_pressed)
	$MainVBox/BodyHBox/CenterStage/WelcomePane/WelcomeCard/WelcomeVBox/WelcomeActions/BtnWelcomeOpen.pressed.connect(_on_open_pressed)

	var tool_vbox := $MainVBox/BodyHBox/LeftPanel/ToolVBox
	for i in range(11):
		var b := tool_vbox.get_node("BtnTool%d" % i) as Button
		b.pressed.connect(func(): _select_tool(i))
		_tool_buttons.append(b)
	_select_tool(EditorCanvas2D.ToolMode.GROUND)
	_spin_key_id.value_changed.connect(func(v: float): _canvas.active_key_id = int(v))

	_canvas.cell_selection_changed.connect(_on_cell_selection_changed)
	_canvas.doc_modified.connect(_on_doc_modified)
	_cell_ent_list.item_selected.connect(_on_cell_entity_list_selected)
	_btn_del_ent.pressed.connect(func(): _canvas.delete_entity(_selected_ent))

	_spin_mech_lv.value_changed.connect(_on_mech_lv_changed)
	_spin_a1_lv.value_changed.connect(_on_a1_lv_changed)
	_col_a1.color_changed.connect(_on_a1_color_changed)
	_spin_ent_key_id.value_changed.connect(_on_ent_key_changed)
	_col_key.color_changed.connect(_on_ent_key_color_changed)
	_spin_door_key_id.value_changed.connect(_on_door_key_changed)
	_spin_door_req.value_changed.connect(_on_door_req_changed)
	_col_door.color_changed.connect(_on_door_color_changed)

	_spin_id.value_changed.connect(func(v: float): if not _suppress_ui: _doc.level_id = int(v); _mark_meta_changed())
	_line_name.text_changed.connect(func(t: String): if not _suppress_ui: _doc.level_name = t; _mark_meta_changed())
	_line_slug.text_changed.connect(func(t: String): if not _suppress_ui: _doc.file_slug = EditorLevelDoc.sanitize_slug(t); _mark_meta_changed())
	_spin_w.value_changed.connect(func(v: float): if not _suppress_ui: _doc.map_size.x = int(v); _mark_meta_changed())
	_spin_h.value_changed.connect(func(v: float): if not _suppress_ui: _doc.map_size.y = int(v); _mark_meta_changed())
	_spin_act.value_changed.connect(func(v: float): if not _suppress_ui: _doc.act_id = int(v); _mark_meta_changed(true))
	_opt_theme.item_selected.connect(func(i: int): if not _suppress_ui: _doc.scene_theme = EditorLevelDoc.SCENE_THEMES[i]; _mark_meta_changed(true))
	_opt_role.item_selected.connect(func(i: int): if not _suppress_ui: _doc.node_role = EditorLevelDoc.NODE_ROLES[i]; _mark_meta_changed())
	_line_prereq.text_changed.connect(_on_prereq_changed)
	_line_seed.text_changed.connect(func(t: String): if not _suppress_ui: _doc.decor_seed_code = t; _mark_meta_changed(true))
	_spin_init_len.value_changed.connect(func(v: float): if not _suppress_ui: _doc.initial_max_len_override = int(v); _mark_meta_changed())
	_spin_food_gain.value_changed.connect(func(v: float): if not _suppress_ui: _doc.food_len_gain_override = int(v); _mark_meta_changed())
	_spin_mech_cap.value_changed.connect(func(v: float): if not _suppress_ui: _doc.mechanism_max_level_override = int(v); _mark_meta_changed())
	_spin_growth_iv.value_changed.connect(func(v: float): if not _suppress_ui: _doc.growth_step_interval_override = int(v); _mark_meta_changed())
	_opt_story_start.item_selected.connect(func(i: int): if not _suppress_ui: _doc.story_start = _dialogues[i]; _mark_meta_changed())
	_opt_story_win.item_selected.connect(func(i: int): if not _suppress_ui: _doc.story_win = _dialogues[i]; _mark_meta_changed())
	_opt_story_fail.item_selected.connect(func(i: int): if not _suppress_ui: _doc.story_fail = _dialogues[i]; _mark_meta_changed())

	_open_list.item_activated.connect(func(_i: int): _confirm_open_selected(); _open_dialog.hide())
	_open_dialog.confirmed.connect(_confirm_open_selected)
	_spin_meta_id.value_changed.connect(func(_v: float): _update_meta_preview())
	_line_meta_name.text_changed.connect(func(_t: String): _update_meta_preview())
	_line_meta_slug.text_changed.connect(func(_t: String): _update_meta_preview())
	_meta_dialog.confirmed.connect(_confirm_meta_dialog)
	_meta_dialog.custom_action.connect(func(action: StringName):
		if action == "skip_to_draw":
			_enter_new_blank_doc(EditorLevelDoc.suggest_next_level_id())
			_meta_dialog.hide()
			_set_status("已新建空白画布，保存时再弹窗确认编号与文件名")
	)

	_close_confirm_dialog.confirmed.connect(_do_close_level)


func _set_workspace_active(active: bool) -> void:
	_has_doc = active
	_welcome_pane.visible = not active
	_canvas.visible = active and not _btn_3d.button_pressed
	_preview_root.visible = active and _btn_3d.button_pressed
	if not active:
		_btn_3d.set_pressed_no_signal(false)
		_preview_root.visible = false
		_canvas.visible = false
	for btn: Button in [_btn_save, _btn_save_as, _btn_close, _btn_undo, _btn_redo, _btn_fit, _btn_3d, _btn_solve, _btn_intent_audit, _btn_playtest]:
		btn.disabled = not active
	for tb: Button in _tool_buttons:
		tb.disabled = not active
	_spin_key_id.editable = active
	for sp: SpinBox in [_spin_id, _spin_w, _spin_h, _spin_act, _spin_init_len, _spin_food_gain, _spin_mech_cap, _spin_growth_iv]:
		sp.editable = active
	for le: LineEdit in [_line_name, _line_slug, _line_prereq, _line_seed]:
		le.editable = active
	for ob: OptionButton in [_opt_theme, _opt_role, _opt_story_start, _opt_story_win, _opt_story_fail]:
		ob.disabled = not active
	if not active:
		_on_cell_selection_changed(Vector2i.ZERO, false, [], {})


func _unhandled_input(event: InputEvent) -> void:
	if _playtest_level != null and is_instance_valid(_playtest_level):
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			_close_playtest()
			get_viewport().set_input_as_handled()
		return
	if not _has_doc:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		if ke.ctrl_pressed and ke.keycode == KEY_S: _on_save_pressed(); get_viewport().set_input_as_handled(); return
		if ke.ctrl_pressed and ke.keycode == KEY_Z: _on_undo_pressed(); get_viewport().set_input_as_handled(); return
		if ke.ctrl_pressed and ke.keycode == KEY_Y: _on_redo_pressed(); get_viewport().set_input_as_handled(); return
		if get_viewport().gui_get_focus_owner() is LineEdit:
			return
		var kmap := {KEY_1: 0, KEY_2: 1, KEY_3: 2, KEY_4: 3, KEY_5: 4, KEY_6: 5, KEY_7: 6, KEY_8: 7, KEY_9: 8, KEY_0: 9, KEY_MINUS: 10}
		if kmap.has(ke.keycode):
			_select_tool(int(kmap[ke.keycode]))


func _on_cell_selection_changed(cell: Vector2i, has_cell: bool, entities: Array, active_ent: Dictionary) -> void:
	_cell_entities = entities
	_selected_ent = active_ent
	_suppress_ui = true
	_mech_box.visible = false; _a1_box.visible = false; _key_box.visible = false; _door_box.visible = false
	if not has_cell:
		_ent_empty_lbl.visible = true
		_cell_terrain_lbl.visible = false
		_cell_ent_list.visible = false
		_ent_info_lbl.visible = false
		_btn_del_ent.visible = false
		_suppress_ui = false
		return
	_ent_empty_lbl.visible = false
	_cell_terrain_lbl.visible = true
	_cell_terrain_lbl.text = "格 (%d, %d) · 地形：%s" % [cell.x, cell.y, _doc.describe_cell_terrain(cell)]
	_cell_ent_list.clear()
	if entities.is_empty():
		_cell_ent_list.visible = false
		_ent_info_lbl.visible = false
		_btn_del_ent.visible = false
		_suppress_ui = false
		return
	_cell_ent_list.visible = true
	var sel_row := -1
	for i in range(entities.size()):
		var ed: Dictionary = entities[i]
		_cell_ent_list.add_item(str(ed.get("label", ed.get("type", "?"))))
		if str(ed.get("type", "")) == str(active_ent.get("type", "")) \
				and int(ed.get("index", -1)) == int(active_ent.get("index", -1)) \
				and str(ed.get("part", "")) == str(active_ent.get("part", "")):
			sel_row = i
	if sel_row >= 0:
		_cell_ent_list.select(sel_row)
	_populate_active_entity_props(active_ent)
	_suppress_ui = false


func _on_cell_entity_list_selected(idx: int) -> void:
	if _suppress_ui or idx < 0 or idx >= _cell_entities.size():
		return
	_selected_ent = _cell_entities[idx]
	_canvas.set_active_entity(_selected_ent)
	_suppress_ui = true
	_mech_box.visible = false; _a1_box.visible = false; _key_box.visible = false; _door_box.visible = false
	_populate_active_entity_props(_selected_ent)
	_suppress_ui = false


func _populate_active_entity_props(sel: Dictionary) -> void:
	if sel.is_empty():
		_ent_info_lbl.visible = false; _btn_del_ent.visible = false; return
	_ent_info_lbl.visible = true; _btn_del_ent.visible = true
	var idx := int(sel["index"])
	match str(sel["type"]):
		"spawn": _ent_info_lbl.text = "当前：出生点 PlayerSpawn (S)"
		"goal": _ent_info_lbl.text = "当前：终点 Goal (E)"
		"food": _ent_info_lbl.text = "当前：花瓣 Food (+L)"
		"mech":
			if idx < _doc.mechanisms.size():
				_ent_info_lbl.text = "当前：粉花核心 #%d" % (idx + 1)
				_spin_mech_lv.value = float(_doc.mechanisms[idx].get("initial_level", 0))
				_mech_box.visible = true
		"a1":
			if idx < _doc.triggered_blooms.size():
				var td: Dictionary = _doc.triggered_blooms[idx]
				var role := "触发垫" if str(sel.get("part", "target")) == "pad" else "落点"
				_ent_info_lbl.text = "当前：A1 %s（Pad=%s → %s）" % [role, td["pad_cell"], td["target_cell"]]
				_spin_a1_lv.value = float(td.get("bloom_level", 1))
				_col_a1.color = td.get("pair_color", Color(0.95, 0.56, 0.32))
				_a1_box.visible = true
		"key":
			if idx < _doc.keys.size():
				var kd: Dictionary = _doc.keys[idx]
				_ent_info_lbl.text = "当前：钥匙 Key #%d" % (idx + 1)
				_spin_ent_key_id.value = float(kd.get("key_id", 0))
				_col_key.color = kd.get("custom_color", Color(0, 0, 0, 0))
				_key_box.visible = true
		"door":
			if idx < _doc.doors.size():
				var dd: Dictionary = _doc.doors[idx]
				_ent_info_lbl.text = "当前：门 Door #%d" % (idx + 1)
				_spin_door_key_id.value = float(dd.get("key_id", 0))
				_spin_door_req.value = float(dd.get("required_count", 1))
				_col_door.color = dd.get("custom_color", Color(0, 0, 0, 0))
				_door_box.visible = true


func _on_mech_lv_changed(v: float) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "mech": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.mechanisms.size():
		_doc.push_undo(); _doc.mechanisms[idx]["initial_level"] = int(v)
		_canvas.sync_world(); _canvas.refresh_selection(); _on_doc_modified()

func _on_a1_lv_changed(v: float) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "a1": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.triggered_blooms.size():
		_doc.push_undo(); _doc.triggered_blooms[idx]["bloom_level"] = int(v)
		_canvas.sync_world(); _canvas.refresh_selection(); _on_doc_modified()

func _on_a1_color_changed(c: Color) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "a1": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.triggered_blooms.size():
		_doc.triggered_blooms[idx]["pair_color"] = c; _canvas.sync_world(); _on_doc_modified()

func _on_ent_key_changed(v: float) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "key": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.keys.size():
		_doc.push_undo(); _doc.keys[idx]["key_id"] = int(v)
		_canvas.sync_world(); _canvas.refresh_selection(); _on_doc_modified()

func _on_ent_key_color_changed(c: Color) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "key": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.keys.size():
		_doc.keys[idx]["custom_color"] = c; _canvas.sync_world(); _on_doc_modified()

func _on_door_key_changed(v: float) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "door": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.doors.size():
		_doc.push_undo(); _doc.doors[idx]["key_id"] = int(v)
		_canvas.sync_world(); _canvas.refresh_selection(); _on_doc_modified()

func _on_door_req_changed(v: float) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "door": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.doors.size():
		_doc.push_undo(); _doc.doors[idx]["required_count"] = int(v)
		_canvas.sync_world(); _canvas.refresh_selection(); _on_doc_modified()

func _on_door_color_changed(c: Color) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "door": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.doors.size():
		_doc.doors[idx]["custom_color"] = c; _canvas.sync_world(); _on_doc_modified()


func _commit_inspector_spinboxes() -> void:
	if not _has_doc:
		return
	for sp: SpinBox in [_spin_id, _spin_w, _spin_h, _spin_act, _spin_init_len, _spin_food_gain, _spin_mech_cap, _spin_growth_iv]:
		sp.apply()
	_doc.level_id = int(_spin_id.value)
	_doc.level_name = _line_name.text.strip_edges()
	if _doc.level_name.is_empty():
		_doc.level_name = "关卡%d" % _doc.level_id
	_doc.file_slug = EditorLevelDoc.sanitize_slug(_line_slug.text)
	_doc.map_size = Vector2i(int(_spin_w.value), int(_spin_h.value))
	_doc.act_id = int(_spin_act.value)
	_doc.initial_max_len_override = int(_spin_init_len.value)
	_doc.food_len_gain_override = int(_spin_food_gain.value)
	_doc.mechanism_max_level_override = int(_spin_mech_cap.value)
	_doc.growth_step_interval_override = int(_spin_growth_iv.value)


func _sync_level_inspector() -> void:
	_suppress_ui = true
	_spin_id.value = _doc.level_id
	_line_name.text = _doc.level_name
	_line_slug.text = _doc.file_slug
	_spin_w.value = _doc.map_size.x
	_spin_h.value = _doc.map_size.y
	_spin_act.value = _doc.act_id
	_opt_theme.selected = maxi(EditorLevelDoc.SCENE_THEMES.find(_doc.scene_theme), 0)
	_opt_role.selected = maxi(EditorLevelDoc.NODE_ROLES.find(_doc.node_role), 0)
	var p_strs: Array[String] = []
	for pid: int in _doc.prereq_level_ids: p_strs.append(str(pid))
	_line_prereq.text = ",".join(p_strs)
	_line_seed.text = _doc.decor_seed_code
	_spin_init_len.value = _doc.initial_max_len_override
	_spin_food_gain.value = _doc.food_len_gain_override
	_spin_mech_cap.value = _doc.mechanism_max_level_override
	_spin_growth_iv.value = _doc.growth_step_interval_override
	_opt_story_start.selected = maxi(_dialogues.find(_doc.story_start), 0)
	_opt_story_win.selected = maxi(_dialogues.find(_doc.story_win), 0)
	_opt_story_fail.selected = maxi(_dialogues.find(_doc.story_fail), 0)
	_suppress_ui = false


func _select_tool(idx: int) -> void:
	if _canvas != null:
		_canvas.tool_mode = idx as EditorCanvas2D.ToolMode
	for i in range(_tool_buttons.size()):
		_tool_buttons[i].set_pressed_no_signal(i == idx)


func _on_doc_modified() -> void:
	_canvas.set_solver_route("")
	_update_header()
	if _preview_root != null and _preview_root.visible:
		_refresh_3d_preview()


func _mark_meta_changed(refresh_3d: bool = false) -> void:
	if _suppress_ui or not _has_doc: return
	_doc.dirty = true
	_update_header()
	if refresh_3d and _preview_root != null and _preview_root.visible:
		_refresh_3d_preview()


func _on_prereq_changed(raw: String) -> void:
	if _suppress_ui or not _has_doc: return
	_doc.prereq_level_ids.clear()
	for part: String in raw.split(","):
		var t := part.strip_edges()
		if t.is_valid_int(): _doc.prereq_level_ids.append(int(t))
	_mark_meta_changed()


func _update_header() -> void:
	if not _has_doc:
		_title_label.text = "  关卡编辑器 — 未打开关卡"
		return
	var tag := " [未保存*]" if _doc.dirty else ""
	var target := EditorLevelDoc.build_scene_path(_doc.level_id, _doc.file_slug).get_file()
	var p := target if _doc.is_new_unsaved else (_doc.scene_path.get_file() if _doc.scene_path.get_file() == target else "%s → %s" % [_doc.scene_path.get_file(), target])
	_title_label.text = "  #%d %s — %s%s" % [_doc.level_id, _doc.level_name, p, tag]


func _enter_new_blank_doc(id: int, lname := "新关卡", slug := "Custom", act := 1, theme := "auto", role := "branch") -> void:
	_doc.reset_new_blank(id)
	_doc.level_name = lname; _doc.file_slug = slug
	_doc.act_id = act; _doc.scene_theme = theme; _doc.node_role = role
	_doc_loaded_id = 0
	_set_workspace_active(true)
	_canvas.set_doc(_doc)
	_sync_level_inspector()
	_update_header()


func _on_new_pressed() -> void:
	_meta_purpose = "new"
	_open_meta_dialog(_conflicts.next_free_id(), "新关卡", "Custom", 1, "auto", "branch")


func _on_close_level_pressed() -> void:
	if not _has_doc:
		return
	if _doc.dirty:
		_close_confirm_dialog.popup_centered()
	else:
		_do_close_level()


func _do_close_level() -> void:
	_doc_loaded_id = 0
	_set_workspace_active(false)
	_conflicts.run_catalog_audit()
	_update_header()


func _on_save_pressed() -> void:
	if not _has_doc:
		return
	_commit_inspector_spinboxes()
	if _doc.is_new_unsaved or _doc.scene_path.is_empty():
		_meta_purpose = "save"
		_open_meta_dialog(_doc.level_id, _doc.level_name, _doc.file_slug, _doc.act_id, _doc.scene_theme, _doc.node_role)
		return
	_attempt_save_doc(_doc.level_id, _doc.file_slug)


func _on_save_as_pressed() -> void:
	if not _has_doc:
		return
	_commit_inspector_spinboxes()
	_meta_purpose = "save_as"
	_open_meta_dialog(EditorLevelDoc.suggest_next_level_id(), _doc.level_name, _doc.file_slug, _doc.act_id, _doc.scene_theme, _doc.node_role)


func _attempt_save_doc(target_id: int, target_slug: String, force_save_as: bool = false) -> void:
	var old_path := "" if force_save_as else _doc.scene_path
	var old_id := 0 if force_save_as else _doc_loaded_id
	var chk := EditorLevelCatalogOps.check_save_conflict(old_path, old_id, target_id, target_slug)
	if not bool(chk["has_conflict"]):
		var target_path := str(chk["target_path"])
		var err := _doc.save_to_tscn(target_path, old_path)
		if not err.is_empty():
			_set_status("保存失败：" + err); return
		if not old_path.is_empty() and old_path != target_path:
			EditorLevelCatalogOps.cleanup_old_scene_file(old_path, target_path)
		if old_id > 0 and old_id != target_id:
			EditorLevelCatalogOps.patch_prereqs_for_id_change(old_id, target_id, target_path)
		_doc_loaded_id = target_id
		_sync_level_inspector(); _update_header(); _conflicts.run_catalog_audit()
		_set_status("已保存：" + target_path)
		return
	_conflicts.present_save_conflict(chk, old_path, old_id, target_id, target_slug)


func _open_meta_dialog(id: int, lname: String, slug: String, act: int, theme: String, role: String) -> void:
	_spin_meta_id.value = id; _line_meta_name.text = lname; _line_meta_slug.text = slug
	_spin_meta_act.value = act
	_opt_meta_theme.selected = maxi(EditorLevelDoc.SCENE_THEMES.find(theme), 0)
	_opt_meta_role.selected = maxi(EditorLevelDoc.NODE_ROLES.find(role), 0)
	_meta_dialog.title = "新建关卡信息" if _meta_purpose == "new" else "保存关卡信息（确认编号与文件名）"
	_update_meta_preview()
	_meta_dialog.popup_centered()


func _update_meta_preview() -> void:
	_meta_preview_lbl.text = "保存路径：" + EditorLevelDoc.build_scene_path(int(_spin_meta_id.value), _line_meta_slug.text)


func _confirm_meta_dialog() -> void:
	_spin_meta_id.apply(); _spin_meta_act.apply()
	var id := int(_spin_meta_id.value)
	var lname := _line_meta_name.text.strip_edges()
	if lname.is_empty(): lname = "关卡%d" % id
	var slug := EditorLevelDoc.sanitize_slug(_line_meta_slug.text)
	var act := int(_spin_meta_act.value)
	var theme: String = EditorLevelDoc.SCENE_THEMES[_opt_meta_theme.selected]
	var role: String = EditorLevelDoc.NODE_ROLES[_opt_meta_role.selected]
	if _meta_purpose == "new":
		_enter_new_blank_doc(id, lname, slug, act, theme, role)
		_set_status("已新建关卡 #%d，开始编辑吧" % id)
	else:
		_doc.level_id = id; _doc.level_name = lname; _doc.file_slug = slug
		_doc.act_id = act; _doc.scene_theme = theme; _doc.node_role = role
		_sync_level_inspector()
		_attempt_save_doc(id, slug, _meta_purpose == "save_as")


func _on_open_pressed() -> void:
	var scan := _conflicts.run_catalog_audit()
	_open_list.clear()
	for e: Dictionary in scan.get("entries", []):
		var warn := ""
		if not bool(e["format_ok"]): warn = "  [⚠命名]"
		elif int(e["file_num"]) != int(e["level_id"]): warn = "  [⚠文件=%02d]" % int(e["file_num"])
		_open_list.add_item("#%02d · %s · %s · 第%d幕%s" % [int(e["level_id"]), str(e["file_name"]), str(e["level_name"]), int(e["act_id"]), warn])
		_open_list.set_item_metadata(_open_list.item_count - 1, str(e["path"]))
	_open_dialog.popup_centered()


func _confirm_open_selected() -> void:
	var sel := _open_list.get_selected_items()
	if sel.is_empty(): return
	_open_level_path(str(_open_list.get_item_metadata(sel[0])))


func _open_level_path(path: String) -> void:
	var err := _doc.load_from_tscn(path)
	if not err.is_empty(): _set_status(err); return
	_doc_loaded_id = _doc.level_id
	_set_workspace_active(true)
	_canvas.set_doc(_doc); _canvas.set_solver_route("")
	_sync_level_inspector(); _update_header()
	if _preview_root.visible: _refresh_3d_preview()
	var msg := "已打开：" + path
	if _doc.last_auto_fixed_obstacles > 0:
		msg += "（已自动为 %d 个悬空障碍补齐地板，保存即可写回）" % _doc.last_auto_fixed_obstacles
	_set_status(msg)


func _on_undo_pressed() -> void:
	if _has_doc and _doc.undo():
		_canvas.set_solver_route(""); _canvas.sync_world(); _canvas.refresh_selection(); _update_header()
		if _preview_root.visible: _refresh_3d_preview()


func _on_redo_pressed() -> void:
	if _has_doc and _doc.redo():
		_canvas.set_solver_route(""); _canvas.sync_world(); _canvas.refresh_selection(); _update_header()
		if _preview_root.visible: _refresh_3d_preview()


func _on_toggle_3d_preview() -> void:
	if not _has_doc:
		_btn_3d.set_pressed_no_signal(false); return
	var show_3d := _btn_3d.button_pressed
	_canvas.visible = not show_3d
	_preview_root.visible = show_3d
	if show_3d:
		_refresh_3d_preview()
		_set_status("3D 实时预览：%s（切换右侧 act_id / scene_theme 立即刷新）" % _doc.scene_theme)
	else:
		_set_status("返回 2D 蓝图画布")


func _refresh_3d_preview() -> void:
	var spec := _doc.to_level_spec(GameManager.balance)
	if spec == null or not spec.is_valid():
		_set_status("无法 3D 预览：请确保存在有效的地板、出生点 S 与终点 E")
		return
	if _preview_stage == null:
		_preview_stage = LevelStage3D.new()
		_preview_vp.add_child(_preview_stage)
	var st := LevelState.new()
	st.setup_from_spec(spec)
	st.start()
	var bounds := _doc.compute_bounds()
	var seed_info := LevelDecorator.resolve_decor_seed(_doc.decor_seed_code, _doc.level_id * 1009 + _doc.act_id * 97)
	var cfg := {
		"act_id": _doc.act_id, "scene_theme": _doc.scene_theme,
		"floor_cells": spec.floor_cells(), "obstacle_cells": spec.obstacle_cells(),
		"wilting_cells": spec.wilting_cells(), "board_origin": bounds[0], "board_size": bounds[1],
		"spawn_cell": spec.spawn_cell(), "goal_cell": spec.goal_cell(),
		"food_cells": spec.food_cells(), "mech_centers": spec.mech_centers(),
		"seed_salt": int(seed_info["seed"]), "special_rules": seed_info["rules"],
		"reduced_motion": false,
	}
	cfg.merge(LevelStage3D.pack_a1_c_config(spec.triggered_blooms(), spec.keys(), spec.doors(), st), true)
	_preview_stage.setup_stage(cfg)
	_preview_stage.sync_flora(st.get_future_range_cells(), st.get_next_growth_cells(), st.get_regular_claimed_cells(), false, false)
	_preview_stage.sync_mech_cores(st.get_mech_levels(), st.get_regular_claimed_cells())
	_preview_stage.sync_wilting(spec.wilting_cells(), st.get_wilted_cells())
	_preview_stage.sync_player(st.trail, false, 0.0, false)


func _on_solve_pressed() -> void:
	if not _has_doc: return
	_commit_inspector_spinboxes()
	var spec := _doc.to_level_spec(GameManager.balance)
	if spec == null or not spec.is_valid():
		_set_status("求解失败：LevelSpec 无效（请检查地板/S/E）"); return
	var st := LevelState.new()
	st.setup_from_spec(spec)
	st.start()
	var t0 := Time.get_ticks_msec()
	var res := st.solve_astar(2_000_000)
	var dt := Time.get_ticks_msec() - t0
	var status := str(res.get("status", "UNKNOWN"))
	if status == "SOLVABLE":
		var route := str(res.get("route", ""))
		_route_playback.show_route(spec, route, false)
		if _btn_3d.button_pressed:
			_btn_3d.button_pressed = false; _on_toggle_3d_preview()
		_set_status("可解！最优 %d 步 · 状态 %d · %d ms（路线已画在蓝图上）" % [route.length(), int(res.get("states", 0)), dt])
	else:
		_route_playback.clear_route()
		_set_status("求解结果：%s · %s · %d ms" % [status, str(res.get("reason", "")), dt])


func _on_playtest_pressed() -> void:
	if not _has_doc: return
	_commit_inspector_spinboxes()
	var spec := _doc.to_level_spec(GameManager.balance)
	if spec == null or not spec.is_valid():
		_set_status("无法试玩：请确保地板、出生点 S 与终点 E 均有效"); return
	_close_playtest()
	_bg.visible = false
	_main_vbox.visible = false
	_preview_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var focus_owner := get_viewport().gui_get_focus_owner()
	if focus_owner != null:
		focus_owner.release_focus()
	_playtest_level = LEVEL_TEMPLATE.instantiate()
	_playtest_level.set("playtest_spec", spec)
	_playtest_level.set("act_id", _doc.act_id)
	_playtest_level.set("scene_theme", _doc.scene_theme)
	_playtest_level.set("decor_seed_code", _doc.decor_seed_code)
	_playtest_level.connect("playtest_restart_requested", func(): call_deferred("_on_playtest_pressed"))
	_playtest_level.connect("playtest_exit_requested", func(): call_deferred("_close_playtest"))
	add_child(_playtest_level)
	_playtest_layer.visible = true
	_set_status("试玩中 — WASD/方向键移动，R 重开，Esc 返回编辑器")


func _close_playtest() -> void:
	_playtest_layer.visible = false
	if _playtest_level != null and is_instance_valid(_playtest_level):
		remove_child(_playtest_level)
		_playtest_level.queue_free()
	_playtest_level = null
	_bg.visible = true
	_main_vbox.visible = true
	_preview_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_set_status("已返回关卡编辑器")


func _set_status(msg: String) -> void:
	if _status_label != null:
		_status_label.text = "  " + msg
