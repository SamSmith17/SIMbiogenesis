class_name SiteFilmCanvas
extends Control
## The words, dials and diagrams of the site report film, drawn over the world's picture.
## Everything is a pure function of `s` (the frame) and `d` (what was worked out before
## filming), in a 1920 x 1080 page scaled to the video. Text is never smaller than 22 page
## units: it is made to be read from a sofa.

const W := 1920.0
const H := 1080.0
const INK := Color(0.95, 0.97, 1.0)
const DIM := Color(0.72, 0.78, 0.86)
const FAINT := Color(0.52, 0.59, 0.70)
const CYAN := Color(0.25, 0.86, 0.96)
const AMBER := Color(1.0, 0.72, 0.25)
const RED := Color(1.0, 0.38, 0.35)
const GREEN := Color(0.36, 0.90, 0.56)
const BLUE := Color(0.38, 0.66, 1.0)
const NIGHT := Color(0.025, 0.04, 0.085)
const MON := ["J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D"]

var s: Dictionary = {}       ## {id, t, dur, film_t, abs_h, cam, ...}
var d: Dictionary = {}       ## title, subtitle, closing, year, metric, rows, report, ratings, solar, backup ...
var _f := {}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for w: String in ["regular", "medium", "semibold"]:
		_f[w] = UITheme.font(w)
		_f[w + "#"] = UITheme.font(w, true)


func show_frame(state: Dictionary) -> void:
	s = state
	queue_redraw()


func _draw() -> void:
	if s.is_empty():
		return
	var k := size.y / H
	draw_set_transform(Vector2((size.x - W * k) * 0.5, 0.0), 0.0, Vector2(k, k))
	match str(s["id"]):
		"space": _space()
		"year": _year()
		"xray": _xray()
		"report": _report()
		"solar": _solar()
		"outage", "battery", "tandem": _backup()
		"end": _end()


# --- drawing kit ------------------------------------------------------------------------------

func _env(fade_in: float = 0.7, fade_out: float = 0.55) -> float:
	var t := float(s["t"])
	return SiteFilm.ramp(t, 0.15, 0.15 + fade_in) * (1.0 - SiteFilm.ramp(t, float(s["dur"]) - fade_out, float(s["dur"])))


func _a(c: Color, a: float) -> Color:
	return Color(c.r, c.g, c.b, c.a * clampf(a, 0.0, 1.0))


func _tw(txt: String, px: int, weight: String = "regular") -> float:
	return (_f[weight] as Font).get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x


## `p` is the baseline's left (align 0), middle (1) or right (2) end.
func _text(p: Vector2, txt: String, px: int, c: Color, weight: String = "regular", align: int = 0, shadow: bool = true) -> void:
	if c.a <= 0.003 or txt.is_empty():
		return
	var f: Font = _f[weight]
	var x := p.x
	if align > 0:
		x -= f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x * (0.5 if align == 1 else 1.0)
	if shadow:
		draw_string(f, Vector2(x, p.y + maxf(1.5, px * 0.035)), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, px, Color(0, 0, 0, 0.45 * c.a))
	draw_string(f, Vector2(x, p.y), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, px, c)


## Small capitals with air between the letters.
func _kicker(p: Vector2, txt: String, c: Color, px: int = 24) -> void:
	var x := p.x
	for ch in txt.to_upper():
		_text(Vector2(x, p.y), ch, px, c, "semibold")
		x += _tw(ch, px, "semibold") + px * 0.16


func _wrap(p: Vector2, txt: String, px: int, c: Color, width: float, weight: String = "regular") -> void:
	var line := ""
	var y := p.y
	for w in txt.split(" "):
		var tr := w if line == "" else line + " " + w
		if _tw(tr, px, weight) > width and line != "":
			_text(Vector2(p.x, y), line, px, c, weight)
			y += px * 1.38
			line = w
		else:
			line = tr
	_text(Vector2(p.x, y), line, px, c, weight)


func _round(r: Rect2, c: Color, rad: float = 14.0, border: Color = Color(0, 0, 0, 0), bw: float = 0.0) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = c
	sb.set_corner_radius_all(int(rad))
	sb.corner_detail = 8
	if bw > 0.0:
		sb.border_color = border
		sb.set_border_width_all(int(bw))
	draw_style_box(sb, r)


## A soft dark side for text to stand on. side: "l" "r" "b" "t".
func _shade(side: String, reach: float, a: float) -> void:
	var full := Color(NIGHT.r, NIGHT.g, NIGHT.b, a)
	var mid := Color(NIGHT.r, NIGHT.g, NIGHT.b, a * 0.82)
	var none := Color(NIGHT.r, NIGHT.g, NIGHT.b, 0.0)
	var cut := reach * 0.55
	match side:
		"l":
			_quad(Rect2(0, 0, cut, H), full, mid, mid, full)
			_quad(Rect2(cut, 0, reach - cut, H), mid, none, none, mid)
		"r":
			_quad(Rect2(W - cut, 0, cut, H), mid, full, full, mid)
			_quad(Rect2(W - reach, 0, reach - cut, H), none, mid, mid, none)
		"b":
			_quad(Rect2(0, H - cut, W, cut), mid, mid, full, full)
			_quad(Rect2(0, H - reach, W, reach - cut), none, none, mid, mid)
		"t":
			_quad(Rect2(0, 0, W, reach), full, full, none, none)


func _quad(r: Rect2, tl: Color, tr: Color, br: Color, bl: Color) -> void:
	draw_polygon(PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]),
		PackedColorArray([tl, tr, br, bl]))


func _arc(c: Vector2, r: float, a0: float, a1: float, col: Color, w: float) -> void:
	if absf(a1 - a0) > 0.002 and col.a > 0.003:
		draw_arc(c, r, a0, a1, maxi(8, int(absf(a1 - a0) * r * 0.14)), col, w, true)


func _line(pts: PackedVector2Array, col: Color, w: float) -> void:
	if pts.size() >= 2 and col.a > 0.003:
		draw_polyline(pts, col, w, true)


func _dot(p: Vector2, r: float, c: Color) -> void:
	draw_circle(p, r, c, true, -1.0, true)


func _glow(p: Vector2, r: float, c: Color) -> void:
	for i in 5:
		draw_circle(p, r * (1.0 - 0.17 * i), _a(c, 0.10), true, -1.0, true)


func _t(txt: String) -> String:
	return I18n.t(txt)


## Chapter heading in the top left: a small name over a title.
func _heading(kick: String, title: String, a: float, x: float = 96.0, y: float = 118.0) -> void:
	var slide := (1.0 - SiteFilm.ramp(float(s["t"]), 0.1, 1.0)) * 26.0
	draw_rect(Rect2(x, y - 58.0, 64.0 * SiteFilm.ramp(float(s["t"]), 0.1, 0.9), 5.0), _a(CYAN, a))
	_kicker(Vector2(x, y - 14.0), _t(kick), _a(CYAN, a))
	_text(Vector2(x + slide, y + 52.0), _t(title), 62, _a(INK, a), "semibold")


