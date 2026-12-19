extends RefCounted

## Drawing for the Climate Record Book's charts (preloaded; no class_name).
## Every function draws into `ci` over its whole size from ClimateStats data
## and takes the pointer's x (-1 = none) for a hover readout. Dark theme;
## warm = red, cold = blue, water = blue-cyan, snow = white.

const PAD_L := 46.0
const PAD_R := 10.0
const PAD_T := 8.0
const PAD_B := 20.0
const C_WARM := Color(0.94, 0.33, 0.24)
const C_COLD := Color(0.30, 0.55, 0.98)
const C_RAIN := Color(0.25, 0.62, 0.95)
const C_SNOW := Color(0.90, 0.95, 1.0)
const C_GRID := Color(1, 1, 1, 0.07)


static func _font() -> Font:
	return UITheme.font("regular", true)


static func temp_words(c: float, metric: bool, decimals: int = 1) -> String:
	var fmt := "%." + str(decimals) + "f %s"
	return fmt % [c, "°C"] if metric else fmt % [c * 1.8 + 32.0, "°F"]


static func delta_words(dc: float, metric: bool) -> String:
	return "%+.1f °C" % dc if metric else "%+.1f °F" % (dc * 1.8)


static func rain_words(mm: float, metric: bool) -> String:
	return "%.0f mm" % mm if metric else "%.1f in" % (mm / 25.4)


static func snow_words(cm: float, metric: bool) -> String:
	return "%.0f cm" % cm if metric else "%.1f in" % (cm / 2.54)


## Blue through near-white to red for t in -1..1 (after ColorBrewer RdBu, the
## palette of the "warming stripes").
static func diverging(t: float) -> Color:
	var stops := [Color(0.03, 0.19, 0.42), Color(0.13, 0.44, 0.71), Color(0.42, 0.68, 0.84),
		Color(0.87, 0.92, 0.97), Color(0.99, 0.73, 0.63), Color(0.94, 0.23, 0.17), Color(0.40, 0.0, 0.05)]
	var x := clampf((t + 1.0) * 0.5, 0.0, 1.0) * float(stops.size() - 1)
	var i := mini(int(x), stops.size() - 2)
	return (stops[i] as Color).lerp(stops[i + 1], x - float(i))


static func _plot(ci: Control) -> Rect2:
	return Rect2(PAD_L, PAD_T, maxf(ci.size.x - PAD_L - PAD_R, 10.0), maxf(ci.size.y - PAD_T - PAD_B, 10.0))


static func _tip(ci: Control, at: Vector2, lines: Array) -> void:
	var f := _font()
	var w := 0.0
	for l in lines:
		w = maxf(w, f.get_string_size(str(l), HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS).x)
	var box := Rect2(at + Vector2(10, 4), Vector2(w + 14.0, 16.0 * lines.size() + 8.0))
	if box.end.x > ci.size.x - 4.0:
		box.position.x = at.x - box.size.x - 10.0
	box.position.y = clampf(box.position.y, 2.0, maxf(ci.size.y - box.size.y - 2.0, 2.0))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(UITheme.C_BG, 0.94)
	sb.border_color = UITheme.C_BORDER
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	ci.draw_style_box(sb, box)
	for i in lines.size():
		ci.draw_string(f, box.position + Vector2(7, 15 + 16 * i), str(lines[i]), HORIZONTAL_ALIGNMENT_LEFT, -1,
			UITheme.FONT_XS, UITheme.C_TEXT if i == 0 else UITheme.C_TEXT_S)


static func _year_axis(ci: Control, plot: Rect2, rows: Array) -> void:
	var f := _font()
	var n := rows.size()
	for i in n:
		var y := int((rows[i] as Dictionary)["year"])
		if y % 10 == 0:
			var x := plot.position.x + (float(i) + 0.5) * plot.size.x / float(n)
			ci.draw_string(f, Vector2(x - 14.0, plot.end.y + 14.0), "%d" % y, HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, UITheme.C_TEXT_M)


static func _row_at(plot: Rect2, n: int, hx: float) -> int:
	if hx < plot.position.x or hx > plot.end.x or n <= 0:
		return -1
	return clampi(int((hx - plot.position.x) / plot.size.x * float(n)), 0, n - 1)


