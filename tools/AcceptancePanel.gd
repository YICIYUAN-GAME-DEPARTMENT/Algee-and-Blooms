extends Control
## ============================================================================
## AcceptancePanel — 人类可操作的验收面板（F6 运行）
## 1) Motif 结构验收：按档位 / seeds 跑批，展示唯一率、分路、可走比例、签名匹配；
## 2) L1–L7 校准：展示每关节点 / 层 / m_abstract；
## 3) 保存 Markdown / JSON 报告，或直接试玩指定 seed。
## 跑批在后台线程执行，面板只轮询进度。
## ============================================================================

@onready var mode_option: OptionButton = $Margin/VBox/Controls/ModeOption
@onready var tiers_edit: LineEdit = $Margin/VBox/Controls/TiersEdit
@onready var seeds_spin: SpinBox = $Margin/VBox/Controls/SeedsSpin
@onready var attempts_spin: SpinBox = $Margin/VBox/Controls/AttemptsSpin
@onready var run_button: Button = $Margin/VBox/Controls/RunButton
@onready var progress_bar: ProgressBar = $Margin/VBox/Progress
@onready var status_label: Label = $Margin/VBox/Status
@onready var results_label: RichTextLabel = $Margin/VBox/Results
@onready var save_button: Button = $Margin/VBox/Bottom/SaveButton
@onready var open_button: Button = $Margin/VBox/Bottom/OpenButton
@onready var play_seed: SpinBox = $Margin/VBox/Bottom/PlaySeedSpin
@onready var play_tier: OptionButton = $Margin/VBox/Bottom/PlayTier
@onready var play_button: Button = $Margin/VBox/Bottom/PlayButton

const OUT_DIR := "res://tests/fixtures/acceptance"
const RUNNER_SCRIPT := preload("res://tools/AcceptanceRunner.cs")
# 预加载 C# RefCounted 脚本：避免面板直接 new 时原生脚本缓存未注册（script.is_null）。
const RULE_STATE_SCRIPT := preload("res://Scripts/Algorithms/RuleState.cs")
const EXACT_SOLVER_SCRIPT := preload("res://Scripts/Algorithms/Search/ExactBfsSolver.cs")

var runner: RefCounted = null
var report_md := ""
var report_json := ""
var auto_mode := false
var auto_save := false


func _ready() -> void:
	mode_option.add_item("Motif 结构验收", 0)
	mode_option.add_item("L1–L7 校准", 1)
	for tier in ["normal", "hard", "expert"]:
		play_tier.add_item(tier)
	play_tier.select(0)
	run_button.pressed.connect(_on_run)
	save_button.pressed.connect(_on_save)
	open_button.pressed.connect(_on_open)
	play_button.pressed.connect(_on_play)
	save_button.disabled = true
	results_label.text = "选择模式与参数，点击「运行验收」。\n\n" \
		+ "Motif 验收口径：spec 唯一率 ≥80%、分路 1–3、可走比例 35%–70%、\n" \
		+ "无孤立地板格、签名匹配 ≥70%、捷径支配 ≤5%。"
	_apply_cli_args()


func _apply_cli_args() -> void:
	var args := OS.get_cmdline_user_args()
	auto_mode = args.has("--auto")
	auto_save = args.has("--save")
	if not auto_mode:
		return
	for arg in args:
		if arg.begins_with("--mode="):
			mode_option.select(1 if arg.trim_prefix("--mode=") == "anchors" else 0)
		elif arg.begins_with("--tiers="):
			tiers_edit.text = arg.trim_prefix("--tiers=")
		elif arg.begins_with("--seeds="):
			seeds_spin.value = int(arg.trim_prefix("--seeds="))
		elif arg.begins_with("--attempts="):
			attempts_spin.value = int(arg.trim_prefix("--attempts="))
	call_deferred("_on_run")


func _process(_delta: float) -> void:
	if runner == null:
		return
	var parsed: Variant = JSON.parse_string(str(runner.call("ProgressJson")))
	if parsed is Dictionary:
		var data: Dictionary = parsed
		progress_bar.value = float(data.get("percent", 0.0)) * 100.0
		status_label.text = "%s   %d / %d" % [
			str(data.get("phase", "")),
			int(data.get("completed", 0)),
			int(data.get("total", 1)),
		]


func _on_run() -> void:
	if runner != null:
		return
	var mode := "anchors" if mode_option.selected == 1 else "motif"
	report_md = ""
	report_json = ""
	results_label.text = ""
	save_button.disabled = true
	progress_bar.value = 0
	status_label.text = "运行中…（完成后显示结果）"
	runner = RUNNER_SCRIPT.new()
	runner.call(
		"Begin", mode, int(seeds_spin.value), tiers_edit.text, int(attempts_spin.value))
	await get_tree().process_frame
	runner.call("RunAll")
	_finish()


func _finish() -> void:
	report_md = str(runner.call("ReportMarkdown"))
	report_json = str(runner.call("ResultJson"))
	results_label.text = report_md
	progress_bar.value = 100
	status_label.text = "完成"
	save_button.disabled = report_md.is_empty()
	runner = null
	if auto_mode:
		if auto_save:
			_on_save()
		print(report_md)
		get_tree().quit(0 if not report_md.is_empty() else 1)


func _on_save() -> void:
	if report_md.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var stamp := Time.get_datetime_string_from_system() \
		.replace(":", "-").replace(" ", "_")
	var md_path := "%s/acceptance_%s.md" % [OUT_DIR, stamp]
	var json_path := "%s/acceptance_%s.json" % [OUT_DIR, stamp]
	var md_file := FileAccess.open(md_path, FileAccess.WRITE)
	if md_file != null:
		md_file.store_string(report_md)
		md_file.close()
	var json_file := FileAccess.open(json_path, FileAccess.WRITE)
	if json_file != null:
		json_file.store_string(report_json)
		json_file.close()
	status_label.text = "已保存：" + md_path


func _on_open() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	OS.shell_open(ProjectSettings.globalize_path(OUT_DIR))


func _on_play() -> void:
	var seed_value := int(play_seed.value)
	if seed_value <= 0:
		seed_value = randi_range(1, 999_999)
	var tier := play_tier.get_item_text(play_tier.selected)
	GameManager.start_generated_level(seed_value, tier, true, "poisson", "motif")
