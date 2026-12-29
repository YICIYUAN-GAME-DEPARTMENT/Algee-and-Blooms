class_name HintLaneMath
extends RefCounted
## ============================================================================
## HintLaneMath — 多遍重走路线横向错道（Lane Offset）与弧长采样纯几何工具
## ----------------------------------------------------------------------------
## 职责：
##   · 将格序列 [c0, c1, ..., cN] 按无向格边统计重走次数，为每遍分配对称横向偏移，
##     彻底消除重走 2–4 遍时的线条重合；
##   · 在拐角处做平滑二次贝塞尔倒角，输出连续点集、累计弧长、每步弧长与遍数索引；
##   · 同时服务 3D 局内提示（Hint3DView）与 2D 关卡编辑器（EditorOverlayDraw）。
## ============================================================================

const ARC_SEGMENTS := 5


static func _edge_key(a: Vector2i, b: Vector2i) -> Vector4i:
	if a.x < b.x or (a.x == b.x and a.y <= b.y):
		return Vector4i(a.x, a.y, b.x, b.y)
	return Vector4i(b.x, b.y, a.x, a.y)


static func _edge_canon_normal(a: Vector2i, b: Vector2i) -> Vector2:
	var k := _edge_key(a, b)
	var d := Vector2(float(k.z - k.x), float(k.w - k.y))
	if d.length_squared() < 0.0001:
		return Vector2.UP
	d = d.normalized()
	return Vector2(-d.y, d.x)


static func build_lane_points_2d(
	cells: Array[Vector2i],
	cell_scale: float,
	lane_spacing: float,
	corner_radius: float,
	origin_offset: Vector2 = Vector2.ZERO
) -> Dictionary:
	var points := PackedVector2Array()
	var arc_lengths := PackedFloat32Array()
	var pass_indices := PackedInt32Array()
	var step_arc_lengths := PackedFloat32Array()

	if cells.size() < 2:
		return {
			"points": points,
			"arc_lengths": arc_lengths,
			"pass_indices": pass_indices,
			"step_arc_lengths": step_arc_lengths,
			"total_length": 0.0,
		}

	var seg_count := cells.size() - 1
	var edge_total: Dictionary = {}
	for i in range(seg_count):
		var ek := _edge_key(cells[i], cells[i + 1])
		edge_total[ek] = int(edge_total.get(ek, 0)) + 1

	var edge_seen: Dictionary = {}
	var seg_starts: Array[Vector2] = []
	var seg_ends: Array[Vector2] = []
	var seg_dirs: Array[Vector2] = []
	var seg_passes: Array[int] = []
	seg_starts.resize(seg_count)
	seg_ends.resize(seg_count)
	seg_dirs.resize(seg_count)
	seg_passes.resize(seg_count)

	for i in range(seg_count):
		var a := cells[i]
		var b := cells[i + 1]
		var ek := _edge_key(a, b)
		var total := int(edge_total[ek])
		var pass_idx := int(edge_seen.get(ek, 0))
		edge_seen[ek] = pass_idx + 1
		var offset := (float(pass_idx) - float(total - 1) * 0.5) * lane_spacing
		var nrm := _edge_canon_normal(a, b)
		var pa := Vector2(float(a.x), float(a.y)) * cell_scale + origin_offset + nrm * offset
		var pb := Vector2(float(b.x), float(b.y)) * cell_scale + origin_offset + nrm * offset
		var d := pb - pa
		var d_norm := d.normalized() if d.length_squared() > 0.0001 else Vector2.RIGHT
		seg_starts[i] = pa
		seg_ends[i] = pb
		seg_dirs[i] = d_norm
		seg_passes[i] = pass_idx

	# 逐段计算实际折角交点，避免错道后拐角出现锯齿台阶
	# 对 180° 折返（dot < -0.99），保留双端独立锚点以保持多遍平行线全程等距！
	var corners: Array[Vector2] = []
	var corner_is_uturn: Array[bool] = []
	corners.resize(cells.size())
	corner_is_uturn.resize(cells.size())
	corners[0] = seg_starts[0]
	corners[cells.size() - 1] = seg_ends[seg_count - 1]
	for i in range(1, seg_count):
		var d_in := seg_dirs[i - 1]
		var d_out := seg_dirs[i]
		var dot_val := clampf(d_in.dot(d_out), -1.0, 1.0)
		if dot_val > 0.99:
			corners[i] = (seg_ends[i - 1] + seg_starts[i]) * 0.5
		elif dot_val < -0.99:
			corner_is_uturn[i] = true
			corners[i] = (seg_ends[i - 1] + seg_starts[i]) * 0.5
		else:
			# 网格正交转角：两条平行偏移线的精确交点
			if absf(d_in.x) > 0.5:
				corners[i] = Vector2(seg_starts[i].x, seg_ends[i - 1].y)
			else:
				corners[i] = Vector2(seg_ends[i - 1].x, seg_starts[i].y)

	# 沿着 corners 生成平滑圆角折线并记录每步精确弧长
	step_arc_lengths.resize(cells.size())
	points.append(corners[0])
	arc_lengths.append(0.0)
	pass_indices.append(seg_passes[0])
	step_arc_lengths[0] = 0.0

	var total_len := 0.0
	for i in range(1, cells.size() - 1):
		var p_prev := corners[i - 1]
		var p_curr := corners[i]
		var p_next := corners[i + 1]
		var p_idx := seg_passes[i - 1]

		if corner_is_uturn[i]:
			var u_in := seg_ends[i - 1]
			var u_out := seg_starts[i]
			total_len = _append_pt(points, arc_lengths, pass_indices, u_in, p_idx, total_len)
			var u_mid := (u_in + u_out) * 0.5 + seg_dirs[i - 1] * maxf(lane_spacing * 0.45, 0.0)
			total_len = _append_pt(points, arc_lengths, pass_indices, u_mid, p_idx, total_len)
			step_arc_lengths[i] = total_len
			total_len = _append_pt(points, arc_lengths, pass_indices, u_out, seg_passes[i], total_len)
			continue

		var v_in := p_curr - p_prev
		var v_out := p_next - p_curr
		var len_in := v_in.length()
		var len_out := v_out.length()
		var d_in := v_in / maxf(len_in, 0.0001)
		var d_out := v_out / maxf(len_out, 0.0001)
		var dot_val := clampf(d_in.dot(d_out), -1.0, 1.0)

		if dot_val > 0.99 or dot_val < -0.99 or corner_radius <= 0.001 or len_in < 0.001 or len_out < 0.001:
			total_len = _append_pt(points, arc_lengths, pass_indices, p_curr, p_idx, total_len)
			step_arc_lengths[i] = total_len
			continue

		var r := minf(corner_radius, minf(len_in * 0.42, len_out * 0.42))
		var p_start := p_curr - d_in * r
		var p_end := p_curr + d_out * r
		total_len = _append_pt(points, arc_lengths, pass_indices, p_start, p_idx, total_len)
		var mid_arc := total_len
		for s in range(1, ARC_SEGMENTS + 1):
			var t := float(s) / float(ARC_SEGMENTS)
			var u := 1.0 - t
			var pt := u * u * p_start + 2.0 * u * t * p_curr + t * t * p_end
			var sp := p_idx if t < 0.5 else seg_passes[i]
			total_len = _append_pt(points, arc_lengths, pass_indices, pt, sp, total_len)
			if s == int(ARC_SEGMENTS / 2):
				mid_arc = total_len
		step_arc_lengths[i] = mid_arc

	total_len = _append_pt(points, arc_lengths, pass_indices, corners[cells.size() - 1], seg_passes[seg_count - 1], total_len)
	step_arc_lengths[cells.size() - 1] = total_len

	return {
		"points": points,
		"arc_lengths": arc_lengths,
		"pass_indices": pass_indices,
		"step_arc_lengths": step_arc_lengths,
		"total_length": total_len,
	}


