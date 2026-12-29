extends Control
## ============================================================================
## LevelEditor — F6 可视化关卡编辑器（全声明式 .tscn 场景树 + 单一蓝图源）
## ----------------------------------------------------------------------------
## 全部 UI 节点在 tools/LevelEditor.tscn 中声明；本脚本零 Button/Label/Container.new()，
## 仅负责 @onready 绑定、信号编排、右侧检查器同步、3D 预览、一键求解与实玩调度。
## ============================================================================

const LEVEL_TEMPLATE := preload("res://Scenes/Levels/LevelTemplate.tscn")

var _doc := EditorLevelDoc.new()
var _dialogues: Array[String] = []
var _meta_purpose := "save" # "new" | "save" | "save_as"
var _suppress_ui := false
var _selected_ent: Dictionary = {}
var _preview_stage: LevelStage3D = null
var _playtest_level: Node = null

@onready var _main_vbox: VBoxContainer = $MainVBox
@onready var _title_label: Label = $MainVBox/TopBar/TitleLabel
@onready var _status_label: Label = $MainVBox/StatusLabel
@onready var _btn_3d: Button = $MainVBox/TopBar/BtnPreview3D
@onready var _spin_key_id: SpinBox = $MainVBox/BodyHBox/LeftPanel/ToolVBox/SpinKeyId
@onready var _canvas: EditorCanvas2D = $MainVBox/BodyHBox/CenterStage/BlueprintViewportContainer
@onready var _preview_root: SubViewportContainer = $MainVBox/BodyHBox/CenterStage/Preview3DContainer
@onready var _preview_vp: SubViewport = $MainVBox/BodyHBox/CenterStage/Preview3DContainer/Preview3DViewport

@onready var _ent_empty_lbl: Label = $MainVBox/BodyHBox/RightPanel/InspectorScroll/InspectorVBox/EntityEmptyLabel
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

var _tool_buttons: Array[Button] = []


