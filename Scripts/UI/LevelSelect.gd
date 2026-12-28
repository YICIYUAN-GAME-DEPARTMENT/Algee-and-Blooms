extends Control
## ============================================================================
## LevelSelect — 查理的手账勘探大地图选关界面（方案 A · 立体书地标版）
## ----------------------------------------------------------------------------
## 负责：框内翻页式章节标题（◀ 第N幕 ▶ + 4 页码点/锁）、A-25 勘探底图、
##       PS 原位地标抠图浮起按钮（含区域关卡气泡抽屉 ZoneDrawer）、无框豆豆眼
##       涂鸦双人角色（带落地软影）、无地标幕次平滑回退 MapLevelNode、
##       炭笔虚线贝塞尔路线、以及方案 ② 下一关 0.8s 过场接力。
## 不负责：关卡规则判定、存档格式或场景目录扫描（委托 GameManager / SaveManager）。
## ============================================================================

const MAP_LANDMARK_SCENE: PackedScene = preload("res://Scenes/UI/MapLandmarkButton.tscn")
const ZONE_ITEM_SCENE: PackedScene = preload("res://Scenes/UI/ZoneLevelItem.tscn")
const MAP_NODE_SCENE: PackedScene = preload("res://Scenes/UI/MapLevelNode.tscn")
const ROUTE_LINE_SCENE: PackedScene = preload("res://Scenes/UI/MapRouteLine.tscn")
const LANDMARKS_MANIFEST_PATH := "res://Resources/Config/MapLandmarks.json"

const TEX_CLEARED := preload("res://Art/UI/Maps/Parts/MAP_Node_Cleared.png")
const TEX_PETALS := preload("res://Art/Sprites/pental.png")
const TEX_LOCK := preload("res://Art/UI/Maps/Parts/MAP_Icon_Lock.svg")

const ACT_MAPS := {
	1: preload("res://Art/UI/Maps/MAP_Act1_SilentForest.jpg"),
	2: preload("res://Art/UI/Maps/MAP_Act2_Overpass.jpg"),
	3: preload("res://Art/UI/Maps/MAP_Act3_Conservatory.jpg"),
	4: preload("res://Art/UI/Maps/MAP_Act4_ArchiveCore.jpg"),
}

const MAP_CANVAS_FALLBACK_SIZE := Vector2(1338.0, 752.0)

var _current_act := 1
var _landmarks_manifest: Dictionary = {}
var _zone_buttons: Dictionary = {}      # String(zone_id) -> MapLandmarkButton
var _level_to_zone: Dictionary = {}     # int(level_id) -> String(zone_id)
var _level_nodes: Dictionary = {}       # int(level_id) -> MapLevelNode (fallback)
var _route_lines: Dictionary = {}       # String("from->to") -> Node2D
var _open_zone_btn: MapLandmarkButton = null
var _launching := false
var _relay_active := false
var _relay_target_path := ""
var _relay_tween: Tween = null
var _launch_tween: Tween = null

@onready var _prev_act_btn: Button = $Frame/Layout/Header/PrevActBtn
@onready var _next_act_btn: Button = $Frame/Layout/Header/NextActBtn
@onready var _act_title: Label = $Frame/Layout/MapBorder/MapClip/MapActTitle
@onready var _dot_buttons: Array[Button] = [
	$Frame/Layout/Header/ActDots/ActDot1,
	$Frame/Layout/Header/ActDots/ActDot2,
	$Frame/Layout/Header/ActDots/ActDot3,
	$Frame/Layout/Header/ActDots/ActDot4,
]
@onready var _override_badge: PanelContainer = $Frame/Layout/Header/OverrideBadge
@onready var _bloom_pill: PanelContainer = $Frame/Layout/Header/BloomPill
@onready var _bloom_label: Label = $Frame/Layout/Header/BloomPill/Row/BloomLabel
@onready var _back: Button = $Frame/Layout/Header/BackButton

@onready var _map_clip: Control = $Frame/Layout/MapBorder/MapClip
@onready var _map_canvas: Control = $Frame/Layout/MapBorder/MapClip/MapCanvas
@onready var _map_texture: TextureRect = $Frame/Layout/MapBorder/MapClip/MapCanvas/MapTexture
@onready var _paths_layer: Node2D = $Frame/Layout/MapBorder/MapClip/MapCanvas/PathsLayer
@onready var _route_paths_root: Node2D = $Frame/Layout/MapBorder/MapClip/MapCanvas/RoutePaths
@onready var _landmarks_layer: Control = $Frame/Layout/MapBorder/MapClip/MapCanvas/LandmarksLayer
@onready var _anchors_root: Node2D = $Frame/Layout/MapBorder/MapClip/MapCanvas/Anchors
@onready var _nodes_layer: Control = $Frame/Layout/MapBorder/MapClip/MapCanvas/NodesLayer
@onready var _algee_pin: TextureRect = $Frame/Layout/MapBorder/MapClip/MapCanvas/PinsLayer/AlgeePin
@onready var _charlie_pin: TextureRect = $Frame/Layout/MapBorder/MapClip/MapCanvas/PinsLayer/CharliePin