func _temp(c: float) -> String:
	return "%d°" % roundi(c if bool(d.get("metric", false)) else c * 1.8 + 32.0)


func _len(m: float) -> String:
	return "%s m" % UiText.thousands(roundi(m)) if bool(d.get("metric", false)) else "%s ft" % UiText.thousands(roundi(m * 3.28084))


func _fuel(l: float) -> String:
	return "%.0f L" % l if bool(d.get("metric", false)) else "%.0f gal" % (l / SiteFilmBackup.L_PER_GAL)


func _project(p: Vector3) -> Vector2:
	var cam: Camera3D = s.get("cam")
	if cam == null or cam.is_position_behind(p):
		return Vector2(-9999, -9999)
	var vp := cam.get_viewport().get_visible_rect().size
	return cam.unproject_position(p) / vp.y * H


# --- from space ---------------------------------------------------------------------------------

func _space() -> void:
	var t := float(s["t"])
	var near := float(s.get("zoom", 0.0))
	var a := SiteFilm.ramp(t, 0.8, 1.9) * (1.0 - SiteFilm.ramp(t, 5.0, 6.2))
	_shade("l", 1150.0, 0.72 * a)
	var x := 120.0
	draw_rect(Rect2(x, 430.0, 90.0 * SiteFilm.ramp(t, 0.8, 1.9), 6.0), _a(CYAN, a))
	_text(Vector2(x + (1.0 - SiteFilm.ramp(t, 0.8, 2.0)) * 30.0, 545.0), str(d["title"]), 104, _a(INK, a), "semibold")
	var sub := str(d["subtitle"])
	if sub == "":
		sub = _t("Land, sun, weather, wiring and backup power")
	_text(Vector2(x, 610.0), sub, 36, _a(DIM, a * SiteFilm.ramp(t, 1.5, 2.5)))
	# the one place on the map this film is about
	var pa := SiteFilm.ramp(t, 0.6, 1.4) * (1.0 - SiteFilm.ramp(near, 0.62, 0.80))
	if pa > 0.0:
		var c := Vector2(W, H) * 0.5
		for i in 3:
			var u := fposmod(t * 0.55 + float(i) / 3.0, 1.0)
			_arc(c, 8.0 + 62.0 * u, 0.0, TAU, _a(CYAN, pa * (1.0 - u) * 0.8), 3.0)
		_glow(c, 30.0, _a(CYAN, pa))
		_dot(c, 8.5, _a(Color.WHITE, pa))


# --- the year -------------------------------------------------------------------------------------

func _year() -> void:
	var a := _env()
	var u := clampf(float(s["t"]) / float(s["dur"]), 0.0, 1.0)
	var hod := fposmod(float(s["abs_h"]), 24.0)
	var date: Dictionary = s["date"]
	_shade("b", 420.0, 0.78 * a)
	_text(Vector2(96, 930), _t(SiteFilm.MONTHS[int(date["month"]) - 1]), 92, _a(INK, a), "semibold")
	_text(Vector2(100, 984), str(d["year"]), 38, _a(DIM, a), "medium#")
	# the 24 hour dial: noon up, midnight down
	var c := Vector2(1716, 884)
	var r := 92.0
	_dot(c, r + 16.0, _a(Color(NIGHT, 0.55), a))
	var up: Vector2 = s.get("daylight", Vector2(6, 18))
	for seg in 96:
		var h0 := float(seg) * 0.25
		var lit := SiteFilm.ramp(h0, up.x - 0.7, up.x + 0.5) * (1.0 - SiteFilm.ramp(h0, up.y - 0.5, up.y + 0.7))
		var ang := (h0 - 12.0) / 24.0 * TAU - PI * 0.5
		draw_arc(c, r, ang, ang + TAU / 96.0 * 1.05, 3, _a(Color(0.20, 0.27, 0.48).lerp(AMBER, lit), a), 15.0, true)
	var th := (hod - 12.0) / 24.0 * TAU - PI * 0.5
	var tip := c + Vector2(cos(th), sin(th)) * r
	var day := hod > up.x and hod < up.y
	_glow(tip, 34.0, _a(AMBER if day else BLUE, a * 1.4))
	_dot(tip, 13.0, _a(Color(1.0, 0.93, 0.7) if day else Color(0.82, 0.89, 1.0), a))
	_text(c + Vector2(0, 10), _clock(hod), 31, _a(INK, a), "semibold#", 1)
	_text(Vector2(1586, 906), _t("Day") if day else _t("Night"), 34, _a(AMBER if day else BLUE, a), "medium", 2)
	# the months
	var x0 := 100.0
	var x1 := 1500.0
	draw_line(Vector2(x0, 1026), Vector2(x1, 1026), _a(Color(1, 1, 1, 0.22), a), 4.0, true)
	draw_line(Vector2(x0, 1026), Vector2(lerpf(x0, x1, u), 1026), _a(CYAN, a), 4.0, true)
	for m in 12:
		_dot(Vector2(lerpf(x0, x1, float(m) / 12.0), 1026), 4.5, _a(CYAN if u >= float(m) / 12.0 else Color(1, 1, 1, 0.4), a))
	_dot(Vector2(lerpf(x0, x1, u), 1026), 9.0, _a(INK, a))
	var ia := SiteFilm.ramp(float(s["t"]), 0.3, 1.2) * (1.0 - SiteFilm.ramp(float(s["t"]), 6.0, 7.0))
	_shade("t", 260.0, 0.5 * ia)
	_heading("One year, one day", "Every season, every hour", ia)


func _clock(h: float) -> String:
	var hh := int(h)
	var mm := int((h - float(hh)) * 60.0)
	return "%d:%02d %s" % [12 if hh % 12 == 0 else hh % 12, mm, "AM" if hh < 12 else "PM"]


# --- inside the walls ------------------------------------------------------------------------------