func _ready() -> void:
	_populate_options()
	_wire_signals()
	_doc.reset_new_blank(EditorLevelDoc.suggest_next_level_id())
	_canvas.set_doc(_doc)
	_sync_level_inspector()
	_rebuild_entity_inspector({})
	_update_header()
	_set_status("就绪 — 可直接作画，保存时自动弹出命名与编号确认（推荐 #%d）" % _doc.level_id)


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
	$MainVBox/TopBar/BtnSave.pressed.connect(_on_save_pressed)
	$MainVBox/TopBar/BtnSaveAs.pressed.connect(_on_save_as_pressed)
	$MainVBox/TopBar/BtnUndo.pressed.connect(_on_undo_pressed)
	$MainVBox/TopBar/BtnRedo.pressed.connect(_on_redo_pressed)
	$MainVBox/TopBar/BtnFit.pressed.connect(func(): _canvas.fit_view())
	_btn_3d.pressed.connect(_on_toggle_3d_preview)
	$MainVBox/TopBar/BtnSolve.pressed.connect(_on_solve_pressed)
	$MainVBox/TopBar/BtnPlaytest.pressed.connect(_on_playtest_pressed)
	_btn_back.pressed.connect(_close_playtest)

	var tool_vbox := $MainVBox/BodyHBox/LeftPanel/ToolVBox
	for i in range(11):
		var b := tool_vbox.get_node("BtnTool%d" % i) as Button
		b.pressed.connect(func(): _select_tool(i))
		_tool_buttons.append(b)
	_select_tool(EditorCanvas2D.ToolMode.GROUND)
	_spin_key_id.value_changed.connect(func(v: float): _canvas.active_key_id = int(v))

	_canvas.selection_changed.connect(_rebuild_entity_inspector)
	_canvas.doc_modified.connect(_on_doc_modified)
	_btn_del_ent.pressed.connect(func(): _canvas.delete_entity(_selected_ent))

	_spin_mech_lv.value_changed.connect(_on_mech_lv_changed)
	_spin_a1_lv.value_changed.connect(_on_a1_lv_changed)
	_col_a1.color_changed.connect(_on_a1_color_changed)
	_spin_ent_key_id.value_changed.connect(_on_ent_key_changed)
	_col_key.color_changed.connect(_on_ent_key_color_changed)
	_spin_door_key_id.value_changed.connect(_on_door_key_changed)
	_spin_door_req.value_changed.connect(_on_door_req_changed)
	_col_door.color_changed.connect(_on_door_color_changed)

	_spin_id.value_changed.connect(func(v: float): _doc.level_id = int(v); _mark_meta_changed())
	_line_name.text_changed.connect(func(t: String): _doc.level_name = t; _mark_meta_changed())
	_line_slug.text_changed.connect(func(t: String): _doc.file_slug = EditorLevelDoc.sanitize_slug(t); _mark_meta_changed())
	_spin_w.value_changed.connect(func(v: float): _doc.map_size.x = int(v); _mark_meta_changed())
	_spin_h.value_changed.connect(func(v: float): _doc.map_size.y = int(v); _mark_meta_changed())
	_spin_act.value_changed.connect(func(v: float): _doc.act_id = int(v); _mark_meta_changed(true))
	_opt_theme.item_selected.connect(func(i: int): _doc.scene_theme = EditorLevelDoc.SCENE_THEMES[i]; _mark_meta_changed(true))
	_opt_role.item_selected.connect(func(i: int): _doc.node_role = EditorLevelDoc.NODE_ROLES[i]; _mark_meta_changed())
	_line_prereq.text_changed.connect(_on_prereq_changed)
	_line_seed.text_changed.connect(func(t: String): _doc.decor_seed_code = t; _mark_meta_changed(true))
	_spin_init_len.value_changed.connect(func(v: float): _doc.initial_max_len_override = int(v); _mark_meta_changed())
	_spin_food_gain.value_changed.connect(func(v: float): _doc.food_len_gain_override = int(v); _mark_meta_changed())
	_spin_mech_cap.value_changed.connect(func(v: float): _doc.mechanism_max_level_override = int(v); _mark_meta_changed())
	_spin_growth_iv.value_changed.connect(func(v: float): _doc.growth_step_interval_override = int(v); _mark_meta_changed())
	_opt_story_start.item_selected.connect(func(i: int): _doc.story_start = _dialogues[i]; _mark_meta_changed())
	_opt_story_win.item_selected.connect(func(i: int): _doc.story_win = _dialogues[i]; _mark_meta_changed())
	_opt_story_fail.item_selected.connect(func(i: int): _doc.story_fail = _dialogues[i]; _mark_meta_changed())

	_open_list.item_activated.connect(func(_i: int): _confirm_open_selected(); _open_dialog.hide())
	_open_dialog.confirmed.connect(_confirm_open_selected)
	_spin_meta_id.value_changed.connect(func(_v: float): _update_meta_preview())
	_line_meta_name.text_changed.connect(func(_t: String): _update_meta_preview())
	_line_meta_slug.text_changed.connect(func(_t: String): _update_meta_preview())
	_meta_dialog.confirmed.connect(_confirm_meta_dialog)
	_meta_dialog.custom_action.connect(func(action: StringName):
		if action == "skip_to_draw":
			_doc.reset_new_blank(EditorLevelDoc.suggest_next_level_id())
			_canvas.set_doc(_doc); _sync_level_inspector(); _update_header()
			_meta_dialog.hide()
			_set_status("已新建空白画布，保存时再弹窗确认编号与文件名")
	)


func _unhandled_input(event: InputEvent) -> void:
	if _playtest_level != null and is_instance_valid(_playtest_level):
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			_close_playtest()
			get_viewport().set_input_as_handled()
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


func _rebuild_entity_inspector(sel: Dictionary) -> void:
	_selected_ent = sel
	_suppress_ui = true
	_mech_box.visible = false; _a1_box.visible = false; _key_box.visible = false; _door_box.visible = false
	if sel.is_empty():
		_ent_empty_lbl.visible = true; _ent_info_lbl.visible = false; _btn_del_ent.visible = false
		_suppress_ui = false; return
	_ent_empty_lbl.visible = false; _ent_info_lbl.visible = true; _btn_del_ent.visible = true
	var idx := int(sel["index"])
	match str(sel["type"]):
		"spawn": _ent_info_lbl.text = "类型: PlayerSpawn (S)  格: %s" % _doc.spawn_cell
		"goal": _ent_info_lbl.text = "类型: Goal (E)  格: %s" % _doc.goal_cell
		"food":
			if idx < _doc.foods.size(): _ent_info_lbl.text = "类型: Food (+L)  格: %s" % _doc.foods[idx]
		"mech":
			if idx < _doc.mechanisms.size():
				var md: Dictionary = _doc.mechanisms[idx]
				_ent_info_lbl.text = "类型: 粉花核心  格: %s" % md["cell"]
				_spin_mech_lv.value = float(md.get("initial_level", 0))
				_mech_box.visible = true
		"a1":
			if idx < _doc.triggered_blooms.size():
				var td: Dictionary = _doc.triggered_blooms[idx]
				_ent_info_lbl.text = "A1 Pad=%s → Target=%s" % [td["pad_cell"], td["target_cell"]]
				_spin_a1_lv.value = float(td.get("bloom_level", 1))
				_col_a1.color = td.get("pair_color", Color(0.95, 0.56, 0.32))
				_a1_box.visible = true
		"key":
			if idx < _doc.keys.size():
				var kd: Dictionary = _doc.keys[idx]
				_ent_info_lbl.text = "类型: Key  格: %s" % kd["cell"]
				_spin_ent_key_id.value = float(kd.get("key_id", 0))
				_col_key.color = kd.get("custom_color", Color(0, 0, 0, 0))
				_key_box.visible = true
		"door":
			if idx < _doc.doors.size():
				var dd: Dictionary = _doc.doors[idx]
				_ent_info_lbl.text = "类型: Door  格: %s" % dd["cell"]
				_spin_door_key_id.value = float(dd.get("key_id", 0))
				_spin_door_req.value = float(dd.get("required_count", 1))
				_col_door.color = dd.get("custom_color", Color(0, 0, 0, 0))
				_door_box.visible = true
	_suppress_ui = false