@onready var _hover_tag: PanelContainer = $Frame/Layout/MapBorder/MapClip/HoverTag
@onready var _tag_title: Label = $Frame/Layout/MapBorder/MapClip/HoverTag/VBox/TagTitle
@onready var _tag_meta: Label = $Frame/Layout/MapBorder/MapClip/HoverTag/VBox/TagMeta

@onready var _zone_drawer: PanelContainer = $Frame/Layout/MapBorder/MapClip/ZoneDrawer
@onready var _drawer_title: Label = $Frame/Layout/MapBorder/MapClip/ZoneDrawer/VBox/HeaderRow/ZoneTitle
@onready var _drawer_close: Button = $Frame/Layout/MapBorder/MapClip/ZoneDrawer/VBox/HeaderRow/CloseBtn
@onready var _drawer_list: VBoxContainer = $Frame/Layout/MapBorder/MapClip/ZoneDrawer/VBox/LevelList

@onready var _empty_banner: PanelContainer = $Frame/Layout/MapBorder/MapClip/EmptyBanner

@onready var _survey_popup: ColorRect = $SurveyPopup
@onready var _normal_btn: Button = $SurveyPopup/Dialog/VBox/TierRow/NormalBtn
@onready var _easy_btn: Button = $SurveyPopup/Dialog/VBox/TierRow/EasyBtn
@onready var _hard_btn: Button = $SurveyPopup/Dialog/VBox/TierRow/HardBtn
@onready var _expert_btn: Button = $SurveyPopup/Dialog/VBox/TierRow/ExpertBtn
@onready var _cancel_survey_btn: Button = $SurveyPopup/Dialog/VBox/CancelBtn


func _ready() -> void:
	_load_landmarks_manifest()
	if _survey_popup != null:
		_survey_popup.z_index = 40

	_back.pressed.connect(GameManager.back_to_main_menu)
	_prev_act_btn.pressed.connect(_step_chapter.bind(-1))
	_next_act_btn.pressed.connect(_step_chapter.bind(1))
	for i in _dot_buttons.size():
		_dot_buttons[i].pressed.connect(_on_dot_pressed.bind(i + 1))

	_drawer_close.pressed.connect(_close_zone_drawer)
	_easy_btn.pressed.connect(_start_random.bind("easy"))
	_normal_btn.pressed.connect(_start_random.bind("normal"))
	_hard_btn.pressed.connect(_start_random.bind("hard"))
	_expert_btn.pressed.connect(_start_random.bind("expert"))
	_cancel_survey_btn.pressed.connect(_close_survey_popup)

	var relay := GameManager.consume_map_relay()
	var initial_act := clampi(int(relay.get("act_id", GameManager.current_chapter_id)), 1, 4)
	if not SaveManager.can_enter_chapter(initial_act):
		initial_act = 1
	_select_chapter(initial_act)

	if not relay.is_empty():
		_play_next_level_relay(relay)


func _load_landmarks_manifest() -> void:
	_landmarks_manifest = {}
	if not FileAccess.file_exists(LANDMARKS_MANIFEST_PATH):
		return
	var text := FileAccess.get_file_as_string(LANDMARKS_MANIFEST_PATH)
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		_landmarks_manifest = parsed


func _unhandled_input(event: InputEvent) -> void:
	if _relay_active:
		var skip := event.is_action_pressed("ui_accept") or event.is_action_pressed("ui_cancel")
		if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
			skip = true
		if skip:
			get_viewport().set_input_as_handled()
			_skip_relay_and_enter()
		return

	if _survey_popup.visible:
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			_close_survey_popup()
		return

	if _zone_drawer.visible:
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			_close_zone_drawer()
			return
		if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
			var mb := event as InputEventMouseButton
			if not _zone_drawer.get_global_rect().has_point(mb.global_position):
				_close_zone_drawer()
		return

	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		GameManager.back_to_main_menu()


func _step_chapter(delta: int) -> void:
	var target := clampi(_current_act + delta, 1, 4)
	if target == _current_act:
		return
	_on_dot_pressed(target)


func _on_dot_pressed(act_id: int) -> void:
	if _launching or _relay_active:
		return
	if not SaveManager.can_enter_chapter(act_id):
		var ch := ChapterCatalog.get_chapter(act_id)
		_show_hover_tag(
			str(ch.get("title", "第 %d 幕" % act_id)),
			"未解锁 · 需集齐上一幕手工关与蓝花样本",
			Vector2(180.0, 96.0)
		)
		return
	_select_chapter(act_id)


func _effective_canvas_size() -> Vector2:
	if _map_canvas.size.x >= 200.0 and _map_canvas.size.y >= 120.0:
		return _map_canvas.size
	return MAP_CANVAS_FALLBACK_SIZE


