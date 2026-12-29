extends Control
## ============================================================================
## LevelEditor — F6 运行式可视化关卡编辑器（工具场景，不进入正式构建菜单）
## ----------------------------------------------------------------------------
## 功能：
##   · 2D 蓝图画布（涂格/拖拽实体/范围与连线预览/最优解路线叠加）；
##   · 完整右侧自定义检查器（覆盖 Level.gd 与全部实体预制体的专属 @export）；
##   · 新建/保存弹窗自动推荐下一个可用 level_id（支持先画图、保存时再填）；
##   · 顶部一键「3D 预览」（真实 LevelStage3D）、「一键求解」（C# 求解器）与「试玩本关」。
## ============================================================================

const LEVEL_TEMPLATE := preload("res://Scenes/Levels/LevelTemplate.tscn")

var _doc := EditorLevelDoc.new()
var _canvas: EditorCanvas2D = null
var _status_label: Label = null
var _title_label: Label = null
var _btn_3d: Button = null
var _btn_play: Button = null

var _preview_root: SubViewportContainer = null
var _preview_vp: SubViewport = null
var _preview_stage: LevelStage3D = null
var _root_vbox: VBoxContainer = null
var _playtest_layer: CanvasLayer = null
var _playtest_level: Node = null

var _ent_inspector_box: VBoxContainer = null
var _level_inputs: Dictionary = {}
var _tool_buttons: Array[Button] = []
var _open_dialog: AcceptDialog = null
var _open_list: ItemList = null
var _meta_dialog: ConfirmationDialog = null
var _meta_inputs: Dictionary = {}
var _meta_purpose := "save" # "new" | "save" | "save_as"
var _meta_preview_lbl: Label = null
var _suppress_ui := false
var _key_id_spin: SpinBox = null


func _ready() -> void:
	_build_ui()
	_doc.reset_new_blank(EditorLevelDoc.suggest_next_level_id())
	_canvas.set_doc(_doc)
	_sync_level_inspector()
	_rebuild_entity_inspector({})
	_update_header()
	_set_status("就绪 — 可直接作画，保存时自动弹出命名与编号确认（推荐 #%d）" % _doc.level_id)


func _unhandled_input(event: InputEvent) -> void:
	if _playtest_level != null and is_instance_valid(_playtest_level):
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			_close_playtest()
			get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		if ke.ctrl_pressed and ke.keycode == KEY_S:
			_on_save_pressed(); get_viewport().set_input_as_handled(); return
		if ke.ctrl_pressed and ke.keycode == KEY_Z:
			_on_undo_pressed(); get_viewport().set_input_as_handled(); return
		if ke.ctrl_pressed and ke.keycode == KEY_Y:
			_on_redo_pressed(); get_viewport().set_input_as_handled(); return
		if get_viewport().gui_get_focus_owner() is LineEdit:
			return
		var map := {
			KEY_1: 0, KEY_2: 1, KEY_3: 2, KEY_4: 3, KEY_5: 4,
			KEY_6: 5, KEY_7: 6, KEY_8: 7, KEY_9: 8, KEY_0: 9, KEY_MINUS: 10,
		}
		if map.has(ke.keycode):
			_select_tool(int(map[ke.keycode]))


