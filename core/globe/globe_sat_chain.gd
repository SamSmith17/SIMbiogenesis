class_name GlobeSatChain
extends RefCounted

## Which satellites a day's picture is made of, and how one fills another's
## gaps (pure, thread-safe).
##
## A polar orbiter sees the Earth in strips, one an orbit. MODIS' strips
## (Terra, Aqua) do not meet near the equator, so a day's picture has black
## slivers there; VIIRS' strips are wider (3,040 km, NASA) and overlap. So a day
## starts with the best satellite flying then, and a tile that still holds
## black takes those pixels from the next satellite, then from the day before.
## What stays black is polar night: nothing sees it.
##
## The dates are NASA GIBS' own for its true colour layers, read from its
## capabilities on 2026-12-26 (`to` "" = still running).

const SOURCES := [
	{"layer": "VIIRS_NOAA20_CorrectedReflectance_TrueColor", "name": "VIIRS", "from": "2018-01-05", "to": ""},
	{"layer": "VIIRS_NOAA21_CorrectedReflectance_TrueColor", "name": "VIIRS", "from": "2024-02-01", "to": ""},
	{"layer": "VIIRS_SNPP_CorrectedReflectance_TrueColor", "name": "VIIRS", "from": "2015-11-24", "to": "2026-11-02"},
	{"layer": "MODIS_Terra_CorrectedReflectance_TrueColor", "name": "MODIS", "from": "2000-02-24", "to": "2026-12-02"},
	{"layer": "MODIS_Aqua_CorrectedReflectance_TrueColor", "name": "MODIS", "from": "2002-07-03", "to": ""},
]
## At most this many pictures go into one tile.
const MAX_STEPS := 4
## A pixel this dark in every channel (0..255) holds no picture; the darkest
## sea in these layers is brighter.
const DARK := 14
## The picture is looked at in blocks of this many pixels a side: a lone dark
## pixel (a cloud's shadow) is not a gap.
const BLOCK := 4
const BLOCK_SHARE := 0.4
## Under this share of a tile's lit blocks, nothing is fetched for it.
const WORTH_IT := 0.0015
## No picture where the noon Sun is lower than this (degrees): a gap there is
## the polar night, which no satellite fills.
const MIN_NOON_SUN := 6.0


## The pictures to try for `date` (YYYY-MM-DD), best first: [{layer, date}].
static func chain(date: String) -> Array:
	var out := []
	var day := date
	for back in 3:
		var wide := []
		var narrow := []
		for s: Dictionary in SOURCES:
			if day >= str(s.from) and (str(s.to).is_empty() or day <= str(s.to)):
				(wide if str(s.name) == "VIIRS" else narrow).append({"layer": str(s.layer), "date": day})
		out.append_array(wide if not wide.is_empty() else narrow)
		if out.size() >= MAX_STEPS:
			break
		day = _day_before(day)
	return out.slice(0, MAX_STEPS)


## "VIIRS" or "MODIS": what the credit line says for `date`.
static func instrument(date: String) -> String:
	var c := chain(date)
	return "MODIS" if c.is_empty() or str(c[0].layer).begins_with("MODIS") else "VIIRS"


static func _day_before(date: String) -> String:
	var u := Time.get_unix_time_from_datetime_string(date + "T12:00:00") - 86400
	return Time.get_date_string_from_unix_time(u)


## The Sun's height at noon (degrees) at a latitude on a date. Declination by
## Cooper 1969, good to half a degree.
static func noon_sun_deg(lat: float, date: String) -> float:
	var d := Time.get_datetime_dict_from_datetime_string(date, false)
	var doy := (int(d.get("month", 6)) - 1) * 30.44 + int(d.get("day", 15))
	var dec := 23.45 * sin(TAU * (284.0 + doy) / 365.0)
	return 90.0 - absf(lat - dec)