func _xray() -> void:
	var t := float(s["t"])
	var a := _env()
	_shade("l", 880.0, 0.80 * a)
	_heading("X-ray view", "Inside the walls", a)
	_wrap(Vector2(98, 232), _t("How power, water, drains and gas can run through this house."), 30, _a(DIM, a), 560)
	var y := 380.0
	var rows: Array = d.get("runs", [])
	for i in rows.size():
		var r: Dictionary = rows[i]
		var at := float((s["starts"] as Array)[i])
		var g := SiteFilm.ramp(t, at, at + float(s["grow"]))
		var ra := a * SiteFilm.ramp(t, at - 0.1, at + 0.5)
		var col: Color = r["color"]
		_round(Rect2(96, y - 40, 9, 74), _a(col, ra), 4.0)
		_text(Vector2(126, y - 6), _t(str(r["words"])), 34, _a(INK, ra), "medium")
		_text(Vector2(126, y + 30), "%s  ·  %s" % [UiText.count(roundi(float(r["count"]) * g), "run"), _len(float(r["metres"]) * g)],
			26, _a(DIM, ra), "regular#")
		y += 104.0
	var st: Dictionary = d.get("run_stats", {})
	var fa := a * SiteFilm.ramp(t, float(s["dur"]) - 8.0, float(s["dur"]) - 7.0)
	if not st.is_empty():
		_text(Vector2(98, 930), "%s  ·  %s  ·  %s" % [UiText.count(int(st["circuits"]), "circuit"), UiText.count(int(st["outlets"]), "outlet"),
			UiText.count(int(st["lights"]), "light")], 30, _a(INK, fa), "medium#")
	_text(Vector2(98, 1010), _t("Estimated layout, worked out from the floor plan.") if bool(d.get("runs_estimated", true)) else "", 24, _a(FAINT, a))


# --- the report ---------------------------------------------------------------------------------------

func _report() -> void:
	var st := SiteFilm.report_step(float(s["t"]))
	var a := _env()
	var t := float(st["t"])
	var sa := a * SiteFilm.ramp(t, 0.0, 0.6) * (1.0 - SiteFilm.ramp(t, float(st["dur"]) - 0.5, float(st["dur"])))
	if int(st["i"]) == 0:
		sa = a * (1.0 - SiteFilm.ramp(t, float(st["dur"]) - 0.5, float(st["dur"])))
	if d.get("report") == null:
		return
	var rep: SiteReportData = d["report"]
	match str(st["id"]):
		"sun": _sun_paths(sa, t)
		"wind": _wind_streaks(sa, t, rep)
	_shade("r", 1180.0, 0.86 * a)
	var x := 1010.0
	match str(st["id"]):
		"ratings":
			_panel_head("Site report", "What this site offers", sa, x)
			_ratings(sa, t, x)
		"sun":
			_panel_head("Sun", "Light through the year", sa, x)
			_big(x, 300, "%s" % UiText.thousands(roundi(rep.solar_kwh_per_kwp)), _t("kWh a year from each kilowatt of panels"), AMBER, sa, t)
			var m := rep.solar_monthly_kwh_per_kwp
			_bars(Rect2(x, 480, 810, 400), m, AMBER, sa, t, "kWh")
			_text(Vector2(x, 1000), _t("The arcs show the sun's path at midsummer, the equinox and midwinter."), 24, _a(FAINT, sa))
		"climate":
			_panel_head("Weather", "Warmth and rain", sa, x)
			_climate(rep, sa, t, x)
		"wind":
			_panel_head("Wind", "Where it blows from", sa, x)
			_wind(rep, sa, t, x)


func _panel_head(k: String, title: String, a: float, x: float) -> void:
	_kicker(Vector2(x, 110), _t(k), _a(CYAN, a))
	_text(Vector2(x, 176), _t(title), 58, _a(INK, a), "semibold")


func _big(x: float, y: float, num: String, words: String, c: Color, a: float, t: float) -> void:
	var g := SiteFilm.ramp(t, 0.3, 1.2)
	_text(Vector2(x, y + 24), num, 104, _a(c, a * g), "semibold#")
	_text(Vector2(x + 4, y + 76), words, 30, _a(DIM, a * g))


func _bars(r: Rect2, v: PackedFloat32Array, c: Color, a: float, t: float, unit: String, from: float = 0.6) -> void:
	if v.size() < 12:
		return
	var top := 0.0
	for x in v:
		top = maxf(top, x)
	top = maxf(top, 1e-3)
	var w := r.size.x / 12.0
	var hi := v.find(_max(v))
	for m in 12:
		var g := SiteFilm.ramp(t, from + 0.08 * m, from + 0.08 * m + 0.8)
		var h := r.size.y * v[m] / top * g
		var bx := r.position.x + w * m + 8.0
		_round(Rect2(bx, r.end.y - h, w - 16.0, maxf(h, 3.0)), _a(c.darkened(0.12) if m != hi else c.lightened(0.15), a), minf(9.0, h * 0.5))
		_text(Vector2(bx + (w - 16.0) * 0.5, r.end.y + 38), MON[m], 25, _a(DIM, a), "medium", 1)
		if m == hi:
			_text(Vector2(bx + (w - 16.0) * 0.5, r.end.y - h - 14), "%s %s" % [UiText.thousands(roundi(v[m])), unit], 25, _a(INK, a * g), "medium#", 1)


func _max(v: PackedFloat32Array) -> float:
	var m := -1e9
	for x in v:
		m = maxf(m, x)
	return m


func _min(v: PackedFloat32Array) -> float:
	var m := 1e9
	for x in v:
		m = minf(m, x)
	return m


func _ratings(a: float, t: float, x: float) -> void:
	var rows: Array = d.get("ratings", [])
	var y := 246.0
	for i in rows.size():
		var r: Dictionary = rows[i]
		var g := SiteFilm.ramp(t, 0.5 + 0.35 * i, 1.7 + 0.35 * i)
		var ra := a * SiteFilm.ramp(t, 0.3 + 0.35 * i, 0.9 + 0.35 * i)
		var idx := int(r["rating"])
		var c := SitePotential.rating_color(idx)
		_round(Rect2(x, y, 814, 172), _a(Color(0.10, 0.14, 0.24, 0.82), ra), 18.0)
		var o := Vector2(x + 92, y + 90)
		_arc(o, 54.0, PI * 0.75, PI * 2.25, _a(Color(1, 1, 1, 0.14), ra), 13.0)
		_arc(o, 54.0, PI * 0.75, PI * 0.75 + PI * 1.5 * clampf(float(r["score"]), 0.02, 1.0) * g, _a(c, ra), 13.0)
		_icon(str(r["id"]), o, _a(INK, ra))
		_text(Vector2(x + 180, y + 62), _t(str(r["name"])), 40, _a(INK, ra), "semibold")
		_text(Vector2(x + 780, y + 62), _t(str(r["word"])), 38, _a(c, ra), "semibold", 2)
		_wrap(Vector2(x + 180, y + 98), str(r["line"]), 23, _a(DIM, ra), 612)
		y += 192.0
	_text(Vector2(x, 1048), _t("Rated for what a unit installed here would make."), 24, _a(FAINT, a))