func _select_chapter(act_id: int) -> void:
	_current_act = clampi(act_id, 1, 4)
	GameManager.current_chapter_id = _current_act
	_reset_map_canvas_transform()
	_close_zone_drawer()
	_hover_tag.visible = false

	var ch := ChapterCatalog.get_chapter(_current_act)
	_act_title.text = "第 %d 幕 · %s" % [_current_act, str(ch.get("title", ""))]
	_map_texture.texture = ACT_MAPS.get(_current_act, ACT_MAPS[1])
	_override_badge.visible = SaveManager.is_unlock_all_active()

	_update_header_nav()

	var levels := GameManager.list_levels_in_chapter(_current_act)
	var handmade_ids := GameManager.handmade_level_ids_in_chapter(_current_act)
	var tutorial_ids := GameManager.tutorial_level_ids_in_chapter(_current_act)
	var handmade_blooms := SaveManager.chapter_handmade_blooms(_current_act, handmade_ids)
	var random_blooms := SaveManager.chapter_random_blooms(_current_act)
	var total_blooms := handmade_blooms + random_blooms
	var unlock_cost := ChapterCatalog.unlock_next_cost(_current_act)

	_bloom_label.text = "%d / %d" % [total_blooms, unlock_cost]
	_bloom_pill.tooltip_text = "本幕蓝花样本：手工首通 %d + 随机探索 %d（解锁下一幕需全部手工首通且 ≥ %d 朵）" % [
		handmade_blooms, random_blooms, unlock_cost
	]

	_clear_map_layers()
	_zone_buttons.clear()
	_level_to_zone.clear()
	_level_nodes.clear()
	_route_lines.clear()

	var acts_dict: Dictionary = _landmarks_manifest.get("acts", {})
	var zone_defs: Array = acts_dict.get(str(_current_act), [])
	if not zone_defs.is_empty():
		_populate_landmark_zones(zone_defs, levels, handmade_ids, tutorial_ids, random_blooms)
	else:
		_populate_fallback_nodes(levels, handmade_ids, tutorial_ids, random_blooms)

	_empty_banner.visible = levels.is_empty()


func _update_header_nav() -> void:
	_prev_act_btn.disabled = (_current_act <= 1)
	_next_act_btn.disabled = (_current_act >= 4) or (not SaveManager.can_enter_chapter(_current_act + 1))

	for i in _dot_buttons.size():
		var act_id := i + 1
		var btn := _dot_buttons[i]
		var unlocked := SaveManager.can_enter_chapter(act_id)
		var is_active := (act_id == _current_act)
		var lock_icon := btn.get_node_or_null("LockIcon") as TextureRect
		if lock_icon != null:
			lock_icon.visible = not unlocked
		btn.text = str(act_id) if unlocked else ""
		btn.theme_type_variation = &"IconButtonActive" if is_active else &"IconButton"