func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.color = Color("#181D23")
	add_child(bg)

	_root_vbox = VBoxContainer.new()
	_root_vbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root_vbox.add_theme_constant_override("separation", 4)
	add_child(_root_vbox)
	var root_vbox := _root_vbox

	# ── 顶部工具栏 ──
	var top_bar := HBoxContainer.new()
	top_bar.custom_minimum_size = Vector2(0, 44)
	top_bar.add_theme_constant_override("separation", 6)
	root_vbox.add_child(top_bar)

	_add_btn(top_bar, "新建", _on_new_pressed)
	_add_btn(top_bar, "打开", _on_open_pressed)
	_add_btn(top_bar, "保存", _on_save_pressed)
	_add_btn(top_bar, "另存为", _on_save_as_pressed)
	top_bar.add_child(VSeparator.new())
	_add_btn(top_bar, "撤销", _on_undo_pressed)
	_add_btn(top_bar, "重做", _on_redo_pressed)
	_add_btn(top_bar, "居中", func(): _canvas.fit_view())
	top_bar.add_child(VSeparator.new())
	_btn_3d = _add_btn(top_bar, "3D 预览", _on_toggle_3d_preview)
	_btn_3d.toggle_mode = true
	_add_btn(top_bar, "一键求解", _on_solve_pressed)
	_btn_play = _add_btn(top_bar, "试玩本关", _on_playtest_pressed)
	top_bar.add_child(VSeparator.new())
	_title_label = Label.new()
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.add_theme_color_override("font_color", Color("#EAE4D6"))
	top_bar.add_child(_title_label)

	# ── 中部三栏：左工具栏 + 画布/3D预览 + 右检查器 ──
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 6)
	root_vbox.add_child(body)

	var left_panel := PanelContainer.new()
	left_panel.custom_minimum_size = Vector2(150, 0)
	body.add_child(left_panel)
	var tool_box := VBoxContainer.new()
	tool_box.add_theme_constant_override("separation", 4)
	left_panel.add_child(tool_box)
	var tool_lbl := Label.new()
	tool_lbl.text = "画笔与实体"
	tool_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tool_box.add_child(tool_lbl)
	var defs := [
		["1 选择 / 拖拽", 0], ["2 地板", 1], ["3 障碍", 2], ["4 凋谢花 B", 3],
		["5 出生点 S", 4], ["6 终点 E", 5], ["7 花瓣 +L", 6], ["8 粉花核心", 7],
		["9 触发对 A1", 8], ["0 钥匙 K", 9], ["- 门 D", 10],
	]
	for d: Array in defs:
		var b := Button.new()
		b.text = str(d[0])
		b.toggle_mode = true
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var mode_idx: int = int(d[1])
		b.pressed.connect(func(): _select_tool(mode_idx))
		tool_box.add_child(b)
		_tool_buttons.append(b)
	_select_tool(EditorCanvas2D.ToolMode.GROUND)

	tool_box.add_child(HSeparator.new())
	var kl := Label.new(); kl.text = "当前 Key ID:"; tool_box.add_child(kl)
	_key_id_spin = SpinBox.new()
	_key_id_spin.min_value = 0; _key_id_spin.max_value = 99
	_key_id_spin.value_changed.connect(func(v: float): _canvas.active_key_id = int(v))
	tool_box.add_child(_key_id_spin)

	var tip := Label.new()
	tip.text = "左键涂/放/拖\n右键擦/删\n中键/空格平移\n滚轮缩放"
	tip.add_theme_color_override("font_color", Color("#9AA6AD"))
	tip.add_theme_font_size_override("font_size", 12)
	tool_box.add_child(tip)

	# 中央画布区（含可切换 3D 预览）
	var center := Control.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(center)

	_canvas = EditorCanvas2D.new()
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.selection_changed.connect(_rebuild_entity_inspector)
	_canvas.doc_modified.connect(_on_doc_modified)
	center.add_child(_canvas)

	_preview_root = SubViewportContainer.new()
	_preview_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_preview_root.stretch = true
	_preview_root.visible = false
	center.add_child(_preview_root)
	_preview_vp = SubViewport.new()
	_preview_vp.own_world_3d = true
	_preview_vp.handle_input_locally = false
	_preview_root.add_child(_preview_vp)

	# 右侧完整检查器
	var right_panel := PanelContainer.new()
	right_panel.custom_minimum_size = Vector2(310, 0)
	body.add_child(right_panel)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right_panel.add_child(scroll)
	var insp := VBoxContainer.new()
	insp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	insp.add_theme_constant_override("separation", 6)
	scroll.add_child(insp)

	var eh := Label.new(); eh.text = "── 选中实体属性 ──"; eh.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	insp.add_child(eh)
	_ent_inspector_box = VBoxContainer.new()
	_ent_inspector_box.add_theme_constant_override("separation", 4)
	insp.add_child(_ent_inspector_box)

	insp.add_child(HSeparator.new())
	var lh := Label.new(); lh.text = "── 关卡检查器（全字段） ──"; lh.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	insp.add_child(lh)
	_build_level_inspector_fields(insp)

	# ── 底部状态栏 ──
	_status_label = Label.new()
	_status_label.custom_minimum_size = Vector2(0, 26)
	_status_label.add_theme_color_override("font_color", Color("#C9D4D8"))
	root_vbox.add_child(_status_label)

	_build_dialogs()