func _icon(id: String, c: Vector2, col: Color) -> void:
	match id:
		"solar":
			_dot(c, 12.0, col)
			for i in 8:
				var v := Vector2.from_angle(TAU * i / 8.0)
				draw_line(c + v * 18.0, c + v * 27.0, col, 4.0, true)
		"wind":
			for i in 3:
				var y := c.y - 12.0 + 12.0 * i
				var w := 22.0 - 5.0 * absf(i - 1)
				draw_line(Vector2(c.x - 24, y), Vector2(c.x + w - 8, y), col, 4.0, true)
				_arc(Vector2(c.x + w - 8, y - 6), 6.0, -PI * 0.8, PI * 0.5, col, 4.0)
		"hydro":
			draw_colored_polygon(PackedVector2Array([c + Vector2(0, -28), c + Vector2(15, 0), c + Vector2(-15, 0)]), col)
			_dot(c + Vector2(0, 7), 17.0, col)
		"biomass":
			var l := PackedVector2Array()
			for i in 17:
				var u := float(i) / 16.0
				l.append(c + Vector2(lerpf(-20, 22, u), lerpf(20, -22, u)) + Vector2(-0.7, -0.7) * sin(u * PI) * 20.0)
			for i in 17:
				var u := 1.0 - float(i) / 16.0
				l.append(c + Vector2(lerpf(-20, 22, u), lerpf(20, -22, u)) + Vector2(0.7, 0.7) * sin(u * PI) * 20.0)
			l.remove_at(l.size() - 1)
			l.remove_at(17)
			draw_colored_polygon(l, col)


## The sun's way across the sky over the real site: three days, with the sun on each.
func _sun_paths(a: float, t: float) -> void:
	# the sun crosses once, at one pace, drawing its way behind it
	var g := clampf((t - 0.5) / (float(SiteFilm.report_step(float(s["t"]))["dur"]) - 1.3), 0.0, 1.0)
	var names := ["Midsummer", "Equinox", "Midwinter"]
	var cols := [Color(1.0, 0.80, 0.30), Color(1.0, 0.60, 0.32), Color(0.55, 0.75, 1.0)]
	for i in 3:
		var pts: PackedVector3Array = d.get("sun_paths", [PackedVector3Array(), PackedVector3Array(), PackedVector3Array()])[i]
		var x := g * float(pts.size() - 1)
		var n := int(x) + 1
		if pts.size() < 2 or g <= 0.0:
			continue
		var whole := PackedVector2Array()
		for k in pts.size():
			var w := _project(pts[k])
			if w.x > -5000.0:
				whole.append(w)
		_line(whole, _a(cols[i], a * 0.22 * SiteFilm.ramp(t, 0.2, 1.0)), 3.0)
		var line := PackedVector2Array()
		for k in n:
			var p := _project(pts[k])
			if p.x > -5000.0:
				line.append(p)
		var q := _project(pts[n - 1].lerp(pts[mini(n, pts.size() - 1)], x - float(n - 1)))
		if q.x > -5000.0:
			line.append(q)
		_line(line, _a(cols[i], a * 0.28), 12.0)
		_line(line, _a(cols[i], a), 4.5)
		if not line.is_empty():
			if q.x > -5000.0:
				_glow(q, 40.0, _a(cols[i], a * 1.5))
				_dot(q, 11.0, _a(Color(1, 0.97, 0.88), a))
			var top := whole[whole.size() / 2]
			_text(top + Vector2(0, -20), _t(names[i]), 25, _a(INK, a * SiteFilm.ramp(t, 0.6, 1.4)), "medium", 1)


func _climate(rep: SiteReportData, a: float, t: float, x: float) -> void:
	var hi := rep.temp_monthly_max_c
	var lo := rep.temp_monthly_min_c
	var mean := rep.temp_monthly_mean_c
	if hi.size() < 12 or lo.size() < 12:
		return
	var r := Rect2(x + 60, 262, 750, 300)
	var t0 := floorf(_min(lo) / 5.0) * 5.0
	var t1 := ceilf(_max(hi) / 5.0) * 5.0
	var g := SiteFilm.ramp(t, 0.4, 2.6)
	_text(Vector2(x, 226), _t("Temperature: the month's range and its average"), 27, _a(DIM, a))
	for k in 4:
		var tv := lerpf(t0, t1, float(k) / 3.0)
		var y := r.end.y - r.size.y * float(k) / 3.0
		draw_line(Vector2(r.position.x, y), Vector2(r.end.x, y), _a(Color(1, 1, 1, 0.13), a), 1.5, true)
		_text(Vector2(r.position.x - 14, y + 9), _temp(tv), 25, _a(FAINT, a), "regular#", 2)
	var fy := func(v: float) -> float: return r.end.y - r.size.y * (v - t0) / (t1 - t0)
	var w := r.size.x / 12.0
	var curve := PackedVector2Array()
	for m in 12:
		var mg := SiteFilm.ramp(g * 12.0, float(m), float(m) + 1.2)
		var cx := r.position.x + w * (float(m) + 0.5)
		var my: float = fy.call(mean[m])
		var y1: float = lerpf(my, fy.call(hi[m]), mg)
		var y2: float = lerpf(my, fy.call(lo[m]), mg)
		var c := BLUE.lerp(Color(1.0, 0.50, 0.32), clampf((mean[m] - 0.0) / 24.0, 0.0, 1.0))
		_round(Rect2(cx - 15, y1, 30, maxf(y2 - y1, 4.0)), _a(c, a * mg * 0.8), 14.0)
		if mg > 0.1:
			curve.append(Vector2(cx, my))
	_line(curve, _a(INK, a), 4.0)
	_text(Vector2(x, 650), _t("Rain and snow"), 27, _a(DIM, a))
	var met := bool(d.get("metric", false))
	var tot := rep.precip_annual_mm
	_text(Vector2(x + 814, 650), "%s %s" % ["%d mm" % roundi(tot) if met else "%.0f in" % (tot / 25.4), _t("a year")], 30, _a(BLUE, a), "semibold#", 2)
	var pr := PackedFloat32Array()
	for v in rep.precip_monthly_mm:
		pr.append(v if met else v / 25.4)
	_bars(Rect2(x + 60, 720, 750, 230), pr, BLUE, a, t, "mm" if met else "in", 1.4)


func _wind(rep: SiteReportData, a: float, t: float, x: float) -> void:
	var met := bool(d.get("metric", false))
	var c := Vector2(x + 400, 520)
	var rad := 250.0
	for i in 3:
		_arc(c, rad * float(i + 1) / 3.0, 0, TAU, _a(Color(1, 1, 1, 0.16), a), 2.0)
	for k in 4:
		var v := Vector2.from_angle(PI * 0.5 * k - PI * 0.5)
		_text(c + v * (rad + 34.0) + Vector2(0, 11), ["N", "E", "S", "W"][k], 30, _a(DIM, a), "semibold", 1)
	var f := rep.windrose_freq
	var sp := rep.windrose_mean_ms
	var top := maxf(_max(f), 1e-6)
	for i in f.size():
		var g := SiteFilm.ramp(t, 0.4 + 0.07 * i, 1.4 + 0.07 * i)
		var ang := TAU * float(i) / float(f.size()) - PI * 0.5
		var hw := PI / float(f.size()) * 0.82
		var rr := rad * sqrt(f[i] / top) * g
		var poly := PackedVector2Array([c])
		for k in 7:
			poly.append(c + Vector2.from_angle(ang + lerpf(-hw, hw, float(k) / 6.0)) * rr)
		if rr > 4.0:
			draw_colored_polygon(poly, _a(CYAN.darkened(0.45).lerp(GREEN, clampf((sp[i] - 1.0) / 5.0, 0.0, 1.0)), a * 0.9))
	var mph := rep.wind_mean_speed_ms * (3.6 if met else 2.23694)
	_text(Vector2(x, 912), "%.0f %s" % [mph, "km/h" if met else "mph"], 80, _a(GREEN, a), "semibold#")
	_text(Vector2(x + 4, 958), _t("average wind at 10 m"), 28, _a(DIM, a))
	_text(Vector2(x + 814, 912), "%s kWh" % UiText.thousands(roundi(rep.wind_ref_kwh_per_kw[1] if rep.wind_ref_kwh_per_kw.size() > 1 else 0.0)), 56, _a(INK, a), "semibold#", 2)
	_text(Vector2(x + 814, 958), _t("a year from a 1 kW turbine, 20 m up"), 28, _a(DIM, a), "regular", 2)


