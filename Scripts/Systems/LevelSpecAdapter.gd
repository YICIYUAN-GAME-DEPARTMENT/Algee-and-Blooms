class_name LevelSpecAdapter
extends RefCounted
## ============================================================================
## LevelSpecAdapter — GDScript 侧唯一的 LevelSpec 适配入口
## ----------------------------------------------------------------------------
## 负责：
##   · 手编关：从场景网格 / 实体格 / 已解析数值构造一次 LevelSpec；
##   · 生成关：接收并校验传入的 LevelSpec JSON；
##   · 向 Level / LevelBoardBuilder / LevelState / LevelTelemetryRecorder 提供具名读取与快照。
## 不负责：
##   · 玩法规则 / 搜索 / 生成；字段定义唯一权威是 C# LevelSpec，归一/校验/深拷贝在 LevelSpecOps。
## 边界：内部持有 LevelSpecOpsDocument，不触碰节点树。
## ============================================================================

const DOCUMENT_SCRIPT := "res://Scripts/Algorithms/LevelSpecOpsDocument.cs"

## 最近一次装入的错误文本（空串 = 成功）；失败时 is_valid() 为 false，由调用方上报。
var error := ""
var _document: RefCounted = null
var _loaded := false


func _init() -> void:
	_document = load(DOCUMENT_SCRIPT).new()


## 手编关入口：把场景数据交给 C# 构造 LevelSpec 并校验。数值由调用方按既有 override / 全局口径解析好。
static func from_handmade(level_id: int, level_name: String, grid: GridSystem,
		spawn_cell: Vector2i, goal_cell: Vector2i,
		food_cells: Array[Vector2i], mech_centers: Array[Vector2i],
		mech_initial_levels: Array[int], initial_max_len: int,
		growth_interval: int, food_len_gain: int, mechanism_cap: int,
		wilting_cells: Array[Vector2i] = [],
		triggered_blooms: Array = [],
		keys: Array = [],
		doors: Array = []) -> LevelSpecAdapter:
	var adapter := LevelSpecAdapter.new()
	adapter.error = str(adapter._document.call("LoadFromScene",
			level_id, level_name, grid.origin, grid.size,
			grid.floor_cells.keys(), grid.obstacles.keys(),
			spawn_cell, goal_cell, food_cells, mech_centers, mech_initial_levels,
			initial_max_len, growth_interval, food_len_gain, mechanism_cap,
			wilting_cells, triggered_blooms, keys, doors))
	adapter._loaded = adapter.error.is_empty()
	return adapter


## 生成关入口：直接使用 GameManager 传入的 LevelSpec JSON（由 C# 反序列化 + 归一 + 校验）。
static func from_generated_json(spec_json: String) -> LevelSpecAdapter:
	var adapter := LevelSpecAdapter.new()
	adapter.error = str(adapter._document.call("LoadFromJson", spec_json))
	adapter._loaded = adapter.error.is_empty()
	return adapter


func is_valid() -> bool:
	return _loaded and _document != null


## 交给 RuleState.SetupFromSpec 的 C# LevelSpec 文档（同一份 LevelSpec 对象）。
func document() -> RefCounted:
	return _document


func level_id() -> int:
	return int(_document.call("GetLevelId"))


func level_name() -> String:
	return str(_document.call("GetLevelName"))


func tier() -> String:
	return str(_document.call("GetTier"))


func width() -> int:
	return int(_document.call("GetWidth"))


func height() -> int:
	return int(_document.call("GetHeight"))


func initial_max_len() -> int:
	return int(_document.call("GetInitialMaxLen"))


func food_len_gain() -> int:
	return int(_document.call("GetFoodLenGain"))


func growth_interval() -> int:
	return int(_document.call("GetGrowthInterval"))


func mechanism_cap() -> int:
	return int(_document.call("GetMechanismCap"))


func target_steps() -> int:
	return int(_document.call("GetTargetSteps"))


func spawn_cell() -> Vector2i:
	var cell: Vector2i = _document.call("GetSpawn")
	return cell


func goal_cell() -> Vector2i:
	var cell: Vector2i = _document.call("GetGoal")
	return cell


func floor_cells() -> Array[Vector2i]:
	var raw: Array = _document.call("GetFloorCells")
	return _cells_from(raw)


func obstacle_cells() -> Array[Vector2i]:
	var raw: Array = _document.call("GetObstacleCells")
	return _cells_from(raw)


func food_cells() -> Array[Vector2i]:
	var raw: Array = _document.call("GetFoodCells")
	return _cells_from(raw)


func mech_centers() -> Array[Vector2i]:
	var raw: Array = _document.call("GetMechCenters")
	return _cells_from(raw)


func mech_initial_levels() -> Array[int]:
	var raw: Array = _document.call("GetMechInitialLevels")
	var out: Array[int] = []
	out.assign(raw)
	return out


func wilting_cells() -> Array[Vector2i]:
	var raw: Array = _document.call("GetWiltingCells")
	return _cells_from(raw)


func triggered_blooms() -> Array:
	var raw: Array = _document.call("GetTriggeredBlooms")
	return raw.duplicate(true)


func keys() -> Array:
	var raw: Array = _document.call("GetKeys")
	return raw.duplicate(true)


func doors() -> Array:
	var raw: Array = _document.call("GetDoors")
	return raw.duplicate(true)


## 完整 LevelSpec 快照字典（snake_case 字段由 C# LevelSpecOpsDocument 统一发布）。
func to_dictionary() -> Dictionary:
	var out: Dictionary = _document.call("ToDictionary")
	return out


## 规范 LevelSpec JSON（字段与生成器 / LevelSpec 契约完全同形）。
func to_json() -> String:
	return str(_document.call("ToJson"))


static func _cells_from(raw: Array) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	out.assign(raw)
	return out