static func _append_pt(
	points: PackedVector2Array,
	arc_lengths: PackedFloat32Array,
	pass_indices: PackedInt32Array,
	pt: Vector2,
	pass_idx: int,
	total_len: float
) -> float:
	if points.is_empty():
		points.append(pt)
		arc_lengths.append(0.0)
		pass_indices.append(pass_idx)
		return 0.0
	var dist := points[points.size() - 1].distance_to(pt)
	if dist < 0.001:
		return total_len
	var next_len := total_len + dist
	points.append(pt)
	arc_lengths.append(next_len)
	pass_indices.append(pass_idx)
	return next_len


static func sample_at_arc(lane: Dictionary, arc: float) -> Dictionary:
	var points: PackedVector2Array = lane.get("points", PackedVector2Array())
	var arcs: PackedFloat32Array = lane.get("arc_lengths", PackedFloat32Array())
	var passes: PackedInt32Array = lane.get("pass_indices", PackedInt32Array())
	var total := float(lane.get("total_length", 0.0))
	if points.size() < 2 or arcs.size() < 2 or total <= 0.0001:
		return {"pos": Vector2.ZERO, "tangent": Vector2.RIGHT, "pass_idx": 0.0, "t": 0.0}
	var clamped := clampf(arc, 0.0, total)
	var lo := 0
	var hi := arcs.size() - 1
	while lo + 1 < hi:
		var mid := (lo + hi) >> 1
		if arcs[mid] <= clamped:
			lo = mid
		else:
			hi = mid
	var span := maxf(arcs[hi] - arcs[lo], 0.0001)
	var frac := clampf((clamped - arcs[lo]) / span, 0.0, 1.0)
	var pos := points[lo].lerp(points[hi], frac)
	var tan_v := (points[hi] - points[lo])
	var tangent := tan_v.normalized() if tan_v.length_squared() > 0.0001 else Vector2.RIGHT
	var pass_f := lerpf(float(passes[lo]), float(passes[hi]), frac)
	return {"pos": pos, "tangent": tangent, "pass_idx": pass_f, "t": clamped / total}


static func slice_points(lane: Dictionary, start_arc: float, end_arc: float) -> Dictionary:
	var out_pts := PackedVector2Array()
	var out_arcs := PackedFloat32Array()
	var out_passes := PackedFloat32Array()
	var points: PackedVector2Array = lane.get("points", PackedVector2Array())
	var arcs: PackedFloat32Array = lane.get("arc_lengths", PackedFloat32Array())
	var passes: PackedInt32Array = lane.get("pass_indices", PackedInt32Array())
	var total := float(lane.get("total_length", 0.0))
	if points.size() < 2 or total <= 0.0001 or end_arc <= start_arc + 0.001:
		return {"points": out_pts, "arcs": out_arcs, "passes": out_passes}
	var s0 := clampf(start_arc, 0.0, total)
	var s1 := clampf(end_arc, 0.0, total)
	var head := sample_at_arc(lane, s0)
	out_pts.append(head["pos"] as Vector2)
	out_arcs.append(s0)
	out_passes.append(float(head["pass_idx"]))
	for i in range(points.size()):
		var a := arcs[i]
		if a > s0 + 0.001 and a < s1 - 0.001:
			out_pts.append(points[i])
			out_arcs.append(a)
			out_passes.append(float(passes[i]))
	var tail := sample_at_arc(lane, s1)
	out_pts.append(tail["pos"] as Vector2)
	out_arcs.append(s1)
	out_passes.append(float(tail["pass_idx"]))
	return {"points": out_pts, "arcs": out_arcs, "passes": out_passes}