## Streaks over the ground, blowing the ways the year's wind really blows.
func _wind_streaks(a: float, t: float, rep: SiteReportData) -> void:
	var f := rep.windrose_freq
	if f.is_empty():
		return
	var at: Vector3 = d["look"]
	var ft := float(s["film_t"])
	for i in 90:
		var u := NpcHash.unit01("sitefilm_%d" % i, "dir")
		var acc := 0.0
		var sec := 0
		for k in f.size():
			acc += f[k]
			if u <= acc:
				sec = k
				break
		var from := TAU * float(sec) / float(f.size())
		var dir := -Vector3(sin(from), 0.0, -cos(from))
		var side := Vector3(-dir.z, 0.0, dir.x)
		var off := (NpcHash.unit01("sitefilm_%d" % i, "off") - 0.5) * 90.0
		var ph := fposmod(NpcHash.unit01("sitefilm_%d" % i, "ph") + ft * 0.16, 1.0)
		var p := at + side * off + dir * lerpf(-55.0, 55.0, ph) + Vector3(0, 3.0 + 7.0 * NpcHash.unit01("sitefilm_%d" % i, "y"), 0)
		var q0 := _project(p)
		var q1 := _project(p - dir * 7.0)
		if q0.x > -5000.0 and q1.x > -5000.0:
			var al := a * sin(ph * PI) * SiteFilm.ramp(t, 0.2, 1.2)
			draw_polyline_colors(PackedVector2Array([q1, q0]), PackedColorArray([_a(CYAN, 0.0), _a(Color(0.85, 1.0, 0.97), al * 0.85)]), 3.0, true)


# --- the sun and shade study ---------------------------------------------------------------------------

func _solar() -> void:
	var a := _env()
	var t := float(s["t"])
	var sol: Dictionary = d.get("solar", {})
	_shade("r", 900.0, 0.84 * a)
	_shade("b", 330.0, 0.72 * a)
	var x := 1240.0
	_kicker(Vector2(x, 110), _t("Sun and shade"), _a(CYAN, a))
	var total: bool = s.get("total", false)
	var ta := SiteFilm.ramp(t, float(s.get("total_at", 99.0)), float(s.get("total_at", 99.0)) + 0.8)
	var m := int(s.get("month", 1))
	var means: PackedFloat32Array = sol.get("means", PackedFloat32Array())
	if not total:
		_text(Vector2(x, 190), _t(SiteFilm.MONTHS[m - 1]), 84, _a(INK, a), "semibold")
		_wrap(Vector2(x, 250), _t("Where the light lands, with the real shadows of the house, trees and hills."), 28, _a(DIM, a), 570)
	else:
		_text(Vector2(x, 184), _t("The whole year"), 74, _a(INK, a * ta), "semibold")
		_wrap(Vector2(x, 240), _t("The brightest places here for solar panels:"), 28, _a(DIM, a * ta), 570)
	# the strip: each month's light, filled as it is worked out
	var x0 := 96.0
	var w := 84.0
	var top := maxf(_max(means) if means.size() == 12 else 1.0, 1e-4)
	for i in 12:
		var on := total or i + 1 < m
		var g := 1.0 if on else (SiteFilm.ramp(t, float(s["month_t0"]), float(s["month_t0"]) + 0.6) if i + 1 == m else 0.0)
		var r := Rect2(x0 + w * i, 900, w - 10.0, 84)
		_round(r, _a(Color(1, 1, 1, 0.08), a), 10.0)
		if means.size() == 12 and g > 0.0:
			var c := SolarAccessResult.ramp_color("heat", means[i] / top)
			var h := maxf(r.size.y * means[i] / top * g, 8.0)
			_round(Rect2(r.position.x, r.end.y - h, r.size.x, h), _a(c, a), minf(10.0, h * 0.5))
		_text(Vector2(r.position.x + r.size.x * 0.5, 1022), MON[i], 26, _a(INK if i + 1 == m and not total else DIM, a), "semibold", 1)
	_text(Vector2(x0, 876), _t("Light on the ground and roofs, month by month"), 26, _a(DIM, a))
	# the scale
	var sr := Rect2(x, 960, 560, 20)
	var scale_a := a if not total else a * ta
	for k in 80:
		draw_rect(Rect2(sr.position.x + sr.size.x * k / 80.0, sr.position.y, sr.size.x / 80.0 + 1.0, sr.size.y), _a(SolarAccessResult.ramp_color("heat", float(k) / 79.0), scale_a))
	var mx := float(sol.get("year_top", 0.0)) if total else float(sol.get("day_top", 0.0))
	_text(Vector2(x, 940), _t("Sunlight a year") if total else _t("Sunlight a day"), 26, _a(DIM, scale_a))
	_text(Vector2(x, 1016), "0", 26, _a(DIM, scale_a), "regular#")
	_text(Vector2(sr.end.x, 1016), ("%s+ kWh/m²" % UiText.thousands(roundi(mx))) if total else ("%.1f+ kWh/m²" % mx), 26, _a(DIM, scale_a), "regular#", 2)
	if not total:
		return
	var places: Array = sol.get("places", [])
	var y := 330.0
	for i in places.size():
		var p: Dictionary = places[i]
		var at := float(s["total_at"]) + 1.4 + 0.8 * i
		var pa := a * SiteFilm.ramp(t, at, at + 0.6)
		_round(Rect2(x, y, 580, 112), _a(Color(0.10, 0.14, 0.24, 0.84), pa), 16.0)
		_dot(Vector2(x + 58, y + 56), 31.0, _a(AMBER, pa))
		_text(Vector2(x + 58, y + 69), str(i + 1), 38, _a(NIGHT, pa), "semibold#", 1, false)
		_text(Vector2(x + 112, y + 50), "%s kWh/m²" % UiText.thousands(roundi(float(p["energy"]))), 34, _a(INK, pa), "semibold#")
		_text(Vector2(x + 112, y + 88), "%s, %d%% %s" % [_t("On the roof") if bool(p["roof"]) else _t("On the ground"), roundi(float(p["access"]) * 100.0),
			_t("of open sunlight")], 26, _a(DIM, pa))
		y += 128.0
		var q := _project(p["pos"])
		if q.x > -5000.0:
			var up := q + Vector2(0, -92.0)
			draw_line(q, up, _a(INK, pa), 3.0, true)
			_glow(up, 48.0, _a(AMBER, pa))
			_dot(up, 26.0, _a(AMBER, pa))
			_text(up + Vector2(0, 11), str(i + 1), 32, _a(NIGHT, pa), "semibold#", 1, false)
	if places.is_empty():
		_wrap(Vector2(x, 380), _t("No open patch here is big enough and bright enough for a row of panels."), 30, _a(INK, a * ta), 560)


