extends Node
## ============================================================================
## BuildInfo — 构建身份单一来源（Autoload）
## ----------------------------------------------------------------------------
## 版本来自 project.godot 的 application/config/version；commit/build_time/
## build_number/generator_version 由 tools/gen_build_info.ps1 生成到
## Scripts/Generated/BuildInfoData.gd（不入库）。本地没有生成文件时走 dev 默认。
## ============================================================================

const CHANNEL_DEV := "dev"
const CHANNEL_QA := "qa"
const CHANNEL_RELEASE := "release"
const CHANNEL_UNKNOWN := "unknown"

var version := "0.0.0"
var commit := "dev"
var build_time_utc := ""
var build_number := "0"
var channel := CHANNEL_UNKNOWN
var generator_version := 0


func _ready() -> void:
	version = str(ProjectSettings.get_setting("application/config/version", "0.0.0"))
	if OS.has_feature("production"):
		channel = CHANNEL_RELEASE
	elif OS.has_feature("qa"):
		channel = CHANNEL_QA
	elif OS.has_feature("editor"):
		channel = CHANNEL_DEV
	if ResourceLoader.exists("res://Scripts/Generated/BuildInfoData.gd"):
		var data: RefCounted = load("res://Scripts/Generated/BuildInfoData.gd").new()
		commit = str(data.commit)
		build_time_utc = str(data.build_time_utc)
		build_number = str(data.build_number)
		generator_version = int(data.generator_version)


func is_release() -> bool:
	return channel == CHANNEL_RELEASE


func is_qa() -> bool:
	return channel == CHANNEL_QA


func is_dev() -> bool:
	return channel == CHANNEL_DEV


func display_version() -> String:
	if is_qa() and not build_number.is_empty():
		return "%s-qa.%s" % [version, build_number]
	return version


func summary() -> String:
	return "%s (%s) · %s" % [display_version(), commit, channel]


func as_dict() -> Dictionary:
	return {
		"version": version,
		"commit": commit,
		"build_time_utc": build_time_utc,
		"build_number": build_number,
		"channel": channel,
		"generator_version": generator_version,
		"telemetry_schema": 3,
	}