func _populate_landmark_zones(zone_defs: Array, levels: Array[Dictionary],
		handmade_ids: Array[int], tutorial_ids: Array[int], random_blooms: int) -> void:
	var canvas_size := _effective_canvas_size()
	var playable_defs: Array[Dictionary] = []
	var survey_defs: Array[Dictionary] = []
	for zd: Variant in zone_defs:
		if zd is Dictionary:
			if bool((zd as Dictionary).get("is_survey", false)):
				survey_defs.append(zd as Dictionary)
			else:
				playable_defs.append(zd as Dictionary)

	var grouped := _distribute_levels_to_zones(levels, playable_defs)
	var centers: Array[Vector2] = []
	var zone_ids_ordered: Array[String] = []
	var zone_cleared_flags: Array[bool] = []

	var first_zone_btn: MapLandmarkButton = null
	var active_zone_btn: MapLandmarkButton = null
	var last_played_zone_btn: MapLandmarkButton = null

	for zd: Dictionary in playable_defs:
		var zid := str(zd.get("id", ""))
		var z_levels: Array[Dictionary] = []
		var raw_list: Variant = grouped.get(zid, [])
		if raw_list is Array:
			z_levels.assign(raw_list as Array)
		var cleared_cnt := 0
		var any_enterable := false
		for entry: Dictionary in z_levels:
			var lid := int(entry.get("id", 0))
			_level_to_zone[lid] = zid
			if SaveManager.is_level_cleared(lid):
				cleared_cnt += 1
				any_enterable = true
			elif SaveManager.can_enter_level(entry, handmade_ids):
				any_enterable = true
		if z_levels.is_empty():
			any_enterable = SaveManager.can_enter_chapter(_current_act)

		var btn := MAP_LANDMARK_SCENE.instantiate() as MapLandmarkButton
		_landmarks_layer.add_child(btn)
		btn.setup_zone(zd, canvas_size, z_levels, any_enterable, cleared_cnt, 0)
		btn.zone_hovered.connect(_on_zone_hovered)
		btn.zone_unhovered.connect(_on_zone_unhovered)
		btn.zone_clicked.connect(_on_zone_clicked)

		_zone_buttons[zid] = btn
		centers.append(btn.pin_anchor_position())
		zone_ids_ordered.append(zid)
		zone_cleared_flags.append(btn.zone_all_cleared)

		if first_zone_btn == null:
			first_zone_btn = btn
		if active_zone_btn == null and any_enterable and not btn.zone_all_cleared:
			active_zone_btn = btn
		if GameManager.last_played_level_id > 0 and _level_to_zone.get(GameManager.last_played_level_id, "") == zid:
			last_played_zone_btn = btn

	# 随机探索区地标（不连线！）
	var survey_unlocked := SaveManager.is_chapter_random_unlocked(_current_act, tutorial_ids)
	for sd: Dictionary in survey_defs:
		var sid := str(sd.get("id", ""))
		var sbtn := MAP_LANDMARK_SCENE.instantiate() as MapLandmarkButton
		_landmarks_layer.add_child(sbtn)
		sbtn.setup_zone(sd, canvas_size, [], survey_unlocked, 0, random_blooms)
		sbtn.zone_hovered.connect(_on_zone_hovered)
		sbtn.zone_unhovered.connect(_on_zone_unhovered)
		sbtn.zone_clicked.connect(_on_zone_clicked)
		sbtn.set_idle_beacon(survey_unlocked)
		_zone_buttons[sid] = sbtn

	# 优先使用编辑器内贴合地图小径的 Path2D 曲线（RoutePaths/Act<N>Routes/Seg_01_02...）
	var act_routes := _route_paths_root.get_node_or_null("Act%dRoutes" % _current_act) as Node2D
	for i in range(1, centers.size()):
		var key := "%s->%s" % [zone_ids_ordered[i - 1], zone_ids_ordered[i]]
		var seg_path := act_routes.get_node_or_null("Seg_%02d_%02d" % [i, i + 1]) as Path2D if act_routes != null else null
		if seg_path != null and seg_path.curve != null and seg_path.curve.point_count >= 2:
			_add_route_from_curve(key, seg_path.curve, zone_cleared_flags[i - 1], 14.0)
			# 把起点/终点区域路点对齐到真实小径端点的坐标，让涂鸦小人稳稳站在路上
			var start_pt := seg_path.curve.sample_baked(0.0)
			var end_pt := seg_path.curve.sample_baked(seg_path.curve.get_baked_length())
			var prev_btn: MapLandmarkButton = _zone_buttons.get(zone_ids_ordered[i - 1])
			var cur_btn: MapLandmarkButton = _zone_buttons.get(zone_ids_ordered[i])
			if prev_btn != null and i == 1:
				prev_btn.road_anchor_local = start_pt
			if cur_btn != null:
				cur_btn.road_anchor_local = end_pt
		else:
			var a := centers[i - 1]
			var b := centers[i]
			var p_prev := centers[i - 2] if i >= 2 else a
			var p_next := centers[i + 1] if i + 1 < centers.size() else b
			_add_route(key, a, b, p_prev, p_next, zone_cleared_flags[i - 1], 56.0)

	# 给已解锁但未全通的区域挂上轻柔呼吸光边，一眼区分可进入区域
	for zid: String in zone_ids_ordered:
		var zbtn: MapLandmarkButton = _zone_buttons.get(zid)
		if zbtn != null:
			zbtn.set_idle_beacon(zbtn.zone_unlocked and not zbtn.zone_all_cleared)

	# 放置去水滴框、带接地软影的全身豆豆眼涂鸦小人（站在真实小径路点上）
	var algee_target := last_played_zone_btn if last_played_zone_btn != null else (
		active_zone_btn if active_zone_btn != null else first_zone_btn
	)
	if algee_target != null:
		_algee_pin.visible = true
		_place_pin_at(_algee_pin, algee_target.pin_anchor_position() + Vector2(22.0, 2.0))
		_charlie_pin.visible = true
		if first_zone_btn != null and first_zone_btn != algee_target:
			_place_pin_at(_charlie_pin, first_zone_btn.pin_anchor_position() + Vector2(-28.0, 4.0))
		else:
			_place_pin_at(_charlie_pin, algee_target.pin_anchor_position() + Vector2(-34.0, 4.0))
	else:
		_algee_pin.visible = false
		_charlie_pin.visible = false


func _distribute_levels_to_zones(levels: Array[Dictionary], playable_defs: Array[Dictionary]) -> Dictionary:
	var result: Dictionary = {}
	for zd: Dictionary in playable_defs:
		result[str(zd.get("id", ""))] = []
	if playable_defs.is_empty() or levels.is_empty():
		return result

	var n_zones := playable_defs.size()
	var n_levels := levels.size()
	var base := int(n_levels / n_zones)
	var rem := n_levels % n_zones

	var cursor := 0
	for i in n_zones:
		var count := base + (1 if i < rem else 0)
		var zid := str(playable_defs[i].get("id", ""))
		var bucket: Array[Dictionary] = []
		for _j in count:
			if cursor < n_levels:
				bucket.append(levels[cursor])
				cursor += 1
		result[zid] = bucket
	return result