# --- the power cut -----------------------------------------------------------------------------------------

func _backup() -> void:
	var id := str(s["id"])
	var kind: String = {"outage": "none", "battery": "battery", "tandem": "tandem"}[id]
	var a := _env()
	var t := float(s["t"])
	var h := float(s["run_h"])
	var b: Dictionary = d["backup"]
	var r: Dictionary = b[kind]
	var up := SiteFilmBackup.grid_up(h)
	var lit := SiteFilmBackup.flag(r["on"], h)
	var genr := SiteFilmBackup.flag(r["gen"], h)
	_shade("r", 1230.0, 0.88 * a)
	_shade("b", 560.0, 0.84 * a)
	_shade("t", 420.0, 0.85 * a)
	var heads := {"none": ["A winter power cut", "No backup"], "battery": ["Backup power", "A battery on its own"],
		"tandem": ["Backup power", "Battery and generator together"]}
	_heading(heads[kind][0], heads[kind][1], a)
	# time since the cut
	var since := h - SiteFilmBackup.OUT_FROM
	var words := _t("The grid is on") if up else "%s %d, %s" % [_t("Day"), 1 + int(since / 24.0), _clock(fposmod(SiteFilmBackup.START_HOD + h, 24.0))]
	_text(Vector2(98, 226), words, 34, _a(DIM if up else RED, a), "medium#")
	_wiring(kind, h, up, lit, genr, r, a)
	_thermo(r, h, lit, a)
	_temp_chart(kind, b, h, a)
	# what it took
	var ea := a * SiteFilm.ramp(t, float(s["dur"]) - 5.2, float(s["dur"]) - 4.4)
	var y := 716.0
	var x := 1010.0
	match kind:
		"none":
			_wrap(Vector2(x, y), "%s %s %s" % [_t("After three days with no heat it is"), _temp(SiteFilmBackup.at(r["temp"], h)), _t("inside.")], 40, _a(RED, ea), 800, "semibold")
		"battery":
			var kept := clampf(h - SiteFilmBackup.OUT_FROM, 0.0, float(r["heat_h"]))
			var early := a * (1.0 - SiteFilm.ramp(t, float(s["dur"]) - 5.6, float(s["dur"]) - 5.2))
			_stat(Vector2(x, y), "%d%%" % roundi(SiteFilmBackup.at(r["soc"], h) / float(r["cap_kwh"]) * 100.0), _t("battery left"), GREEN if lit else RED, early)
			_stat(Vector2(x + 290, y), "%d h" % roundi(kept), _t("of heat so far"), AMBER, early)
			_wrap(Vector2(x, y), "%s %d %s %s %s" % [_t("The battery kept the heat on for"), roundi(float(r["heat_h"])), _t("hours. After three days it is"),
				_temp(SiteFilmBackup.at(r["temp"], h)), _t("inside.")], 38, _a(AMBER, ea), 810, "semibold")
		"tandem":
			if t < float(s["dur"]) - 5.2:
				_stat(Vector2(x, y), "%d h" % roundi(_sofar(r, h)), _t("generator running"), AMBER, a)
				_stat(Vector2(x + 290, y), _fuel(SiteFilmBackup.at(r["fuel_l"], h)), _t("gasoline"), AMBER, a)
				_stat(Vector2(x + 560, y), "%d%%" % roundi(SiteFilmBackup.at(r["soc"], h) / float(r["cap_kwh"]) * 100.0), _t("battery"), GREEN, a)
			else:
				_text(Vector2(x, y - 30), _t("Coldest it got inside"), 27, _a(DIM, ea))
				var three := [["none", "no backup", BLUE], ["battery", "battery alone", AMBER], ["tandem", "with a generator", GREEN]]
				for i in 3:
					var pa := ea * SiteFilm.ramp(t, float(s["dur"]) - 5.0 + 0.4 * i, float(s["dur"]) - 4.4 + 0.4 * i)
					_stat(Vector2(x + 285.0 * i, y + 34), _temp(float(b[three[i][0]]["min_c"])), _t(three[i][1]), three[i][2], pa)
	_text(Vector2(W - 96, 84), _t(str(d["backup_note"])), 22, _a(FAINT, a), "regular", 2)


func _sofar(r: Dictionary, h: float) -> float:
	var g: PackedByteArray = r["gen"]
	var dt := SiteFilmBackup.STEP_H * float(SiteFilmBackup.EVERY)
	var n := clampi(int(h / dt), 0, g.size())
	return float(g.slice(0, n).count(1)) * dt


func _stat(p: Vector2, num: String, words: String, c: Color, a: float) -> void:
	_text(p, num, 60, _a(c, a), "semibold#")
	_text(p + Vector2(2, 40), words, 27, _a(DIM, a))


## The one-line picture of who feeds the house, with the current moving along it.
func _wiring(kind: String, h: float, up: bool, lit: bool, genr: bool, r: Dictionary, a: float) -> void:
	var ox := 1010.0
	var grid := Vector2(ox + 85, 300)
	var sw := Vector2(ox + 400, 300)
	var house := Vector2(ox + 715, 300)
	var gen := Vector2(ox + 85, 545)
	var bat := Vector2(ox + 400, 545)
	var ga := a * SiteFilm.ramp(float(s["t"]), 0.6, 1.4)
	var on_bat := lit and not up
	# lines first
	if kind == "none":
		_wire([grid + Vector2(85, 0), house - Vector2(85, 0)], up, AMBER, ga)
	else:
		_wire([grid + Vector2(85, 0), sw - Vector2(85, 0)], up, AMBER, ga)
		_wire([sw + Vector2(85, 0), house - Vector2(85, 0)], lit, AMBER, ga)
		if kind == "tandem":
			_wire([gen + Vector2(85, 0), bat - Vector2(85, 0)], genr, AMBER, ga)
		_wire([bat - Vector2(0, 72), sw + Vector2(0, 72)], on_bat, GREEN, ga)
	_node(grid, _t("Grid"), "grid", up, RED if not up else AMBER, ga)
	_node(house, _t("House"), "house", lit, AMBER if lit else RED, ga)
	if kind == "none":
		return
	_node(sw, _t("Transfer switch"), "switch", lit, AMBER, ga, 0.0 if up else 1.0)
	if kind == "tandem":
		_node(gen, _t("Generator"), "generator", genr, AMBER, ga)
	_node(bat, _t("Battery"), "battery", up or lit, GREEN if up or lit else RED, ga, SiteFilmBackup.at(r["soc"], h) / float(r["cap_kwh"]))
	var say := ""
	if up:
		say = _t("Everything runs from the grid.")
	elif kind == "battery":
		say = _t("Silent: the battery carries the furnace, fridge, lights and internet.") if lit else _t("The battery is empty. The house goes cold.")
	else:
		say = _t("The generator fills the battery and carries the house.") if genr else _t("Silent: the battery carries the house, the generator is off.")
	_wrap(Vector2(ox + 520, 512), say, 28, _a(GREEN if kind == "tandem" and not genr and not up else INK, ga), 330, "medium")


