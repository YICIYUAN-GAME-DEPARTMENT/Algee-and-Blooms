extends SceneTree

const ASSET_DIR := "res://Art/UI/Maps/Parts"
const OUT_PATH := "res://tools/art/out/map_kit/map_ui_kit_qa.png"

const ITEMS := [
	{"name": "MAP_Pin_Algee.png", "label": "Algee Pin"},
	{"name": "MAP_Pin_Charlie.png", "label": "Charlie Pin"},
	{"name": "MAP_Node_Cleared.png", "label": "Cleared Bloom"},
	{"name": "MAP_Node_Pending.svg", "label": "Pending Dot"},
	{"name": "MAP_Node_Locked.svg", "label": "Locked Dot"},
	{"name": "MAP_Node_Finale.svg", "label": "Finale Ring"},
	{"name": "MAP_Node_SurveyRing.svg", "label": "Survey Ring"},
	{"name": "MAP_Decor_Compass.svg", "label": "Compass"},
	{"name": "MAP_Icon_Lock.svg", "label": "Lock"},
]

const CELL_W := 280
const CELL_H := 280
const COLS := 3
const PAD := 20


func _init() -> void:
	var rows := int(ceil(float(ITEMS.size()) / float(COLS)))
	var sheet_w := COLS * CELL_W + (COLS + 1) * PAD
	var sheet_h := rows * CELL_H + (rows + 1) * PAD

	var sheet := Image.create(sheet_w, sheet_h, false, Image.FORMAT_RGBA8)
	sheet.fill(Color("#1F2524"))

	var ok_count := 0
	for i in range(ITEMS.size()):
		var item: Dictionary = ITEMS[i]
		var file_name := String(item["name"])
		var full_path := ASSET_DIR + "/" + file_name
		var abs_path := ProjectSettings.globalize_path(full_path)
		if not FileAccess.file_exists(full_path):
			push_error("Missing asset: " + full_path)
			continue

		var img := Image.new()
		var err := OK
		if file_name.ends_with(".svg"):
			var svg_text := FileAccess.get_file_as_string(full_path)
			err = img.load_svg_from_string(svg_text, 2.0)
		else:
			err = img.load(abs_path)

		if err != OK or img.get_width() <= 0 or img.get_height() <= 0:
			push_error("Failed to load asset: %s (err=%d)" % [full_path, err])
			continue

		img.convert(Image.FORMAT_RGBA8)

		var col := i % COLS
		var row := int(i / COLS)
		var x0 := PAD + col * (CELL_W + PAD)
		var y0 := PAD + row * (CELL_H + PAD)

		sheet.fill_rect(Rect2i(x0, y0, CELL_W, 200), Color("#D7D9C2"))
		var chk_y0 := y0 + 200
		for cy in range(0, 80, 16):
			for cx in range(0, CELL_W, 16):
				var is_light := ((int(cx / 16) + int(cy / 16)) % 2) == 0
				var c := Color("#3D4643") if is_light else Color("#28302E")
				var rw := mini(16, CELL_W - cx)
				var rh := mini(16, 80 - cy)
				sheet.fill_rect(Rect2i(x0 + cx, chk_y0 + cy, rw, rh), c)

		var big := img.duplicate()
		var scale := minf(176.0 / float(big.get_width()), 176.0 / float(big.get_height()))
		var bw := maxi(1, int(round(float(big.get_width()) * scale)))
		var bh := maxi(1, int(round(float(big.get_height()) * scale)))
		big.resize(bw, bh, Image.INTERPOLATE_LANCZOS)
		var bx := x0 + int((CELL_W - bw) / 2)
		var by := y0 + int((200 - bh) / 2)
		sheet.blend_rect(big, Rect2i(0, 0, bw, bh), Vector2i(bx, by))

		var small_dark := img.duplicate()
		var sscale := minf(48.0 / float(small_dark.get_width()), 48.0 / float(small_dark.get_height()))
		var sw := maxi(1, int(round(float(small_dark.get_width()) * sscale)))
		var sh := maxi(1, int(round(float(small_dark.get_height()) * sscale)))
		small_dark.resize(sw, sh, Image.INTERPOLATE_LANCZOS)
		sheet.blend_rect(small_dark, Rect2i(0, 0, sw, sh), Vector2i(x0 + 36 + int((48 - sw) / 2), chk_y0 + 16 + int((48 - sh) / 2)))

		sheet.fill_rect(Rect2i(x0 + 120, chk_y0 + 12, 56, 56), Color("#D7D9C2"))
		sheet.blend_rect(small_dark, Rect2i(0, 0, sw, sh), Vector2i(x0 + 124 + int((48 - sw) / 2), chk_y0 + 16 + int((48 - sh) / 2)))

		var tiny := img.duplicate()
		var tscale := minf(24.0 / float(tiny.get_width()), 24.0 / float(tiny.get_height()))
		var tw := maxi(1, int(round(float(tiny.get_width()) * tscale)))
		var th := maxi(1, int(round(float(tiny.get_height()) * tscale)))
		tiny.resize(tw, th, Image.INTERPOLATE_LANCZOS)
		sheet.fill_rect(Rect2i(x0 + 204, chk_y0 + 24, 32, 32), Color("#F5E6D0"))
		sheet.blend_rect(tiny, Rect2i(0, 0, tw, th), Vector2i(x0 + 208 + int((24 - tw) / 2), chk_y0 + 28 + int((24 - th) / 2)))

		print("OK %s: %dx%d -> big %dx%d, 48px %dx%d" % [file_name, img.get_width(), img.get_height(), bw, bh, sw, sh])
		ok_count += 1

	var abs_out := ProjectSettings.globalize_path(OUT_PATH)
	DirAccess.make_dir_recursive_absolute(abs_out.get_base_dir())
	var save_err := sheet.save_png(abs_out)
	if save_err != OK:
		push_error("Failed to save QA sheet: " + str(save_err))
		quit(1)
		return

	print("Saved 9-asset QA sheet (%d/%d): %s (%dx%d)" % [ok_count, ITEMS.size(), abs_out, sheet_w, sheet_h])
	quit(0 if ok_count == ITEMS.size() else 1)
