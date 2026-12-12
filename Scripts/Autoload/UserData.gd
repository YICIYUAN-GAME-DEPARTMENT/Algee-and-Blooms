extends Node
## ============================================================================
## UserData — 用户目录兼容迁移（Autoload，BuildInfo 之后）
## ----------------------------------------------------------------------------
## 旧目录：%APPDATA%\Godot\app_userdata\Algee & Blooms
## 新目录：%APPDATA%\AlgeeAndBlooms（project.godot use_custom_user_dir）
## 只复制 growth_save.cfg / growth_settings.cfg；不删除旧目录、不覆盖新文件。
## ============================================================================

const MARKER := "user://migration_v1.done"
const LEGACY_FILES := ["growth_save.cfg", "growth_settings.cfg"]
const LEGACY_SUBDIR := "Godot/app_userdata/Algee & Blooms"


func _ready() -> void:
	_migrate_legacy_user_dir()


func _migrate_legacy_user_dir() -> void:
	if OS.get_name() != "Windows":
		return
	if FileAccess.file_exists(MARKER):
		return
	var appdata := OS.get_environment("APPDATA")
	if appdata.is_empty():
		appdata = OS.get_data_dir()
	var old_dir := appdata.path_join(LEGACY_SUBDIR)
	if not DirAccess.dir_exists_absolute(old_dir):
		return
	var new_dir := ProjectSettings.globalize_path("user://")
	var mk := DirAccess.make_dir_recursive_absolute(new_dir)
	if mk != OK and mk != ERR_ALREADY_EXISTS:
		push_warning("UserData: 无法创建新用户目录 %s (%d)" % [new_dir, mk])
		return
	for file_name: String in LEGACY_FILES:
		var src := old_dir.path_join(file_name)
		var dst := new_dir.path_join(file_name)
		if not FileAccess.file_exists(src):
			continue
		if FileAccess.file_exists(dst):
			continue
		var err := DirAccess.copy_absolute(src, dst)
		if err != OK:
			push_warning("UserData: 迁移 %s 失败 (%d)" % [file_name, err])
	var f := FileAccess.open(MARKER, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({
			"version": 1,
			"at": Time.get_datetime_string_from_system(true) + "Z",
		}))
		f.close()