func _on_mech_lv_changed(v: float) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "mech": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.mechanisms.size():
		_doc.push_undo(); _doc.mechanisms[idx]["initial_level"] = int(v); _canvas.sync_world(); _on_doc_modified()

func _on_a1_lv_changed(v: float) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "a1": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.triggered_blooms.size():
		_doc.push_undo(); _doc.triggered_blooms[idx]["bloom_level"] = int(v); _canvas.sync_world(); _on_doc_modified()

func _on_a1_color_changed(c: Color) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "a1": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.triggered_blooms.size():
		_doc.triggered_blooms[idx]["pair_color"] = c; _canvas.sync_world(); _on_doc_modified()

func _on_ent_key_changed(v: float) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "key": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.keys.size():
		_doc.push_undo(); _doc.keys[idx]["key_id"] = int(v); _canvas.sync_world(); _on_doc_modified()

func _on_ent_key_color_changed(c: Color) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "key": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.keys.size():
		_doc.keys[idx]["custom_color"] = c; _canvas.sync_world(); _on_doc_modified()

func _on_door_key_changed(v: float) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "door": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.doors.size():
		_doc.push_undo(); _doc.doors[idx]["key_id"] = int(v); _canvas.sync_world(); _on_doc_modified()

func _on_door_req_changed(v: float) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "door": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.doors.size():
		_doc.push_undo(); _doc.doors[idx]["required_count"] = int(v); _canvas.sync_world(); _on_doc_modified()

func _on_door_color_changed(c: Color) -> void:
	if _suppress_ui or _selected_ent.get("type", "") != "door": return
	var idx := int(_selected_ent["index"])
	if idx < _doc.doors.size():
		_doc.doors[idx]["custom_color"] = c; _canvas.sync_world(); _on_doc_modified()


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
	if _suppress_ui: return
	_doc.dirty = true
	_update_header()
	if refresh_3d and _preview_root != null and _preview_root.visible:
		_refresh_3d_preview()


func _on_prereq_changed(raw: String) -> void:
	if _suppress_ui: return
	_doc.prereq_level_ids.clear()
	for part: String in raw.split(","):
		var t := part.strip_edges()
		if t.is_valid_int(): _doc.prereq_level_ids.append(int(t))
	_mark_meta_changed()


func _update_header() -> void:
	var tag := " [未保存*]" if _doc.dirty else ""
	var p := _doc.scene_path.get_file() if not _doc.scene_path.is_empty() else ("新建(待保存→Level_%02d_%s.tscn)" % [_doc.level_id, EditorLevelDoc.sanitize_slug(_doc.file_slug)])
	_title_label.text = "  #%d %s — %s%s" % [_doc.level_id, _doc.level_name, p, tag]


func _on_new_pressed() -> void:
	_meta_purpose = "new"
	_open_meta_dialog(EditorLevelDoc.suggest_next_level_id(), "新关卡", "Custom", 1, "auto", "branch")


func _on_save_pressed() -> void:
	if _doc.is_new_unsaved or _doc.scene_path.is_empty():
		_meta_purpose = "save"
		_open_meta_dialog(_doc.level_id, _doc.level_name, _doc.file_slug, _doc.act_id, _doc.scene_theme, _doc.node_role)
		return
	var err := _doc.save_to_tscn(_doc.scene_path)
	_set_status("已保存：" + _doc.scene_path if err.is_empty() else ("保存失败：" + err))
	_update_header()


