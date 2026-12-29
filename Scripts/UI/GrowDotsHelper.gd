class_name GrowDotsHelper
extends RefCounted
## ============================================================================
## GrowDotsHelper — 粉花生长倒计时压缩格（1–24 步）纯计算与贴图映射
## ----------------------------------------------------------------------------
## 规则：保持顶栏最多 8 个 22×22 槽位不撑宽 HUD；从左向右逐格升级压缩容量：
##   · N ∈ 1..8  → N 槽全 1 芽（与 L1–L7 100% 一致）
##   · N ∈ 9..16 → 8 槽，前 N-8 槽为 2 芽压缩，其余为 1 芽（例：11 → [2,2,2,1,1,1,1,1]）
##   · N ∈ 17..24→ 8 槽，前 N-16 槽为 3 芽压缩，其余为 2 芽（例：17 → [3,2,2,2,2,2,2,2]）
##   · N > 24    → 8 槽全 3 芽（视觉容量 24，按比例缩放并由 tooltip 显示精确剩余步数）
## ============================================================================

const MAX_SLOTS := 8
const MAX_CAPACITY := 3
const MAX_VISUAL_STEPS := MAX_SLOTS * MAX_CAPACITY

const BUD1_0: Texture2D = preload("res://Art/UI/Icons/ICON_BudEmpty.svg")
const BUD1_1: Texture2D = preload("res://Art/UI/Icons/ICON_BudLit.svg")
const BUD1_1_U: Texture2D = preload("res://Art/UI/Icons/ICON_BudUrgent.svg")

const BUD2_0: Texture2D = preload("res://Art/UI/Icons/ICON_Bud2_0.svg")
const BUD2_1: Texture2D = preload("res://Art/UI/Icons/ICON_Bud2_1.svg")
const BUD2_2: Texture2D = preload("res://Art/UI/Icons/ICON_Bud2_2.svg")
const BUD2_1_U: Texture2D = preload("res://Art/UI/Icons/ICON_Bud2_1_Urgent.svg")
const BUD2_2_U: Texture2D = preload("res://Art/UI/Icons/ICON_Bud2_2_Urgent.svg")

const BUD3_0: Texture2D = preload("res://Art/UI/Icons/ICON_Bud3_0.svg")
const BUD3_1: Texture2D = preload("res://Art/UI/Icons/ICON_Bud3_1.svg")
const BUD3_2: Texture2D = preload("res://Art/UI/Icons/ICON_Bud3_2.svg")
const BUD3_3: Texture2D = preload("res://Art/UI/Icons/ICON_Bud3_3.svg")
const BUD3_1_U: Texture2D = preload("res://Art/UI/Icons/ICON_Bud3_1_Urgent.svg")
const BUD3_2_U: Texture2D = preload("res://Art/UI/Icons/ICON_Bud3_2_Urgent.svg")
const BUD3_3_U: Texture2D = preload("res://Art/UI/Icons/ICON_Bud3_3_Urgent.svg")


static func compute_capacities(interval: int) -> Array[int]:
	var caps: Array[int] = []
	if interval <= 0:
		caps.append(1)
		return caps
	if interval <= MAX_SLOTS:
		for _i in interval:
			caps.append(1)
		return caps
	if interval <= MAX_SLOTS * 2:
		var twos := interval - MAX_SLOTS
		for i in MAX_SLOTS:
			caps.append(2 if i < twos else 1)
		return caps
	if interval <= MAX_VISUAL_STEPS:
		var threes := interval - MAX_SLOTS * 2
		for i in MAX_SLOTS:
			caps.append(3 if i < threes else 2)
		return caps
	for _i in MAX_SLOTS:
		caps.append(MAX_CAPACITY)
	return caps


static func compute_slot_states(steps_left: int, interval: int) -> Dictionary:
	var safe_interval := maxi(interval, 1)
	var caps := compute_capacities(safe_interval)
	var total_cap := 0
	for c: int in caps:
		total_cap += c
	var raw_elapsed := clampi(safe_interval - steps_left, 0, safe_interval)
	var elapsed := raw_elapsed
	if safe_interval > MAX_VISUAL_STEPS:
		elapsed = clampi(int(floor(float(raw_elapsed) * float(total_cap) / float(safe_interval))), 0, total_cap)
	var filled: Array[int] = []
	var lit_slots: Array[int] = []
	var rem := elapsed
	var active_slot := -1
	for i in caps.size():
		var cap := caps[i]
		var f := clampi(rem, 0, cap)
		filled.append(f)
		if f > 0:
			lit_slots.append(i)
			active_slot = i
		rem -= f
	var urgent := steps_left <= 1 and safe_interval > 1
	return {
		"capacities": caps,
		"filled": filled,
		"elapsed": elapsed,
		"raw_elapsed": raw_elapsed,
		"total_cap": total_cap,
		"active_slot": active_slot,
		"lit_slots": lit_slots,
		"urgent": urgent,
	}


static func texture_for(cap: int, filled: int, urgent: bool) -> Texture2D:
	var c := clampi(cap, 1, MAX_CAPACITY)
	var f := clampi(filled, 0, c)
	match c:
		1:
			if f <= 0: return BUD1_0
			return BUD1_1_U if urgent else BUD1_1
		2:
			match f:
				0: return BUD2_0
				1: return BUD2_1_U if urgent else BUD2_1
				_: return BUD2_2_U if urgent else BUD2_2
		_:
			match f:
				0: return BUD3_0
				1: return BUD3_1_U if urgent else BUD3_1
				2: return BUD3_2_U if urgent else BUD3_2
				_: return BUD3_3_U if urgent else BUD3_3