## One stripe a year coloured by how far its mean temperature stands from the
## 1961-1990 mean (else the whole record's), with the yearly values as a line
## and the trend as a dashed line.
static func draw_stripes(ci: Control, rows: Array, trend: Dictionary, base: float, hx: float, metric: bool) -> void:
	var plot := _plot(ci)
	var n := rows.size()
	if n == 0:
		return
	var f := _font()
	var lo := INF
	var hi := -INF
	var span := 0.5
	for r_v in rows:
		var r: Dictionary = r_v
		if not bool(r["complete"]):
			continue
		lo = minf(lo, float(r["tmean"]))
		hi = maxf(hi, float(r["tmean"]))
		span = maxf(span, absf(float(r["tmean"]) - base))
	if lo > hi:
		return
	var w := plot.size.x / float(n)
	var pts := PackedVector2Array()
	for i in n:
		var r2: Dictionary = rows[i]
		var x := plot.position.x + float(i) * w
		if bool(r2["complete"]):
			ci.draw_rect(Rect2(x, plot.position.y, w + 0.6, plot.size.y), diverging((float(r2["tmean"]) - base) / span))
			pts.append(Vector2(x + w * 0.5, plot.end.y - 6.0 - (plot.size.y - 12.0) * (float(r2["tmean"]) - lo) / maxf(hi - lo, 0.01)))
		else:
			ci.draw_rect(Rect2(x, plot.position.y, w + 0.6, plot.size.y), Color(1, 1, 1, 0.04))
	if pts.size() >= 2:
		ci.draw_polyline(pts, Color(0, 0, 0, 0.55), 3.0, true)
		ci.draw_polyline(pts, Color(1, 1, 1, 0.92), 1.5, true)
	if bool(trend.get("ok", false)):
		var ya := plot.end.y - 6.0 - (plot.size.y - 12.0) * (float(trend["first"]) - lo) / maxf(hi - lo, 0.01)
		var yb := plot.end.y - 6.0 - (plot.size.y - 12.0) * (float(trend["last"]) - lo) / maxf(hi - lo, 0.01)
		ci.draw_dashed_line(Vector2(plot.position.x, ya), Vector2(plot.end.x, yb), Color(1, 0.9, 0.3, 0.95), 2.0, 7.0)
	ci.draw_string(f, Vector2(2, plot.position.y + 10.0), temp_words(hi, metric), HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, UITheme.C_TEXT_M)
	ci.draw_string(f, Vector2(2, plot.end.y - 2.0), temp_words(lo, metric), HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, UITheme.C_TEXT_M)
	_year_axis(ci, plot, rows)
	var hi_i := _row_at(plot, n, hx)
	if hi_i >= 0:
		var r3: Dictionary = rows[hi_i]
		var x3 := plot.position.x + (float(hi_i) + 0.5) * w
		ci.draw_line(Vector2(x3, plot.position.y), Vector2(x3, plot.end.y), Color(1, 1, 1, 0.9), 1.0)
		var lines := ["%d" % int(r3["year"])]
		if bool(r3["complete"]):
			lines.append("Mean %s (%s)" % [temp_words(float(r3["tmean"]), metric), delta_words(float(r3["tmean"]) - base, metric)])
			lines.append("Hottest %s · coldest %s" % [temp_words(float(r3["hottest"]), metric, 0), temp_words(float(r3["coldest"]), metric, 0)])
		else:
			lines.append("Part of a year (%d days)" % int(r3["n"]))
		_tip(ci, Vector2(x3, plot.position.y + 6.0), lines)