func _build_level_inspector_fields(parent: VBoxContainer) -> void:
	_level_inputs["level_id"] = _add_spin(parent, "关卡编号 level_id", 1, 999, 1, func(v: float): _doc.level_id = int(v); _mark_meta_changed())
	_level_inputs["level_name"] = _add_line(parent, "关卡名 level_name", func(t: String): _doc.level_name = t; _mark_meta_changed())
	_level_inputs["file_slug"] = _add_line(parent, "文件名后缀", func(t: String): _doc.file_slug = EditorLevelDoc.sanitize_slug(t); _mark_meta_changed())
	_level_inputs["map_w"] = _add_spin(parent, "默认宽 map_size.x", 1, 64, 1, func(v: float): _doc.map_size.x = int(v); _mark_meta_changed())
	_level_inputs["map_h"] = _add_spin(parent, "默认高 map_size.y", 1, 64, 1, func(v: float): _doc.map_size.y = int(v); _mark_meta_changed())
	_level_inputs["act_id"] = _add_spin(parent, "幕次 act_id (1-4)", 1, 4, 1, func(v: float): _doc.act_id = int(v); _mark_meta_changed(true))
	_level_inputs["scene_theme"] = _add_opt(parent, "子场景 scene_theme", EditorLevelDoc.SCENE_THEMES, func(i: int): _doc.scene_theme = EditorLevelDoc.SCENE_THEMES[i]; _mark_meta_changed(true))
	_level_inputs["node_role"] = _add_opt(parent, "节点角色 node_role", EditorLevelDoc.NODE_ROLES, func(i: int): _doc.node_role = EditorLevelDoc.NODE_ROLES[i]; _mark_meta_changed())
	_level_inputs["prereq"] = _add_line(parent, "前置关 ID(逗号分隔)", _on_prereq_changed)
	_level_inputs["decor_seed"] = _add_line(parent, "装饰种子 decor_seed", func(t: String): _doc.decor_seed_code = t; _mark_meta_changed(true))

	parent.add_child(HSeparator.new())
	var nh := Label.new(); nh.text = "本关数值覆盖 (0=全局默认)"; nh.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	parent.add_child(nh)
	_level_inputs["init_len"] = _add_spin(parent, "初始身长 L", 0, 200, 1, func(v: float): _doc.initial_max_len_override = int(v); _mark_meta_changed())
	_level_inputs["food_gain"] = _add_spin(parent, "花瓣增身 ΔL", 0, 50, 1, func(v: float): _doc.food_len_gain_override = int(v); _mark_meta_changed())
	_level_inputs["mech_cap"] = _add_spin(parent, "机关最高阶", 0, 4, 1, func(v: float): _doc.mechanism_max_level_override = int(v); _mark_meta_changed())
	_level_inputs["growth_iv"] = _add_spin(parent, "生长步数间隔", 0, 99, 1, func(v: float): _doc.growth_step_interval_override = int(v); _mark_meta_changed())

	parent.add_child(HSeparator.new())
	var sh := Label.new(); sh.text = "剧情脚本（留空=不播）"; sh.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	parent.add_child(sh)
	var dialogues := EditorLevelDoc.list_dialogue_paths()
	var d_labels: Array[String] = []
	for p: String in dialogues:
		d_labels.append("(无)" if p.is_empty() else p.get_file())
	_level_inputs["story_start"] = _add_opt(parent, "开场 story_start", d_labels, func(i: int): _doc.story_start = dialogues[i]; _mark_meta_changed())
	_level_inputs["story_win"] = _add_opt(parent, "胜利 story_win", d_labels, func(i: int): _doc.story_win = dialogues[i]; _mark_meta_changed())
	_level_inputs["story_fail"] = _add_opt(parent, "失败 story_fail", d_labels, func(i: int): _doc.story_fail = dialogues[i]; _mark_meta_changed())


