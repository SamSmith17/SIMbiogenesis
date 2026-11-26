extends RefCounted

## Network Designer device icons: a small front view of each NetLook shape
## (a switch with its row of jacks and lights, an access point puck with its
## light ring, a dish, a Starlink plate, a laptop) drawn with shading, so the
## diagram, the device palette and the device card show what the 3D studio
## shows. Static; draws on any CanvasItem in its own pixels.
##
##   draw(ci, rect, look, state, opts) — fits the device into `rect` keeping
##   its proportions. state: "ok" | "warn" | "error" | "off" lights the status
##   light. opts: {ports: n, poe: n, lit: n, outline: Color}.
##   aspect(look, size_mm) — the width:height the icon draws at.
##
## Preloaded (no class_name) by the diagram and the modal.

const OUTLINE := Color(0.0, 0.0, 0.0, 0.45)
const HOLE := Color(0.05, 0.055, 0.065)
const GLASS := Color(0.06, 0.08, 0.11)
const STEEL := Color(0.6, 0.63, 0.67)


static func aspect(look: Dictionary, size_mm: Array) -> float:
	var w := float(size_mm[0]) if size_mm.size() > 0 else 150.0
	var h := float(size_mm[1]) if size_mm.size() > 1 else 30.0
	match str(look.get("shape", "desk")):
		"desk", "flex", "ont", "brick", "modem":
			return clampf(w / maxf(h, 1.0), 2.2, 4.2)
		"rack":
			return 5.0
		"cube", "minipc", "cam_cube":
			return clampf(w / maxf(h, 1.0), 0.65, 2.2)
		"puck":
			return 2.6
		"tall_puck", "panel", "sector", "nas", "tower":
			return clampf(w / maxf(h, 1.0), 0.22, 0.75)
		"dish":
			return 0.92
		"starlink", "starlink_mini":
			return 1.35
		"laptop":
			return 1.25
		"tablet":
			return 0.72 if w < h else 1.38
		"board":
			return 2.4
		"camera":
			return 1.9
		"sbc":
			return 1.5
	return 2.0