func _wire(pts: Array, live: bool, c: Color, a: float) -> void:
	var p := PackedVector2Array(pts)
	_line(p, _a(Color(0.40, 0.46, 0.58) if not live else c, a * (0.55 if not live else 0.35)), 9.0 if live else 5.0)
	if not live:
		return
	_line(p, _a(c, a), 4.0)
	var total := 0.0
	for i in range(1, p.size()):
		total += p[i - 1].distance_to(p[i])
	var n := int(total / 46.0)
	for k in n + 1:
		var at := fposmod(float(k) * 46.0 + float(s["film_t"]) * 120.0, maxf(float(n + 1) * 46.0, 1.0))
		for i in range(1, p.size()):
			var l := p[i - 1].distance_to(p[i])
			if at <= l:
				_dot(p[i - 1].lerp(p[i], at / l), 7.0, _a(c.lightened(0.55), a))
				break
			at -= l


func _node(c: Vector2, words: String, icon: String, live: bool, col: Color, a: float, v: float = 0.0) -> void:
	var r := Rect2(c - Vector2(84, 72), Vector2(168, 144))
	if live:
		_round(r.grow(7), _a(Color(col, 0.16), a), 26.0)
	_round(r, _a(Color(0.085, 0.12, 0.21, 0.96), a), 20.0, _a(col if live or col == RED else Color(0.35, 0.41, 0.53), a), 3.0)
	var ink := _a(col.lightened(0.25) if live or col == RED else Color(0.55, 0.61, 0.72), a)
	var o := c + Vector2(0, -18)
	match icon:
		"grid":
			for q: Array in [[-24, 34, 0, -36], [24, 34, 0, -36], [-32, -14, 32, -14], [-22, -28, 22, -28], [-15, 8, 18, 22], [15, 8, -18, 22]]:
				draw_line(o + Vector2(q[0], q[1]), o + Vector2(q[2], q[3]), ink, 4.0, true)
			if not live:
				draw_line(o + Vector2(-36, 34), o + Vector2(36, -36), _a(RED, a), 7.0, true)
		"house":
			_line(PackedVector2Array([o + Vector2(-42, 0), o + Vector2(0, -36), o + Vector2(42, 0)]), ink, 5.0)
			_line(PackedVector2Array([o + Vector2(-30, -6), o + Vector2(-30, 34), o + Vector2(30, 34), o + Vector2(30, -6)]), ink, 5.0)
			_round(Rect2(o + Vector2(-12, 2), Vector2(24, 20)), _a(Color(1.0, 0.85, 0.45) if live else Color(0.18, 0.22, 0.32), a), 3.0)
			if live:
				_glow(o + Vector2(0, 12), 34.0, _a(AMBER, a))
		"switch":
			var p0 := o + Vector2(38, 0)
			var tgt := o + Vector2(-34, lerpf(-24, 24, v))
			_dot(o + Vector2(-38, -24), 7.0, ink)
			_dot(o + Vector2(-38, 24), 7.0, ink)
			_dot(p0, 7.0, ink)
			draw_line(p0, tgt, ink, 7.0, true)
		"generator":
			var j := Vector2(sin(float(s["film_t"]) * 70.0) * 1.6, 0) if live else Vector2.ZERO
			_round(Rect2(o + j + Vector2(-42, -22), Vector2(84, 46)), _a(Color(0, 0, 0, 0), 0), 9.0, ink, 5.0)
			_text(o + j + Vector2(0, 15), "G", 38, ink, "semibold", 1, false)
			draw_line(o + j + Vector2(-28, 34), o + j + Vector2(-18, 34), ink, 6.0, true)
			draw_line(o + j + Vector2(18, 34), o + j + Vector2(28, 34), ink, 6.0, true)
			if live:
				for i in 3:
					var u := fposmod(float(s["film_t"]) * 0.8 + float(i) / 3.0, 1.0)
					_dot(o + Vector2(46 + 22 * u, -22 - 24 * u), 4.0 + 7.0 * u, _a(Color(0.8, 0.85, 0.9, 0.45), a * (1.0 - u)))
		"battery":
			_round(Rect2(o + Vector2(-36, -26), Vector2(72, 58)), _a(Color(0, 0, 0, 0), 0), 9.0, ink, 5.0)
			_round(Rect2(o + Vector2(-12, -35), Vector2(24, 9)), ink, 3.0)
			var fh := 44.0 * clampf(v, 0.0, 1.0)
			_round(Rect2(o + Vector2(-29, 25 - fh), Vector2(58, fh)), _a(GREEN if v > 0.3 else AMBER, a), 4.0)
	_text(c + Vector2(0, 54), words, 23 if _tw(words, 23, "medium") < 150.0 else 20, _a(INK if live else DIM, a), "medium", 1, false)


func _thermo(r: Dictionary, h: float, lit: bool, a: float) -> void:
	var tc := SiteFilmBackup.at(r["temp"], h)
	var warm := clampf((tc - 4.0) / 16.0, 0.0, 1.0)
	var col := BLUE.lerp(Color(1.0, 0.62, 0.30), warm)
	_text(Vector2(92, 760), _temp(tc), 150, _a(col, a), "semibold#")
	_text(Vector2(98, 804), _t("inside the house"), 30, _a(DIM, a))
	var oc: PackedFloat32Array = d["backup"]["out_c"]
	var x := 420.0
	_text(Vector2(x, 736), _temp(HouseOutageTest.outdoor_at(oc, h)), 60, _a(DIM, a), "medium#")
	_text(Vector2(x + 2, 804), _t("outside"), 30, _a(DIM, a))
	_text(Vector2(x + 170, 736), _t("Heat on") if lit else _t("No heat"), 44, _a(GREEN if lit else RED, a), "semibold")