func _populate_fallback_nodes(levels: Array[Dictionary], handmade_ids: Array[int],
		tutorial_ids: Array[int], random_blooms: int) -> void:
	var slots := _collect_slot_positions(_current_act)
	var survey_pos := _collect_survey_position(_current_act)
	var node_centers: Dictionary = {}
	var first_active_node: MapLevelNode = null
	var last_cleared_node: MapLevelNode = null
	var first_node: MapLevelNode = null

	for i in levels.size():
		var entry: Dictionary = levels[i]
		var lid := int(entry.get("id", 0))
		var node := MAP_NODE_SCENE.instantiate() as MapLevelNode
		var pos := _slot_pos_for_index(i, slots)
		node.position = pos - node.size * 0.5
		_nodes_layer.add_child(node)

		var cleared := SaveManager.is_level_cleared(lid)
		var can_enter := SaveManager.can_enter_level(entry, handmade_ids)
		var state := "cleared" if cleared else ("active" if can_enter else "locked")
		node.configure_level(entry, state)
		node.node_hovered.connect(_on_fallback_node_hovered.bind(node))
		node.node_activated.connect(_on_fallback_node_activated)

		_level_nodes[lid] = node
		node_centers[lid] = pos
		if first_node == null:
			first_node = node
		if cleared:
			last_cleared_node = node
		elif can_enter and first_active_node == null:
			first_active_node = node

	var survey_unlocked := SaveManager.is_chapter_random_unlocked(_current_act, tutorial_ids)
	var survey_node := MAP_NODE_SCENE.instantiate() as MapLevelNode
	survey_node.position = survey_pos - survey_node.size * 0.5
	_nodes_layer.add_child(survey_node)
	survey_node.configure_survey(_current_act, survey_unlocked, random_blooms)
	survey_node.node_hovered.connect(_on_fallback_node_hovered.bind(survey_node))
	survey_node.node_activated.connect(_on_fallback_node_activated)

	var seq_ids: Array[int] = []
	for entry: Dictionary in levels:
		var lid := int(entry.get("id", 0))
		if node_centers.has(lid):
			seq_ids.append(lid)
	for i in range(1, seq_ids.size()):
		var prev_id := seq_ids[i - 1]
		var cur_id := seq_ids[i]
		var a: Vector2 = node_centers[prev_id]
		var b: Vector2 = node_centers[cur_id]
		var p_prev: Vector2 = node_centers[seq_ids[i - 2]] if i >= 2 else a
		var p_next: Vector2 = node_centers[seq_ids[i + 1]] if i + 1 < seq_ids.size() else b
		_add_route("%d->%d" % [prev_id, cur_id], a, b, p_prev, p_next, SaveManager.is_level_cleared(prev_id), 26.0)

	var algee_target: MapLevelNode = null
	if GameManager.last_played_level_id > 0 and _level_nodes.has(GameManager.last_played_level_id):
		algee_target = _level_nodes[GameManager.last_played_level_id]
	elif first_active_node != null:
		algee_target = first_active_node
	elif last_cleared_node != null:
		algee_target = last_cleared_node
	elif first_node != null:
		algee_target = first_node

	if algee_target != null:
		_algee_pin.visible = true
		_place_pin_at(_algee_pin, algee_target.pin_anchor_position() + Vector2(20.0, 6.0))
		_charlie_pin.visible = true
		_place_pin_at(_charlie_pin, algee_target.pin_anchor_position() + Vector2(-46.0, 12.0))
	else:
		_algee_pin.visible = false
		_charlie_pin.visible = true
		_place_pin_at(_charlie_pin, survey_pos + Vector2(-56.0, 10.0))


func _clear_map_layers() -> void:
	for c in _landmarks_layer.get_children():
		_landmarks_layer.remove_child(c)
		c.queue_free()
	for c in _nodes_layer.get_children():
		_nodes_layer.remove_child(c)
		c.queue_free()
	for c in _paths_layer.get_children():
		_paths_layer.remove_child(c)
		c.queue_free()


func _collect_slot_positions(act_id: int) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var group := _anchors_root.get_node_or_null("Act%dAnchors" % act_id) as Node2D
	if group == null:
		return out
	for child in group.get_children():
		if child is Marker2D and child.name.begins_with("Slot"):
			out.append((child as Marker2D).position)
	return out


func _collect_survey_position(act_id: int) -> Vector2:
	var group := _anchors_root.get_node_or_null("Act%dAnchors" % act_id) as Node2D
	if group != null:
		var marker := group.get_node_or_null("SurveySlot") as Marker2D
		if marker != null:
			return marker.position
	return Vector2(1135, 555)


func _slot_pos_for_index(idx: int, slots: Array[Vector2]) -> Vector2:
	if idx < slots.size():
		return slots[idx]
	var overflow := idx - slots.size()
	return Vector2(220.0 + (overflow % 5) * 190.0, 140.0 + int(overflow / 5) * 120.0)