## Rain and snow each year: a bar of the year's precipitation with the part
## that fell as snow (as water) in white, and the long-term mean as a line.
static func draw_precip(ci: Control, rows: Array, mean_mm: float, hx: float, metric: bool) -> void:
	var plot := _plot(ci)
	var n := rows.size()
	if n == 0:
		return
	var f := _font()
	var top := 1.0
	for r_v in rows:
		top = maxf(top, float((r_v as Dictionary)["precip"]))
	var w := plot.size.x / float(n)
	for g in 3:
		var gy := plot.end.y - plot.size.y * float(g + 1) / 3.0
		ci.draw_line(Vector2(plot.position.x, gy), Vector2(plot.end.x, gy), C_GRID, 1.0)
	for i in n:
		var r: Dictionary = rows[i]
		var x := plot.position.x + float(i) * w
		var h := plot.size.y * float(r["precip"]) / top
		var col := C_RAIN if bool(r["complete"]) else Color(C_RAIN, 0.4)
		ci.draw_rect(Rect2(x + 1.0, plot.end.y - h, maxf(w - 2.0, 1.0), h), col)
		var sh := plot.size.y * minf(float(r["snow"]) / 0.7, float(r["precip"])) / top   # Open-Meteo counts 0.7 cm of snow per mm of water
		if sh > 0.5:
			ci.draw_rect(Rect2(x + 1.0, plot.end.y - sh, maxf(w - 2.0, 1.0), sh), Color(C_SNOW, 0.85 if bool(r["complete"]) else 0.4))
	if is_finite(mean_mm):
		var my := plot.end.y - plot.size.y * mean_mm / top
		ci.draw_dashed_line(Vector2(plot.position.x, my), Vector2(plot.end.x, my), Color(1, 1, 1, 0.6), 1.0, 5.0)
	ci.draw_string(f, Vector2(2, plot.position.y + 10.0), rain_words(top, metric), HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, UITheme.C_TEXT_M)
	_year_axis(ci, plot, rows)
	var hi_i := _row_at(plot, n, hx)
	if hi_i >= 0:
		var r3: Dictionary = rows[hi_i]
		var x3 := plot.position.x + (float(hi_i) + 0.5) * w
		ci.draw_line(Vector2(x3, plot.position.y), Vector2(x3, plot.end.y), Color(1, 1, 1, 0.7), 1.0)
		var lines := ["%d%s" % [int(r3["year"]), "" if bool(r3["complete"]) else " (so far)"],
			"Rain and snow %s on %d wet days" % [rain_words(float(r3["precip"]), metric), int(r3["wet_days"])]]
		if float(r3["snow"]) >= 0.5:
			lines.append("Snowfall %s" % snow_words(float(r3["snow"]), metric))
		lines.append("Wettest day %s" % rain_words(float(r3["max_precip"]), metric))
		_tip(ci, Vector2(x3, plot.position.y + 6.0), lines)


## Hot days (up) and frost days (down) each year.
static func draw_day_counts(ci: Control, rows: Array, hx: float, hot_c: float, metric: bool) -> void:
	var plot := _plot(ci)
	var n := rows.size()
	if n == 0:
		return
	var f := _font()
	var top_hot := 1.0
	var top_frost := 1.0
	for r_v in rows:
		top_hot = maxf(top_hot, float((r_v as Dictionary)["hot_days"]))
		top_frost = maxf(top_frost, float((r_v as Dictionary)["frost_days"]))
	var share := clampf(top_hot / (top_hot + top_frost), 0.25, 0.75)
	var base_y := plot.position.y + plot.size.y * share
	var w := plot.size.x / float(n)
	for i in n:
		var r: Dictionary = rows[i]
		var x := plot.position.x + float(i) * w
		var a := 1.0 if bool(r["complete"]) else 0.4
		var hh := (base_y - plot.position.y) * float(r["hot_days"]) / top_hot
		ci.draw_rect(Rect2(x + 1.0, base_y - hh, maxf(w - 2.0, 1.0), hh), Color(C_WARM, a))
		var fh := (plot.end.y - base_y) * float(r["frost_days"]) / top_frost
		ci.draw_rect(Rect2(x + 1.0, base_y, maxf(w - 2.0, 1.0), fh), Color(C_COLD, a))
	ci.draw_line(Vector2(plot.position.x, base_y), Vector2(plot.end.x, base_y), Color(1, 1, 1, 0.35), 1.0)
	ci.draw_string(f, Vector2(2, plot.position.y + 10.0), "%d" % int(top_hot), HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, C_WARM)
	ci.draw_string(f, Vector2(2, plot.end.y - 2.0), "%d" % int(top_frost), HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, C_COLD)
	_year_axis(ci, plot, rows)
	var hi_i := _row_at(plot, n, hx)
	if hi_i >= 0:
		var r3: Dictionary = rows[hi_i]
		var x3 := plot.position.x + (float(hi_i) + 0.5) * w
		ci.draw_line(Vector2(x3, plot.position.y), Vector2(x3, plot.end.y), Color(1, 1, 1, 0.7), 1.0)
		_tip(ci, Vector2(x3, plot.position.y + 6.0), ["%d%s" % [int(r3["year"]), "" if bool(r3["complete"]) else " (so far)"],
			"%d days at %s or more" % [int(r3["hot_days"]), temp_words(hot_c, metric, 0)],
			"%d nights of frost" % int(r3["frost_days"])])


