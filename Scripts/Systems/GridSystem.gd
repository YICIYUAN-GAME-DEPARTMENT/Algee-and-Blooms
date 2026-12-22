class_name GridSystem
extends RefCounted
## ============================================================================
## GridSystem — 关卡网格数据载体（不参与规则判定）
## ----------------------------------------------------------------------------
## 坐标一律用格子 Vector2i；地图为 [origin, origin+size) 的矩形区域。
## 现役用途：读取地板 / 静态障碍 / 机关占格等场景数据，供 Level 与 tools 使用。
## 玩法规则（走格、截断、死局）唯一权威在 C# `RuleState` / 搜索器，不在这里。
## 下文保留的旧 GDScript 判定方法与历史字段仅作对照，禁止接入现役流程。
## ============================================================================

var origin := Vector2i.ZERO
var size: Vector2i = Vector2i(32, 32)

var obstacles: Dictionary = {}    # Vector2i -> true（静态障碍）
var mech_cells: Dictionary = {}   # Vector2i -> true（机关当前实际占据，含跳过逻辑）
var goal_cell := Vector2i.ZERO
## 地板=可走区集合（Vector2i -> true，来自 Ground 层实际涂格）；空 = 未启用地板限制
var floor_cells: Dictionary = {}


func setup(map_origin: Vector2i, map_size: Vector2i) -> void:
	origin = map_origin
	size = map_size


func set_floor_cells(cells: Array) -> void:
	floor_cells.clear()
	for c: Vector2i in cells:
		floor_cells[c] = true


func in_bounds(c: Vector2i) -> bool:
	return c.x >= origin.x and c.y >= origin.y and c.x < origin.x + size.x and c.y < origin.y + size.y


func add_obstacle(c: Vector2i) -> void:
	obstacles[c] = true


## ============================================================================
## 【历史实现，仅保留对照，不参与现役规则】
## 下面 `in_bounds` / `is_blocked` / `can_step_into` / `bfs_dist_map` / `has_path`
## 是规则迁往 C# 之前 GDScript 时代的静态连通性工具：按地板、静态障碍与机关占格
## 做可走判定和忽略身体的 BFS。
## 为什么保留：它们记录了旧的网格判定口径；按维护约定，旧规则代码不删除、
## 不移动到归档区，只在原处补这段说明。全仓现无 GDScript 调用方，也不是关卡
## 死局判定的执行路径。
## 现在由谁负责：`RuleState.CheckDeadlock` → `GridModel.HasPath` / `BfsDistMap`；
## 求解器里的同口径检查在 `ExactBfsSolver.AliveAfterMove`（均为 C#）。
## 因此请勿从这里恢复规则；需要改规则只改 C#，并先更新功能需求文档。
## ============================================================================
## 该格是否被静态障碍或机关占据（越界视为不可走；若启用地板集合，非地板格也不可走）
func is_blocked(c: Vector2i) -> bool:
	if not in_bounds(c):
		return true
	if not floor_cells.is_empty() and not floor_cells.has(c):
		return true
	return obstacles.has(c) or mech_cells.has(c)


## 供主角移动用：越界/障碍/机关占格 -> 不可走（食物/终点格可走）
func can_step_into(c: Vector2i) -> bool:
	return not is_blocked(c)


## BFS：from 到全场各格的最短步数（可走格同 can_step，忽略自身身体）；
## 不可达格不在返回字典中。
func bfs_dist_map(from: Vector2i) -> Dictionary:
	var dist := {}
	if not in_bounds(from):
		return dist
	dist[from] = 0
	var queue: Array[Vector2i] = [from]
	var idx := 0
	while idx < queue.size():
		var cur: Vector2i = queue[idx]
		idx += 1
		for d in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var n: Vector2i = cur + d
			if not dist.has(n) and can_step_into(n):
				dist[n] = dist[cur] + 1
				queue.append(n)
	return dist


## BFS 判定 from -> to 是否存在通路（忽略身长/自身身体，可走格同 can_step）
func has_path(from: Vector2i, to: Vector2i) -> bool:
	if not in_bounds(from) or not in_bounds(to):
		return false
	if is_blocked(to):
		return false
	if from == to:
		return true
	var visited := {from: true}
	var queue: Array[Vector2i] = [from]
	var idx := 0
	while idx < queue.size():
		var cur: Vector2i = queue[idx]
		idx += 1
		for d in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var n: Vector2i = cur + d
			if n == to:
				return true
			if not visited.has(n) and can_step_into(n):
				visited[n] = true
				queue.append(n)
	return false