func _add_route_from_curve(key: String, curve: Curve2D, glow: bool, trim_px: float) -> void:
	var total_len := curve.get_baked_length()
	if total_len <= 4.0:
		return
	var safe_trim := minf(trim_px, total_len * 0.16)
	var start_d := safe_trim
	var end_d := total_len - safe_trim
	var span := end_d - start_d
	var steps := maxi(8, int(ceil(span / 10.0)))
	var pts := PackedVector2Array()
	for s in range(steps + 1):
		pts.append(curve.sample_baked(start_d + (span * float(s) / float(steps))))

	var route := ROUTE_LINE_SCENE.instantiate() as Node2D
	var base := route.get_node("BaseLine") as Line2D
	var glow_line := route.get_node("GlowLine") as Line2D
	base.points = pts
	glow_line.points = pts
	glow_line.visible = glow
	var glow_mat := glow_line.material as ShaderMaterial
	if glow_mat != null:
		glow_mat.set_shader_parameter("reduced_motion", 1.0 if _is_reduced_motion() else 0.0)
	_paths_layer.add_child(route)
	_route_lines[key] = route


func _add_route(key: String, a: Vector2, b: Vector2, p_prev: Vector2, p_next: Vector2,
		glow: bool, trim_px: float) -> void:
	var route := ROUTE_LINE_SCENE.instantiate() as Node2D
	var base := route.get_node("BaseLine") as Line2D
	var glow_line := route.get_node("GlowLine") as Line2D
	var pts := _sample_bezier_trimmed(a, b, p_prev, p_next, trim_px)
	base.points = pts
	glow_line.points = pts
	glow_line.visible = glow
	var glow_mat := glow_line.material as ShaderMaterial
	if glow_mat != null:
		glow_mat.set_shader_parameter("reduced_motion", 1.0 if _is_reduced_motion() else 0.0)
	_paths_layer.add_child(route)
	_route_lines[key] = route


func _sample_bezier_trimmed(a: Vector2, b: Vector2, p_prev: Vector2, p_next: Vector2, trim_px: float) -> PackedVector2Array:
	var chord := b - a
	var chord_len := chord.length()
	if chord_len < 1.0:
		return PackedVector2Array([a, b])

	var tan_a := (b - p_prev) * 0.24 if p_prev != a else chord * 0.28
	var tan_b := (p_next - a) * 0.24 if p_next != b else chord * 0.28
	var max_handle := chord_len * 0.42
	if tan_a.length() > max_handle:
		tan_a = tan_a.normalized() * max_handle
	if tan_b.length() > max_handle:
		tan_b = tan_b.normalized() * max_handle

	var curve := Curve2D.new()
	curve.add_point(a, Vector2.ZERO, tan_a)
	curve.add_point(b, -tan_b, Vector2.ZERO)

	var total_len := curve.get_baked_length()
	if total_len <= 4.0:
		return PackedVector2Array([a, b])

	var safe_trim := minf(trim_px, total_len * 0.22)
	var start_d := safe_trim
	var end_d := total_len - safe_trim
	var span := end_d - start_d
	var steps := maxi(6, int(ceil(span / 12.0)))
	var pts := PackedVector2Array()
	for s in range(steps + 1):
		pts.append(curve.sample_baked(start_d + (span * float(s) / float(steps))))
	return pts


func _on_zone_hovered(zone_data: Dictionary, node: MapLandmarkButton) -> void:
	if _zone_drawer.visible:
		return
	var title := str(zone_data.get("title", ""))
	var meta := ""
	if node.is_survey:
		meta = ("已采集 %d 朵 · 点击选择难度出发" % node.random_blooms) if node.zone_unlocked else "通关主干教学关后开放"
	elif node.levels.is_empty():
		meta = "区域筹备中"
	elif node.levels.size() == 1:
		var e: Dictionary = node.levels[0]
		meta = "%02d · %s" % [int(e.get("id", 0)), str(e.get("name", ""))]
	else:
		meta = "已采集 %d / %d 朵 · 点击展开" % [node.cleared_count, node.levels.size()]
	_show_hover_tag(title, meta, node.pin_anchor_position())


func _on_zone_unhovered(_node: MapLandmarkButton) -> void:
	_hover_tag.visible = false


func _on_zone_clicked(node: MapLandmarkButton) -> void:
	if _launching or _relay_active:
		return
	_hover_tag.visible = false
	if node.is_survey:
		_close_zone_drawer()
		_open_survey_popup()
		return
	if node.levels.is_empty():
		return
	if node.levels.size() == 1:
		var only_path := str(node.levels[0].get("path", ""))
		_launch_path_with_transition(only_path, node.pin_anchor_position())
		return
	_open_zone_drawer(node)