func _temp_chart(kind: String, b: Dictionary, h: float, a: float) -> void:
	var r := Rect2(160, 850, 1664, 150) if kind == "none" else Rect2(160, 838, 1664, 74)
	if kind != "none":
		_charge_chart(b[kind], h, a, Rect2(160, 928, 1664, 78))
	var lo := -5.0
	var hi := 23.0
	for v: float in b["none"]["temp"]:
		lo = minf(lo, v - 1.0)
	var fy := func(v: float) -> float: return r.end.y - r.size.y * (v - lo) / (hi - lo)
	var fx := func(x: float) -> float: return r.position.x + r.size.x * x / SiteFilmBackup.HOURS
	for v: float in ([0.0, 10.0, 20.0] if kind == "none" else [0.0, 20.0]):
		draw_line(Vector2(r.position.x, fy.call(v)), Vector2(r.end.x, fy.call(v)), _a(Color(1, 1, 1, 0.13), a), 1.5, true)
		_text(Vector2(r.position.x - 14, fy.call(v) + 8), _temp(v), 24, _a(FAINT, a), "regular#", 2)
	var x_out: float = fx.call(SiteFilmBackup.OUT_FROM)
	if h > SiteFilmBackup.OUT_FROM:
		draw_rect(Rect2(x_out, r.position.y - 6, float(fx.call(h)) - x_out, r.size.y + 6), _a(Color(RED, 0.10), a))
	draw_line(Vector2(x_out, r.position.y - 6), Vector2(x_out, r.end.y), _a(RED, a * 0.8), 2.0, true)
	for dn in 3:
		_text(Vector2(fx.call(SiteFilmBackup.OUT_FROM + 24.0 * dn + 12.0), 1036), "%s %d" % [_t("Day"), dn + 1], 24, _a(FAINT, a), "medium#", 1)
	if kind != "none":
		_curve(b["none"]["temp"], SiteFilmBackup.HOURS, fx, fy, _a(BLUE, a * 0.6), 3.0)
		_text(Vector2(r.end.x, float(fy.call(SiteFilmBackup.at(b["none"]["temp"], 77.0))) - 14), _t("no backup"), 24, _a(BLUE, a * 0.9), "medium", 2)
	var c := BLUE if kind == "none" else (AMBER if kind == "battery" else GREEN)
	var tip := _curve(b[kind]["temp"], h, fx, fy, _a(c, a), 5.0)
	_glow(tip, 24.0, _a(c, a))
	_dot(tip, 8.0, _a(INK, a))


## The battery's charge through the cut, the two levels the generator goes by, and when it runs.
func _charge_chart(r: Dictionary, h: float, a: float, box: Rect2) -> void:
	var fx := func(x: float) -> float: return box.position.x + box.size.x * x / SiteFilmBackup.HOURS
	var cap := float(r["cap_kwh"])
	var fy := func(v: float) -> float: return box.end.y - box.size.y * v / cap
	_round(box.grow(3.0), _a(Color(1, 1, 1, 0.045), a), 6.0)
	var g: PackedByteArray = r["gen"]
	var dt := SiteFilmBackup.STEP_H * float(SiteFilmBackup.EVERY)
	var paired := r.has("gen_h")
	if paired:
		for v: float in [SiteFilmBackup.START_AT, SiteFilmBackup.STOP_AT]:
			var y: float = fy.call(v * cap)
			var x := box.position.x
			while x < box.end.x:
				draw_line(Vector2(x, y), Vector2(minf(x + 10.0, box.end.x), y), _a(Color(AMBER, 0.55), a), 1.5, true)
				x += 20.0
			_text(Vector2(box.position.x - 14, y + 8), "%d%%" % roundi(v * 100.0), 22, _a(AMBER, a), "medium#", 2)
	else:
		_text(Vector2(box.position.x - 14, box.position.y + 10), "100%", 22, _a(FAINT, a), "regular#", 2)
		_text(Vector2(box.position.x - 14, box.end.y + 4), "0%", 22, _a(FAINT, a), "regular#", 2)
	var i := 0
	var n := mini(int(h / dt), g.size())
	while i < n:
		if g[i] == 0:
			i += 1
			continue
		var j := i
		while j < n and g[j] == 1:
			j += 1
		var x0: float = fx.call(float(i) * dt)
		draw_rect(Rect2(x0, box.position.y, maxf(float(fx.call(float(j) * dt)) - x0, 2.0), box.size.y), _a(Color(AMBER, 0.30), a))
		i = j
	var tip := _curve(r["soc"], h, fx, fy, _a(GREEN, a), 4.0, 470)
	_dot(tip, 7.0, _a(INK, a))
	_text(Vector2(box.position.x, box.end.y + 28), _t("Battery charge"), 21, _a(GREEN, a * 0.9), "medium")
	if paired:
		draw_rect(Rect2(box.position.x + 176, box.end.y + 13, 18, 16), _a(Color(AMBER, 0.5), a))
		_text(Vector2(box.position.x + 202, box.end.y + 28), _t("generator on"), 21, _a(DIM, a * 0.9), "medium")


func _curve(v: PackedFloat32Array, upto: float, fx: Callable, fy: Callable, c: Color, w: float, n: int = 160) -> Vector2:
	var p := PackedVector2Array()
	for i in n + 1:
		var h := SiteFilmBackup.HOURS * float(i) / float(n)
		if h > upto:
			break
		p.append(Vector2(fx.call(h), fy.call(SiteFilmBackup.at(v, h))))
	p.append(Vector2(fx.call(upto), fy.call(SiteFilmBackup.at(v, upto))))
	_line(p, c, w)
	return p[-1]


# --- the end -----------------------------------------------------------------------------------------------

func _end() -> void:
	var t := float(s["t"])
	var a := SiteFilm.ramp(t, 0.4, 1.4) * (1.0 - SiteFilm.ramp(t, float(s["dur"]) - 0.9, float(s["dur"]) - 0.1))
	draw_rect(Rect2(-400, 0, W + 800, H), Color(NIGHT, 0.66 * SiteFilm.ramp(t, 0.0, 1.0)))
	draw_rect(Rect2(W * 0.5 - 45, 440, 90, 6), _a(CYAN, a))
	var c := str(d["closing"])
	_text(Vector2(W * 0.5, 550), str(d["title"]) if c == "" else c, 92, _a(INK, a), "semibold", 1)
	_text(Vector2(W * 0.5, 620), _t("Made with SIMbiogenesis"), 34, _a(DIM, a), "regular", 1)
	_text(Vector2(W * 0.5, 1010), _t("Estimates for planning, not an engineering design."), 26, _a(FAINT, a), "regular", 1)
	draw_rect(Rect2(-400, 0, W + 800, H), Color(0, 0, 0, SiteFilm.ramp(t, float(s["dur"]) - 0.8, float(s["dur"]) - 0.05)))