## The typical year: for each month the band from the mean daily low to the
## mean daily high, the record high and low as whiskers, and rain as bars.
static func draw_normals(ci: Control, nm: Dictionary, hx: float, metric: bool) -> void:
	var plot := _plot(ci)
	var hi: Array = nm.get("tmax", [])
	var lo: Array = nm.get("tmin", [])
	if hi.size() < 12:
		return
	var f := _font()
	var rhi: Array = nm["rec_hi"]
	var rlo: Array = nm["rec_lo"]
	var pr: Array = nm["precip"]
	var sn: Array = nm["snow"]
	var t0 := INF
	var t1 := -INF
	var ptop := 1.0
	for m in 12:
		if is_finite(float(rlo[m])): t0 = minf(t0, float(rlo[m]))
		if is_finite(float(rhi[m])): t1 = maxf(t1, float(rhi[m]))
		if is_finite(float(pr[m])): ptop = maxf(ptop, float(pr[m]))
	if t0 > t1:
		return
	var w := plot.size.x / 12.0
	var ty := func(c: float) -> float: return plot.end.y - plot.size.y * (c - t0) / maxf(t1 - t0, 0.1)
	if t0 < 0.0 and t1 > 0.0:
		var zy: float = ty.call(0.0)
		ci.draw_dashed_line(Vector2(plot.position.x, zy), Vector2(plot.end.x, zy), Color(C_COLD, 0.6), 1.0, 4.0)
	for m in 12:
		var x := plot.position.x + float(m) * w
		if is_finite(float(pr[m])):
			var ph := plot.size.y * 0.45 * float(pr[m]) / ptop
			ci.draw_rect(Rect2(x + w * 0.12, plot.end.y - ph, w * 0.76, ph), Color(C_RAIN, 0.28))
		if not is_finite(float(hi[m])):
			continue
		var cx := x + w * 0.5
		ci.draw_line(Vector2(cx, ty.call(float(rhi[m]))), Vector2(cx, ty.call(float(rlo[m]))), Color(1, 1, 1, 0.28), 1.0)
		ci.draw_line(Vector2(cx - 5, ty.call(float(rhi[m]))), Vector2(cx + 5, ty.call(float(rhi[m]))), Color(C_WARM, 0.9), 2.0)
		ci.draw_line(Vector2(cx - 5, ty.call(float(rlo[m]))), Vector2(cx + 5, ty.call(float(rlo[m]))), Color(C_COLD, 0.9), 2.0)
		var y_hi: float = ty.call(float(hi[m]))
		var y_lo: float = ty.call(float(lo[m]))
		var steps := 10
		for k in steps:
			var a := float(k) / float(steps)
			ci.draw_rect(Rect2(cx - w * 0.22, lerpf(y_hi, y_lo, a), w * 0.44, (y_lo - y_hi) / float(steps) + 0.6), C_WARM.lerp(C_COLD, a))
		ci.draw_string(f, Vector2(cx - 10.0, plot.end.y + 14.0), ClimateStats.MONTHS[m], HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, UITheme.C_TEXT_M)
	ci.draw_string(f, Vector2(2, plot.position.y + 10.0), temp_words(t1, metric, 0), HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, UITheme.C_TEXT_M)
	ci.draw_string(f, Vector2(2, plot.end.y - 2.0), temp_words(t0, metric, 0), HORIZONTAL_ALIGNMENT_LEFT, -1, UITheme.FONT_XS, UITheme.C_TEXT_M)
	if hx >= plot.position.x and hx <= plot.end.x:
		var m2 := clampi(int((hx - plot.position.x) / w), 0, 11)
		if is_finite(float(hi[m2])):
			var lines := [ClimateStats.MONTHS[m2],
				"Days %s, nights %s" % [temp_words(float(hi[m2]), metric, 0), temp_words(float(lo[m2]), metric, 0)],
				"Record %s and %s" % [temp_words(float(rhi[m2]), metric, 0), temp_words(float(rlo[m2]), metric, 0)],
				"Rain and snow %s" % rain_words(float(pr[m2]), metric)]
			if is_finite(float(sn[m2])) and float(sn[m2]) >= 0.5:
				lines.append("Snowfall %s" % snow_words(float(sn[m2]), metric))
			_tip(ci, Vector2(plot.position.x + (float(m2) + 0.5) * w, plot.position.y + 6.0), lines)