func _build_dialogs() -> void:
	_open_dialog = AcceptDialog.new()
	_open_dialog.title = "打开现有手工关卡"
	_open_dialog.min_size = Vector2i(420, 380)
	_open_list = ItemList.new()
	_open_list.custom_minimum_size = Vector2(390, 300)
	_open_list.item_activated.connect(func(_idx: int): _confirm_open_selected(); _open_dialog.hide())
	_open_dialog.add_child(_open_list)
	_open_dialog.confirmed.connect(_confirm_open_selected)
	add_child(_open_dialog)

	_meta_dialog = ConfirmationDialog.new()
	_meta_dialog.title = "关卡信息与保存路径"
	_meta_dialog.min_size = Vector2i(440, 340)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	_meta_dialog.add_child(vb)
	_meta_inputs["id"] = _add_spin(vb, "关卡编号（推荐下一关）", 1, 999, 1, func(_v: float): _update_meta_preview())
	_meta_inputs["name"] = _add_line(vb, "关卡显示名", func(_t: String): _update_meta_preview())
	_meta_inputs["slug"] = _add_line(vb, "英文文件名后缀", func(_t: String): _update_meta_preview())
	_meta_inputs["act"] = _add_spin(vb, "所属幕次 act_id (1-4)", 1, 4, 1, func(_v: float): _update_meta_preview())
	_meta_inputs["theme"] = _add_opt(vb, "子场景 scene_theme", EditorLevelDoc.SCENE_THEMES, func(_i: int): _update_meta_preview())
	_meta_inputs["role"] = _add_opt(vb, "节点角色 node_role", EditorLevelDoc.NODE_ROLES, func(_i: int): _update_meta_preview())
	_meta_preview_lbl = Label.new()
	_meta_preview_lbl.add_theme_color_override("font_color", Color("#45D8E8"))
	vb.add_child(_meta_preview_lbl)
	_meta_dialog.add_button("先画图，保存时再填", true, "skip_to_draw")
	_meta_dialog.custom_action.connect(func(action: StringName):
		if action == "skip_to_draw":
			_doc.reset_new_blank(EditorLevelDoc.suggest_next_level_id())
			_canvas.set_doc(_doc); _sync_level_inspector(); _update_header()
			_meta_dialog.hide()
			_set_status("已新建空白画布，保存时再弹窗确认编号与文件名")
	)
	_meta_dialog.confirmed.connect(_confirm_meta_dialog)
	add_child(_meta_dialog)