static func draw(ci: CanvasItem, rect: Rect2, look: Dictionary, state: String = "ok", opts: Dictionary = {}) -> void:
	var a := aspect(look, opts.get("size_mm", [150, 30, 100]) as Array)
	var r := _fit(rect, a)
	var body: Color = look.get("body", Color(0.9, 0.9, 0.9))
	var face: Color = look.get("face", body.darkened(0.08))
	var trim: Color = look.get("trim", Color(0.2, 0.2, 0.22))
	var led := NetLook.led_for(look, state)
	var ports := int(opts.get("ports", 0))
	var poe := int(opts.get("poe", 0))
	var lit := int(opts.get("lit", ports))
	match str(look.get("shape", "desk")):
		"rack":
			_box(ci, r, body, 2.0)
			var ear := maxf(r.size.x * 0.03, 2.0)
			for x in [r.position.x, r.end.x - ear]:
				ci.draw_rect(Rect2(x, r.position.y, ear, r.size.y), trim)
				ci.draw_circle(Vector2(x + ear * 0.5, r.get_center().y), ear * 0.3, STEEL)
			var inner := r.grow_individual(-ear - 2.0, -2.0, -ear - 2.0, -2.0)
			ci.draw_rect(inner, face)
			var x0 := inner.position.x + 2.0
			if bool(look.get("screen", false)):
				var sr := Rect2(x0, inner.position.y + inner.size.y * 0.2, inner.size.x * 0.12, inner.size.y * 0.6)
				ci.draw_rect(sr, GLASS)
				ci.draw_rect(Rect2(sr.position.x + sr.size.x * 0.2, sr.get_center().y - 0.5, sr.size.x * 0.6, 1.5), led)
				x0 = sr.end.x + 3.0
			ci.draw_circle(Vector2(x0 + 1.5, inner.position.y + 3.0), maxf(1.0, inner.size.y * 0.08), led)
			var bays := int(look.get("bays", 0))
			var px_end := inner.end.x - 2.0
			for k in bays:
				var bw := inner.size.x * 0.13
				var bx := inner.end.x - 2.0 - (k + 1) * (bw + 2.0)
				ci.draw_rect(Rect2(bx, inner.position.y + 2.0, bw, inner.size.y - 4.0), face.darkened(0.25))
				px_end = bx - 3.0
			_ports(ci, Rect2(x0 + 6.0, inner.position.y, px_end - x0 - 6.0, inner.size.y), ports, poe, lit, 0.72)
		"cube", "minipc":
			var rad := minf(r.size.x, r.size.y) * 0.16
			_box(ci, r, body, rad)
			if bool(look.get("screen", false)):
				var sr2 := Rect2(r.position.x + r.size.x * 0.3, r.position.y + r.size.y * 0.2, r.size.x * 0.4, r.size.y * 0.32)
				_rr_fill(ci, sr2, 2.0, GLASS)
				ci.draw_rect(Rect2(sr2.position.x + sr2.size.x * 0.2, sr2.get_center().y - 0.75, sr2.size.x * 0.6, 1.5), led)
			if str(look.get("shape")) == "minipc":
				ci.draw_circle(Vector2(r.end.x - r.size.x * 0.15, r.position.y + r.size.y * 0.22), maxf(1.2, r.size.y * 0.06), led)
			else:
				ci.draw_rect(Rect2(r.position.x + r.size.x * 0.3, r.end.y - maxf(2.0, r.size.y * 0.06) - 1.5, r.size.x * 0.4, maxf(1.0, r.size.y * 0.03)), led)
			if ports > 0:
				_ports(ci, Rect2(r.position.x + r.size.x * 0.12, r.position.y + r.size.y * 0.55, r.size.x * 0.76, r.size.y * 0.3), ports, poe, lit, 0.8)
		"puck":
			var base := Rect2(r.position.x + r.size.x * 0.06, r.position.y + r.size.y * 0.55, r.size.x * 0.88, r.size.y * 0.35)
			var dome := Rect2(r.position.x, r.position.y + r.size.y * 0.1, r.size.x, r.size.y * 0.9)
			var pts := PackedVector2Array()
			for k in 25:
				var t := PI + PI * float(k) / 24.0
				pts.append(Vector2(dome.get_center().x + cos(t) * dome.size.x * 0.5, base.position.y + sin(t) * dome.size.y * 0.5))
			pts.append(Vector2(base.end.x, base.end.y))
			pts.append(Vector2(base.position.x, base.end.y))
			_grad_poly(ci, pts, body.lightened(0.08), body.darkened(0.12))
			ci.draw_polyline(_closed(pts), OUTLINE, 1.0, true)
			ci.draw_rect(Rect2(base.position.x + base.size.x * 0.25, base.end.y, base.size.x * 0.5, maxf(1.5, r.size.y * 0.07)), trim)
			if bool(look.get("led_ring", false)):
				var c := Vector2(dome.get_center().x, r.position.y + r.size.y * 0.2)
				ci.draw_arc(c, r.size.x * 0.1, 0.0, TAU, 20, led, maxf(1.5, r.size.y * 0.06), true)
			else:
				ci.draw_circle(Vector2(dome.get_center().x, r.position.y + r.size.y * 0.25), maxf(1.2, r.size.y * 0.05), led)
		"tall_puck":
			var rad2 := r.size.x * 0.5
			_box(ci, r, body, rad2)
			ci.draw_arc(Vector2(r.get_center().x, r.position.y + rad2 * 1.3), rad2 * 0.55, PI * 1.1, PI * 1.9, 10, led, maxf(1.5, rad2 * 0.18), true)
			ci.draw_circle(Vector2(r.get_center().x, r.position.y + r.size.y * 0.45), maxf(1.2, rad2 * 0.12), led)
			ci.draw_rect(Rect2(r.position.x + r.size.x * 0.15, r.end.y - 2.0, r.size.x * 0.7, 2.0), trim)
		"dish":
			var c2 := r.get_center() + Vector2(0, -r.size.y * 0.04)
			var rr := minf(r.size.x, r.size.y) * 0.46
			for k in 6:
				var f := 1.0 - float(k) / 6.0
				ci.draw_circle(c2, rr * f, body.darkened(0.04 + 0.05 * float(k)).lerp(body, 0.2 * f))
			ci.draw_arc(c2, rr, 0.0, TAU, 40, OUTLINE, 1.0, true)
			ci.draw_arc(c2, rr - 1.5, 0.0, TAU, 40, trim, 1.5, true)
			var feed := Rect2(c2 - Vector2(rr * 0.28, rr * 0.28), Vector2(rr * 0.56, rr * 0.56))
			_rr_fill(ci, feed, rr * 0.08, body.lightened(0.05))
			_rr_line(ci, feed, rr * 0.08, OUTLINE)
			ci.draw_circle(feed.position + Vector2(feed.size.x * 0.78, feed.size.y * 0.22), maxf(1.2, rr * 0.05), led)
		"panel", "sector", "nas", "tower":
			var rad3 := minf(r.size.x * 0.25, 4.0) if str(look.get("shape")) in ["panel", "sector"] else 2.0
			_box(ci, r, body, rad3)
			var inner2 := r.grow(-maxf(2.0, r.size.x * 0.1))
			match str(look.get("shape")):
				"panel", "sector":
					_rr_fill(ci, Rect2(inner2.position, Vector2(inner2.size.x, inner2.size.y * 0.78)), rad3 * 0.6, face)
					for k in 4:
						ci.draw_circle(Vector2(inner2.position.x + inner2.size.x * (0.2 + 0.2 * k), inner2.end.y - 2.5),
							maxf(1.0, r.size.x * 0.045), led if k < 3 else NetLook.LED_OFF)
				"nas":
					var bays2 := maxi(1, int(look.get("bays", 2)))
					var bw2 := inner2.size.x / float(bays2)
					for k in bays2:
						var br := Rect2(inner2.position.x + bw2 * k + 1.0, inner2.position.y, bw2 - 2.0, inner2.size.y * 0.8)
						ci.draw_rect(br, face.darkened(0.15))
						ci.draw_circle(Vector2(br.get_center().x, br.position.y + 3.0), maxf(1.0, bw2 * 0.08), led)
					ci.draw_circle(Vector2(inner2.get_center().x, inner2.end.y - 2.0), maxf(1.2, bw2 * 0.1), led)
				"tower":
					ci.draw_rect(inner2, face)
					for k in 7:
						var yy := inner2.position.y + inner2.size.y * (0.4 + 0.07 * k)
						ci.draw_line(Vector2(inner2.position.x + 2.0, yy), Vector2(inner2.end.x - 2.0, yy), body.darkened(0.4), 1.0)
					ci.draw_circle(Vector2(inner2.get_center().x, inner2.position.y + inner2.size.y * 0.12), maxf(1.5, inner2.size.x * 0.08), led)
		"starlink", "starlink_mini":
			var top := r.position.y + r.size.y * 0.05
			var bot := r.position.y + r.size.y * 0.62
			var skew := r.size.x * 0.1
			var plate := PackedVector2Array([Vector2(r.position.x + skew, top), Vector2(r.end.x - skew, top),
				Vector2(r.end.x, bot), Vector2(r.position.x, bot)])
			_grad_poly(ci, plate, body.lightened(0.06), body.darkened(0.12))
			ci.draw_polyline(_closed(plate), OUTLINE, 1.0, true)
			var mid := Vector2(r.get_center().x, bot)
			ci.draw_line(mid, Vector2(mid.x, r.end.y - 2.0), trim, maxf(2.0, r.size.x * 0.05))
			ci.draw_rect(Rect2(mid.x - r.size.x * 0.18, r.end.y - 3.0, r.size.x * 0.36, 3.0), trim)
			ci.draw_circle(Vector2(r.end.x - skew * 1.6, top + (bot - top) * 0.25), maxf(1.2, r.size.y * 0.035), led)
		"modem":
			var b2 := Rect2(r.position.x, r.position.y + r.size.y * 0.42, r.size.x, r.size.y * 0.58)
			var na := int(look.get("antennas", 2))
			for k in na:
				var ax := b2.position.x + b2.size.x * (0.15 + 0.7 * float(k) / maxf(float(na - 1), 1.0))
				var tilt := (-1.0 if ax < b2.get_center().x else 1.0) * r.size.y * 0.08
				ci.draw_line(Vector2(ax, b2.position.y), Vector2(ax + tilt, r.position.y), trim, maxf(2.0, r.size.x * 0.03), true)
				ci.draw_circle(Vector2(ax, b2.position.y), maxf(1.5, r.size.x * 0.025), trim)
			_box(ci, b2, body, 2.5)
			_front_strip(ci, b2, face, led, ports, poe, lit)
		"laptop":
			var scr := Rect2(r.position.x + r.size.x * 0.12, r.position.y, r.size.x * 0.76, r.size.y * 0.72)
			_rr_fill(ci, scr, 2.0, body.darkened(0.15))
			_rr_fill(ci, scr.grow(-maxf(1.5, scr.size.x * 0.04)), 1.0, Color(0.14, 0.26, 0.46))
			var basep := PackedVector2Array([Vector2(scr.position.x - r.size.x * 0.04, scr.end.y), Vector2(scr.end.x + r.size.x * 0.04, scr.end.y),
				Vector2(r.end.x, r.end.y), Vector2(r.position.x, r.end.y)])
			_grad_poly(ci, basep, body.lightened(0.05), body.darkened(0.15))
			ci.draw_polyline(_closed(basep), OUTLINE, 1.0, true)
		"tablet":
			_box(ci, r, body, minf(r.size.x, r.size.y) * 0.1)
			_rr_fill(ci, r.grow(-maxf(1.5, minf(r.size.x, r.size.y) * 0.07)), 1.5, Color(0.14, 0.26, 0.46))
		"board":
			var pcb := Rect2(r.position.x, r.position.y + r.size.y * 0.2, r.size.x, r.size.y * 0.6)
			_rr_fill(ci, pcb, 2.0, body)
			_rr_line(ci, pcb, 2.0, OUTLINE)
			ci.draw_rect(Rect2(pcb.position.x + pcb.size.x * 0.08, pcb.position.y + pcb.size.y * 0.18, pcb.size.x * 0.32, pcb.size.y * 0.64), STEEL)
			ci.draw_rect(Rect2(pcb.position.x + pcb.size.x * 0.5, pcb.position.y + pcb.size.y * 0.35, pcb.size.x * 0.12, pcb.size.y * 0.3), HOLE)
			for k in 8:
				ci.draw_rect(Rect2(pcb.position.x + pcb.size.x * (0.06 + 0.11 * k), pcb.end.y, 1.5, r.size.y * 0.12), Color(0.85, 0.72, 0.3))
			ci.draw_circle(Vector2(pcb.end.x - pcb.size.x * 0.1, pcb.position.y + pcb.size.y * 0.25), maxf(1.0, pcb.size.y * 0.08), led)
			if ports > 0:
				ci.draw_rect(Rect2(pcb.end.x - pcb.size.x * 0.24, pcb.position.y - r.size.y * 0.1, pcb.size.x * 0.2, pcb.size.y * 0.75), STEEL.darkened(0.2))
		"camera":
			var bar := Rect2(r.position.x, r.position.y + r.size.y * 0.2, r.size.x * 0.88, r.size.y * 0.55)
			_box(ci, bar, body, bar.size.y * 0.45)
			ci.draw_rect(Rect2(bar.position.x - 1.0, bar.position.y - 2.0, bar.size.x * 1.05, 2.5), body.darkened(0.1))
			var lc := Vector2(bar.end.x, bar.get_center().y)
			ci.draw_circle(lc, bar.size.y * 0.45, trim)
			ci.draw_circle(lc, bar.size.y * 0.25, GLASS)
			ci.draw_circle(lc + Vector2(-bar.size.y * 0.08, -bar.size.y * 0.08), bar.size.y * 0.06, Color(1, 1, 1, 0.5))
			ci.draw_rect(Rect2(bar.get_center().x - 2.0, bar.end.y, 4.0, r.end.y - bar.end.y), body.darkened(0.15))
			ci.draw_circle(Vector2(bar.position.x + bar.size.x * 0.2, bar.get_center().y), maxf(1.0, bar.size.y * 0.08), led)
		"cam_cube":
			_box(ci, r, body, minf(r.size.x, r.size.y) * 0.22)
			var lc2 := r.get_center() + Vector2(0, -r.size.y * 0.05)
			ci.draw_circle(lc2, minf(r.size.x, r.size.y) * 0.25, trim)
			ci.draw_circle(lc2, minf(r.size.x, r.size.y) * 0.14, GLASS)
			ci.draw_circle(Vector2(r.get_center().x, r.end.y - r.size.y * 0.15), maxf(1.0, r.size.y * 0.05), led)
		"sbc":
			_box(ci, Rect2(r.position.x, r.position.y + r.size.y * 0.35, r.size.x, r.size.y * 0.65), body, 2.0)
			_box(ci, Rect2(r.position.x, r.position.y, r.size.x, r.size.y * 0.38), Color(0.94, 0.94, 0.93), 2.0)
			ci.draw_circle(Vector2(r.position.x + r.size.x * 0.12, r.position.y + r.size.y * 0.6), maxf(1.0, r.size.y * 0.06), led)
			if ports > 0:
				_ports(ci, Rect2(r.position.x + r.size.x * 0.4, r.position.y + r.size.y * 0.45, r.size.x * 0.5, r.size.y * 0.45), ports, poe, lit, 0.8)
		"brick":
			_box(ci, r, Color(0.12, 0.12, 0.13), 3.0)
			ci.draw_circle(Vector2(r.end.x - r.size.x * 0.12, r.position.y + r.size.y * 0.3), maxf(1.2, r.size.y * 0.08), led)
			if ports > 0:
				_ports(ci, Rect2(r.position.x + r.size.x * 0.1, r.position.y + r.size.y * 0.35, r.size.x * 0.6, r.size.y * 0.5), ports, poe, lit, 0.8)
		_:
			# desk / flex / ont: a wide box with its front strip.
			_box(ci, r, body, minf(3.0, r.size.y * 0.18))
			if str(look.get("shape")) == "flex":
				ci.draw_rect(Rect2(r.position.x - 1.0, r.position.y, r.size.x + 2.0, maxf(1.5, r.size.y * 0.1)), body.darkened(0.1))
			_front_strip(ci, r, face, led, ports, poe, lit)
			if str(look.get("shape")) == "ont":
				ci.draw_rect(Rect2(r.position.x + r.size.x * 0.08, r.get_center().y - 2.0, 4.0, 4.0), Color(0.1, 0.65, 0.3))
	var oc: Variant = opts.get("outline", null)
	if oc is Color:
		_rr_line(ci, r.grow(2.0), 3.0, oc)