## The latitude of row `v` (0 top .. 1 bottom) of a Web Mercator tile.
static func tile_lat(k: Vector3i, v: float) -> float:
	var y := (float(k.z) + v) / float(1 << k.x)
	return rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * y))))


## The gaps in a picture, one L8 pixel a block (255 = no picture). `lit` says
## for each row of blocks whether the Sun gets there. Returns {mask, share}:
## share = gap blocks over lit blocks.
static func gaps(img: Image, lit: PackedByteArray) -> Dictionary:
	var w := img.get_width()
	var h := img.get_height()
	var bw := maxi(1, w / BLOCK)
	var bh := maxi(1, h / BLOCK)
	var src := img
	if img.get_format() != Image.FORMAT_RGB8:
		src = img.duplicate() as Image
		src.convert(Image.FORMAT_RGB8)
	var px := src.get_data()
	var mask := PackedByteArray()
	mask.resize(bw * bh)
	var need := int(ceil(BLOCK * BLOCK * BLOCK_SHARE))
	var n := 0
	var seen := 0
	for by in bh:
		if by < lit.size() and lit[by] == 0:
			continue
		seen += bw
		for bx in bw:
			var dark := 0
			for j in BLOCK:
				var o := ((by * BLOCK + j) * w + bx * BLOCK) * 3
				for i in BLOCK:
					if px[o] <= DARK and px[o + 1] <= DARK and px[o + 2] <= DARK:
						dark += 1
					o += 3
			if dark >= need:
				mask[by * bw + bx] = 255
				n += 1
	return {"mask": Image.create_from_data(bw, bh, false, Image.FORMAT_L8, mask),
		"share": float(n) / float(maxi(seen, 1))}


## Which rows of blocks of a tile the noon Sun reaches on `date`.
static func lit_rows(k: Vector3i, date: String, rows: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(rows)
	for r in rows:
		out[r] = 1 if noon_sun_deg(tile_lat(k, (float(r) + 0.5) / float(rows)), date) >= MIN_NOON_SUN else 0
	return out


## `base` with its gaps taken from `other` (same size). The seam is a soft
## step a few pixels wide just outside the gap, where the strip's edge is
## already dim. A block empty in both stays as it was.
static func fill(base: Image, other: Image, base_gaps: Image, other_gaps: Image) -> Image:
	var w := base.get_width()
	var h := base.get_height()
	var bw := base_gaps.get_width()
	var bh := base_gaps.get_height()
	var a := base_gaps.get_data()
	var b := other_gaps.get_data()
	var grown := PackedByteArray()
	grown.resize(bw * bh)
	for y in bh:
		for x in bw:
			if a[y * bw + x] == 0 or b[y * bw + x] != 0:
				continue
			for j in range(maxi(0, y - 1), mini(bh, y + 2)):
				for i in range(maxi(0, x - 1), mini(bw, x + 2)):
					if b[j * bw + i] == 0:
						grown[j * bw + i] = 255
	var wt := Image.create_from_data(bw, bh, false, Image.FORMAT_L8, grown)
	wt.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var wd := wt.get_data()
	var bi := base.duplicate() as Image
	bi.convert(Image.FORMAT_RGB8)
	var oi := other.duplicate() as Image
	oi.convert(Image.FORMAT_RGB8)
	var pa := bi.get_data()
	var pb := oi.get_data()
	for i in w * h:
		var t := wd[i]
		if t == 0:
			continue
		var o := i * 3
		if t == 255:
			pa[o] = pb[o]
			pa[o + 1] = pb[o + 1]
			pa[o + 2] = pb[o + 2]
		else:
			pa[o] += (pb[o] - pa[o]) * t / 255
			pa[o + 1] += (pb[o + 1] - pa[o + 1]) * t / 255
			pa[o + 2] += (pb[o + 2] - pa[o + 2]) * t / 255
	return Image.create_from_data(w, h, false, Image.FORMAT_RGB8, pa)
