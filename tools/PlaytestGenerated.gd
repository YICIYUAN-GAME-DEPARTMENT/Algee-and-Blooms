extends Node
## ============================================================================
## PlaytestGenerated — 编辑器内试玩生成关卡（F6 运行）
## 在 Inspector 设置 generator_model / tier / seed_value，运行本场景即可；
## seed_value=0 表示随机种子，>0 表示复现指定种子。
## ============================================================================

@export var generator_model: String = "motif"
@export var tier: String = "normal"
## 0 = 随机；>0 = 复现指定种子（关卡 HUD 的种子按钮可复制当前种子）。
@export var seed_value: int = 0
@export var obstacle_model: String = "poisson"
@export var auto_start: bool = true


func _ready() -> void:
	if not auto_start:
		return
	await get_tree().process_frame
	_start_generated()


func _start_generated() -> void:
	if seed_value > 0:
		GameManager.start_generated_level(
			seed_value, tier, true, obstacle_model, generator_model)
	else:
		GameManager.start_generated_mode(tier, obstacle_model, generator_model)