## The status light at the left and the port row along the bottom.
static func _front_strip(ci: CanvasItem, r: Rect2, face: Color, led: Color, ports: int, poe: int, lit: int) -> void:
	var strip := Rect2(r.position.x + 2.0, r.position.y + r.size.y * 0.3, r.size.x - 4.0, r.size.y * 0.62)
	ci.draw_rect(strip, face)
	ci.draw_circle(Vector2(strip.position.x + maxf(3.0, r.size.y * 0.12), strip.position.y + strip.size.y * 0.35), maxf(1.2, r.size.y * 0.07), led)
	if ports > 0:
		var pr := Rect2(strip.position.x + strip.size.x * 0.16, strip.position.y, strip.size.x * 0.8, strip.size.y)
		_ports(ci, pr, ports, poe, lit, 0.78)


## A row of RJ45 jacks filling `area` (squeezed past what fits), PoE ones
## underlined amber, the first `lit` with a green link light.
static func _ports(ci: CanvasItem, area: Rect2, n: int, poe: int, lit: int, fill: float) -> void:
	if n <= 0 or area.size.x < 4.0:
		return
	var pitch := minf(area.size.x / float(n), area.size.y * 1.1)
	var w := pitch * fill
	var h := minf(area.size.y * 0.62, w * 0.85)
	var x0 := area.position.x + (area.size.x - pitch * float(n)) * 0.5
	var y := area.position.y + (area.size.y - h) * 0.55
	for i in n:
		var jr := Rect2(x0 + pitch * float(i) + (pitch - w) * 0.5, y, w, h)
		ci.draw_rect(jr, HOLE)
		if w >= 4.0:
			ci.draw_rect(Rect2(jr.position.x + w * 0.3, jr.position.y + h * 0.55, w * 0.4, h * 0.3), Color(0.0, 0.0, 0.0))
			ci.draw_rect(Rect2(jr.position.x + 0.5, jr.position.y + 0.5, w * 0.22, maxf(1.0, h * 0.14)),
				NetLook.LED_GREEN if i < lit else Color(0.2, 0.22, 0.2))
		if i < poe:
			ci.draw_rect(Rect2(jr.position.x, jr.end.y + 0.8, w, maxf(1.0, h * 0.14)), Color(0.95, 0.72, 0.15))