func _rebuild_entity_inspector(sel: Dictionary) -> void:
	for ch: Node in _ent_inspector_box.get_children():
		_ent_inspector_box.remove_child(ch)
		ch.queue_free()
	if sel.is_empty():
		var empty := Label.new()
		empty.text = "未选中实体（按 1 切到选择/拖拽）"
		empty.add_theme_color_override("font_color", Color("#8E9AA0"))
		_ent_inspector_box.add_child(empty)
		return
	var t := str(sel["type"])
	var idx := int(sel["index"])
	match t:
		"spawn":
			_add_info(_ent_inspector_box, "类型: PlayerSpawn (S)  格: %s" % _doc.spawn_cell)
		"goal":
			_add_info(_ent_inspector_box, "类型: Goal (E)  格: %s" % _doc.goal_cell)
		"food":
			if idx < _doc.foods.size():
				_add_info(_ent_inspector_box, "类型: Food (+L)  格: %s" % _doc.foods[idx])
		"mech":
			if idx < _doc.mechanisms.size():
				var md: Dictionary = _doc.mechanisms[idx]
				_add_info(_ent_inspector_box, "类型: 粉花核心  格: %s" % md["cell"])
				var sp := _add_spin(_ent_inspector_box, "initial_level (-10..4)", -10, 4, 1, func(v: float):
					_doc.push_undo(); _doc.mechanisms[idx]["initial_level"] = int(v); _canvas.queue_redraw(); _on_doc_modified())
				sp.value = float(md.get("initial_level", 0))
		"a1":
			if idx < _doc.triggered_blooms.size():
				var td: Dictionary = _doc.triggered_blooms[idx]
				_add_info(_ent_inspector_box, "A1 Pad=%s Target=%s" % [td["pad_cell"], td["target_cell"]])
				var sp := _add_spin(_ent_inspector_box, "bloom_level (0..4)", 0, 4, 1, func(v: float):
					_doc.push_undo(); _doc.triggered_blooms[idx]["bloom_level"] = int(v); _canvas.queue_redraw(); _on_doc_modified())
				sp.value = float(td.get("bloom_level", 1))
				var cp := _add_color(_ent_inspector_box, "pair_color", td.get("pair_color", Color(0.95, 0.56, 0.32)), func(c: Color):
					_doc.triggered_blooms[idx]["pair_color"] = c; _canvas.queue_redraw(); _on_doc_modified())
				cp.edit_alpha = false
		"key":
			if idx < _doc.keys.size():
				var kd: Dictionary = _doc.keys[idx]
				_add_info(_ent_inspector_box, "类型: Key  格: %s" % kd["cell"])
				var sp := _add_spin(_ent_inspector_box, "key_id", 0, 999, 1, func(v: float):
					_doc.push_undo(); _doc.keys[idx]["key_id"] = int(v); _canvas.queue_redraw(); _on_doc_modified())
				sp.value = float(kd.get("key_id", 0))
				_add_color(_ent_inspector_box, "custom_color (A=0自动)", kd.get("custom_color", Color(0, 0, 0, 0)), func(c: Color):
					_doc.keys[idx]["custom_color"] = c; _canvas.queue_redraw(); _on_doc_modified())
		"door":
			if idx < _doc.doors.size():
				var dd: Dictionary = _doc.doors[idx]
				_add_info(_ent_inspector_box, "类型: Door  格: %s" % dd["cell"])
				var sp1 := _add_spin(_ent_inspector_box, "key_id", 0, 999, 1, func(v: float):
					_doc.push_undo(); _doc.doors[idx]["key_id"] = int(v); _canvas.queue_redraw(); _on_doc_modified())
				sp1.value = float(dd.get("key_id", 0))
				var sp2 := _add_spin(_ent_inspector_box, "required_count (0=全部)", 0, 999, 1, func(v: float):
					_doc.push_undo(); _doc.doors[idx]["required_count"] = int(v); _canvas.queue_redraw(); _on_doc_modified())
				sp2.value = float(dd.get("required_count", 1))
				_add_color(_ent_inspector_box, "custom_color (A=0自动)", dd.get("custom_color", Color(0, 0, 0, 0)), func(c: Color):
					_doc.doors[idx]["custom_color"] = c; _canvas.queue_redraw(); _on_doc_modified())
	_add_btn(_ent_inspector_box, "删除此实体", func(): _canvas.delete_entity(sel))


func _sync_level_inspector() -> void:
	_suppress_ui = true
	(_level_inputs["level_id"] as SpinBox).value = _doc.level_id
	(_level_inputs["level_name"] as LineEdit).text = _doc.level_name
	(_level_inputs["file_slug"] as LineEdit).text = _doc.file_slug
	(_level_inputs["map_w"] as SpinBox).value = _doc.map_size.x
	(_level_inputs["map_h"] as SpinBox).value = _doc.map_size.y
	(_level_inputs["act_id"] as SpinBox).value = _doc.act_id
	(_level_inputs["scene_theme"] as OptionButton).selected = maxi(EditorLevelDoc.SCENE_THEMES.find(_doc.scene_theme), 0)
	(_level_inputs["node_role"] as OptionButton).selected = maxi(EditorLevelDoc.NODE_ROLES.find(_doc.node_role), 0)
	var p_strs: Array[String] = []
	for pid: int in _doc.prereq_level_ids:
		p_strs.append(str(pid))
	(_level_inputs["prereq"] as LineEdit).text = ",".join(p_strs)
	(_level_inputs["decor_seed"] as LineEdit).text = _doc.decor_seed_code
	(_level_inputs["init_len"] as SpinBox).value = _doc.initial_max_len_override
	(_level_inputs["food_gain"] as SpinBox).value = _doc.food_len_gain_override
	(_level_inputs["mech_cap"] as SpinBox).value = _doc.mechanism_max_level_override
	(_level_inputs["growth_iv"] as SpinBox).value = _doc.growth_step_interval_override
	var dialogues := EditorLevelDoc.list_dialogue_paths()
	(_level_inputs["story_start"] as OptionButton).selected = maxi(dialogues.find(_doc.story_start), 0)
	(_level_inputs["story_win"] as OptionButton).selected = maxi(dialogues.find(_doc.story_win), 0)
	(_level_inputs["story_fail"] as OptionButton).selected = maxi(dialogues.find(_doc.story_fail), 0)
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
	if _suppress_ui:
		return
	_doc.dirty = true
	_update_header()
	if refresh_3d and _preview_root != null and _preview_root.visible:
		_refresh_3d_preview()