func _open_zone_drawer(node: MapLandmarkButton) -> void:
	if _open_zone_btn != null and is_instance_valid(_open_zone_btn) and _open_zone_btn != node:
		_open_zone_btn.set_selected(false)
	_open_zone_btn = node
	node.set_selected(true)

	_drawer_title.text = str(node.zone_data.get("title", "区域关卡"))
	for c in _drawer_list.get_children():
		_drawer_list.remove_child(c)
		c.queue_free()

	var handmade_ids := GameManager.handmade_level_ids_in_chapter(_current_act)
	for entry: Dictionary in node.levels:
		var lid := int(entry.get("id", 0))
		var cleared := SaveManager.is_level_cleared(lid)
		var can_enter := SaveManager.can_enter_level(entry, handmade_ids)
		var best := SaveManager.best_steps_for("level_%d" % lid)

		var item := ZONE_ITEM_SCENE.instantiate() as Button
		var icon := item.get_node("Row/StatusIcon") as TextureRect
		var code_lbl := item.get_node("Row/CodeLabel") as Label
		var title_lbl := item.get_node("Row/TitleLabel") as Label
		var best_lbl := item.get_node("Row/BestLabel") as Label

		icon.texture = TEX_CLEARED if cleared else (TEX_PETALS if can_enter else TEX_LOCK)
		icon.modulate.a = 1.0 if cleared else (0.65 if can_enter else 0.55)
		code_lbl.text = "%02d" % lid
		title_lbl.text = str(entry.get("name", "未命名"))
		best_lbl.text = ("%d步" % best) if best > 0 else ""
		item.disabled = not can_enter

		var path := str(entry.get("path", ""))
		var target_anchor := node.pin_anchor_position()
		item.pressed.connect(func():
			_close_zone_drawer()
			_launch_path_with_transition(path, target_anchor)
		)
		_drawer_list.add_child(item)

	# 自动定位在地标旁边并钳制在 MapClip 安全范围内（预留 SoftPanel 安全内边距）
	var canvas_size := _effective_canvas_size()
	var drawer_w := 356.0
	var est_h := 92.0 + float(node.levels.size()) * 54.0
	var anchor := node.pin_anchor_position()
	var dx := anchor.x + 56.0
	if dx + drawer_w > canvas_size.x - 16.0:
		dx = anchor.x - drawer_w - 56.0
	dx = clampf(dx, 16.0, maxf(16.0, canvas_size.x - drawer_w - 16.0))
	var dy := clampf(anchor.y - est_h * 0.5, 16.0, maxf(16.0, canvas_size.y - est_h - 16.0))
	_zone_drawer.position = Vector2(dx, dy)
	_zone_drawer.visible = true


func _close_zone_drawer() -> void:
	if _open_zone_btn != null and is_instance_valid(_open_zone_btn):
		_open_zone_btn.set_selected(false)
	_open_zone_btn = null
	_zone_drawer.visible = false


func _on_fallback_node_hovered(entry: Dictionary, node: MapLevelNode) -> void:
	if bool(entry.get("is_survey", false)):
		var unlocked := bool(entry.get("unlocked", false))
		var rand_blooms := int(entry.get("random_blooms", 0))
		_show_hover_tag(
			"未勘探花海 · 随机采集",
			("已采集 %d 朵 · 点击选择难度" % rand_blooms) if unlocked else "通关主干教学关后开放",
			node.position + node.size * 0.5
		)
		return
	var lid := int(entry.get("id", 0))
	var best := SaveManager.best_steps_for("level_%d" % lid)
	var meta := ("最佳 %d 步 · 已采集蓝花" % best) if best > 0 else ("待勘探" if node.node_state == "active" else "未解锁")
	_show_hover_tag("%02d · %s" % [lid, str(entry.get("name", ""))], meta, node.position + node.size * 0.5)


func _on_fallback_node_activated(node: MapLevelNode) -> void:
	if _launching or _relay_active:
		return
	_hover_tag.visible = false
	if node.is_survey:
		_open_survey_popup()
		return
	_launch_path_with_transition(str(node.entry.get("path", "")), node.pin_anchor_position())


func _show_hover_tag(title: String, meta: String, anchor: Vector2) -> void:
	_tag_title.text = title
	_tag_meta.text = meta
	var canvas_size := _effective_canvas_size()
	var w := 264.0
	var h := 84.0
	var tx := clampf(anchor.x - w * 0.5, 16.0, maxf(16.0, canvas_size.x - w - 16.0))
	var ty := anchor.y - 114.0
	if ty < 16.0:
		ty = anchor.y + 42.0
	ty = clampf(ty, 16.0, maxf(16.0, canvas_size.y - h - 16.0))
	_hover_tag.position = Vector2(tx, ty)
	_hover_tag.visible = true


func _place_pin_at(pin: TextureRect, anchor_pos: Vector2) -> void:
	pin.position = anchor_pos - pin.pivot_offset


func _open_survey_popup() -> void:
	_survey_popup.visible = true
	_cancel_survey_btn.grab_focus()


func _close_survey_popup() -> void:
	_survey_popup.visible = false


func _start_random(tier: String) -> void:
	if _launching:
		return
	_launching = true
	_survey_popup.visible = false
	GameManager.start_chapter_random(_current_act, tier)