# ---------------------------------------------------------------- primitives

static func _fit(rect: Rect2, a: float) -> Rect2:
	var w := rect.size.x
	var h := w / a
	if h > rect.size.y:
		h = rect.size.y
		w = h * a
	return Rect2(rect.get_center() - Vector2(w, h) * 0.5, Vector2(w, h))


## A body: a rounded box shaded from top to bottom, with an outline and a
## highlight along its top.
static func _box(ci: CanvasItem, r: Rect2, col: Color, rad: float) -> void:
	if r.size.x < 0.5 or r.size.y < 0.5:
		return
	var pts := _rr(r, rad)
	_grad_poly(ci, pts, col.lightened(0.1), col.darkened(0.14))
	ci.draw_polyline(_closed(pts), OUTLINE, 1.0, true)
	if r.size.x > 8.0:
		ci.draw_line(r.position + Vector2(rad + 1.0, 1.0), Vector2(r.end.x - rad - 1.0, r.position.y + 1.0), Color(1, 1, 1, 0.22), 1.0)


static func _rr(r: Rect2, rad: float, seg: int = 4) -> PackedVector2Array:
	rad = clampf(rad, 0.0, minf(r.size.x, r.size.y) * 0.5 - 0.01)
	if rad < 0.3:
		return PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])
	var pts := PackedVector2Array()
	var corners := [[r.end.x - rad, r.position.y + rad, -PI * 0.5], [r.end.x - rad, r.end.y - rad, 0.0],
		[r.position.x + rad, r.end.y - rad, PI * 0.5], [r.position.x + rad, r.position.y + rad, PI]]
	for c in corners:
		for k in seg + 1:
			var t := float(c[2]) + PI * 0.5 * float(k) / float(seg)
			pts.append(Vector2(float(c[0]) + cos(t) * rad, float(c[1]) + sin(t) * rad))
	return pts


static func _closed(pts: PackedVector2Array) -> PackedVector2Array:
	var p := pts.duplicate()
	if p.size() > 0:
		p.append(p[0])
	return p


static func _grad_poly(ci: CanvasItem, pts: PackedVector2Array, top: Color, bot: Color) -> void:
	if pts.size() < 3:
		return
	var y0 := INF
	var y1 := -INF
	for p in pts:
		y0 = minf(y0, p.y)
		y1 = maxf(y1, p.y)
	var cols := PackedColorArray()
	for p in pts:
		cols.append(top.lerp(bot, (p.y - y0) / maxf(y1 - y0, 0.001)))
	ci.draw_polygon(pts, cols)


static func _rr_fill(ci: CanvasItem, r: Rect2, rad: float, col: Color) -> void:
	if r.size.x < 0.5 or r.size.y < 0.5:
		return
	ci.draw_colored_polygon(_rr(r, rad), col)


static func _rr_line(ci: CanvasItem, r: Rect2, rad: float, col: Color, w: float = 1.0) -> void:
	ci.draw_polyline(_closed(_rr(r, rad)), col, w, true)