func _on_prereq_changed(raw: String) -> void:
	if _suppress_ui:
		return
	_doc.prereq_level_ids.clear()
	for part: String in raw.split(","):
		var t := part.strip_edges()
		if t.is_valid_int():
			_doc.prereq_level_ids.append(int(t))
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
	(_meta_inputs["id"] as SpinBox).value = id
	(_meta_inputs["name"] as LineEdit).text = lname
	(_meta_inputs["slug"] as LineEdit).text = slug
	(_meta_inputs["act"] as SpinBox).value = act
	(_meta_inputs["theme"] as OptionButton).selected = maxi(EditorLevelDoc.SCENE_THEMES.find(theme), 0)
	(_meta_inputs["role"] as OptionButton).selected = maxi(EditorLevelDoc.NODE_ROLES.find(role), 0)
	_meta_dialog.title = "新建关卡信息" if _meta_purpose == "new" else "保存关卡信息（确认编号与文件名）"
	_update_meta_preview()
	_meta_dialog.popup_centered()


func _update_meta_preview() -> void:
	var path := EditorLevelDoc.build_scene_path(int((_meta_inputs["id"] as SpinBox).value), (_meta_inputs["slug"] as LineEdit).text)
	_meta_preview_lbl.text = "保存路径：" + path


func _confirm_meta_dialog() -> void:
	var id := int((_meta_inputs["id"] as SpinBox).value)
	var lname := (_meta_inputs["name"] as LineEdit).text.strip_edges()
	if lname.is_empty():
		lname = "关卡%d" % id
	var slug := EditorLevelDoc.sanitize_slug((_meta_inputs["slug"] as LineEdit).text)
	var act := int((_meta_inputs["act"] as SpinBox).value)
	var theme: String = EditorLevelDoc.SCENE_THEMES[(_meta_inputs["theme"] as OptionButton).selected]
	var role: String = EditorLevelDoc.NODE_ROLES[(_meta_inputs["role"] as OptionButton).selected]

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
	if sel.is_empty():
		return
	var path := str(_open_list.get_item_metadata(sel[0]))
	var err := _doc.load_from_tscn(path)
	if not err.is_empty():
		_set_status(err); return
	_canvas.set_doc(_doc)
	_canvas.set_solver_route("")
	_sync_level_inspector()
	_rebuild_entity_inspector({})
	_update_header()
	if _preview_root.visible:
		_refresh_3d_preview()
	_set_status("已打开：" + path)


func _on_undo_pressed() -> void:
	if _doc.undo():
		_canvas.set_solver_route(""); _canvas.queue_redraw(); _update_header()
		if _preview_root.visible: _refresh_3d_preview()