func _launch_path_with_transition(path: String, anchor_pos: Vector2) -> void:
	if path.is_empty():
		return
	_launching = true
	if _is_reduced_motion() or DisplayServer.get_name() == "headless":
		GameManager.start_level(path)
		return

	if is_instance_valid(_launch_tween):
		_launch_tween.kill()
	var target_pin := anchor_pos + Vector2(28.0, 20.0) - _algee_pin.pivot_offset
	_map_canvas.pivot_offset = anchor_pos
	_launch_tween = create_tween()
	_launch_tween.tween_property(_algee_pin, "position", target_pin, 0.28) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	_launch_tween.tween_property(_map_canvas, "scale", Vector2(1.16, 1.16), 0.24) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_launch_tween.tween_callback(func(): GameManager.start_level(path))


func _play_next_level_relay(relay: Dictionary) -> void:
	var from_id := int(relay.get("from_id", 0))
	var to_id := int(relay.get("to_id", 0))
	_relay_target_path = str(relay.get("to_path", ""))
	if _relay_target_path.is_empty() or _is_reduced_motion() or DisplayServer.get_name() == "headless":
		if not _relay_target_path.is_empty():
			GameManager.start_level(_relay_target_path, "next")
		return

	var from_anchor := Vector2.ZERO
	var to_anchor := Vector2.ZERO
	var route_key := ""
	var from_pop := Callable()
	var to_pop := Callable()

	if _level_to_zone.has(from_id) and _level_to_zone.has(to_id):
		var fz: String = _level_to_zone[from_id]
		var tz: String = _level_to_zone[to_id]
		var fb: MapLandmarkButton = _zone_buttons.get(fz)
		var tb: MapLandmarkButton = _zone_buttons.get(tz)
		if fb == null or tb == null:
			GameManager.start_level(_relay_target_path, "next")
			return
		from_anchor = fb.pin_anchor_position() + Vector2(28.0, 20.0)
		to_anchor = tb.pin_anchor_position() + Vector2(28.0, 20.0)
		route_key = "%s->%s" % [fz, tz]
		from_pop = fb.play_bloom_pop
		to_pop = tb.play_bloom_pop
	else:
		var fn: MapLevelNode = _level_nodes.get(from_id)
		var tn: MapLevelNode = _level_nodes.get(to_id)
		if fn == null or tn == null:
			GameManager.start_level(_relay_target_path, "next")
			return
		from_anchor = fn.pin_anchor_position() + Vector2(20.0, 6.0)
		to_anchor = tn.pin_anchor_position() + Vector2(20.0, 6.0)
		route_key = "%d->%d" % [from_id, to_id]
		from_pop = fn.play_bloom_pop
		to_pop = tn.play_bloom_pop

	_relay_active = true
	_algee_pin.visible = true
	_place_pin_at(_algee_pin, from_anchor)

	if is_instance_valid(_relay_tween):
		_relay_tween.kill()
	_relay_tween = create_tween()
	_relay_tween.tween_callback(func():
		if from_pop.is_valid():
			from_pop.call()
		var route: Node2D = _route_lines.get(route_key)
		if route != null:
			var glow := route.get_node_or_null("GlowLine") as Line2D
			if glow != null:
				glow.visible = true
				glow.modulate.a = 0.0
				var gt := create_tween()
				gt.tween_property(glow, "modulate:a", 1.0, 0.26)
	)
	_relay_tween.tween_interval(0.28)
	_relay_tween.tween_property(_algee_pin, "position", to_anchor - _algee_pin.pivot_offset, 0.32) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	_relay_tween.tween_callback(func():
		if to_pop.is_valid():
			to_pop.call()
		_map_canvas.pivot_offset = to_anchor
	)
	_relay_tween.tween_property(_map_canvas, "scale", Vector2(1.12, 1.12), 0.22) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_relay_tween.tween_callback(_finish_relay_and_enter)


func _skip_relay_and_enter() -> void:
	if is_instance_valid(_relay_tween):
		_relay_tween.kill()
		_relay_tween = null
	_finish_relay_and_enter()


func _finish_relay_and_enter() -> void:
	if not _relay_active:
		return
	_relay_active = false
	var target := _relay_target_path
	_relay_target_path = ""
	if not target.is_empty():
		GameManager.start_level(target, "next")


func _reset_map_canvas_transform() -> void:
	if is_instance_valid(_launch_tween):
		_launch_tween.kill()
		_launch_tween = null
	if is_instance_valid(_relay_tween):
		_relay_tween.kill()
		_relay_tween = null
	_launching = false
	_relay_active = false
	_map_canvas.scale = Vector2.ONE
	_map_canvas.position = Vector2.ZERO


func _is_reduced_motion() -> bool:
	var sm := get_node_or_null("/root/SettingsManager")
	if sm == null:
		return false
	var v: Variant = sm.get("reduced_motion")
	return v != null and bool(v)
