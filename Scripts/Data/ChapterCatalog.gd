class_name ChapterCatalog
extends RefCounted
## ============================================================================
## ChapterCatalog — 四幕章节元信息只读配置表（纯数据 + 静态查询）
## ----------------------------------------------------------------------------
## 负责：定义 1..4 幕名称、允许机关池与解锁下一幕所需额定蓝花样本数。
## 不负责：扫描关卡场景（见 LevelCatalog）、存档读写（见 SaveManager）或玩法判定。
## 备注：unlock_next_cost 为可调配置默认值（阶段 2 手工关定稿后再最终拍板）；
##       蓝花样本口径 = 每幕独立统计，手工关首通 +1 朵、每个不同随机种子首通 +1 朵。
## ============================================================================

const CHAPTERS: Array[Dictionary] = [
	{
		"act_id": 1,
		"title": "静默密林",
		"short_title": "第1幕 · 静默密林",
		"unlock_next_cost": 8,
		"allowed_mechanics": ["regular"],
	},
	{
		"act_id": 2,
		"title": "外围高架与街区",
		"short_title": "第2幕 · 高架街区",
		"unlock_next_cost": 6,
		"allowed_mechanics": ["regular", "B"],
	},
	{
		"act_id": 3,
		"title": "沉没地铁与玻璃温室",
		"short_title": "第3幕 · 沉没温室",
		"unlock_next_cost": 6,
		"allowed_mechanics": ["regular", "A1", "B"],
	},
	{
		"act_id": 4,
		"title": "旧文明核心",
		"short_title": "第4幕 · 档案核心",
		"unlock_next_cost": 6,
		"allowed_mechanics": ["regular", "C", "B", "A1"],
	},
]


static func all_chapters() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for entry: Dictionary in CHAPTERS:
		out.append(entry.duplicate(true))
	return out


static func chapter_ids() -> Array[int]:
	var out: Array[int] = []
	for entry: Dictionary in CHAPTERS:
		out.append(int(entry["act_id"]))
	return out


static func get_chapter(act_id: int) -> Dictionary:
	for entry: Dictionary in CHAPTERS:
		if int(entry["act_id"]) == act_id:
			return entry.duplicate(true)
	return {}


static func has_chapter(act_id: int) -> bool:
	for entry: Dictionary in CHAPTERS:
		if int(entry["act_id"]) == act_id:
			return true
	return false


static func unlock_next_cost(act_id: int) -> int:
	for entry: Dictionary in CHAPTERS:
		if int(entry["act_id"]) == act_id:
			return int(entry["unlock_next_cost"])
	return 0


static func next_act_id(act_id: int) -> int:
	var idx := -1
	for i in CHAPTERS.size():
		if int(CHAPTERS[i]["act_id"]) == act_id:
			idx = i
			break
	if idx >= 0 and idx < CHAPTERS.size() - 1:
		return int(CHAPTERS[idx + 1]["act_id"])
	return 0