func _on_save_as_pressed() -> void:
	_meta_purpose = "save_as"
	_open_meta_dialog(EditorLevelDoc.suggest_next_level_id(), _doc.level_name, _doc.file_slug, _doc.act_id, _doc.scene_theme, _doc.node_role)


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
	var id := int(_spin_meta_id.value)
	var lname := _line_meta_name.text.strip_edges()
	if lname.is_empty(): lname = "关卡%d" % id
	var slug := EditorLevelDoc.sanitize_slug(_line_meta_slug.text)
	var act := int(_spin_meta_act.value)
	var theme: String = EditorLevelDoc.SCENE_THEMES[_opt_meta_theme.selected]
	var role: String = EditorLevelDoc.NODE_ROLES[_opt_meta_role.selected]
	if _meta_purpose == "new":
		_doc.reset_new_blank(id)
		_doc.level_name = lname; _doc.file_slug = slug
		_doc.act_id = act; _doc.scene_theme = theme; _doc.node_role = role
		_canvas.set_doc(_doc); _sync_level_inspector(); _update_header()
		_set_status("已新建关卡 #%d，开始编辑吧" % id)
	else:
		_doc.level_id = id; _doc.level_name = lname; _doc.file_slug = slug
		_doc.act_id = act; _doc.scene_theme = theme; _doc.node_role = role
		_sync_level_inspector()
		var target := EditorLevelDoc.build_scene_path(id, slug)
		var err := _doc.save_to_tscn(target)
		_set_status("已保存：" + target if err.is_empty() else ("保存失败：" + err))
		_update_header()


func _on_open_pressed() -> void:
	_open_list.clear()
	for p: String in EditorLevelDoc.list_level_paths():
		_open_list.add_item(p.get_file())
		_open_list.set_item_metadata(_open_list.item_count - 1, p)
	_open_dialog.popup_centered()


func _confirm_open_selected() -> void:
	var sel := _open_list.get_selected_items()
	if sel.is_empty(): return
	var path := str(_open_list.get_item_metadata(sel[0]))
	var err := _doc.load_from_tscn(path)
	if not err.is_empty(): _set_status(err); return
	_canvas.set_doc(_doc); _canvas.set_solver_route("")
	_sync_level_inspector(); _rebuild_entity_inspector({}); _update_header()
	if _preview_root.visible: _refresh_3d_preview()
	_set_status("已打开：" + path)


func _on_undo_pressed() -> void:
	if _doc.undo():
		_canvas.set_solver_route(""); _canvas.sync_world(); _update_header()
		if _preview_root.visible: _refresh_3d_preview()


func _on_redo_pressed() -> void:
	if _doc.redo():
		_canvas.set_solver_route(""); _canvas.sync_world(); _update_header()
		if _preview_root.visible: _refresh_3d_preview()


func _on_toggle_3d_preview() -> void:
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
		_canvas.set_solver_route(route)
		if _btn_3d.button_pressed:
			_btn_3d.button_pressed = false; _on_toggle_3d_preview()
		_set_status("可解！最优 %d 步 · 状态 %d · %d ms（路线已画在蓝图上）" % [route.length(), int(res.get("states", 0)), dt])
	else:
		_canvas.set_solver_route("")
		_set_status("求解结果：%s · %s · %d ms" % [status, str(res.get("reason", "")), dt])


func _on_playtest_pressed() -> void:
	var spec := _doc.to_level_spec(GameManager.balance)
	if spec == null or not spec.is_valid():
		_set_status("无法试玩：请确保地板、出生点 S 与终点 E 均有效"); return
	_close_playtest()
	_main_vbox.visible = false
	_playtest_level = LEVEL_TEMPLATE.instantiate()
	_playtest_level.set("playtest_spec", spec)
	_playtest_level.set("act_id", _doc.act_id)
	_playtest_level.set("scene_theme", _doc.scene_theme)
	_playtest_level.set("decor_seed_code", _doc.decor_seed_code)
	_playtest_level.connect("playtest_restart_requested", func(): call_deferred("_on_playtest_pressed"))
	add_child(_playtest_level)
	_playtest_layer.visible = true
	_set_status("试玩中 — WASD/方向键移动，R 重开，Esc 返回编辑器")


func _close_playtest() -> void:
	_playtest_layer.visible = false
	if _playtest_level != null and is_instance_valid(_playtest_level):
		remove_child(_playtest_level)
		_playtest_level.queue_free()
	_playtest_level = null
	_main_vbox.visible = true
	_set_status("已返回关卡编辑器")


func _set_status(msg: String) -> void:
	if _status_label != null:
		_status_label.text = "  " + msg
