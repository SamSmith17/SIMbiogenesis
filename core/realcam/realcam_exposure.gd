class_name RealCamExposure
extends RefCounted

## "Match exposure to the frame" (F-052, plan open question 5). Pure, static.
##
## A real timelapse auto-exposes, so one fixed EV cannot match day and night.
## match_ev compares the real frame with the sim's picture over a SKY-FREE band
## (the lower third of the image, minus a mask) and returns the EV the sim must
## be raised by: a real frame twice as bright in LINEAR light reads +1 EV. Linear
## light is the right domain because the renderer applies exposure_ev as
## `x 2^EV` there (RealCamColor), so the number can be written straight into the
## record's colour.exposure_ev.
##
## The sim image is what the renderer drew WITH the record's current exposure, so
## the result is a DELTA: the new exposure is `current + match_ev(...)`
## (record_with_ev does that and clamps to the record's [-8, 8]).
##
## The workspace measures one frame per visit and keeps it in
## colour.ev_by_frame ({"<frame>": ev}); ev_for_frame reads that table back for
## any frame (linear between the two nearest measured frames, held beyond the
## ends), which is how the overlay and the export (ClimelapseCapture) share one
## answer.

const BAND_FROM := 2.0 / 3.0
const EV_MIN := -8.0
const EV_MAX := 8.0
## At most this many samples across and down the band: a few thousand reads, not a megapixel.
const GRID_X := 160
const GRID_Y := 48
## A mean linear luminance below this is "black": there is nothing to compare.
const MIN_LUMA := 1.0e-5
const MAX_TABLE := 4096


static func _lin(c: float) -> float:
	if c <= 0.04045:
		return c / 12.92
	return pow((c + 0.055) / 1.055, 2.4)


static func _luma_linear(p: Color) -> float:
	return RealCamColor.LUMA.x * _lin(p.r) + RealCamColor.LUMA.y * _lin(p.g) + RealCamColor.LUMA.z * _lin(p.b)


## Mean linear luminance of `img` over the lower third, sampling `mask` (null, or an
## image of either picture's size; a pixel with red > 0.5 is IGNORED: sky, the sun,
## a burned-in clock). Returns [mean, samples].
static func band_luma(img: Image, mask: Image = null) -> PackedFloat64Array:
	if img == null or img.is_empty():
		return PackedFloat64Array([0.0, 0.0])
	var w := img.get_width()
	var h := img.get_height()
	var y0 := int(floor(float(h) * BAND_FROM))
	var band_h := maxi(h - y0, 1)
	var nx := mini(GRID_X, w)
	var ny := mini(GRID_Y, band_h)
	var sum := 0.0
	var n := 0
	for j in ny:
		var v := (float(j) + 0.5) / float(ny)
		var y := clampi(y0 + int(floor(v * float(band_h))), 0, h - 1)
		for i in nx:
			var u := (float(i) + 0.5) / float(nx)
			var x := clampi(int(floor(u * float(w))), 0, w - 1)
			if mask != null and not mask.is_empty():
				var mx := clampi(int(floor(u * float(mask.get_width()))), 0, mask.get_width() - 1)
				var my := clampi(int(floor((float(y) + 0.5) / float(h) * float(mask.get_height()))), 0, mask.get_height() - 1)
				if mask.get_pixel(mx, my).r > 0.5:
					continue
			sum += _luma_linear(img.get_pixel(x, y))
			n += 1
	return PackedFloat64Array([sum / float(n) if n > 0 else 0.0, float(n)])


## EV to add to the sim so its band matches the real frame's. 0 when either band is
## empty or black. The pictures need not be the same size (both are sampled by
## normalised position).
static func match_ev(real_img: Image, sim_img: Image, mask: Image = null) -> float:
	var r := band_luma(real_img, mask)
	var s := band_luma(sim_img, mask)
	if r[1] < 1.0 or s[1] < 1.0 or r[0] < MIN_LUMA or s[0] < MIN_LUMA:
		return 0.0
	return clampf(log(r[0] / s[0]) / log(2.0), EV_MIN, EV_MAX)


# -- The per-frame table ----------------------------------------------------------------------------

## The record's table, cleaned: integer-string frame keys, finite EVs inside the range.
static func clean_table(raw: Variant) -> Dictionary:
	var out := {}
	if not (raw is Dictionary):
		return out
	for k in (raw as Dictionary).keys():
		if out.size() >= MAX_TABLE:
			break
		var ks := str(k)
		var v: Variant = (raw as Dictionary)[k]
		if ks.is_valid_int() and (v is float or v is int) and is_finite(float(v)):
			out[str(int(ks))] = clampf(float(v), EV_MIN, EV_MAX)
	return out


## The EV the table gives frame `n`: 0 with no measurement, the nearest one held
## beyond the ends, a straight line between the two that bracket it.
static func ev_for_frame(rec: Dictionary, n: int) -> float:
	var col: Dictionary = rec.get("color", {}) if rec.get("color") is Dictionary else {}
	var tab := clean_table(col.get("ev_by_frame", {}))
	if tab.is_empty():
		return 0.0
	if tab.has(str(n)):
		return float(tab[str(n)])
	var lo := -1
	var hi := -1
	for k in tab.keys():
		var f := int(k)
		if f < n and (lo < 0 or f > lo):
			lo = f
		elif f > n and (hi < 0 or f < hi):
			hi = f
	if lo < 0:
		return float(tab[str(hi)])
	if hi < 0:
		return float(tab[str(lo)])
	var t := float(n - lo) / float(hi - lo)
	return lerpf(float(tab[str(lo)]), float(tab[str(hi)]), t)


## A copy of `rec` with `delta_ev` added to its exposure (clamped to the record's range).
## What the renderer is given so the picture matches the frame; the stored record is untouched.
static func record_with_ev(rec: Dictionary, delta_ev: float) -> Dictionary:
	var out := rec.duplicate(true)
	var col: Dictionary = out.get("color", {}) if out.get("color") is Dictionary else {}
	col["exposure_ev"] = clampf(float(col.get("exposure_ev", 0.0)) + delta_ev, EV_MIN, EV_MAX)
	out["color"] = col
	return out


## Store a measurement for frame `n` in the record (in place).
static func set_frame_ev(rec: Dictionary, n: int, ev: float) -> void:
	var col: Dictionary = rec["color"] if rec.get("color") is Dictionary else {}
	var tab := clean_table(col.get("ev_by_frame", {}))
	tab[str(n)] = clampf(ev, EV_MIN, EV_MAX)
	col["ev_by_frame"] = tab
	rec["color"] = col


## true when the record asks for the per-frame match.
static func enabled(rec: Dictionary) -> bool:
	var col: Variant = rec.get("color")
	return col is Dictionary and bool((col as Dictionary).get("match_exposure", false))