func _on_redo_pressed() -> void:
	if _doc.redo():
		_canvas.set_solver_route(""); _canvas.queue_redraw(); _update_header()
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
		"act_id": _doc.act_id,
		"scene_theme": _doc.scene_theme,
		"floor_cells": spec.floor_cells(),
		"obstacle_cells": spec.obstacle_cells(),
		"wilting_cells": spec.wilting_cells(),
		"board_origin": bounds[0],
		"board_size": bounds[1],
		"spawn_cell": spec.spawn_cell(),
		"goal_cell": spec.goal_cell(),
		"food_cells": spec.food_cells(),
		"mech_centers": spec.mech_centers(),
		"seed_salt": int(seed_info["seed"]),
		"special_rules": seed_info["rules"],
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
		_set_status("求解失败：LevelSpec 无效（请检查地板/S/E）")
		return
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
		_set_status("无法试玩：请确保地板、出生点 S 与终点 E 均有效")
		return
	_close_playtest()
	if _root_vbox != null:
		_root_vbox.visible = false
	_playtest_level = LEVEL_TEMPLATE.instantiate()
	_playtest_level.set("playtest_spec", spec)
	_playtest_level.set("act_id", _doc.act_id)
	_playtest_level.set("scene_theme", _doc.scene_theme)
	_playtest_level.set("decor_seed_code", _doc.decor_seed_code)
	_playtest_level.connect("playtest_restart_requested", func(): call_deferred("_on_playtest_pressed"))
	add_child(_playtest_level)
	_playtest_layer = CanvasLayer.new()
	_playtest_layer.layer = 30
	var back := Button.new()
	back.text = "返回编辑器 (Esc)"
	back.position = Vector2(20, 74)
	back.pressed.connect(_close_playtest)
	_playtest_layer.add_child(back)
	add_child(_playtest_layer)
	_set_status("试玩中 — WASD/方向键移动，R 重开，Esc 返回编辑器")


func _close_playtest() -> void:
	if _playtest_layer != null and is_instance_valid(_playtest_layer):
		remove_child(_playtest_layer)
		_playtest_layer.queue_free()
	if _playtest_level != null and is_instance_valid(_playtest_level):
		remove_child(_playtest_level)
		_playtest_level.queue_free()
	_playtest_layer = null; _playtest_level = null
	if _root_vbox != null:
		_root_vbox.visible = true
	_set_status("已返回关卡编辑器")


func _set_status(msg: String) -> void:
	if _status_label != null:
		_status_label.text = "  " + msg


func _add_btn(parent: Node, label: String, cb: Callable) -> Button:
	var b := Button.new(); b.text = label; b.pressed.connect(cb); parent.add_child(b); return b


func _add_info(parent: Node, text: String) -> void:
	var l := Label.new(); l.text = text; l.add_theme_color_override("font_color", Color("#DCE3E6")); parent.add_child(l)


func _add_line(parent: Node, label: String, cb: Callable) -> LineEdit:
	var row := HBoxContainer.new(); parent.add_child(row)
	var l := Label.new(); l.text = label; l.custom_minimum_size = Vector2(138, 0); row.add_child(l)
	var le := LineEdit.new(); le.size_flags_horizontal = Control.SIZE_EXPAND_FILL; le.text_changed.connect(cb); row.add_child(le)
	return le


func _add_spin(parent: Node, label: String, mn: float, mx: float, step: float, cb: Callable) -> SpinBox:
	var row := HBoxContainer.new(); parent.add_child(row)
	var l := Label.new(); l.text = label; l.custom_minimum_size = Vector2(138, 0); row.add_child(l)
	var sb := SpinBox.new(); sb.min_value = mn; sb.max_value = mx; sb.step = step; sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sb.value_changed.connect(cb); row.add_child(sb)
	return sb


func _add_opt(parent: Node, label: String, items: Array[String], cb: Callable) -> OptionButton:
	var row := HBoxContainer.new(); parent.add_child(row)
	var l := Label.new(); l.text = label; l.custom_minimum_size = Vector2(138, 0); row.add_child(l)
	var ob := OptionButton.new(); ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for it: String in items: ob.add_item(it)
	ob.item_selected.connect(cb); row.add_child(ob)
	return ob


func _add_color(parent: Node, label: String, initial: Color, cb: Callable) -> ColorPickerButton:
	var row := HBoxContainer.new(); parent.add_child(row)
	var l := Label.new(); l.text = label; l.custom_minimum_size = Vector2(138, 0); row.add_child(l)
	var cp := ColorPickerButton.new(); cp.color = initial; cp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cp.color_changed.connect(cb); row.add_child(cp)
	return cp
